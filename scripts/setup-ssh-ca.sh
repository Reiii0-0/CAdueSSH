#!/usr/bin/env bash
set -euo pipefail

# Source common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CA_DIR="${PROJECT_ROOT}/ca"

log_step "Starting SSH Certificate Authority setup"

require_root

# 1. Create CA directory at project's ca/ folder
log_info "Creating CA directory at ${CA_DIR}..."
mkdir -p "${CA_DIR}"
chmod 700 "${CA_DIR}"

# 2. Generate CA host key pair
if [[ ! -f "${CA_DIR}/ca_host_key" ]]; then
    log_info "Generating CA host key pair..."
    ssh-keygen -t ed25519 -f "${CA_DIR}/ca_host_key" -C "SSH Host CA" -N ""
    log_success "CA host key pair generated."
else
    log_info "CA host key pair already exists."
fi

# 3. Generate CA user key pair
if [[ ! -f "${CA_DIR}/ca_user_key" ]]; then
    log_info "Generating CA user key pair..."
    ssh-keygen -t ed25519 -f "${CA_DIR}/ca_user_key" -C "SSH User CA" -N ""
    log_success "CA user key pair generated."
else
    log_info "CA user key pair already exists."
fi

# 4. Sign the laptop's host key
log_info "Signing the laptop's host key..."
if [[ -f /etc/ssh/ssh_host_ed25519_key.pub ]]; then
    ssh-keygen -s "${CA_DIR}/ca_host_key" -I "arete-host" -h -n arete -V +520w /etc/ssh/ssh_host_ed25519_key.pub
    log_success "Host key signed successfully."
else
    log_error "/etc/ssh/ssh_host_ed25519_key.pub not found! Please run setup-ssh-server.sh first."
    exit 1
fi

# 5. Copy the host certificate to /etc/ssh/
# The host certificate is placed alongside the host key by ssh-keygen.
log_info "Host certificate generated at /etc/ssh/ssh_host_ed25519_key-cert.pub"

# 6. Copy CA User public key to /etc/ssh/ca_user_key.pub
log_info "Deploying CA user public key to /etc/ssh/..."
cp "${CA_DIR}/ca_user_key.pub" /etc/ssh/ca_user_key.pub

# 7. Set appropriate permissions for /etc/ssh/ca_user_key.pub
chmod 644 /etc/ssh/ca_user_key.pub
chown root:root /etc/ssh/ca_user_key.pub
log_success "CA user public key deployed."

# 8. Restart sshd
log_info "Restarting sshd service to apply CA configurations..."
systemctl restart sshd.service
log_success "sshd service restarted."

# 9. Verify certificate
log_info "Verifying host certificate..."
ssh-keygen -L -f /etc/ssh/ssh_host_ed25519_key-cert.pub

log_step "SSH CA setup completed successfully."
