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

log_info "Emergency Access Revocation"
require_root

# 1. List authorized keys
log_step "Current entries in ~/.ssh/authorized_keys:"
AUTH_KEYS="$HOME/.ssh/authorized_keys"
if [[ -f "$AUTH_KEYS" ]]; then
    cat -n "$AUTH_KEYS"
else
    log_warn "No authorized_keys found."
fi

# 2. Allow selecting a device to revoke
if confirm "Do you want to remove a key from authorized_keys?"; then
    read -p "Enter the line number to delete: " line_num
    if [[ "$line_num" =~ ^[0-9]+$ ]]; then
        sed -i "${line_num}d" "$AUTH_KEYS"
        log_success "Removed key at line $line_num."
    else
        log_warn "Invalid line number."
    fi
fi

# 3. Tailscale revocation guide
log_step "Tailscale Devices connected:"
if check_command tailscale; then
    tailscale status
    log_info "To revoke a Tailscale device, you must remove it from the Tailscale Admin Console."
    log_info "Visit: https://login.tailscale.com/admin/machines"
else
    log_warn "Tailscale not installed."
fi

# 4. Optional CA Host Cert Regen
if confirm "Do you want to regenerate SSH host certificates (Emergency Key Rotation)?"; then
    log_info "This typically requires interacting with your offline CA."
    log_warn "For now, we recommend doing this manually via your CA tools."
fi

# 5. Restart sshd
if confirm "Restart SSH Daemon to enforce changes?"; then
    sudo systemctl restart sshd
    log_success "sshd restarted."
fi

log_success "Revocation process completed."
