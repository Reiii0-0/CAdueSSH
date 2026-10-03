#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -f "$SCRIPT_DIR/../scripts/common.sh" ]]; then
    source "$SCRIPT_DIR/../scripts/common.sh"
else
    RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[1;33m' BLUE='\033[0;34m' BOLD='\033[1m' RESET='\033[0m'
    log_info() { echo -e "${BLUE}[INFO]${RESET} $*"; }
    log_error() { echo -e "${RED}[ERROR]${RESET} $*"; }
    log_step() { echo -e "\n${BOLD}==> $1${RESET}"; }
fi

CA_PUB_KEY="$SCRIPT_DIR/../ca/ca_host_key.pub"

if [[ ! -f "$CA_PUB_KEY" ]]; then
    log_error "CA Host Public Key not found at $CA_PUB_KEY"
    exit 1
fi

KEY_CONTENT=$(cat "$CA_PUB_KEY")
CERT_AUTH_LINE="@cert-authority * $KEY_CONTENT"

log_step "Transferring CA Public Key"
echo "Choose a method to transfer the CA key to your phone:"
echo "1. Display QR Code (requires qrencode)"
echo "2. Display Raw Key for manual copy"
echo "3. Direct SCP to phone via Tailscale (Requires sshd on Termux)"
echo "4. Exit"
read -rp "Select option [1-4]: " opt

case "$opt" in
    1)
        if command -v qrencode >/dev/null 2>&1; then
            echo "$CERT_AUTH_LINE" | qrencode -t ANSI
        else
            log_error "qrencode not installed. Install with: sudo pacman -S qrencode"
        fi
        ;;
    2)
        echo -e "\nCopy the following line to your phone's ~/.ssh/known_hosts file:\n"
        echo -e "${YELLOW}$CERT_AUTH_LINE${RESET}\n"
        ;;
    3)
        read -rp "Enter Termux Tailscale IP or hostname (e.g., termux-phone): " termux_ip
        read -rp "Enter Termux SSH Port (default 8022): " termux_port
        termux_port=${termux_port:-8022}
        
        echo -e "${YELLOW}$CERT_AUTH_LINE${RESET}" > /tmp/ca_host_key.pub.tmp
        log_info "Transferring to phone..."
        if scp -P "$termux_port" /tmp/ca_host_key.pub.tmp "$termux_ip":~/.ssh/ca_host_key.pub; then
            log_info "File transferred successfully."
            log_info "On your phone, run: cat ~/.ssh/ca_host_key.pub >> ~/.ssh/known_hosts"
        else
            log_error "SCP failed. Make sure sshd is running on Termux (run 'sshd')."
        fi
        rm -f /tmp/ca_host_key.pub.tmp
        ;;
    4|*)
        exit 0
        ;;
esac
