#!/usr/bin/env bash
# ============================================================
# CAdueSSH Environment Detection
# Discovers OS, init system, capabilities
# ============================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &> /dev/null && pwd)"
source "${SCRIPT_DIR}/common.sh"

# --- Globals ---
ENV_OS_ID=""
ENV_OS_LIKE=""
ENV_PKG_MANAGER=""
ENV_INIT_SYSTEM=""
ENV_SSH_SERVICE=""
ENV_HAS_TAILSCALE=0
ENV_TAILSCALE_IP=""
ENV_HAS_SSHD=0
ENV_HOSTNAME="$(hostname)"
ENV_USER="$(get_real_user)"
ENV_ROLE="server"

detect_os() {
    if is_termux; then
        ENV_OS_ID="termux"
        ENV_PKG_MANAGER="pkg"
        ENV_ROLE="client"
        return
    fi
    
    if [[ -f /etc/os-release ]]; then
        # shellcheck disable=SC1091
        source /etc/os-release
        ENV_OS_ID="${ID:-unknown}"
        ENV_OS_LIKE="${ID_LIKE:-$ENV_OS_ID}"
    fi

    # Determine package manager based on ID/ID_LIKE
    if [[ "$ENV_OS_LIKE" == *"arch"* || "$ENV_OS_ID" == "arch" || "$ENV_OS_ID" == "manjaro" || "$ENV_OS_ID" == "cachyos" || "$ENV_OS_ID" == "endeavouros" ]]; then
        ENV_PKG_MANAGER="pacman"
    elif [[ "$ENV_OS_LIKE" == *"debian"* || "$ENV_OS_LIKE" == *"ubuntu"* || "$ENV_OS_ID" == "debian" || "$ENV_OS_ID" == "ubuntu" || "$ENV_OS_ID" == "linuxmint" ]]; then
        ENV_PKG_MANAGER="apt"
    elif [[ "$ENV_OS_LIKE" == *"fedora"* || "$ENV_OS_LIKE" == *"rhel"* || "$ENV_OS_ID" == "fedora" || "$ENV_OS_ID" == "centos" ]]; then
        ENV_PKG_MANAGER="dnf"
    elif [[ "$ENV_OS_LIKE" == *"suse"* || "$ENV_OS_ID" == "opensuse"* ]]; then
        ENV_PKG_MANAGER="zypper"
    elif [[ "$ENV_OS_ID" == "alpine" ]]; then
        ENV_PKG_MANAGER="apk"
    elif [[ "$ENV_OS_ID" == "void" ]]; then
        ENV_PKG_MANAGER="xbps-install"
    else
        ENV_PKG_MANAGER="unknown"
    fi
}

detect_init() {
    if check_command systemctl && systemctl --no-pager &>/dev/null; then
        ENV_INIT_SYSTEM="systemd"
    elif check_command rc-service; then
        ENV_INIT_SYSTEM="openrc"
    elif check_command sv; then
        ENV_INIT_SYSTEM="runit"
    else
        ENV_INIT_SYSTEM="none"
    fi
}

detect_services() {
    ENV_SSH_SERVICE="$(get_ssh_service_name)"
    
    if check_command tailscale; then
        ENV_HAS_TAILSCALE=1
        ENV_TAILSCALE_IP=$(tailscale ip -4 2>/dev/null || echo "")
    fi
    
    if check_command sshd; then
        ENV_HAS_SSHD=1
    fi
}

run_detection() {
    detect_os
    detect_init
    detect_services
}

print_summary() {
    echo -e "${BOLD}--- Environment Detection Summary ---${RESET}"
    echo -e "OS ID:         ${CYAN}${ENV_OS_ID}${RESET}"
    echo -e "OS Like:       ${CYAN}${ENV_OS_LIKE}${RESET}"
    echo -e "Pkg Manager:   ${CYAN}${ENV_PKG_MANAGER}${RESET}"
    echo -e "Init System:   ${CYAN}${ENV_INIT_SYSTEM}${RESET}"
    echo -e "SSH Service:   ${CYAN}${ENV_SSH_SERVICE}${RESET}"
    echo -e "Tailscale:     ${CYAN}$([[ $ENV_HAS_TAILSCALE -eq 1 ]] && echo "Installed ($ENV_TAILSCALE_IP)" || echo "Not found")${RESET}"
    echo -e "SSHD:          ${CYAN}$([[ $ENV_HAS_SSHD -eq 1 ]] && echo "Found" || echo "Not found")${RESET}"
    echo -e "Hostname:      ${CYAN}${ENV_HOSTNAME}${RESET}"
    echo -e "User:          ${CYAN}${ENV_USER}${RESET}"
    echo -e "Default Role:  ${CYAN}${ENV_ROLE}${RESET}"
}

# Run detection on source
run_detection

# Print summary if run directly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    print_summary
fi
