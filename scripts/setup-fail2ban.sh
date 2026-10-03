#!/usr/bin/env bash
set -euo pipefail

# Source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

log_step "Starting Fail2Ban setup for SSH"

require_root

# 1. Install fail2ban if not present
if ! check_command fail2ban-client; then
    log_info "Fail2Ban not found. Installing fail2ban..."
    pkg_install fail2ban
    log_success "Fail2Ban installed."
else
    log_info "Fail2Ban is already installed."
fi

# 2. Backup existing config
if [[ -f /etc/fail2ban/jail.local ]]; then
    safe_backup /etc/fail2ban/jail.local
fi

# 3. Deploy jail.local with SSH jail config from configs/fail2ban-sshd.conf
CONFIG_SRC="${SCRIPT_DIR}/../configs/fail2ban-sshd.conf"
if [[ -f "${CONFIG_SRC}" ]]; then
    log_info "Deploying Fail2Ban sshd configuration..."
    mkdir -p /etc/fail2ban/jail.d
    cp "${CONFIG_SRC}" /etc/fail2ban/jail.d/sshd.conf
    chmod 644 /etc/fail2ban/jail.d/sshd.conf
    log_success "Fail2Ban sshd configuration deployed."
else
    log_error "Fail2Ban config not found at ${CONFIG_SRC}"
    exit 1
fi

# 4. Enable and restart fail2ban
log_info "Enabling and restarting fail2ban service..."
systemctl enable fail2ban.service
systemctl restart fail2ban.service
log_success "Fail2Ban service restarted."

# 5. Verify jail is active
log_info "Verifying Fail2Ban sshd jail status..."
# Brief sleep to allow service to fully start and create the sockets
sleep 2
fail2ban-client status sshd || log_warn "Failed to get sshd jail status. It might take a moment to initialize."

log_step "Fail2Ban setup completed successfully."
