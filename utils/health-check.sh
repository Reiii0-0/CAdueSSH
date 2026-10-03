#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -f "$SCRIPT_DIR/../scripts/common.sh" ]]; then
    source "$SCRIPT_DIR/../scripts/common.sh"
else
    RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[1;33m' BLUE='\033[0;34m' BOLD='\033[1m' RESET='\033[0m'
    log_info() { echo -e "${BLUE}[INFO]${RESET} $*"; }
    log_success() { echo -e "${GREEN}[SUCCESS]${RESET} $*"; }
    log_warn() { echo -e "${YELLOW}[WARN]${RESET} $*"; }
    log_error() { echo -e "${RED}[ERROR]${RESET} $*"; }
    log_step() { echo -e "\n${BOLD}==> $1${RESET}"; }
    check_command() { command -v "$1" >/dev/null 2>&1 || { log_error "$1 required"; exit 1; }; }
fi

check_command systemctl
check_command tailscale
check_command df
check_command uptime

log_step "System Health Dashboard - Arete"

echo -e "\n${BOLD}[1] Service Status${RESET}"
for svc in sshd ufw fail2ban systemd-resolved; do
    if systemctl is-active --quiet "$svc"; then
        log_success "$svc is running"
    else
        log_warn "$svc is not running active"
    fi
done

echo -e "\n${BOLD}[2] Tailscale Status${RESET}"
if tailscale status >/dev/null 2>&1; then
    log_success "Tailscale is connected"
    tailscale status --peers=true | head -n 5 | awk '{print "  " $0}'
else
    log_error "Tailscale is down"
fi

echo -e "\n${BOLD}[3] Fail2Ban Status${RESET}"
if command -v fail2ban-client >/dev/null 2>&1 && systemctl is-active --quiet fail2ban; then
    sudo fail2ban-client status sshd | grep "Currently banned" | awk '{print "  " $0}'
else
    log_warn "Fail2Ban not fully operational or client missing"
fi

echo -e "\n${BOLD}[4] SSH Login Attempts (Recent)${RESET}"
if check_command journalctl; then
    journalctl -u sshd --since "1 day ago" | grep "Failed password" | tail -n 3 | awk '{print "  " $0}' || echo "  No failed attempts in last 24h"
fi

echo -e "\n${BOLD}[5] Disk & Uptime${RESET}"
uptime -p | awk '{print "  Uptime: " $0}'
df -h / | awk 'NR==2 {print "  Disk Usage (/): " $5 " (" $4 " free)"}'

echo ""
