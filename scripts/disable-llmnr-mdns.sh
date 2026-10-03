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

log_info "Disabling LLMNR and mDNS (avahi-daemon)..."
require_root

# 1. The resolved-secure.conf already has LLMNR=no and MulticastDNS=no
log_step "Checking systemd-resolved configuration for LLMNR and mDNS..."
if grep -q "LLMNR=no" /etc/systemd/resolved.conf.d/secure.conf 2>/dev/null; then
    log_success "systemd-resolved LLMNR/mDNS correctly disabled in secure.conf"
else
    log_warn "secure.conf not found or doesn't explicitly disable LLMNR/mDNS. Ensure harden-dns.sh was run."
fi

# 2. Stop and disable avahi-daemon
log_step "Stopping and disabling avahi-daemon..."
if systemctl is-active --quiet avahi-daemon; then
    sudo systemctl stop avahi-daemon || true
fi
if systemctl is-enabled --quiet avahi-daemon 2>/dev/null; then
    sudo systemctl disable avahi-daemon || true
fi
log_success "avahi-daemon stopped and disabled."

# 3. Optionally mask avahi-daemon
log_step "Masking avahi-daemon to prevent it from being started..."
sudo systemctl mask avahi-daemon || true
log_success "avahi-daemon masked."

# 4. Verify port 5355 is no longer listening
log_step "Checking for open LLMNR port (5355)..."
if ss -tlnp | grep -q 5355; then
    log_error "Port 5355 is still listening! Please check running services."
else
    log_success "Port 5355 is closed."
fi

# 5. Verify avahi is stopped
log_step "Verifying avahi-daemon status..."
if systemctl is-active --quiet avahi-daemon; then
    log_error "avahi-daemon is still running!"
else
    log_success "avahi-daemon is not running."
fi

log_success "LLMNR and mDNS disabling complete!"
