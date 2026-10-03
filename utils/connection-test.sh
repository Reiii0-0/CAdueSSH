#!/usr/bin/env bash
# CAdueSSH - End-to-end Connection Test (v2.0)

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PROJECT_DIR/scripts/common.sh"
load_config

log_step "Testing connection to ${SSH_SERVER_HOSTNAME} (${SSH_SERVER_IP})"

FAIL=0

# Ping test
if ping -c 3 -W 2 "$SSH_SERVER_IP" >/dev/null 2>&1; then
    log_success "Ping test passed."
else
    log_warn "Ping test failed. (May be blocked by firewall)"
    FAIL=1
fi

# SSH Test
if ssh -o BatchMode=yes -o ConnectTimeout=5 "$SSH_SERVER_HOSTNAME" "echo 'SSH Connection successful'" >/dev/null 2>&1; then
    log_success "SSH test passed."
else
    log_error "SSH test failed."
    FAIL=1
fi

if [[ $FAIL -eq 0 ]]; then
    log_success "All tests completed successfully."
else
    log_warn "Some tests failed. Check network and config."
fi
