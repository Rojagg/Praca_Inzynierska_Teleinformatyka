#!/bin/sh
H2=10.0.10.52
pkill iperf3
sleep 1
for p in $(seq 5201 5300); do
    timeout 90 ip vrf exec vrfA iperf3 -M 1300 -l 1300 -c $H2 -B 10.0.10.51 -p $p -P 1 -n 500M > iperf_$p.log 2>&1 &
done
wait
echo koniec
echo "zakończone poprawnie: $(grep -l 'iperf Done' iperf_*.log | wc -l) z 100"
