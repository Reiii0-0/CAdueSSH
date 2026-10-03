#!/usr/bin/env bash
# setup.sh - Master entry point for CAdueSSH
set -euo pipefail

# Find script dir
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
export PROJECT_DIR="$SCRIPT_DIR"

if [[ ! -f "$PROJECT_DIR/scripts/common.sh" || ! -f "$PROJECT_DIR/scripts/detect-env.sh" ]]; then
    echo "Error: Core scripts not found. Ensure you are in the project root."
    exit 1
fi

source "$PROJECT_DIR/scripts/common.sh"
source "$PROJECT_DIR/scripts/detect-env.sh"

# Global flags
export DRY_RUN=false
export VERBOSE=false
export AUTO_YES=false

show_banner() {
    echo -e "${CYAN}${BOLD}"
    cat << 'EOF'
   ____    _      _             ____  ____  _   _ 
  / ___|  / \  __| |_   _  ___ / ___|/ ___|| | | |
 | |     / _ \/ _` | | | |/ _ \\___ \\___ \| |_| |
 | |___ / ___ \ (_| | |_| |  __/ ___) |__) |  _  |
  \____/_/   \_\__,_|\__,_|\___|____/____/|_| |_|
                                                  
EOF
    echo -e "   Secure SSH Tunneling & CA Infrastructure Setup${RESET}\n"
}

show_help() {
    show_banner
    echo -e "${BOLD}Usage:${RESET} $0 [command] [options]"
    echo ""
    echo -e "${BOLD}Commands:${RESET}"
    echo "  laptop   Setup as the host/server (requires root/sudo)"
    echo "  phone    Setup as the client (Termux)"
    echo "  audit    Run security audit"
    echo "  doctor   Check system for issues"
    echo "  status   Show status of all components"
    echo "  revoke   Revoke access"
    echo ""
    echo -e "${BOLD}Options:${RESET}"
    echo "  --dry-run   Show what would be done without doing it"
    echo "  --verbose   Enable verbose output"
    echo "  --yes, -y   Skip confirmations"
    echo "  --help, -h  Show this help message"
    echo ""
}

run_script() {
    local script_path="$1"
    if [[ -x "$script_path" ]]; then
        if [[ "$DRY_RUN" == "true" ]]; then
            log_info "[DRY RUN] Would execute: $script_path"
        else
            "$script_path"
        fi
    elif [[ -f "$script_path" ]]; then
        if [[ "$DRY_RUN" == "true" ]]; then
            log_info "[DRY RUN] Would execute: bash $script_path"
        else
            bash "$script_path"
        fi
    else
        log_warn "Script not found: $script_path (Skipping)"
    fi
}

# Parse options and command
COMMAND=""
POSITIONAL_ARGS=()

while [[ $# -gt 0 ]]; do
    case $1 in
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --verbose)
            VERBOSE=true
            set -x
            shift
            ;;
        --yes|-y)
            AUTO_YES=true
            shift
            ;;
        --help|-h)
            show_help
            exit 0
            ;;
        -*)
            log_error "Unknown option: $1"
            show_help
            exit 1
            ;;
        *)
            POSITIONAL_ARGS+=("$1")
            shift
            ;;
    esac
done

if [[ ${#POSITIONAL_ARGS[@]} -gt 0 ]]; then
    COMMAND="${POSITIONAL_ARGS[0]}"
fi

if [[ -z "$COMMAND" ]]; then
    show_help
    exit 0
fi

show_banner

case "$COMMAND" in
    laptop)
        log_step "Starting Laptop Setup (Server Role)"
        if [[ $EUID -ne 0 ]]; then
            log_error "The 'laptop' setup must be run as root (or with sudo)."
            exit 1
        fi
        
        run_script "$PROJECT_DIR/scripts/setup-ssh-server.sh"
        run_script "$PROJECT_DIR/scripts/setup-ssh-ca.sh"
        run_script "$PROJECT_DIR/scripts/setup-tailscale.sh"
        run_script "$PROJECT_DIR/scripts/setup-firewall.sh"
        run_script "$PROJECT_DIR/scripts/setup-fail2ban.sh"
        run_script "$PROJECT_DIR/security/harden-dns.sh"
        run_script "$PROJECT_DIR/security/disable-llmnr-mdns.sh"
        run_script "$PROJECT_DIR/security/audit.sh"
        
        log_success "Laptop setup completed."
        ;;
    
    phone)
        log_step "Starting Phone Setup (Client Role)"
        if [[ "$ENV_IS_PHONE" != "true" ]]; then
            log_warn "This doesn't look like Termux, but proceeding anyway."
        fi
        
        run_script "$PROJECT_DIR/scripts/setup-ssh-client.sh"
        run_script "$PROJECT_DIR/scripts/setup-tailscale.sh"
        
        if confirm "Do you want to connect to the laptop now?" "y"; then
            log_info "Please run your ssh command manually or run the connection script."
        fi
        
        log_success "Phone setup completed."
        ;;
        
    audit)
        log_step "Running Security Audit"
        run_script "$PROJECT_DIR/security/audit.sh"
        ;;
        
    doctor)
        log_step "Running System Doctor"
        run_script "$PROJECT_DIR/security/doctor.sh"
        ;;
        
    status)
        log_step "Checking System Status"
        echo -e "${BOLD}--- Tailscale Status ---${RESET}"
        if check_command tailscale; then tailscale status || log_warn "Tailscale not running"; else log_warn "Tailscale not installed"; fi
        
        echo -e "\n${BOLD}--- SSH Status ---${RESET}"
        if systemctl --version >/dev/null 2>&1; then systemctl status sshd.service --no-pager || systemctl status ssh.service --no-pager || log_warn "SSHD not running"; else log_warn "systemctl not found, cannot check SSHD status"; fi
        
        echo -e "\n${BOLD}--- Firewall Status ---${RESET}"
        if check_command ufw; then ufw status || log_warn "UFW not running/root required"; else log_warn "UFW not installed"; fi
        
        echo -e "\n${BOLD}--- Fail2Ban Status ---${RESET}"
        if check_command fail2ban-client; then fail2ban-client status || log_warn "Fail2Ban not running/root required"; else log_warn "Fail2Ban not installed"; fi
        ;;
        
    revoke)
        log_step "Revoking Access"
        run_script "$PROJECT_DIR/security/revoke-access.sh"
        ;;
        
    *)
        log_error "Unknown command: $COMMAND"
        show_help
        exit 1
        ;;
esac
