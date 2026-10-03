#!/usr/bin/env bash
# CAdueSSH - Emergency Revocation (v2.0)

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PROJECT_DIR/scripts/common.sh"
require_root
load_config

log_step "Emergency Revocation"

REAL_HOME="$(get_real_home)"
AUTH_KEYS="$REAL_HOME/.ssh/authorized_keys"

if confirm "Are you SURE you want to clear authorized_keys for $SSH_SERVER_USER?"; then
    if [[ -f "$AUTH_KEYS" ]]; then
        safe_backup "$AUTH_KEYS"
        > "$AUTH_KEYS"
        log_success "authorized_keys cleared for $SSH_SERVER_USER."
    else
        log_info "No authorized_keys found for $SSH_SERVER_USER."
    fi
    
    SSH_SVC=$(get_ssh_service_name)
    systemctl restart "$SSH_SVC"
    log_success "SSH service restarted to drop active connections."
else
    log_info "Revocation cancelled."
fi
