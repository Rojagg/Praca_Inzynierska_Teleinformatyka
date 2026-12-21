#!/usr/bin/env bash
# host1 pinguje host2 non-stop, przełącza kabel leaf1 <-> leaf2 (ten sam MAC/IP)
# i mierzy (od momentu przełączenia t0):
#   tconv = czas do pierwszej odpowiedzi na ping
#   tmac  = czas, po którym leaf docelowy (FRR) widzi MAC hosta jako "local"
# Wymaga w host1: python3 i ping z -D (iputils).
# Uruchomienie: sudo ./measure_mac_mobility.sh
HOST=${HOST:-clab-EVPN_test-host1}
LEAF1=${LEAF1:-clab-EVPN_test-leaf1}
LEAF2=${LEAF2:-clab-EVPN_test-leaf2}
TARGET=${TARGET:-10.0.10.52}   # host2
VRF=${VRF:-vrfA}
VNI=${VNI:-110}                # VNI sondy (VLAN 10)
ITER=${ITER:-15}                # ile razy: leaf1->leaf2 i z powrotem
PAUSE=${PAUSE:-30}             # przerwa między przełączeniami [s]

MAC=$(docker exec $HOST cat /sys/class/net/eth1/address)

# czeka (max ok. 10 s), aż MAC będzie "local" na leafie $1; zapisuje czas [µs] do /tmp/t1
poll() {
  rm -f /tmp/t1
  for i in $(seq 100); do
    if docker exec $1 vtysh -c "show evpn mac vni $VNI mac $MAC json" 2>/dev/null | grep -Eq '"type"[[:space:]]*:[[:space:]]*"local"'; then
      t=$EPOCHREALTIME; echo ${t/[.,]/} > /tmp/t1; return
    fi
    sleep 0.05
  done
}

# $1=port który wyłączamy, $2=port który włączamy, $3=leaf docelowy
switch() {
  # ciągły ping z timestampami
  docker exec -d $HOST sh -c "echo \$\$ > /tmp/ping.pid; exec ping -D -i 0.1 -I $VRF $TARGET > /tmp/ping.log 2>&1"
  sleep 2

  poll $3 &                      # odpytywanie leafa docelowego startuje przed przełączeniem
  pp=$!

  # t0 = tuż przed przełączeniem (python, bo 'date' w host1 nie zwraca nanosekund)
  PY="import time,os; t=time.time_ns(); os.system('ip link set $1 down; ip link set $2 up'); print(t)"
  t0=$(docker exec $HOST python3 -c "$PY")
  if ! [[ $t0 =~ ^[0-9]{16,}$ ]]; then
    echo "BLAD: nie dostalem t0 z host1 (otrzymano: '$t0') - czy w host1 jest python3"
    kill $pp 2>/dev/null; docker exec $HOST sh -c 'kill -INT $(cat /tmp/ping.pid)'; return
  fi
  wait $pp
  sleep 5
  docker exec $HOST sh -c 'kill -INT $(cat /tmp/ping.pid)'; sleep 0.3

  # tmac: moment z pollingu minus t0
  if [ -f /tmp/t1 ]; then tmac=$(awk -v a=$(cat /tmp/t1) -v b=$((t0/1000)) 'BEGIN{printf "%.1f", (a-b)/1000}')
  else tmac=BRAK; fi

  # tconv: pierwsza odpowiedź na ping z czasem późniejszym niż t0
  tconv=$(docker exec $HOST cat /tmp/ping.log | awk -v t0=$((t0/1000)) '
    /bytes from/ { ts=substr($1,2,length($1)-2)*1e6
                   if (ts > t0) { printf "%.1f\n", (ts-t0)/1000; found=1; exit } }
    END { if (!found) print "BRAK" }')

  echo "tmac=$tmac ms  tconv=$tconv ms"
}

for i in $(seq $ITER); do
  echo "#$i leaf1 -> leaf2: $(switch eth1 eth2 $LEAF2)"; sleep $PAUSE
  echo "#$i leaf2 -> leaf1: $(switch eth2 eth1 $LEAF1)"; sleep $PAUSE
done | tee /tmp/conv.txt

# statystyki: mediana, średnia, odchylenie standardowe (próbkowe), CV, p95 (interpolacja liniowa)
stats() {
  sort -g | awk -v label="$1" '{a[NR]=$1; s+=$1}
    END { n=NR; if (!n) { printf "  %-14s brak danych\n", label; exit }
          m=s/n; for(i=1;i<=n;i++) ss+=(a[i]-m)^2
          sd=(n>1)? sqrt(ss/(n-1)) : 0
          med=(n%2)? a[(n+1)/2] : (a[n/2]+a[n/2+1])/2
          h=(n-1)*0.95+1; lo=int(h); hi=(lo<n)? lo+1 : lo
          p95=a[lo]+(h-lo)*(a[hi]-a[lo]); cv=(m!=0)? sd/m*100 : 0
          printf "  %-14s n=%d  mediana=%.1f  srednia=%.1f  sd=%.1f  CV=%.1f%%  p95=%.1f ms\n", label,n,med,m,sd,cv,p95 }'
}

for m in tmac tconv; do
  echo "$m:"
  grep "$m=" /tmp/conv.txt                     | grep -o "$m=[0-9.]*" | cut -d= -f2 | stats "wszystkie"
  grep "leaf1 -> leaf2" /tmp/conv.txt          | grep -o "$m=[0-9.]*" | cut -d= -f2 | stats "leaf1->leaf2"
  grep "leaf2 -> leaf1" /tmp/conv.txt          | grep -o "$m=[0-9.]*" | cut -d= -f2 | stats "leaf2->leaf1"
done
