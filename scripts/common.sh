#!/usr/bin/env bash
# common.sh - Shared library for CAdueSSH
set -euo pipefail

# --- Color Constants ---
if [[ -t 1 ]]; then
    readonly RED='\033[0;31m'
    readonly GREEN='\033[0;32m'
    readonly YELLOW='\033[0;33m'
    readonly BLUE='\033[0;34m'
    readonly CYAN='\033[0;36m'
    readonly BOLD='\033[1m'
    readonly RESET='\033[0m'
else
    readonly RED=''
    readonly GREEN=''
    readonly YELLOW=''
    readonly BLUE=''
    readonly CYAN=''
    readonly BOLD=''
    readonly RESET=''
fi

# --- Logging Functions ---
log_info() { echo -e "${BLUE}ℹ️  INFO:${RESET} $*"; }
log_warn() { echo -e "${YELLOW}⚠️  WARN:${RESET} $*" >&2; }
log_error() { echo -e "${RED}❌ ERROR:${RESET} $*" >&2; }
log_success() { echo -e "${GREEN}✅ SUCCESS:${RESET} $*"; }
log_step() { echo -e "\n${CYAN}➡️  ${BOLD}$*${RESET}"; }

# --- Utility Functions ---
confirm() {
    local prompt="$1"
    local default="${2:-y}"
    local prompt_chars
    
    # If AUTO_YES is true, automatically return success
    if [[ "${AUTO_YES:-false}" == "true" ]]; then
        return 0
    fi

    if [[ "$default" == "y" || "$default" == "Y" ]]; then
        prompt_chars="Y/n"
    elif [[ "$default" == "n" || "$default" == "N" ]]; then
        prompt_chars="y/N"
    else
        prompt_chars="y/n"
    fi

    local answer
    read -r -p "$prompt [$prompt_chars] " answer
    answer="${answer:-$default}"

    if [[ "$answer" =~ ^[Yy]$ ]]; then
        return 0
    else
        return 1
    fi
}

require_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root."
        exit 1
    fi
}

require_not_root() {
    if [[ $EUID -eq 0 ]]; then
        log_error "This script must NOT be run as root."
        exit 1
    fi
}

is_termux() {
    [[ -n "${PREFIX:-}" && "$PREFIX" == *com.termux* ]] || [[ "$(uname -o 2>/dev/null)" == "Android" ]]
}

is_arch() {
    [[ -f /etc/arch-release ]]
}

pkg_install() {
    local pkgs=("$@")
    if [[ ${#pkgs[@]} -eq 0 ]]; then
        return 0
    fi
    
    log_info "Installing packages: ${pkgs[*]}"
    
    if [[ "${DRY_RUN:-false}" == "true" ]]; then
        log_info "[DRY RUN] Would install: ${pkgs[*]}"
        return 0
    fi

    if is_termux; then
        pkg install -y "${pkgs[@]}"
    elif is_arch; then
        if [[ $EUID -eq 0 ]]; then
            pacman -S --needed --noconfirm "${pkgs[@]}"
        else
            sudo pacman -S --needed --noconfirm "${pkgs[@]}"
        fi
    elif check_command apt-get; then
        if [[ $EUID -eq 0 ]]; then
            apt-get update && apt-get install -y "${pkgs[@]}"
        else
            sudo apt-get update && sudo apt-get install -y "${pkgs[@]}"
        fi
    else
        log_error "Unsupported package manager. Please install manually: ${pkgs[*]}"
        return 1
    fi
}

safe_backup() {
    local file="$1"
    if [[ -f "$file" ]]; then
        local backup_file="${file}.bak.$(date +%Y%m%d%H%M%S)"
        if [[ "${DRY_RUN:-false}" == "true" ]]; then
            log_info "[DRY RUN] Would backup $file to $backup_file"
        else
            cp -a "$file" "$backup_file"
            log_success "Backed up $file to $backup_file"
        fi
    fi
}

check_command() {
    command -v "$1" >/dev/null 2>&1
}

get_script_dir() {
    local dir
    dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)
    echo "$dir"
}

# --- Project Directories ---
# Determine project root based on this script's location
export SCRIPTS_DIR
SCRIPTS_DIR="$(get_script_dir)"
export PROJECT_DIR
PROJECT_DIR="$(cd "$SCRIPTS_DIR/.." >/dev/null 2>&1 && pwd)"

export CONFIGS_DIR="$PROJECT_DIR/configs"
export SECURITY_DIR="$PROJECT_DIR/security"
export UTILS_DIR="$PROJECT_DIR/utils"
export CA_DIR="$PROJECT_DIR/ca"

# Create directories if they don't exist
if [[ "${DRY_RUN:-false}" != "true" ]]; then
    mkdir -p "$CONFIGS_DIR" "$SECURITY_DIR" "$UTILS_DIR" "$CA_DIR"
fi
