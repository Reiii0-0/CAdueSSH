#!/usr/bin/env bash
# ============================================================
# CAdueSSH - Universal SSH + Tailscale + CA setup
# Version 2.1.0
# ============================================================

VERSION="2.1.0"

SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"

# Source libraries
source "${SCRIPT_DIR}/scripts/common.sh"
source "${SCRIPT_DIR}/scripts/detect-env.sh"

show_help() {
    echo -e "${CYAN}${BOLD}"
    echo '  ____    _       _            ____ ____  _   _ '
    echo ' / ___|  / \   __| |_   _  ___/ ___/ ___|| | | |'
    echo '| |     / _ \ / _` | | | |/ _ \___ \___ \| |_| |'
    echo '| |___ / ___ \ (_| | |_| |  __/___) |__) |  _  |'
    echo ' \____/_/   \_\__,_|\__,_|\___|____/____/|_| |_|'
    echo -e "${RESET}"
    echo -e "CAdueSSH v${VERSION} - Secure SSH Tunnel Setup"
    echo -e "\nUsage: ./setup.sh [command] [options]"
    echo -e "\n${BOLD}Commands:${RESET}"
    echo "  server      Set up this device as a server (aliases: laptop, host)"
    echo "  client      Set up this device as a client (alias: phone)"
    echo "  peer-ca     Manage master SSH CA (init, export-pub, list, inspect)"
    echo "  peer-laptop Set up laptop side of 2-way mutual CA + restricted agent user"
    echo "  workspace   Manage isolated peer workspace & ro/rw bind-mount shares"
    echo "  peer-vm     Set up ephemeral VM side in persistent \$HOME/.caduessh/"
    echo "  sign-host   Sign a peer host public key with the master CA"
    echo "  approve     Approve a short-lived user cert (Factor 2 session grant)"
    echo "  end-session Revoke cert(s) & stop active session on both sides"
    echo "  certs       List issued certificates from the CA audit log"
    echo "  gui         Launch the local-only CAdueSSH web control panel"
    echo "  wizard      Run the interactive configuration wizard"
    echo "  connect     Quick connect to the server using config values"
    echo "  audit       Run security audit on the SSH configuration"
    echo "  doctor      Check system dependencies and configuration"
    echo "  status      Show current service status"
    echo "  revoke      Revoke a peer cert/key via KRL (or emergency wipe with no args)"
    echo -e "\n${BOLD}Options:${RESET}"
    echo "  -y, --yes      Skip confirmations"
    echo "  -h, --help     Show this help message"
    echo "  -v, --version  Show version information"
    echo "  --dry-run      Show what would be done without making changes"
    echo "  --verbose      Enable verbose output"
}

# Parse options
COMMAND=""
DRY_RUN=0
VERBOSE=0
EXTRA_ARGS=()

# Peer subcommands accept arbitrary passthrough flags directly
if [[ $# -gt 0 ]]; then
    case "$1" in
        peer-ca|peer-laptop|workspace|peer-vm|sign-host|approve|end-session|certs|gui|revoke)
            COMMAND="$1"
            shift
            EXTRA_ARGS=("$@")
            set --
            ;;
    esac
fi

while [[ $# -gt 0 ]]; do
    case $1 in
        server|laptop|host) COMMAND="server"; shift ;;
        client|phone) COMMAND="client"; shift ;;
        wizard|audit|doctor|status|connect) COMMAND="$1"; shift ;;
        -y|--yes) AUTO_YES=1; shift ;;
        -h|--help) show_help; exit 0 ;;
        -v|--version) echo "CAdueSSH v${VERSION}"; exit 0 ;;
        --dry-run) DRY_RUN=1; shift ;;
        --verbose) VERBOSE=1; shift ;;
        *) log_error "Unknown option: $1"; show_help; exit 1 ;;
    esac
done

if [[ -z "$COMMAND" ]]; then
    show_help
    exit 0
fi

if [[ $VERBOSE -eq 1 ]]; then
    set -x
fi

