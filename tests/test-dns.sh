#!/usr/bin/env bash
set -euo pipefail

RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[1;33m' BLUE='\033[0;34m' BOLD='\033[1m' RESET='\033[0m'
log_info() { echo -e "${BLUE}[INFO]${RESET} $*"; }
log_success() { echo -e "${GREEN}[SUCCESS]${RESET} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${RESET} $*"; }
log_error() { echo -e "${RED}[ERROR]${RESET} $*"; }
log_step() { echo -e "\n${BOLD}==> $1${RESET}"; }

IN_DOCKER=false
if [[ -f /.dockerenv ]]; then
    IN_DOCKER=true
fi

log_step "DNS Configuration Test"

log_info "Current resolv.conf:"
cat /etc/resolv.conf

if ! $IN_DOCKER; then
    if command -v resolvectl >/dev/null; then
        log_info "resolvectl status:"
        resolvectl status || true
    fi
fi

log_step "Testing Basic DNS Resolution"
if dig +short example.com >/dev/null; then
    log_success "Basic resolution works (example.com)"
else
    log_error "Basic resolution failed"
fi

log_step "Testing DNS-over-TLS Connectivity (Port 853)"
if nc -z -w 3 1.1.1.1 853; then
    log_success "Port 853 to 1.1.1.1 is reachable"
else
    log_error "Port 853 to 1.1.1.1 is NOT reachable"
fi

if nc -z -w 3 9.9.9.9 853; then
    log_success "Port 853 to 9.9.9.9 is reachable"
else
    log_error "Port 853 to 9.9.9.9 is NOT reachable"
fi

log_step "Testing DNSSEC Validation"
if dig +dnssec example.com | grep -q "ad"; then
    log_success "DNSSEC Validation active ('ad' flag present)"
else
    log_warn "DNSSEC 'ad' flag not found in direct dig (may be expected in docker without full systemd-resolved running)"
fi

log_step "Checking for ISP DNS Leaks"
if dig +short example.com @182.8.64.11 >/dev/null 2>&1; then
    log_warn "Can resolve via 182.8.64.11 (ISP DNS), make sure to block this if strict DoT is required."
else
    log_success "Cannot directly resolve via ISP DNS (Good)"
fi

if $IN_DOCKER; then
    log_success "Docker configuration tests completed."
else
    log_success "Host configuration tests completed."
fi
