#!/usr/bin/env bash
# ============================================================
# CAdueSSH Common Library
# Shared functions and constants
# ============================================================

# --- Color Constants ---
if [[ -t 1 ]]; then
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[0;33m'
    BLUE='\033[0;34m'
    CYAN='\033[0;36m'
    BOLD='\033[1m'
    RESET='\033[0m'
else
    RED=''
    GREEN=''
    YELLOW=''
    BLUE=''
    CYAN=''
    BOLD=''
    RESET=''
fi

AUTO_YES=0

# --- Paths & Exports ---
export PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." &> /dev/null && pwd)"
export CONFIGS_DIR="${PROJECT_DIR}/configs"
export SCRIPTS_DIR="${PROJECT_DIR}/scripts"
export SECURITY_DIR="${PROJECT_DIR}/security"
export UTILS_DIR="${PROJECT_DIR}/utils"
export CA_DIR="${PROJECT_DIR}/ca"

# --- Logging Functions ---
log_info() { echo -e "${BLUE}ℹ️ INFO:${RESET} $1"; }
log_warn() { echo -e "${YELLOW}⚠️ WARN:${RESET} $1"; }
log_error() { echo -e "${RED}❌ ERROR:${RESET} $1" >&2; }
log_success() { echo -e "${GREEN}✅ SUCCESS:${RESET} $1"; }
log_step() { echo -e "\n${CYAN}${BOLD}▶ $1${RESET}"; }

# --- Utilities ---
confirm() {
    local prompt="$1"
    if [[ $AUTO_YES -eq 1 ]]; then
        return 0
    fi
    while true; do
        read -p "$(echo -e "${YELLOW}? ${prompt} [y/N]: ${RESET}")" yn
        case $yn in
            [Yy]* ) return 0 ;;
            [Nn]* | "" ) return 1 ;;
            * ) echo "Please answer yes or no." ;;
        esac
    done
}

require_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root (or with sudo)."
        exit 1
    fi
}

require_not_root() {
    if [[ $EUID -eq 0 ]]; then
        log_error "This script should NOT be run as root."
        exit 1
    fi
}

check_command() {
    command -v "$1" &> /dev/null
}

get_script_dir() {
    cd "$(dirname "${BASH_SOURCE[1]}")" &> /dev/null && pwd
}

get_real_user() {
    echo "${SUDO_USER:-$(whoami)}"
}

get_real_home() {
    getent passwd "$(get_real_user)" | cut -d: -f6
}

safe_backup() {
    local file="$1"
    if [[ -f "$file" ]]; then
        local timestamp=$(date +%Y%m%d_%H%M%S)
        cp "$file" "${file}.bak_${timestamp}"
        log_info "Backed up $file to ${file}.bak_${timestamp}"
    fi
}

load_config() {
    if [[ -f "${PROJECT_DIR}/config.env" ]]; then
        source "${PROJECT_DIR}/config.env"
        log_info "Loaded configuration from config.env"
    else
        log_error "Configuration file not found!"
        log_error "Please run './setup.sh wizard' first."
        exit 1
    fi
}

# --- System Identification ---
is_termux() {
    [[ -d "/data/data/com.termux" ]]
}

is_arch() {
    [[ -f "/etc/arch-release" ]]
}

is_debian() {
    [[ -f "/etc/debian_version" ]]
}

is_fedora() {
    [[ -f "/etc/fedora-release" ]]
}

is_ubuntu() {
    grep -qi ubuntu /etc/os-release 2>/dev/null
}

# --- Package Management ---
pkg_install() {
    local pkg="$1"
    log_info "Installing $pkg..."
    
    if check_command pacman; then
        sudo pacman -S --noconfirm "$pkg"
    elif check_command apt-get; then
        sudo apt-get update && sudo apt-get install -y "$pkg"
    elif check_command dnf; then
        sudo dnf install -y "$pkg"
    elif check_command zypper; then
        sudo zypper install -y "$pkg"
    elif check_command pkg && is_termux; then
        pkg install -y "$pkg"
    else
        log_error "No supported package manager found."
        exit 1
    fi
}

get_ssh_service_name() {
    if is_arch || is_fedora; then
        echo "sshd"
    else
        echo "ssh"
    fi
}

get_sftp_path() {
    if [[ -f "/usr/lib/openssh/sftp-server" ]]; then
        echo "/usr/lib/openssh/sftp-server" # Debian/Ubuntu
    elif [[ -f "/usr/libexec/openssh/sftp-server" ]]; then
        echo "/usr/libexec/openssh/sftp-server" # Arch/Fedora
    else
        echo "internal-sftp"
    fi
}
