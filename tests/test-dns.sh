#!/bin/bash
set -e

echo "Starting DNS Security Test..."

# Auto-detect current DNS from /etc/resolv.conf
CURRENT_DNS=$(awk '/^nameserver/ {print $2; exit}' /etc/resolv.conf)
if [ -z "$CURRENT_DNS" ]; then
    echo "Failed to detect DNS server."
    exit 1
fi
echo "Testing DNS server: $CURRENT_DNS"

echo "Testing DoT connectivity (Port 853)..."
if nc -z -v -w5 "$CURRENT_DNS" 853 2>/dev/null; then
    echo "DoT port 853 is reachable."
else
    echo "WARNING: DoT port 853 is unreachable."
fi

echo "Testing DNSSEC..."
if dig @$CURRENT_DNS +dnssec +short sigok.verteiltesysteme.net | grep -q A; then
    echo "DNSSEC validation SUCCESS."
else
    echo "DNSSEC validation FAILED."
fi

echo "DNS Tests completed."
