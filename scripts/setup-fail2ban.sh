#!/usr/bin/env bash
# setup-fail2ban.sh
# Configures Fail2Ban for SSH protection

source "$(dirname "$0")/common.sh"
load_config

require_root

log_step "Installing fail2ban"
if ! command -v fail2ban-server >/dev/null; then
    if is_arch; then
        pkg_install fail2ban
    elif is_debian; then
        pkg_install fail2ban
    elif is_fedora; then
        pkg_install fail2ban
    else
        log_error "Unsupported OS for automatic fail2ban installation"
        exit 1
    fi
fi

log_step "Configuring fail2ban"
TEMPLATE_PATH="$(dirname "$0")/../configs/fail2ban-sshd.conf"
if [[ ! -f "$TEMPLATE_PATH" ]]; then
    log_error "Template $TEMPLATE_PATH not found"
    exit 1
fi

PORT="${SSH_SERVER_PORT:-22}"
BACKEND="auto"
LOGPATH=""

if command -v journalctl >/dev/null; then
    SSH_SERVICE=$(get_ssh_service_name)
    BACKEND="systemd"
    LOGPATH="journalmatch = _SYSTEMD_UNIT=$SSH_SERVICE"
else
    if [[ -f /var/log/auth.log ]]; then
        LOGPATH="logpath = /var/log/auth.log"
    elif [[ -f /var/log/secure ]]; then
        LOGPATH="logpath = /var/log/secure"
    else
        LOGPATH="logpath = /var/log/messages"
    fi
fi

BANACTION="iptables-multiport"
if command -v ufw >/dev/null; then
    BANACTION="ufw"
elif command -v firewall-cmd >/dev/null; then
    BANACTION="firewallcmd-rich-rules"
fi

# Generate configuration
mkdir -p /etc/fail2ban/jail.d
sed -e "s|{{SSH_SERVER_PORT}}|$PORT|g" \
    -e "s|{{FAIL2BAN_BACKEND}}|$BACKEND|g" \
    -e "s|{{FAIL2BAN_LOGPATH}}|$LOGPATH|g" \
    -e "s|{{FAIL2BAN_BANACTION}}|$BANACTION|g" \
    "$TEMPLATE_PATH" > /etc/fail2ban/jail.d/sshd.conf

log_step "Restarting fail2ban service"
systemctl restart fail2ban
systemctl enable fail2ban

log_success "Fail2Ban setup complete"
