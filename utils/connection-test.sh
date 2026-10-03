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
    check_command() { command -v "$1" >/dev/null 2>&1 || { log_error "$1 required"; exit 1; }; }
fi

check_command tailscale
check_command ping
check_command ssh

declare -i errors=0

log_step "Checking local Tailscale status"
if tailscale status >/dev/null 2>&1; then
    log_success "Tailscale is running"
else
    log_error "Tailscale is not running"
    errors+=1
fi

log_step "Pinging laptop (arete) via Tailscale"
if tailscale ping -c 3 arete; then
    log_success "Ping to arete successful"
else
    log_error "Ping to arete failed"
    errors+=1
fi

log_step "Testing SSH connection (Non-interactive)"
SSH_OPTS="-o BatchMode=yes -o ConnectTimeout=5"
if [[ -f "$SCRIPT_DIR/../configs/ssh_config.client" ]]; then
    SSH_OPTS="$SSH_OPTS -F $SCRIPT_DIR/../configs/ssh_config.client"
fi

if ssh $SSH_OPTS arete exit; then
    log_success "SSH connection and authentication successful"
else
    log_error "SSH connection failed"
    errors+=1
fi

log_step "Overall Results"
if (( errors == 0 )); then
    log_success "All tests passed! End-to-end connection is healthy."
else
    log_error "$errors test(s) failed."
    exit 1
fi
