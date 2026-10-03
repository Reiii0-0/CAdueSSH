#!/usr/bin/env bash
# CAdueSSH - System Health Dashboard (v2.0)

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PROJECT_DIR/scripts/common.sh"
require_root
load_config

log_step "System Health Dashboard - ${SSH_SERVER_HOSTNAME}"

SSH_SVC=$(get_ssh_service_name)
if systemctl is-active --quiet "$SSH_SVC"; then
    log_success "SSH Service ($SSH_SVC): Active"
else
    log_error "SSH Service ($SSH_SVC): Inactive or Failed"
fi

if command -v tailscale >/dev/null 2>&1; then
    if systemctl is-active --quiet tailscaled; then
        log_success "Tailscale: Active"
    else
        log_error "Tailscale: Inactive"
    fi
fi

if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
    log_success "Firewall (UFW): Active"
elif command -v firewalld >/dev/null 2>&1 && systemctl is-active --quiet firewalld; then
    log_success "Firewall (Firewalld): Active"
else
    log_warn "Firewall: Inactive or Not Found"
fi

if command -v fail2ban-client >/dev/null 2>&1 && systemctl is-active --quiet fail2ban; then
    log_success "Fail2Ban: Active"
else
    log_warn "Fail2Ban: Inactive or Not Found"
fi

log_success "Health check completed."
