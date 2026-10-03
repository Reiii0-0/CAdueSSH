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

log_info "Hardening DNS with systemd-resolved (DNS-over-TLS)..."
require_root

if ! is_arch; then
    log_warn "This script is designed for Arch Linux (systemd-resolved). Proceed with caution."
fi

# 1. Backup current resolved.conf
log_step "Backing up resolved.conf..."
safe_backup /etc/systemd/resolved.conf

# 2. Create /etc/systemd/resolved.conf.d/ directory
log_step "Creating /etc/systemd/resolved.conf.d/ directory..."
sudo mkdir -p /etc/systemd/resolved.conf.d

# 3. Deploy resolved-secure.conf (DNS-over-TLS with Cloudflare + Quad9)
CONF_FILE="/etc/systemd/resolved.conf.d/secure.conf"
log_step "Writing secure DNS configuration to $CONF_FILE..."
cat << 'EOF' | sudo tee "$CONF_FILE" >/dev/null
[Resolve]
DNS=1.1.1.1#cloudflare-dns.com 1.0.0.1#cloudflare-dns.com 9.9.9.9#dns.quad9.net 149.112.112.112#dns.quad9.net
FallbackDNS=8.8.8.8#dns.google 8.8.4.4#dns.google
DNSOverTLS=yes
DNSSEC=allow-downgrade
LLMNR=no
MulticastDNS=no
EOF
log_success "Configuration written."

# 4. Restart systemd-resolved
log_step "Restarting systemd-resolved service..."
sudo systemctl restart systemd-resolved
log_success "Service restarted."

# 5. Verify DNS-over-TLS is active
log_step "Current DNS configuration status:"
resolvectl status | grep -E "DNSOverTLS|DNSSEC|Current DNS Server|DNS Servers" || true

# 6. Test DNS resolution works
log_step "Testing standard resolution (example.com)..."
if resolvectl query example.com >/dev/null; then
    log_success "Resolution for example.com works."
else
    log_error "Resolution failed."
fi

# 7. Verify DNSSEC
log_step "Testing DNSSEC signature (sigok.verteiltesysteme.net)..."
if resolvectl query sigok.verteiltesysteme.net >/dev/null; then
    log_success "DNSSEC validation query works."
else
    log_warn "DNSSEC validation query failed. This might be normal depending on network restrictions, but check your DNSSEC settings."
fi

log_success "DNS hardening complete!"
