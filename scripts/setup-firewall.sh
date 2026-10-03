#!/usr/bin/env bash
# setup-firewall.sh
# Universal firewall configuration

source "$(dirname "$0")/common.sh"
load_config

require_root

PORT="${SSH_SERVER_PORT:-22}"

log_step "Detecting firewall..."
if command -v ufw >/dev/null; then
    log_info "UFW detected."
    
    log_step "Configuring UFW"
    ufw --force reset
    ufw default deny incoming
    ufw default allow outgoing
    
    # Allow Tailscale SSH and UDP
    log_info "Allowing SSH ($PORT) from Tailscale subnet"
    ufw allow from 100.64.0.0/10 to any port "$PORT" proto tcp
    log_info "Allowing Tailscale UDP"
    ufw allow 41641/udp
    
    log_info "Enabling UFW..."
    ufw --force enable
    log_success "UFW configured and enabled."
    
elif command -v firewall-cmd >/dev/null; then
    log_info "firewalld detected."
    
    log_step "Configuring firewalld"
    systemctl start firewalld
    systemctl enable firewalld
    
    log_info "Adding rich rules for Tailscale SSH..."
    firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='100.64.0.0/10' port port='$PORT' protocol='tcp' accept"
    log_info "Allowing Tailscale UDP..."
    firewall-cmd --permanent --add-port=41641/udp
    
    firewall-cmd --reload
    log_success "firewalld configured and reloaded."
    
else
    log_warn "Neither UFW nor firewalld found. Skipping firewall setup."
fi
