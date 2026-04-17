#!/bin/sh
# Block internet access for PS4 by MAC address.
# Run on router via SSH after PS4 appears in ARP table:
#   sshpass -p 'keenetic' ssh -p 222 root@192.168.1.1 'sh /tmp/block_ps4_internet.sh'

echo "Current ARP table:"
ip neigh show dev br0

echo ""
echo "Enter PS4 MAC address (format: aa:bb:cc:dd:ee:ff):"
read -r PS4_MAC

if [ -z "$PS4_MAC" ]; then
    echo "No MAC entered, aborting."
    exit 1
fi

iptables -I FORWARD -p tcp -m mac --mac-source "$PS4_MAC" -j DROP
iptables -I FORWARD -p udp -m mac --mac-source "$PS4_MAC" -j DROP
iptables -I FORWARD -p icmp -m mac --mac-source "$PS4_MAC" -j DROP
echo "[+] Blocked internet (tcp/udp/icmp) for MAC $PS4_MAC"
echo ""
echo "To make permanent, add to S99pppwn:"
echo "  PS4_MAC=$PS4_MAC"
