#!/usr/bin/env bash
# Scenariusz S2: anycast gateway + MAC mobility (H2) i konwergencja EVPN (H4).
#
#   ./scenariusz_s2.sh h2                        # 10 migracji (5x L1->L2, 5x L2->L1)
#   sudo TOPO=lab.clab.yml ./scenariusz_s2.sh h4 # 30 powtórzeń, przed każdym destroy + deploy
#
# Kolumny CSV:
#   t_mac_ms      t1-t0, t1 = MAC "local" na nowym leafie
#   t_remote_ms   stary leaf widzi MAC jako "remote" przez nowy VTEP (propagacja) - t0
#   tconv_ms      pierwsza odpowiedź bramy na ping wysłany po przełączeniu - t0
#   tstable_ms    pierwsza odpowiedź bramy po ostatnim zgubionym pakiecie - t0
#   lost_after_t1 pingi do bramy wysłane po t1 i bez odpowiedzi
#   seq           numer sekwencji MAC Mobility; type2 = trasa Type-2 z nowym VTEP
#
# Wymaga: bash >= 5, docker, python3 (na maszynie i w H1A), ping z -D; dla h4 containerlab.
# H1A: eth1/eth2 z tym samym MAC i subinterfejsami .$VLAN w VRF (config host1.sh).

HOST=${HOST:-clab-EVPN_test-host1}
LEAF1=${LEAF1:-clab-EVPN_test-leaf1}
LEAF2=${LEAF2:-clab-EVPN_test-leaf2}
VTEP1=${VTEP1:-100.64.0.1}
VTEP2=${VTEP2:-100.64.0.2}
MAC=${MAC:-aa:bb:cc:dd:ee:01}
VNI=${VNI:-110}
VLAN=${VLAN:-10}
L3VNIS=${L3VNIS:-"100 200"}
VRF=${VRF:-vrfA}
HOST_IP=${HOST_IP:-10.0.10.51}
PREFIX=${PREFIX:-24}
GW=${GW:-10.0.10.1}
GW_MAC=${GW_MAC:-aa:bb:cc:dd:ee:ff}
TARGET=${TARGET:-10.0.10.52}       # H2A
INTERVAL=${INTERVAL:-0.1}          # odstęp pingów [s]; to też rozdzielczość tconv
PAUSE=${PAUSE:-30}
STABLE=${STABLE:-3}
TIMEOUT_S=${TIMEOUT_S:-10}
H2_PAIRS=${H2_PAIRS:-5}
H4_PAIRS=${H4_PAIRS:-15}
TOPO=${TOPO:-}
POST_DEPLOY=${POST_DEPLOY:-}       # skrypt konfigurujący lab, jeśli nie robi tego topologia
READY_S=${READY_S:-180}            # limit na gotowość labu po deployu

MODE=${1:-}
case $MODE in h2|h4) ;; *) echo "Uzycie: $0 h2|h4" >&2; exit 2;; esac
CSV=${CSV:-s2_${MODE}_$(date +%Y%m%d_%H%M%S).csv}

TMP=$(mktemp -d)
die() { echo "BLAD: $*" >&2; exit 1; }
hx()  { docker exec "$HOST" "$@"; }
vty() { timeout 5 docker exec "$1" vtysh -c "$2" 2>/dev/null; }
now_us() { local t=$EPOCHREALTIME; echo "${t/[.,]/}"; }

stop_pings() {
  hx sh -c 'for f in /tmp/s2_*.pid; do [ -f "$f" ] && kill -INT $(cat "$f") 2>/dev/null; rm -f "$f"; done' >/dev/null 2>&1
}
cleanup() { stop_pings; rm -rf "$TMP"; }
trap cleanup EXIT
trap 'exit 130' INT TERM

mac_json()  { vty "$1" "show evpn mac vni $VNI mac $MAC json"; }
is_local()  { mac_json "$1" | grep -Eq '"type"[[:space:]]*:[[:space:]]*"local"'; }
is_remote() { local j; j=$(mac_json "$1")
  grep -Eq '"type"[[:space:]]*:[[:space:]]*"remote"' <<< "$j" &&
  grep -Eq "\"remoteVtep\"[[:space:]]*:[[:space:]]*\"${2//./\\.}\"" <<< "$j"; }
get_seq()   { mac_json "$1" | grep -oE '"localSequence"[[:space:]]*:[[:space:]]*[0-9]+' | grep -oE '[0-9]+$'; }
type2_ok()  { vty "$1" "show bgp l2vpn evpn route type macip" |
  awk -v m="$MAC" -v v="$2" 'index(tolower($0), tolower(m)) {n=4} n>0 { for (i=1;i<=NF;i++) if ($i==v) f=1; n-- } END {exit !f}'; }

