#!/usr/bin/env bash
# setup-tailscale.sh
# Universal Tailscale setup

source "$(dirname "$0")/common.sh"
load_config

require_root

log_step "Installing Tailscale"
if ! command -v tailscale >/dev/null; then
    if is_arch; then
        pkg_install tailscale
    elif is_termux; then
        log_warn "Tailscale must be installed via the Android app for Termux."
        exit 0
    elif is_debian || is_fedora; then
        curl -fsSL https://tailscale.com/install.sh | sh
    else
        log_error "Unsupported OS for Tailscale automatic install."
        exit 1
    fi
else
    log_info "Tailscale is already installed."
fi

if ! is_termux; then
    log_step "Enabling and starting Tailscaled service"
    systemctl enable --now tailscaled
fi

log_step "Checking Tailscale status"
if tailscale status >/dev/null 2>&1; then
    log_info "Tailscale is already authenticated."
else
    log_info "Starting Tailscale authentication flow..."
    tailscale up
fi

if [[ "${TAILSCALE_SSH_ENABLED}" == "true" ]]; then
    log_warn "TAILSCALE_SSH_ENABLED is true. Enabling Tailscale SSH..."
    log_warn "Note: Tailscale SSH might conflict with OpenSSH. Ensure configurations don't overlap."
    tailscale up --ssh
else
    log_info "Tailscale SSH is NOT enabled. Using standard OpenSSH via Tailscale network."
fi

# Save Tailscale IP to config if empty
TS_IP=$(tailscale ip -4)
if [[ -n "$TS_IP" ]]; then
    log_info "Tailscale IP detected: $TS_IP"
    if grep -q "^SSH_SERVER_IP=" "$(dirname "$0")/../config.env" 2>/dev/null; then
        sed -i "s/^SSH_SERVER_IP=.*/SSH_SERVER_IP=$TS_IP/" "$(dirname "$0")/../config.env"
    else
        echo "SSH_SERVER_IP=$TS_IP" >> "$(dirname "$0")/../config.env"
    fi
fi

log_success "Tailscale setup complete"
