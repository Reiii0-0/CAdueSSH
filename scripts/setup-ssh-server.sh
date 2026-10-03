#!/usr/bin/env bash
set -euo pipefail

# Source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

log_step "Starting SSH server setup and hardening"

require_root

# 1. Generate SSH host keys if not exist
if [[ ! -f /etc/ssh/ssh_host_ed25519_key ]]; then
    log_info "Generating Ed25519 host key..."
    ssh-keygen -t ed25519 -f /etc/ssh/ssh_host_ed25519_key -N ''
    log_success "Ed25519 host key generated."
else
    log_info "Ed25519 host key already exists."
fi

# 2. Backup existing sshd_config
if [[ -f /etc/ssh/sshd_config ]]; then
    safe_backup /etc/ssh/sshd_config
fi

# 3. Deploy hardened sshd_config from configs/sshd_config.hardened
CONFIG_SRC="${SCRIPT_DIR}/../configs/sshd_config.hardened"
if [[ -f "${CONFIG_SRC}" ]]; then
    log_info "Deploying hardened sshd_config..."
    cp "${CONFIG_SRC}" /etc/ssh/sshd_config
    chmod 644 /etc/ssh/sshd_config
    log_success "Hardened sshd_config deployed."
else
    log_error "Hardened sshd_config not found at ${CONFIG_SRC}"
    exit 1
fi

# 4. Create sshd_config.d drop-in for custom settings
mkdir -p /etc/ssh/sshd_config.d
chmod 755 /etc/ssh/sshd_config.d
log_info "Created /etc/ssh/sshd_config.d drop-in directory."

# 5. Validate config with sshd -t
log_info "Validating sshd configuration..."
if sshd -t; then
    log_success "sshd configuration is valid."
else
    log_error "sshd configuration is invalid!"
    exit 1
fi

# 6. Enable and start sshd service
log_info "Enabling and starting sshd service..."
systemctl enable sshd.service
systemctl restart sshd.service
log_success "sshd service restarted."

# 7. Verify sshd is running and listening
if systemctl is-active --quiet sshd.service; then
    log_success "sshd is running and active."
else
    log_error "sshd failed to start."
    exit 1
fi

log_step "SSH server setup completed successfully."
