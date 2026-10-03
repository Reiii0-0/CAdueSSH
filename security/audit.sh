#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$SCRIPT_DIR/common.sh" ]]; then
    source "$SCRIPT_DIR/common.sh"
elif [[ -f "$SCRIPT_DIR/../scripts/common.sh" ]]; then
    source "$SCRIPT_DIR/../scripts/common.sh"
else
    echo "Error: common.sh not found." >&2
    exit 1
fi

log_info "Running comprehensive security audit..."

require_root

SCORE_SSHD=0
SCORE_CA=0
SCORE_FW=0
SCORE_F2B=0
SCORE_DNS=0
SCORE_NET=0
SCORE_VPN=0

# 1. Check SSH server config
log_step "Auditing SSH server configuration..."
SSHD_CONFIG="/etc/ssh/sshd_config"
if [[ -f "$SSHD_CONFIG" ]]; then
    SCORE_SSHD=10
    grep -q "^PermitRootLogin no" "$SSHD_CONFIG" || SCORE_SSHD=$((SCORE_SSHD - 2))
    grep -q "^PasswordAuthentication no" "$SSHD_CONFIG" || SCORE_SSHD=$((SCORE_SSHD - 2))
    grep -q "^AllowUsers" "$SSHD_CONFIG" || SCORE_SSHD=$((SCORE_SSHD - 2))
    grep -q "^X11Forwarding no" "$SSHD_CONFIG" || SCORE_SSHD=$((SCORE_SSHD - 2))
    
    # Ensure score doesn't go below 0
    if [ "$SCORE_SSHD" -lt 0 ]; then SCORE_SSHD=0; fi
else
    SCORE_SSHD=0
fi

# 2. Check SSH CA setup
log_step "Auditing SSH CA setup..."
if [[ -f "/etc/ssh/ssh_host_ed25519_key-cert.pub" ]]; then
    SCORE_CA=10
else
    SCORE_CA=0
fi

# 3. Check firewall status (UFW active, rules correct)
log_step "Auditing Firewall (UFW)..."
if check_command ufw && sudo ufw status | grep -q "Status: active"; then
    SCORE_FW=10
    sudo ufw status | grep -q "22" || SCORE_FW=$((SCORE_FW - 2))
else
    SCORE_FW=0
fi

# 4. Check Fail2Ban
log_step "Auditing Fail2Ban..."
if check_command fail2ban-client && systemctl is-active --quiet fail2ban; then
    SCORE_F2B=10
    sudo fail2ban-client status sshd >/dev/null 2>&1 || SCORE_F2B=$((SCORE_F2B - 2))
else
    SCORE_F2B=0
fi

# 5. Check DNS security
log_step "Auditing DNS Security..."
if systemctl is-active --quiet systemd-resolved; then
    if resolvectl status | grep -q "DNSOverTLS: yes"; then
        SCORE_DNS=10
    else
        SCORE_DNS=5
    fi
else
    SCORE_DNS=0
fi

# 6. Check network exposure
log_step "Auditing Network Exposure..."
OPEN_PORTS=$(ss -tlnp | grep -v '127.0.0.1' | grep -v '::1' | wc -l)
if [ "$OPEN_PORTS" -le 5 ]; then
    SCORE_NET=10
elif [ "$OPEN_PORTS" -le 10 ]; then
    SCORE_NET=7
else
    SCORE_NET=3
fi

# 7. Check Tailscale
log_step "Auditing Tailscale VPN..."
if check_command tailscale && tailscale status >/dev/null 2>&1; then
    SCORE_VPN=10
else
    SCORE_VPN=0
fi

TOTAL=$((SCORE_SSHD + SCORE_CA + SCORE_FW + SCORE_F2B + SCORE_DNS + SCORE_NET + SCORE_VPN))

rating="⭐⭐"
if [ "$TOTAL" -ge 65 ]; then rating="⭐⭐⭐⭐⭐ FORTRESS";
elif [ "$TOTAL" -ge 50 ]; then rating="⭐⭐⭐⭐ SECURE";
elif [ "$TOTAL" -ge 35 ]; then rating="⭐⭐⭐ DECENT";
elif [ "$TOTAL" -ge 20 ]; then rating="⭐⭐ VULNERABLE";
else rating="⭐ CRITICAL RISK"; fi

draw_bar() {
    local score=$1
    local max=10
    local filled=$((score))
    local empty=$((max - filled))
    local bar=""
    for ((i=0; i<filled; i++)); do bar="${bar}█"; done
    for ((i=0; i<empty; i++)); do bar="${bar}░"; done
    printf "%s %2d/%2d" "$bar" "$score" "$max"
}

echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║          🛡️  SECURITY AUDIT REPORT           ║"
echo "╠══════════════════════════════════════════════╣"
printf "║ SSH Server Hardening    %-20s ║\n" "$(draw_bar $SCORE_SSHD)"
printf "║ SSH CA (Anti-MITM)      %-20s ║\n" "$(draw_bar $SCORE_CA)"
printf "║ Firewall (UFW)          %-20s ║\n" "$(draw_bar $SCORE_FW)"
printf "║ Fail2Ban                %-20s ║\n" "$(draw_bar $SCORE_F2B)"
printf "║ DNS Security            %-20s ║\n" "$(draw_bar $SCORE_DNS)"
printf "║ Network Exposure        %-20s ║\n" "$(draw_bar $SCORE_NET)"
printf "║ Tailscale VPN           %-20s ║\n" "$(draw_bar $SCORE_VPN)"
echo "╠══════════════════════════════════════════════╣"
printf "║ OVERALL SCORE:          %2d/70               ║\n" "$TOTAL"
printf "║ RATING:                 %-20s ║\n" "$rating"
echo "╚══════════════════════════════════════════════╝"
