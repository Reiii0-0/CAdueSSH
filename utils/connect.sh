#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -f "$SCRIPT_DIR/../scripts/common.sh" ]]; then
    source "$SCRIPT_DIR/../scripts/common.sh"
else
    # Fallbacks if common.sh is missing
    RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[1;33m' BLUE='\033[0;34m' RESET='\033[0m'
    log_info() { echo -e "${BLUE}[INFO]${RESET} $*"; }
    log_success() { echo -e "${GREEN}[SUCCESS]${RESET} $*"; }
    log_warn() { echo -e "${YELLOW}[WARN]${RESET} $*"; }
    log_error() { echo -e "${RED}[ERROR]${RESET} $*"; }
    check_command() { command -v "$1" >/dev/null 2>&1 || { log_error "$1 required"; exit 1; }; }
fi

check_command tailscale
check_command ssh

log_info "Checking Tailscale status..."
if ! tailscale status >/dev/null 2>&1; then
    log_error "Tailscale is not running or not logged in."
    log_info "Try running: sudo tailscale up (or start the app on Termux)"
    exit 1
fi

log_info "Checking if Arete is reachable via Tailscale..."
if ! tailscale ping -c 1 arete >/dev/null 2>&1; then
    log_warn "Tailscale ping to Arete failed. Is the laptop online?"
    read -rp "Attempt SSH connection anyway? (y/N) " confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || exit 1
else
    log_success "Arete is reachable via Tailscale!"
fi

log_info "Connecting to Arete..."
# Use configuration from ssh_config.client if present
if [[ -f "$SCRIPT_DIR/../configs/ssh_config.client" ]]; then
    exec ssh -F "$SCRIPT_DIR/../configs/ssh_config.client" arete
else
    exec ssh arete
fi
