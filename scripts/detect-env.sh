#!/usr/bin/env bash
# detect-env.sh - Environment detection for CAdueSSH
set -euo pipefail

# Ensure common.sh is loaded if not already
if ! type log_info >/dev/null 2>&1; then
    _script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)
    if [[ -f "$_script_dir/common.sh" ]]; then
        source "$_script_dir/common.sh"
    fi
fi

# Detect OS
if [[ -n "${PREFIX:-}" && "$PREFIX" == *com.termux* ]] || [[ "$(uname -o 2>/dev/null)" == "Android" ]]; then
    ENV_OS="termux"
elif [[ -f /etc/arch-release ]]; then
    ENV_OS="arch"
elif [[ -f /etc/debian_version ]]; then
    if grep -qi ubuntu /etc/os-release 2>/dev/null; then
        ENV_OS="ubuntu"
    else
        ENV_OS="debian"
    fi
else
    ENV_OS="unknown"
fi

# Detect Package Manager
case "$ENV_OS" in
    termux) ENV_PKG_MANAGER="pkg" ;;
    arch) ENV_PKG_MANAGER="pacman" ;;
    ubuntu|debian) ENV_PKG_MANAGER="apt" ;;
    *) ENV_PKG_MANAGER="unknown" ;;
esac

# Detect Device Type
if [[ "$ENV_OS" == "termux" ]]; then
    ENV_IS_PHONE=true
    ENV_IS_LAPTOP=false
else
    ENV_IS_PHONE=false
    ENV_IS_LAPTOP=true
fi

# Detect Tailscale
if type check_command >/dev/null 2>&1 && check_command tailscale; then
    ENV_HAS_TAILSCALE=true
    # Try to get Tailscale IP (IPv4)
    ENV_TAILSCALE_IP=$(tailscale ip -4 2>/dev/null || echo "")
elif command -v tailscale >/dev/null 2>&1; then
    ENV_HAS_TAILSCALE=true
    ENV_TAILSCALE_IP=$(tailscale ip -4 2>/dev/null || echo "")
else
    ENV_HAS_TAILSCALE=false
    ENV_TAILSCALE_IP=""
fi

# Detect SSHD
if type check_command >/dev/null 2>&1 && check_command sshd; then
    ENV_HAS_SSHD=true
elif command -v sshd >/dev/null 2>&1; then
    ENV_HAS_SSHD=true
else
    ENV_HAS_SSHD=false
fi

# Hostname and User
ENV_HOSTNAME=$(hostname 2>/dev/null || echo "unknown")
ENV_USER=$(whoami 2>/dev/null || echo "unknown")

export ENV_OS ENV_PKG_MANAGER ENV_IS_LAPTOP ENV_IS_PHONE ENV_HAS_TAILSCALE ENV_HAS_SSHD ENV_TAILSCALE_IP ENV_HOSTNAME ENV_USER

# If script is run directly (not sourced), print summary
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    # define BOLD/RESET in case common.sh not sourced
    _BOLD="${BOLD:-\033[1m}"
    _RESET="${RESET:-\033[0m}"
    
    echo -e "${_BOLD}Environment Detection Summary${_RESET}"
    echo "============================="
    printf "%-20s %s\n" "OS:" "$ENV_OS"
    printf "%-20s %s\n" "Package Manager:" "$ENV_PKG_MANAGER"
    printf "%-20s %s\n" "Is Laptop:" "$ENV_IS_LAPTOP"
    printf "%-20s %s\n" "Is Phone:" "$ENV_IS_PHONE"
    printf "%-20s %s\n" "Has Tailscale:" "$ENV_HAS_TAILSCALE"
    printf "%-20s %s\n" "Tailscale IP:" "${ENV_TAILSCALE_IP:-N/A}"
    printf "%-20s %s\n" "Has SSHD:" "$ENV_HAS_SSHD"
    printf "%-20s %s\n" "Hostname:" "$ENV_HOSTNAME"
    printf "%-20s %s\n" "User:" "$ENV_USER"
    echo "============================="
fi
