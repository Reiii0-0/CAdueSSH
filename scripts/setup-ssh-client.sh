#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$SCRIPT_DIR/common.sh" ]]; then
    source "$SCRIPT_DIR/common.sh"
elif [[ -f "$SCRIPT_DIR/../scripts/common.sh" ]]; then
    source "$SCRIPT_DIR/../scripts/common.sh"
else
    echo "Error: common.sh not found." >&2
    exit 1
fi

log_info "Setting up SSH Client for Termux..."

# 1. Install openssh if not present
if is_termux; then
    log_step "Checking OpenSSH installation in Termux..."
    if ! check_command ssh; then
        pkg_install openssh
    else
        log_success "OpenSSH is already installed."
    fi
elif is_arch; then
    log_step "Checking OpenSSH installation in Arch..."
    if ! check_command ssh; then
        pkg_install openssh
    else
        log_success "OpenSSH is already installed."
    fi
else
    log_warn "Unsupported OS for automatic package installation. Proceeding anyway."
fi

# 2. Generate Ed25519 key if not exists
KEY_PATH="$HOME/.ssh/id_ed25519"
log_step "Checking for SSH key at $KEY_PATH..."
if [[ ! -f "$KEY_PATH" ]]; then
    log_info "Generating new Ed25519 SSH key..."
    ssh-keygen -t ed25519 -C "phone-termux" -f "$KEY_PATH" -N ""
    log_success "SSH key generated."
else
    log_success "SSH key already exists."
fi

# 3. Display public key for user to add to laptop's authorized_keys
log_info "Your public SSH key is:"
cat "${KEY_PATH}.pub"
log_info "Please ensure this key is added to the authorized_keys on the target host."
if ! confirm "Have you added the key to the target host?"; then
    log_warn "Please add it before attempting to connect."
fi

# 4. Create/update ~/.ssh/config
CONFIG_TEMPLATE="$SCRIPT_DIR/../configs/ssh_config.client"
SSH_CONFIG="$HOME/.ssh/config"
log_step "Configuring SSH client settings..."
mkdir -p "$HOME/.ssh"
if [[ -f "$CONFIG_TEMPLATE" ]]; then
    if [[ ! -f "$SSH_CONFIG" ]]; then
        cp "$CONFIG_TEMPLATE" "$SSH_CONFIG"
        log_success "Created ~/.ssh/config from template."
    else
        log_warn "~/.ssh/config already exists. Please merge settings manually from $CONFIG_TEMPLATE."
    fi
else
    log_warn "Client config template not found at $CONFIG_TEMPLATE."
fi

# 5. Import CA public key
CA_PUB_PATH="$SCRIPT_DIR/../ca/ca_host_key.pub"
KNOWN_HOSTS="$HOME/.ssh/known_hosts"
log_step "Configuring CA for known_hosts..."
if [[ -f "$CA_PUB_PATH" ]]; then
    CA_KEY=$(cat "$CA_PUB_PATH")
    if grep -q "$CA_KEY" "$KNOWN_HOSTS" 2>/dev/null; then
        log_success "CA key is already in known_hosts."
    else
        echo "@cert-authority * $CA_KEY" >> "$KNOWN_HOSTS"
        log_success "Added CA key to known_hosts."
    fi
else
    log_warn "CA public key not found at $CA_PUB_PATH. Skipping known_hosts CA setup."
fi

# 7. Set proper permissions
log_step "Setting secure permissions for ~/.ssh..."
chmod 700 "$HOME/.ssh"
chmod 600 "$HOME/.ssh/id_ed25519" 2>/dev/null || true
chmod 644 "$HOME/.ssh/id_ed25519.pub" 2>/dev/null || true
chmod 600 "$HOME/.ssh/config" 2>/dev/null || true
chmod 644 "$HOME/.ssh/known_hosts" 2>/dev/null || true
log_success "Permissions set."

# 8. Test connection if Tailscale is active
log_step "Testing SSH connection to 'arete' (Target Host)..."
if confirm "Do you want to test the connection to 'arete' now?"; then
    ssh arete "echo 'SSH connection successful!'" || log_error "SSH connection failed."
fi

log_success "SSH client setup complete!"
