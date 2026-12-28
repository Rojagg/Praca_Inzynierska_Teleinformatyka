#!/bin/sh
# Liczy WSZYSTKIE przeplywy na uplinkach leafa (unikalne: zewnetrzny src ip.port > dst ip.port).
# CV = 100*|a-b|/(a+b)
U1=eth1
U2=eth2
SETTLE=${SETTLE:-45}
WINDOW=${WINDOW:-20}
THRESH=5

cap() {  # $1 = interfejs
  timeout $WINDOW tcpdump -l -nn -s 100 -i "$1" "udp dst port 4789" |
  awk '
    $2=="IP" {
      k=$3 " " $5
      if (!(k in seen)) { seen[k]=1; n++ }
      pk++
    }
    END { print n+0, pk+0 }' > "/tmp/flows_$1"
}

echo "WERSJA: przeplywy z naglowka VXLAN (v3)"
echo "uruchom teraz generator ruchu na host1 (czekam ${SETTLE} s)"
sleep $SETTLE
echo "przechwytywanie przez ${WINDOW} s..."

cap $U1 &
cap $U2 &
wait

read a pa < /tmp/flows_$U1
read b pb < /tmp/flows_$U2

awk -v a=$a -v b=$b -v pa=$pa -v pb=$pb -v th=$THRESH 'BEGIN{
  if (a+b == 0) { print "brak ruchu na uplinkach (pakiety: " pa "/" pb ")"; exit 1 }
  d = a-b; if (d<0) d = -d
  cv = 100*d/(a+b)
  printf "spine1: %d przeplywow (%d pakietow)\n", a, pa
  printf "spine2: %d przeplywow (%d pakietow)\n", b, pb
  printf "razem:  %d\n", a+b
  printf "CV = %.2f%%  ->  %s\n", cv, (cv<th ? "PASS" : "FAIL")
}'