# co 50 ms sprawdza warunek "$2..." i zapisuje moment spełnienia do pliku $1
poll() {
  local out=$1 deadline; shift
  deadline=$(( $(now_us) + TIMEOUT_S * 1000000 ))
  while (( $(now_us) < deadline )); do
    if "$@"; then now_us > "$out"; return; fi
    sleep 0.05
  done
}

# stan początkowy: aktywny eth1, eth2 DOWN
setup_host() {
  hx sh -ec "
    ip link set eth2 down
    ip addr flush dev eth2.$VLAN
    ip link set eth1 up
    ip link set eth1.$VLAN up
    ip addr replace $HOST_IP/$PREFIX dev eth1.$VLAN
    ip route replace default via $GW vrf $VRF
  "
}

# warunki początkowe; wypisuje powód i zwraca 1, gdy któryś nie jest spełniony
check_ready() {
  local i l m
  for i in eth1 eth2; do
    m=$(hx cat /sys/class/net/$i/address 2>/dev/null)
    [ "${m,,}" = "${MAC,,}" ] || { echo "$i w H1A ma MAC '$m'"; return 1; }
  done
  setup_host >/dev/null 2>&1 || { echo "nie mozna skonfigurowac H1A"; return 1; }
  for l in "$LEAF1" "$LEAF2"; do
    vty "$l" "show bgp l2vpn evpn summary json" | grep -q '"Established"' ||
      { echo "$l: brak sesji BGP EVPN Established"; return 1; }
    for i in $L3VNIS; do
      vty "$l" "show evpn vni" | awk -v v="$i" '$1==v && $2=="L3" {f=1} END {exit !f}' ||
        { echo "$l: brak L3VNI $i"; return 1; }
    done
    vty "$l" "show bgp l2vpn evpn route type prefix" | grep -qF '[5]:' ||
      { echo "$l: brak tras Type-5"; return 1; }
    vty "$l" "show evpn vni $VNI" | grep -Eiq 'SVI[ -]?(interface|if)[^:]*: *[a-z]' ||
      echo "UWAGA: $l: sprawdz recznie pole SVI w 'show evpn vni $VNI'" >&2
  done
  hx ping -I "$VRF" -c 3 -W 1 "$GW" >/dev/null 2>&1 || { echo "brama $GW nie odpowiada"; return 1; }
  hx ip neigh show vrf "$VRF" | grep -E "^${GW//./\\.} " | grep -qi "$GW_MAC" ||
    { echo "brama $GW ma inny MAC niz $GW_MAC"; return 1; }
  hx ping -I "$VRF" -c 3 -W 1 "$TARGET" >/dev/null 2>&1 || { echo "H2A $TARGET nie odpowiada"; return 1; }
  is_local "$LEAF1" || { echo "$LEAF1 nie widzi MAC H1A jako local"; return 1; }
}

wait_ready() {
  local end=$(( SECONDS + $1 )) why
  until why=$(check_ready); do
    (( SECONDS < end )) || die "$why"
    sleep 5
  done
}

redeploy() {
  containerlab destroy -t "$TOPO" >"$TMP/clab.log" 2>&1 || { cat "$TMP/clab.log" >&2; die "destroy"; }
  containerlab deploy -t "$TOPO" >"$TMP/clab.log" 2>&1 || { cat "$TMP/clab.log" >&2; die "deploy"; }
  if [ -n "$POST_DEPLOY" ]; then "$POST_DEPLOY" >&2 || die "POST_DEPLOY"; fi
  wait_ready "$READY_S"
}

# przełączenie w H1A, GARP na nowym interfejsie; wypisuje: t0_ns t_up_ns
read -r -d '' MIGRATE <<'EOF'
import socket, struct, subprocess, sys, time
old, new, ip, prefix, gw, vrf, vlan = sys.argv[1:8]
old_l3, new_l3 = old + "." + vlan, new + "." + vlan

def run(*a):
    subprocess.run(("ip",) + a, check=True, stdout=subprocess.DEVNULL)

t0 = time.time_ns()
run("link", "set", old, "down")
run("addr", "flush", "dev", old_l3)
run("link", "set", new, "up")
run("link", "set", new_l3, "up")
run("addr", "replace", ip + "/" + prefix, "dev", new_l3)
run("route", "replace", "default", "via", gw, "vrf", vrf)
t_up = time.time_ns()

