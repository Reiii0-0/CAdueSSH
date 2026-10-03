#!/usr/bin/env bash
# CAdueSSH - Diagnostic & Auto-fix Tool (v2.0)

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PROJECT_DIR/scripts/common.sh"
require_root
load_config

log_step "CAdueSSH Doctor - Diagnostics and Auto-Fix"

FIX_NEEDED=0

if ! grep -q "^PermitRootLogin no" /etc/ssh/sshd_config /etc/ssh/sshd_config.d/* 2>/dev/null; then
    log_warn "Root login seems to be enabled."
    if confirm "Disable Root Login now?"; then
        echo "PermitRootLogin no" > /etc/ssh/sshd_config.d/99-cadue-root.conf
        FIX_NEEDED=1
        log_success "Root login disabled."
    fi
fi

if ! grep -q "^PasswordAuthentication no" /etc/ssh/sshd_config /etc/ssh/sshd_config.d/* 2>/dev/null; then
    log_warn "Password Authentication seems to be enabled."
    if confirm "Disable Password Authentication now?"; then
        echo "PasswordAuthentication no" > /etc/ssh/sshd_config.d/99-cadue-pass.conf
        FIX_NEEDED=1
        log_success "Password Authentication disabled."
    fi
fi

if [[ $FIX_NEEDED -eq 1 ]]; then
    SSH_SVC=$(get_ssh_service_name)
    systemctl restart "$SSH_SVC"
    log_success "Restarted SSH service."
else
    log_success "No critical fixes required."
fi
