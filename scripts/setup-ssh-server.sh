#!/usr/bin/env bash
# setup-ssh-server.sh
# Sets up and hardens the OpenSSH server

source "$(dirname "$0")/common.sh"
load_config

KEYS_ONLY=false
DEPLOY_CONFIG=false

for arg in "$@"; do
    case $arg in
        --keys-only)
            KEYS_ONLY=true
            ;;
        --deploy-config)
            DEPLOY_CONFIG=true
            ;;
    esac
done

require_root

log_step "Checking OpenSSH server installation"
if ! command -v sshd >/dev/null; then
    log_info "OpenSSH server not found, installing..."
    if is_arch; then
        pkg_install openssh
    elif is_debian; then
        pkg_install openssh-server
    elif is_fedora; then
        pkg_install openssh-server
    else
        log_error "Unsupported OS for automatic OpenSSH installation"
        exit 1
    fi
fi

log_step "Generating Ed25519 host key if not exists"
if [[ ! -f /etc/ssh/ssh_host_ed25519_key ]]; then
    log_info "Generating Ed25519 host key..."
    ssh-keygen -t ed25519 -f /etc/ssh/ssh_host_ed25519_key -N "" -q
    log_success "Host key generated"
else
    log_info "Ed25519 host key already exists"
fi

if $KEYS_ONLY; then
    log_success "Host keys generated (--keys-only specified, exiting)"
    exit 0
fi

if $DEPLOY_CONFIG; then
    log_step "Deploying hardened SSH configuration"
    
    TEMPLATE_PATH="$(dirname "$0")/../configs/sshd_config.hardened"
    if [[ ! -f "$TEMPLATE_PATH" ]]; then
        log_error "Template $TEMPLATE_PATH not found"
        exit 1
    fi

    SFTP_PATH=$(get_sftp_path)
    
    # Backup current config
    safe_backup /etc/ssh/sshd_config
    
    # Generate new config from template
    sed -e "s|{{SSH_SERVER_USER}}|$SSH_SERVER_USER|g" \
        -e "s|{{SFTP_PATH}}|$SFTP_PATH|g" \
        "$TEMPLATE_PATH" > /etc/ssh/sshd_config
        
    # Check if CA certificates exist, if so add them
    if [[ -f /etc/ssh/ssh_host_ed25519_key-cert.pub ]]; then
        log_info "CA host certificate found, enabling in sshd_config"
        echo -e "\n# CA Configuration" >> /etc/ssh/sshd_config
        echo "HostCertificate /etc/ssh/ssh_host_ed25519_key-cert.pub" >> /etc/ssh/sshd_config
    fi
    
    if [[ -f /etc/ssh/ca_user_key.pub ]]; then
        log_info "CA user public key found, enabling in sshd_config"
        echo "TrustedUserCAKeys /etc/ssh/ca_user_key.pub" >> /etc/ssh/sshd_config
    fi
    
    # Set proper port if different from default
    if [[ -n "$SSH_SERVER_PORT" ]] && [[ "$SSH_SERVER_PORT" != "22" ]]; then
        sed -i "s/^Port 22$/Port $SSH_SERVER_PORT/" /etc/ssh/sshd_config
    fi

    log_step "Validating SSH configuration"
    if sshd -t; then
        log_success "SSH configuration is valid"
    else
        log_error "SSH configuration test failed!"
        exit 1
    fi

    SSH_SERVICE=$(get_ssh_service_name)
    log_step "Restarting $SSH_SERVICE service"
    systemctl restart "$SSH_SERVICE"
    systemctl enable "$SSH_SERVICE"
    
    log_success "OpenSSH server setup complete"
fi