run_script() {
    local script="$1"
    local script_path="${PROJECT_DIR}/${script}"
    shift
    if [[ -f "$script_path" ]]; then
        if [[ $DRY_RUN -eq 1 ]]; then
            log_info "[DRY-RUN] Would execute: $script_path $*"
        else
            log_info "Executing $script..."
            "$script_path" "$@"
        fi
    else
        log_error "Script not found: $script_path"
        exit 1
    fi
}

case $COMMAND in
    wizard)
        run_script "scripts/wizard.sh"
        ;;
    server)
        if [[ ! -f "${PROJECT_DIR}/config.env" ]]; then
            run_script "scripts/wizard.sh"
        fi
        load_config
        log_step "Starting Server Setup"
        
        # 1. Setup SSH Server (Generate Keys ONLY)
        run_script "scripts/setup-ssh-server.sh" --keys-only
        
        # 2. Setup CA and Sign Host Key
        run_script "scripts/setup-ssh-ca.sh"
        
        # 3. Deploy SSHD Config
        run_script "scripts/setup-ssh-server.sh" --deploy-config
        
        # 4. Tailscale
        run_script "scripts/setup-tailscale.sh"
        
        # 5. Security scripts
        run_script "scripts/setup-firewall.sh"
        run_script "scripts/setup-fail2ban.sh"
        run_script "scripts/harden-dns.sh"
        run_script "scripts/disable-llmnr-mdns.sh"
        run_script "security/audit.sh"
        
        log_success "Server setup completed successfully!"
        ;;
    client)
        if [[ ! -f "${PROJECT_DIR}/config.env" ]]; then
            run_script "scripts/wizard.sh"
        fi
        load_config
        log_step "Starting Client Setup"
        
        run_script "scripts/setup-ssh-client.sh"
        run_script "scripts/setup-tailscale.sh"
        
        log_success "Client setup completed successfully!"
        ;;
    peer-ca)
        run_script "scripts/peer-ca.sh" "${EXTRA_ARGS[@]}"
        ;;
    peer-laptop)
        run_script "scripts/setup-peer-laptop.sh" "${EXTRA_ARGS[@]}"
        ;;
    workspace)
        run_script "scripts/peer-workspace.sh" "${EXTRA_ARGS[@]}"
        ;;
    peer-vm)
        run_script "scripts/setup-peer-vm.sh" "${EXTRA_ARGS[@]}"
        ;;
    sign-host)
        run_script "scripts/peer-ca.sh" sign-host "${EXTRA_ARGS[@]}"
        ;;
    approve)
        run_script "scripts/peer-ca.sh" approve "${EXTRA_ARGS[@]}"
        ;;
    end-session)
        run_script "scripts/end-session.sh" "${EXTRA_ARGS[@]}"
        ;;
    certs)
        run_script "scripts/peer-ca.sh" list "${EXTRA_ARGS[@]}"
        ;;
    gui)
        if ! command -v python3 >/dev/null 2>&1; then
            log_error "python3 is required to run the CAdueSSH local GUI."
            exit 1
        fi
        exec python3 "${PROJECT_DIR}/gui/app.py" "${EXTRA_ARGS[@]}"
        ;;
    connect)
        load_config
        if [[ -z "$SSH_SERVER_IP" || -z "$SSH_SERVER_USER" ]]; then
            log_error "Server IP or User not set in config.env"
            exit 1
        fi
        log_info "Connecting to ${SSH_SERVER_USER}@${SSH_SERVER_IP}..."
        ssh -p "${SSH_SERVER_PORT:-22}" "${SSH_SERVER_USER}@${SSH_SERVER_IP}"
        ;;
    audit)
        run_script "security/audit.sh"
        ;;
    doctor)
        run_script "security/doctor.sh"
        ;;
    status)
        run_script "utils/health-check.sh"
        ;;
    revoke)
        if [[ ${#EXTRA_ARGS[@]} -gt 0 ]]; then
            run_script "scripts/peer-ca.sh" revoke "${EXTRA_ARGS[@]}"
        else
            run_script "security/revoke-access.sh"
        fi
        ;;
esac

