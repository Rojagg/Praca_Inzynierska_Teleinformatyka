#!/bin/bash
for p in $(seq 5201 5300); do ip vrf exec vrfA iperf3 -s -B 10.0.10.52 -p $p -D; done
