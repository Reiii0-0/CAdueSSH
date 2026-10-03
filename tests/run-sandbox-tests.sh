#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -f "$SCRIPT_DIR/../scripts/common.sh" ]]; then
    source "$SCRIPT_DIR/../scripts/common.sh"
else
    RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[1;33m' BLUE='\033[0;34m' BOLD='\033[1m' RESET='\033[0m'
    log_info() { echo -e "${BLUE}[INFO]${RESET} $*"; }
    log_success() { echo -e "${GREEN}[SUCCESS]${RESET} $*"; }
    log_error() { echo -e "${RED}[ERROR]${RESET} $*"; }
    log_step() { echo -e "\n${BOLD}==> $1${RESET}"; }
    confirm() { 
        read -rp "$1 (y/N) " res
        [[ "$res" =~ ^[Yy]$ ]]
    }
fi

cd "$SCRIPT_DIR/.."

log_step "Building Docker Sandbox Images"
log_info "Building DNS Test Image..."
docker build -t ssh-dns-test -f tests/Dockerfile.dns-test .

log_info "Building mDNS Test Image..."
docker build -t ssh-mdns-test -f tests/Dockerfile.mdns-test .

log_step "Running DNS Test Container"
docker run --rm ssh-dns-test

log_step "Running mDNS Test Container"
docker run --rm ssh-mdns-test

log_step "Tests Completed"
if confirm "Do you want to apply these configurations to the host system?"; then
    log_info "Applying configurations..."
    sudo mkdir -p /etc/systemd/resolved.conf.d
    sudo cp configs/resolved-secure.conf /etc/systemd/resolved.conf.d/dns-secure.conf
    sudo systemctl restart systemd-resolved
    log_success "Configurations applied and systemd-resolved restarted."
else
    log_info "Aborted. No changes made to host."
fi
