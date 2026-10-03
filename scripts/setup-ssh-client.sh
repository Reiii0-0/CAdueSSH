#!/usr/bin/env bash
# CAdueSSH — SSH Client Setup (v2.0)
# This script sets up the SSH client configuration on any Linux distro, including Termux.

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PROJECT_DIR/scripts/common.sh"
load_config

log_step "Setting up SSH Client"

# Install OpenSSH if missing
if ! command -v ssh >/dev/null 2>&1; then
    log_info "OpenSSH client not found. Installing..."
    pkg_install openssh
fi

REAL_HOME="$(get_real_home)"
SSH_DIR="$REAL_HOME/.ssh"
mkdir -p "$SSH_DIR"
chmod 700 "$SSH_DIR"

KEY_FILE="$SSH_DIR/id_ed25519"
if [[ -f "$KEY_FILE" ]]; then
    log_info "SSH key $KEY_FILE already exists. Skipping generation."
else
    log_step "Generating Ed25519 key pair..."
    ssh-keygen -t ed25519 -C "${SSH_CLIENT_LABEL:-caduessh-client}" -f "$KEY_FILE" -N ""
    log_success "SSH key generated."
fi

log_step "Deploying SSH Client Configuration"
if [[ ! -f "$PROJECT_DIR/configs/ssh_config.client" ]]; then
    log_error "Client config template not found at $PROJECT_DIR/configs/ssh_config.client"
    exit 1
fi

CLIENT_CONF="$SSH_DIR/config"
safe_backup "$CLIENT_CONF"

sed -e "s/{{SSH_SERVER_HOSTNAME}}/${SSH_SERVER_HOSTNAME}/g" \
    -e "s/{{SSH_SERVER_IP}}/${SSH_SERVER_IP}/g" \
    -e "s/{{SSH_SERVER_USER}}/${SSH_SERVER_USER}/g" \
    -e "s/{{SSH_SERVER_PORT}}/${SSH_SERVER_PORT}/g" \
    "$PROJECT_DIR/configs/ssh_config.client" > "$CLIENT_CONF"
chmod 600 "$CLIENT_CONF"
log_success "Client config deployed to $CLIENT_CONF"

log_step "Setting up Certificate Authority (CA) verification"
KNOWN_HOSTS="$SSH_DIR/known_hosts"
touch "$KNOWN_HOSTS"
chmod 600 "$KNOWN_HOSTS"

CA_PUB_FILE="$PROJECT_DIR/ca/ca_host_key.pub"
if [[ -f "$CA_PUB_FILE" ]]; then
    log_info "Found CA public key in repository."
    CA_PUB=$(cat "$CA_PUB_FILE")
else
    log_info "CA public key not found in repo ($CA_PUB_FILE)."
    read -r -p "Please paste the CA public key (ssh-ed25519 ...): " CA_PUB
fi

if [[ -n "$CA_PUB" ]]; then
    # Remove existing CA entry to prevent duplicates
    sed -i '/@cert-authority \*/d' "$KNOWN_HOSTS"
    echo "@cert-authority * $CA_PUB" >> "$KNOWN_HOSTS"
    log_success "Added CA public key to known_hosts for all hosts."
else
    log_warn "No CA public key provided. Server verification may fail."
fi

chown -R "$(get_real_user):$(get_real_user)" "$SSH_DIR"

log_success "Client setup complete!"
echo -e "\n${COLOR_CYAN}Please copy your public key and add it to the server's authorized_keys:${COLOR_RESET}"
cat "${KEY_FILE}.pub"
echo -e "\n${COLOR_GREEN}Then, test the connection by running: utils/connect.sh${COLOR_RESET}\n"
