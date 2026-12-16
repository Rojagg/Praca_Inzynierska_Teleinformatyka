#!/usr/bin/env python3
 
from scapy.all import *
import time
import csv
from datetime import datetime
 
tenants = [
    ("T1", "vrf1", "eth1.10", "10.0.10.51", "10.0.10.52"),
    ("T2", "vrf1", "eth1.11", "10.0.11.51", "10.0.11.52"),
    ("T3", "vrf2", "eth1.20", "10.0.10.61", "10.0.10.62"),
    ("T4", "vrf2", "eth1.21", "10.0.11.61", "10.0.11.62"),
]
 
COUNT = 200
DELAY = 0.01
TIMEOUT = 1
 
with open("/Scenario/results.csv", "w", newline="") as file:
 
    writer = csv.writer(file)
 
    writer.writerow([
        "Timestamp",
        "Source",
        "Source_VRF",
        "Destination",
        "Destination_VRF",
        "Source_IP",
        "Destination_IP",
        "Interface",
        "Packets_Sent",
        "Packets_Received",
        "Result"
    ])
 
    for src in tenants:
        for dst in tenants:
 
            print(f"\n[TEST] {src[0]}({src[1]}) -> {dst[0]}({dst[1]})")
 
            packet = (
                Ether(dst="ff:ff:ff:ff:ff:ff") /
                ARP(
                    op=1,
                    hwsrc=get_if_hwaddr(src[2]),
                    psrc=src[3],
                    pdst=dst[4]
                )
            )
 
            packets = [packet.copy() for _ in range(COUNT)]
 
            answered, unanswered = srp(
                packets,
                iface=src[2],
                inter=DELAY,
                timeout=TIMEOUT,
                verbose=False
            )
 
            received = len(answered)
 
            result = "RESPONSE" if received > 0 else "NO_RESPONSE"
 
            writer.writerow([
                datetime.now().isoformat(),
                src[0],
                src[1],
                dst[0],
                dst[1],
                src[3],
                dst[4],
                src[2],
                COUNT,
                received,
                result
            ])
 
            file.flush()
 
            print(f"Sent: {COUNT}")
            print(f"Received: {received}")
            print(f"Result: {result}")
 
            time.sleep(1)
 
print("\n========== TEST COMPLETED ==========")
print("Results saved to /Scenario/results.csv")
