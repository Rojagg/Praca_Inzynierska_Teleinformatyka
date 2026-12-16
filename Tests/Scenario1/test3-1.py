#!/usr/bin/env python3

from scapy.all import *
import time
import csv
from datetime import datetime

tenants = [
    ("T1", "vrf1", "eth1.10", "10.0.10.52", "10.0.10.51"),
    ("T2", "vrf1", "eth1.11", "10.0.11.52", "10.0.11.51"),
    ("T3", "vrf2", "eth1.20", "10.0.10.62", "10.0.10.61"),
    ("T4", "vrf2", "eth1.21", "10.0.11.62", "10.0.11.61"),
]

# UWAGA: ustaw prawdziwe adresy bram (SVI/anycast gateway) dla kazdego tenanta
GATEWAYS = {
    "T1": "10.0.10.1",
    "T2": "10.0.11.1",
    "T3": "10.0.10.1",
    "T4": "10.0.11.1",
}

COUNT = 200
DELAY = 0.01
TIMEOUT = 1
OUTPUT = "/Scenario/results_icmp.csv"


def start_arp_responder(iface, ip):
    """Odpowiada na ARP o adres zrodlowy, zeby odpowiedzi ICMP mogly wrocic."""
    mac = get_if_hwaddr(iface)

    def reply(pkt):
        sendp(
            Ether(src=mac, dst=pkt[ARP].hwsrc) /
            ARP(op=2, hwsrc=mac, psrc=ip,
                hwdst=pkt[ARP].hwsrc, pdst=pkt[ARP].psrc),
            iface=iface,
            verbose=False
        )

    sniffer = AsyncSniffer(
        iface=iface,
        lfilter=lambda p: ARP in p and p[ARP].op == 1 and p[ARP].pdst == ip,
        prn=reply,
        store=False
    )
    sniffer.start()
    time.sleep(0.5)
    return sniffer


def resolve_mac(iface, src_ip, target_ip):
    answer = srp1(
        Ether(src=get_if_hwaddr(iface), dst="ff:ff:ff:ff:ff:ff") /
        ARP(op=1, hwsrc=get_if_hwaddr(iface), psrc=src_ip, pdst=target_ip),
        iface=iface,
        timeout=TIMEOUT,
        retry=2,
        verbose=False
    )
    return answer[ARP].hwsrc if answer else None


with open(OUTPUT, "w", newline="") as file:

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
        "Next_Hop",
        "Packets_Sent",
        "Packets_Received",
        "ICMP_Errors",
        "Result",
        "Expected",
        "Verdict"
    ])

    test_id = 0

    for src in tenants:

        src_name, src_vrf, iface, src_ip = src[0], src[1], src[2], src[3]
        responder = start_arp_responder(iface, src_ip)

        for dst in tenants:

            dst_name, dst_vrf, dst_ip = dst[0], dst[1], dst[4]
            test_id += 1

            print(f"\n[TEST] {src_name}({src_vrf}) -> {dst_name}({dst_vrf})")

            # ten sam tenant: bezposrednio (L2), inny tenant: przez brame (L3)
            next_hop = dst_ip if src_name == dst_name else GATEWAYS[src_name]
            next_hop_mac = resolve_mac(iface, src_ip, next_hop)

            sent = 0
            received = 0
            errors = set()

            if next_hop_mac is None:
                result = "NO_ARP_NEXT_HOP"
            else:
                packets = [
                    Ether(src=get_if_hwaddr(iface), dst=next_hop_mac) /
                    IP(src=src_ip, dst=dst_ip, ttl=64) /
                    ICMP(type=8, id=test_id, seq=seq)
                    for seq in range(COUNT)
                ]

                answered, unanswered = srp(
                    packets,
                    iface=iface,
                    inter=DELAY,
                    timeout=TIMEOUT,
                    verbose=False
                )
                sent = COUNT

                # liczymy tylko echo-reply; unreachable itp. to nie jest lacznosc
                for _, rcv in answered:
                    if rcv[ICMP].type == 0 and rcv[IP].src == dst_ip:
                        received += 1
                    else:
                        errors.add(
                            f"type={rcv[ICMP].type} code={rcv[ICMP].code} "
                            f"from {rcv[IP].src}"
                        )

                result = "RESPONSE" if received > 0 else "NO_RESPONSE"

            expected = "RESPONSE" if src_vrf == dst_vrf else "NO_RESPONSE"

            if next_hop_mac is None:
                verdict = "INCONCLUSIVE"
            else:
                verdict = "PASS" if result == expected else "FAIL"

            writer.writerow([
                datetime.now().isoformat(),
                src_name,
                src_vrf,
                dst_name,
                dst_vrf,
                src_ip,
                dst_ip,
                iface,
                next_hop,
                sent,
                received,
                "; ".join(sorted(errors)),
                result,
                expected,
                verdict
            ])

            file.flush()

            print(f"Next hop: {next_hop} ({next_hop_mac})")
            print(f"Sent: {sent}")
            print(f"Received: {received}")
            print(f"Result: {result} (expected: {expected}) -> {verdict}")

            time.sleep(1)

        responder.stop()

print("\n========== TEST COMPLETED ==========")
print(f"Results saved to {OUTPUT}")
