#!/usr/bin/env bash
set -euo pipefail

RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[1;33m' BLUE='\033[0;34m' BOLD='\033[1m' RESET='\033[0m'
log_info() { echo -e "${BLUE}[INFO]${RESET} $*"; }
log_success() { echo -e "${GREEN}[SUCCESS]${RESET} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${RESET} $*"; }
log_error() { echo -e "${RED}[ERROR]${RESET} $*"; }
log_step() { echo -e "\n${BOLD}==> $1${RESET}"; }

log_step "mDNS / LLMNR Configuration Test"

CONF_FILE="/etc/systemd/resolved.conf.d/dns-secure.conf"

if [[ -f "$CONF_FILE" ]]; then
    log_info "Checking resolved configuration for LLMNR..."
    if grep -q "^LLMNR=no" "$CONF_FILE"; then
        log_success "LLMNR is explicitly disabled in $CONF_FILE"
    else
        log_warn "LLMNR=no not found in $CONF_FILE"
    fi

    log_info "Checking resolved configuration for MulticastDNS..."
    if grep -q "^MulticastDNS=no" "$CONF_FILE"; then
        log_success "MulticastDNS is explicitly disabled in $CONF_FILE"
    else
        log_warn "MulticastDNS=no not found in $CONF_FILE"
    fi
else
    log_error "Configuration file $CONF_FILE missing!"
fi

log_step "Testing mDNS Resolution (avahi-daemon)"
if ss -uln | grep -q ":5353"; then
    log_warn "Port 5353 (mDNS) is listening!"
else
    log_success "Port 5353 (mDNS) is NOT listening (Good)."
fi

if ss -uln | grep -q ":5355"; then
    log_warn "Port 5355 (LLMNR) is listening!"
else
    log_success "Port 5355 (LLMNR) is NOT listening (Good)."
fi

log_success "mDNS/LLMNR tests completed."
