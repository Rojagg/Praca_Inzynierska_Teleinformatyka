#!/bin/sh
H2=10.0.10.52

for p in $(seq 5201 5300); do
    ip vrf exec vrfA iperf3 -M 1300 -c $H2 -B 10.0.10.51 -p $p -P 128 -b 50k -t 60 2>&1 | tee iperf_$p.log &
done

wait
echo koniec
