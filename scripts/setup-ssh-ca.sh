#!/usr/bin/env bash
# setup-ssh-ca.sh
# Sets up the SSH Certificate Authority

source "$(dirname "$0")/common.sh"
load_config

require_root

if [[ -z "$SSH_SERVER_HOSTNAME" ]]; then
    log_error "SSH_SERVER_HOSTNAME is not defined in config"
    exit 1
fi

# Detect Tailscale IP if not set
if [[ -z "$SSH_SERVER_IP" ]] && command -v tailscale >/dev/null; then
    SSH_SERVER_IP=$(tailscale ip -4 2>/dev/null)
fi

CA_DIR="/etc/ssh/ca"
CA_VALIDITY="-5m:+52w1d" # ~1 year

log_step "Setting up Certificate Authority in $CA_DIR"
mkdir -p "$CA_DIR"
chmod 700 "$CA_DIR"

if [[ ! -f "$CA_DIR/ca_host_key" ]]; then
    log_info "Generating CA Host Key..."
    ssh-keygen -t ed25519 -f "$CA_DIR/ca_host_key" -N "" -C "CA_Host_Key_$SSH_SERVER_HOSTNAME" -q
else
    log_info "CA Host Key already exists"
fi

if [[ ! -f "$CA_DIR/ca_user_key" ]]; then
    log_info "Generating CA User Key..."
    ssh-keygen -t ed25519 -f "$CA_DIR/ca_user_key" -N "" -C "CA_User_Key_$SSH_SERVER_HOSTNAME" -q
else
    log_info "CA User Key already exists"
fi

log_step "Signing Host Key"
if [[ ! -f /etc/ssh/ssh_host_ed25519_key.pub ]]; then
    log_error "/etc/ssh/ssh_host_ed25519_key.pub not found! Please run setup-ssh-server.sh --keys-only first."
    exit 1
fi

PRINCIPALS="${SSH_SERVER_HOSTNAME}"
[[ -n "$SSH_SERVER_IP" ]] && PRINCIPALS="${PRINCIPALS},${SSH_SERVER_IP}"

log_info "Signing host key with principals: $PRINCIPALS"
ssh-keygen -s "$CA_DIR/ca_host_key" -I "${SSH_SERVER_HOSTNAME}-host" -h -n "$PRINCIPALS" -V "$CA_VALIDITY" /etc/ssh/ssh_host_ed25519_key.pub

log_step "Deploying CA keys for SSHD"
cp "$CA_DIR/ca_user_key.pub" /etc/ssh/ca_user_key.pub
chmod 644 /etc/ssh/ca_user_key.pub

log_step "Verifying signed host certificate"
ssh-keygen -L -f /etc/ssh/ssh_host_ed25519_key-cert.pub

SSH_SERVICE=$(get_ssh_service_name)
log_step "Restarting $SSH_SERVICE"
systemctl restart "$SSH_SERVICE"

log_success "SSH CA setup complete."
