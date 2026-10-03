#!/usr/bin/env bash
# CAdueSSH - Disable LLMNR and mDNS (v2.0)

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PROJECT_DIR/scripts/common.sh"
require_root

log_step "Disabling LLMNR and mDNS"

if command -v resolvectl >/dev/null 2>&1; then
    RESOLVED_DIR="/etc/systemd/resolved.conf.d"
    mkdir -p "$RESOLVED_DIR"
    cat > "$RESOLVED_DIR/99-disable-llmnr-mdns.conf" <<EOF
[Resolve]
LLMNR=no
MulticastDNS=no
EOF
    systemctl restart systemd-resolved
    log_success "Disabled LLMNR and mDNS in systemd-resolved."
fi

if systemctl is-active --quiet avahi-daemon; then
    systemctl disable --now avahi-daemon.socket avahi-daemon.service
    log_success "Disabled avahi-daemon."
fi