s = socket.socket(socket.AF_PACKET, socket.SOCK_RAW)
s.bind((new_l3, 0))
mac = s.getsockname()[4]
addr = socket.inet_aton(ip)
frame = (b"\xff" * 6 + mac + struct.pack("!HHHBBH", 0x0806, 1, 0x0800, 6, 4, 1)
         + mac + addr + b"\x00" * 6 + addr)
for _ in range(3):
    try:
        s.send(frame)
    except OSError:
        pass
    time.sleep(0.02)
print(t0, t_up)
EOF

# analiza logu pinga; wypisuje: tconv_ms(lub -) straty_po_t1 tstable_ms(lub -)
read -r -d '' ANALYZE <<'EOF'
import re, sys
log, t0, t_up, after, step = sys.argv[1], int(sys.argv[2])/1e9, int(sys.argv[3])/1e9, float(sys.argv[4])/1e6, float(sys.argv[5])
text = open(log, errors="replace").read()
got = {}
for ts, seq, rtt in re.findall(r"^\[(\d+\.\d+)\] \d+ bytes from .*?icmp_seq=(\d+) .*?time=([\d.]+) ms", text, re.M):
    got.setdefault(int(seq), (float(ts) - float(rtt)/1000, float(ts)))
m = re.search(r"(\d+) packets transmitted", text)
if not got or not m:
    print("- -1 -")
    sys.exit()
keys = sorted(got)

def sent_at(n):
    lo = max((k for k in keys if k <= n), default=None)
    hi = min((k for k in keys if k >= n), default=None)
    if lo is None:
        return got[hi][0] - (hi - n)*step
    if hi is None:
        return got[lo][0] + (n - lo)*step
    if lo == hi:
        return got[lo][0]
    return got[lo][0] + (got[hi][0] - got[lo][0])*(n - lo)/(hi - lo)

total = int(m.group(1))
missing = [n for n in range(1, total + 1) if n not in got]
# ostatni pakiet mógł być jeszcze w drodze w chwili zatrzymania pinga
if missing and missing[-1] == total:
    missing.pop()
lost = sum(1 for n in missing if sent_at(n) > after)
# tconv: pierwsza odpowiedź; tstable: pierwsza odpowiedź po ostatnim zgubionym pakiecie
last_lost = max((n for n in missing if sent_at(n) > t0), default=0)
def first_reply(min_seq):
    ts = next((got[k][1] for k in keys if k > min_seq and got[k][0] > t_up), None)
    return "%.1f" % ((ts - t0)*1000) if ts else "-"
print(first_reply(0), lost, first_reply(last_lost))
EOF

migrate_host() { hx python3 -c "$MIGRATE" "$1" "$2" "$HOST_IP" "$PREFIX" "$GW" "$VRF" "$VLAN"; }

start_ping() {  # $1=nazwa $2=cel
  docker exec -d "$HOST" sh -c 'echo $$ > /tmp/s2_$1.pid; exec ping -D -i "$2" -I "$3" "$4" > /tmp/s2_$1.log 2>&1' \
    sh "$1" "$INTERVAL" "$VRF" "$2"
}

ms_since() { [ -f "$1" ] && awk -v a="$(cat "$1")" -v b="$2" 'BEGIN { printf "%.1f", (a - b) / 1000 }'; }

