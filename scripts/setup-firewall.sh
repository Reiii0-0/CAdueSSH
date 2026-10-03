#!/usr/bin/env bash
set -euo pipefail

# Source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

log_step "Starting UFW firewall setup"

require_root

# 1. Install ufw if not present
if ! check_command ufw; then
    log_info "UFW not found. Installing UFW..."
    pkg_install ufw
    log_success "UFW installed."
else
    log_info "UFW is already installed."
fi

# 2. Reset UFW to defaults
log_info "Resetting UFW to defaults..."
# Using --force to avoid interactive prompt
ufw --force reset

# 3. Set default deny incoming, allow outgoing
log_info "Setting default policies..."
ufw default deny incoming
ufw default allow outgoing

# 4. Allow SSH (port 22) ONLY from Tailscale subnet (100.64.0.0/10)
log_info "Configuring SSH access from Tailscale subnet..."
ufw allow from 100.64.0.0/10 to any port 22 proto tcp comment 'SSH from Tailscale'

# 5. Allow Tailscale UDP (port 41641)
log_info "Configuring Tailscale UDP port..."
ufw allow 41641/udp comment 'Tailscale UDP'

# 6. Enable UFW
log_info "Enabling UFW..."
ufw --force enable
systemctl enable ufw.service
systemctl start ufw.service

# 7. Show UFW status
log_step "UFW Status"
ufw status verbose

log_step "UFW firewall setup completed successfully."
