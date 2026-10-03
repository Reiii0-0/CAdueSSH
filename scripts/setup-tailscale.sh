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

log_info "Setting up Tailscale..."

# 1. Check if Tailscale is already installed
log_step "Checking Tailscale installation..."
if ! check_command tailscale; then
    log_info "Tailscale not found. Installing..."
    # 2. If not installed
    if is_arch; then
        require_root
        pkg_install tailscale
    elif is_termux; then
        pkg_install tailscale
    else
        log_error "Unsupported OS for automated Tailscale installation."
        exit 1
    fi
else
    log_success "Tailscale is already installed."
fi

# 3. Start/enable tailscaled service
log_step "Starting Tailscale service..."
if is_arch; then
    require_root
    sudo systemctl enable --now tailscaled
    log_success "Tailscale service enabled and started."
elif is_termux; then
    # In Termux, tailscaled might be manual
    log_warn "Please ensure tailscaled is running in Termux or start the Tailscale app."
fi

# 4. Check if already logged in
log_step "Checking Tailscale status..."
if tailscale status >/dev/null 2>&1; then
    log_success "Tailscale is already logged in and running."
else
    # 5. If not logged in: run tailscale up
    log_info "Tailscale is not authenticated. Bringing interface up..."
    if is_arch; then
        sudo tailscale up
    else
        tailscale up
    fi
    log_success "Tailscale authentication complete."
fi

# 6. On laptop: also enable tailscale set --ssh for Tailscale SSH
if is_arch; then
    log_step "Enabling Tailscale SSH on laptop..."
    if confirm "Enable Tailscale SSH integration?"; then
        sudo tailscale set --ssh
        log_success "Tailscale SSH enabled."
    fi
fi

# 7. Display Tailscale IP and status
log_step "Current Tailscale IP:"
tailscale ip -4
log_info "Current Tailscale Status:"
tailscale status

# 8. Test connectivity if peer device is online
log_step "Connectivity check..."
if confirm "Would you like to ping a Tailscale peer?"; then
    read -p "Enter peer hostname or IP: " peer
    ping -c 3 "$peer" || log_warn "Could not reach peer $peer."
fi

log_success "Tailscale setup complete!"
