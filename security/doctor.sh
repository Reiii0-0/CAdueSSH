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

log_info "Starting Security Doctor..."
require_root

fix_service() {
    local srv=$1
    if ! systemctl is-active --quiet "$srv"; then
        log_warn "Service $srv is not running."
        if confirm "Attempt to start and enable $srv?"; then
            sudo systemctl enable --now "$srv" || true
            if systemctl is-active --quiet "$srv"; then
                log_success "$srv started successfully."
            else
                log_error "Failed to start $srv."
            fi
        fi
    else
        log_success "Service $srv is running optimally."
    fi
}

log_step "Checking Tailscale..."
if check_command tailscale; then
    fix_service tailscaled
else
    log_warn "Tailscale is not installed."
fi

log_step "Checking OpenSSH Daemon (sshd)..."
if check_command sshd; then
    fix_service sshd
else
    log_warn "OpenSSH server is not installed."
fi

log_step "Checking Firewall (UFW)..."
if check_command ufw; then
    if sudo ufw status | grep -q "Status: inactive"; then
        log_warn "UFW is installed but inactive."
        if confirm "Enable UFW?"; then
            sudo ufw enable
            log_success "UFW enabled."
        fi
    else
        log_success "UFW is active."
    fi
else
    log_warn "UFW is not installed."
fi

log_step "Checking Fail2Ban..."
if check_command fail2ban-client; then
    fix_service fail2ban
else
    log_warn "Fail2Ban is not installed."
fi

log_step "Checking systemd-resolved (DNS)..."
fix_service systemd-resolved

log_info "Doctor diagnosis complete."
