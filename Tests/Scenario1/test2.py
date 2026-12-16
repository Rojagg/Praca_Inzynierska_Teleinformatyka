#!/usr/bin/env python3
from scapy.all import *
import time

class Tenant:
    def __init__(self, name, iface, ip1, ip2):
        self.name = name
        self.iface = iface
        self.ip1 = ip1
        self.ip2 = ip2

tenants = [
    Tenant("T1", "eth1.10", "10.0.10.51", "10.0.10.52"),
    Tenant("T2", "eth1.11", "10.0.11.51", "10.0.11.52"),
    Tenant("T3", "eth1.20", "10.0.20.51", "10.0.20.52"),
    Tenant("T4", "eth1.21", "10.0.21.51", "10.0.21.52"),
]

COUNT = 200
DELAY = 0.01

for src in tenants:
    for dst in tenants:
        print(f"\n[TEST] {src.name} -> {dst.name}")
        print(f"Source: {src.ip1} Destination: {dst.ip2}")

        packet = (
            Ether(dst="ff:ff:ff:ff:ff:ff") /
            IP(src=src.ip1, dst=dst.ip2) /
            ICMP(type=8, code=0)
        )

        sendp(
            packet,
            iface=src.iface,
            count=COUNT,
            inter=DELAY,
            verbose=False
        )

        print(f"[DONE] Sent {COUNT} ICMP requests")
        time.sleep(1)

print("\n========== TEST COMPLETED ==========")
