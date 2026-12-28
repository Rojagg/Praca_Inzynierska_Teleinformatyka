#!/bin/bash
sysctl -w net.ipv4.conf.all.arp_ignore=1
sysctl -w net.ipv4.conf.all.arp_announce=2
sysctl -w net.ipv4.conf.all.rp_filter=2
sysctl -w net.ipv4.conf.all.ignore_routes_with_linkdown=1
sysctl -w net.ipv4.conf.default.ignore_routes_with_linkdown=1

# wspólny MAC dla eth1 i eth2 - ustawiany PRZED utworzeniem subinterfejsów
ip link set eth1 address aa:bb:cc:dd:ee:01
ip link set eth2 down
ip link set eth2 address aa:bb:cc:dd:ee:01

ip link add vrfA type vrf table 101
ip link set vrfA up
ip link add vrfB type vrf table 102
ip link set vrfB up

ip link add link eth1 name eth1.10 type vlan id 10
ip link set eth1.10 master vrfA
ip addr add 10.0.10.51/24 dev eth1.10
ip link set eth1.10 up

ip link add link eth1 name eth1.11 type vlan id 11
ip link set eth1.11 master vrfA
ip addr add 10.0.11.51/24 dev eth1.11
ip link set eth1.11 up

ip link add link eth1 name eth1.20 type vlan id 20
ip link set eth1.20 master vrfB
ip addr add 10.0.10.61/24 dev eth1.20
ip link set eth1.20 up

ip link add link eth1 name eth1.21 type vlan id 21
ip link set eth1.21 master vrfB
ip addr add 10.0.11.61/24 dev eth1.21
ip link set eth1.21 up

ip link set eth2 up
ip link add link eth2 name eth2.10 type vlan id 10
ip link set eth2.10 master vrfA
ip addr add 10.0.10.51/24 dev eth2.10
ip link set eth2.10 up

ip link add link eth2 name eth2.11 type vlan id 11
ip link set eth2.11 master vrfA
ip addr add 10.0.11.51/24 dev eth2.11
ip link set eth2.11 up

ip link add link eth2 name eth2.20 type vlan id 20
ip link set eth2.20 master vrfB
ip addr add 10.0.10.61/24 dev eth2.20
ip link set eth2.20 up

ip link add link eth2 name eth2.21 type vlan id 21
ip link set eth2.21 master vrfB
ip addr add 10.0.11.61/24 dev eth2.21
ip link set eth2.21 up

ip link set eth2 down
