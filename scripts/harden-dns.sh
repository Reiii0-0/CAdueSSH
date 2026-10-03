#!/usr/bin/env bash
# CAdueSSH - DNS Hardening (v2.0)
# Secures DNS queries using systemd-resolved

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PROJECT_DIR/scripts/common.sh"
require_root
load_config

log_step "Hardening DNS Configuration"

if ! command -v systemd-resolve >/dev/null 2>&1 && ! command -v resolvectl >/dev/null 2>&1; then
    log_warn "systemd-resolved not found. Skipping DNS hardening."
    exit 0
fi

RESOLVED_DIR="/etc/systemd/resolved.conf.d"
CONF_FILE="$RESOLVED_DIR/99-secure-dns.conf"

mkdir -p "$RESOLVED_DIR"

cat > "$CONF_FILE" <<EOF
[Resolve]
DNS=${DNS_SERVERS:-1.1.1.1 1.0.0.1}
FallbackDNS=8.8.8.8 8.8.4.4
DNSOverTLS=opportunistic
DNSSEC=allow-downgrade
Cache=yes
EOF

log_info "Configured secure DNS (DoT, DNSSEC)."
systemctl restart systemd-resolved
log_success "systemd-resolved restarted."