# $1=nr $2=kierunek
measure() {
  local nr=$1 dir=$2 old new leaf old_leaf vtep
  local t0="" t_up="" t0_ms="" t1_us="" t1_ms="" tmac="" trem="" tconv="" seq="" prev="" type2=NO
  local lost="" tstable="" status after p1 p2 res
  if [ "$dir" = "L1->L2" ]; then old=eth1; new=eth2; leaf=$LEAF2; old_leaf=$LEAF1; vtep=$VTEP2
  else old=eth2; new=eth1; leaf=$LEAF1; old_leaf=$LEAF2; vtep=$VTEP1; fi
  rm -f "$TMP/t1" "$TMP/t2"

  # krok 1: MAC jest local na leafie, z którego migrujemy
  if ! is_local "$old_leaf" || is_local "$leaf"; then
    echo "#$nr $dir: zly stan przed migracja" >&2
    status=ERROR
  else
    prev=$(get_seq "$old_leaf")
    start_ping gw "$GW"
    sleep 2
    poll "$TMP/t1" is_local "$leaf" & p1=$!
    poll "$TMP/t2" is_remote "$old_leaf" "$vtep" & p2=$!

    read -r t0 t_up <<< "$(migrate_host "$old" "$new")"
    if [[ ! $t0 =~ ^[0-9]{16,}$ ]]; then
      kill "$p1" "$p2" 2>/dev/null
      die "migracja w H1A nie powiodla sie (#$nr)"
    fi
    wait "$p1" "$p2"
    sleep "$STABLE"
    stop_pings
    sleep 0.3

    t0_ms=$(( t0 / 1000000 ))
    after=$(( t0 / 1000 ))
    if [ -f "$TMP/t1" ]; then
      t1_us=$(cat "$TMP/t1"); t1_ms=$(( t1_us / 1000 )); after=$t1_us
      tmac=$(ms_since "$TMP/t1" $(( t0 / 1000 )))
      seq=$(get_seq "$leaf")
    fi
    trem=$(ms_since "$TMP/t2" $(( t0 / 1000 )))
    type2_ok "$old_leaf" "$vtep" && type2=OK

    hx cat /tmp/s2_gw.log > "$TMP/gw.log"
    cp "$TMP/gw.log" "${CSV%.csv}_gw_$nr.log"
    res=$(python3 -I -c "$ANALYZE" "$TMP/gw.log" "$t0" "$t_up" "$after" "$INTERVAL")
    read -r tconv lost tstable <<< "$res"
    [ "$tconv" = - ] && tconv=""
    [ "$tstable" = - ] && tstable=""

    if [ -z "$t1_us" ]; then status=TIMEOUT
    elif [ -z "$seq" ] || (( seq <= ${prev:-0} )); then status=FAIL_SEQ
    elif [ "$type2" != OK ] || [ -z "$trem" ]; then status=FAIL_TYPE2
    elif [ "$lost" != 0 ]; then status=FAIL_LOSS
    else status=OK; fi
  fi
  echo "$nr,$dir,$t0_ms,$t1_ms,$tmac,$seq,$type2,$status,$tconv,$trem,$lost,$tstable" | tee -a "$CSV"
}

read -r -d '' STATS <<'EOF'
import csv, statistics as st, sys
rows = list(csv.DictReader(open(sys.argv[1])))
ok = [r for r in rows if r["status"] not in ("TIMEOUT", "ERROR")]
for col in ("t_mac_ms", "tconv_ms", "t_remote_ms", "tstable_ms"):
    print(col + ":")
    for d in ("", "L1->L2", "L2->L1"):
        v = sorted(float(r[col]) for r in ok if r[col] and (not d or r["direction"] == d))
        name = d or "wszystkie"
        if not v:
            print("  %-10s brak danych" % name)
            continue
        h = (len(v) - 1)*0.95
        lo = int(h)
        p95 = v[lo] + (h - lo)*(v[min(lo + 1, len(v) - 1)] - v[lo])
        mean = st.mean(v)
        sd = st.stdev(v) if len(v) > 1 else 0
        print("  %-10s n=%d mediana=%.1f srednia=%.1f sd=%.1f CV=%.1f%% p95=%.1f"
              % (name, len(v), st.median(v), mean, sd, 100*sd/mean if mean else 0, p95))
for s in sorted({r["status"] for r in rows}):
    print("status %s: %d" % (s, sum(r["status"] == s for r in rows)))
EOF

(( BASH_VERSINFO[0] >= 5 )) || die "wymagany bash >= 5"
if [ "$MODE" = h4 ]; then
  [ -f "$TOPO" ] || die "podaj plik topologii: TOPO=... "
  command -v containerlab >/dev/null || die "brak containerlab"
fi

echo "migration,direction,t0_ms,t1_ms,t_mac_ms,seq,type2,status,tconv_ms,t_remote_ms,lost_after_t1,tstable_ms" | tee "$CSV"

if [ "$MODE" = h2 ]; then
  wait_ready 30
  sleep "$PAUSE"
  for (( n = 1; n <= 2 * H2_PAIRS; n++ )); do
    if (( n % 2 )); then measure "$n" "L1->L2"; else measure "$n" "L2->L1"; fi
    sleep "$PAUSE"
  done
else
  for (( n = 1; n <= 2 * H4_PAIRS; n++ )); do
    redeploy
    sleep "$PAUSE"
    if (( n % 2 )); then
      measure "$n" "L1->L2"
    else
      # po deployu host jest na L1: najpierw niemierzona migracja na L2
      migrate_host eth1 eth2 >/dev/null || die "migracja przygotowawcza"
      sleep "$PAUSE"
      measure "$n" "L2->L1"
    fi
  done
fi

python3 -I -c "$STATS" "$CSV"
echo "Wyniki: $CSV"
