#!/usr/bin/env bash
# CAdueSSH - Quick Connect Utility (v2.0)

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PROJECT_DIR/scripts/common.sh"
load_config

log_step "Connecting to ${SSH_SERVER_HOSTNAME}"

if command -v tailscale >/dev/null 2>&1; then
    if ! tailscale status >/dev/null 2>&1; then
        log_warn "Tailscale does not appear to be running or connected."
    fi
fi

if ! ping -c 1 -W 2 "$SSH_SERVER_IP" >/dev/null 2>&1; then
    log_warn "Server $SSH_SERVER_IP is not pingable. Attempting SSH anyway..."
fi

log_info "Executing: ssh $SSH_SERVER_HOSTNAME"
exec ssh "$SSH_SERVER_HOSTNAME"
