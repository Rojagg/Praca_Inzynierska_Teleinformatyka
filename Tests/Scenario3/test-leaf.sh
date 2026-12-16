#!/bin/sh
U1=eth1    # uplink do spine1
U2=eth2    # uplink do spine2

tx() { cat /sys/class/net/$1/statistics/tx_bytes; }

a=$(tx $U1); b=$(tx $U2)

echo "uruchom teraz client.sh na h1 (czekam 80 s)"
sleep 80

a=$(($(tx $U1)-a)); b=$(($(tx $U2)-b))

awk -v a=$a -v b=$b 'BEGIN{
  if (a+b == 0) { print "brak ruchu na uplinkach"; exit 1 }
  d = a-b; if (d<0) d = -d
  cv = 100*d/(a+b)
  printf "spine1: %.1f MB\nspine2: %.1f MB\n", a/1e6, b/1e6
  printf "CV = %.2f%%  ->  %s\n", cv, (cv<5 ? "PASS" : "FAIL")
}'
