#!/usr/bin/env bash
# ============================================================
# CAdueSSH Wizard
# Interactive setup wizard to generate config.env
# ============================================================

# Get directory of this script
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &> /dev/null && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# Source dependencies
source "${SCRIPT_DIR}/common.sh"
source "${SCRIPT_DIR}/detect-env.sh"

show_banner() {
    echo -e "${CYAN}${BOLD}"
    echo '  ____    _       _            ____ ____  _   _ '
    echo ' / ___|  / \   __| |_   _  ___/ ___/ ___|| | | |'
    echo '| |     / _ \ / _` | | | |/ _ \___ \___ \| |_| |'
    echo '| |___ / ___ \ (_| | |_| |  __/___) |__) |  _  |'
    echo ' \____/_/   \_\__,_|\__,_|\___|____/____/|_| |_|'
    echo -e "${RESET}"
    echo -e "${BOLD}Welcome to the CAdueSSH Setup Wizard!${RESET}"
    echo -e "This wizard will help you configure a secure SSH tunnel"
    echo -e "using Tailscale and an SSH Certificate Authority.\n"
}

ask_value() {
    local prompt="$1"
    local default_val="$2"
    local var_name="$3"
    
    echo -e -n "${BOLD}${prompt} [${CYAN}${default_val}${RESET}${BOLD}]: ${RESET}"
    read -r input
    
    if [[ -z "$input" ]]; then
        eval "${var_name}=\"${default_val}\""
    else
        eval "${var_name}=\"${input}\""
    fi
}

main() {
    show_banner
    
    log_info "Detecting system environment..."
    
    local role
    echo -e "\n${BOLD}Are you configuring this device as a SERVER or a CLIENT?${RESET}"
    echo "1) SERVER (Accepts incoming SSH connections)"
    echo "2) CLIENT (Connects to the server)"
    while true; do
        read -p "Select [1/2]: " role_choice
        case $role_choice in
            1) role="server"; break ;;
            2) role="client"; break ;;
            *) echo -e "${RED}Invalid choice. Please enter 1 or 2.${RESET}" ;;
        esac
    done

    # Default values from auto-detection
    local s_user="${ENV_USER}"
    local s_host="${ENV_HOSTNAME}"
    local s_port="22"
    local s_ip="${ENV_TAILSCALE_IP}"
    
    local c_label="${ENV_HOSTNAME}-client"
    local c_user="${ENV_USER}"
    
    echo -e "\n${BOLD}--- Basic Configuration ---${RESET}"
    
    if [[ "$role" == "server" ]]; then
        ask_value "SSH Server Username" "$s_user" "WIZ_S_USER"
        ask_value "Server Hostname" "$s_host" "WIZ_S_HOST"
        ask_value "SSH Server Port" "$s_port" "WIZ_S_PORT"
        ask_value "Server Tailscale IP" "$s_ip" "WIZ_S_IP"
    else
        ask_value "Client Device Label" "$c_label" "WIZ_C_LABEL"
        ask_value "Client Username" "$c_user" "WIZ_C_USER"
        ask_value "Target Server Hostname" "" "WIZ_S_HOST"
        ask_value "Target Server Tailscale IP" "" "WIZ_S_IP"
        ask_value "Target Server Username" "" "WIZ_S_USER"
        ask_value "Target SSH Server Port" "$s_port" "WIZ_S_PORT"
    fi

    # Generate config.env
    local config_file="${PROJECT_ROOT}/config.env"
    
    echo -e "\n${BOLD}--- Summary ---${RESET}"
    if [[ "$role" == "server" ]]; then
        echo -e "Role:        ${CYAN}Server${RESET}"
        echo -e "User:        ${CYAN}${WIZ_S_USER}${RESET}"
        echo -e "Hostname:    ${CYAN}${WIZ_S_HOST}${RESET}"
        echo -e "Port:        ${CYAN}${WIZ_S_PORT}${RESET}"
        echo -e "Tailscale:   ${CYAN}${WIZ_S_IP:-Not set}${RESET}"
    else
        echo -e "Role:        ${CYAN}Client${RESET}"
        echo -e "Label:       ${CYAN}${WIZ_C_LABEL}${RESET}"
        echo -e "Local User:  ${CYAN}${WIZ_C_USER}${RESET}"
        echo -e "Server Host: ${CYAN}${WIZ_S_HOST}${RESET}"
        echo -e "Server User: ${CYAN}${WIZ_S_USER}${RESET}"
        echo -e "Server IP:   ${CYAN}${WIZ_S_IP:-Not set}${RESET}"
    fi
    
    echo ""
    if confirm "Save these settings to config.env?"; then
        cp "${PROJECT_ROOT}/config.env.example" "$config_file"
        
        # Replace values in config.env
        if [[ "$role" == "server" ]]; then
            sed -i "s/^SSH_SERVER_USER=.*/SSH_SERVER_USER=\"${WIZ_S_USER}\"/" "$config_file"
            sed -i "s/^SSH_SERVER_HOSTNAME=.*/SSH_SERVER_HOSTNAME=\"${WIZ_S_HOST}\"/" "$config_file"
            sed -i "s/^SSH_SERVER_PORT=.*/SSH_SERVER_PORT=\"${WIZ_S_PORT}\"/" "$config_file"
            [[ -n "$WIZ_S_IP" ]] && sed -i "s/^SSH_SERVER_IP=.*/SSH_SERVER_IP=\"${WIZ_S_IP}\"/" "$config_file"
        else
            sed -i "s/^SSH_CLIENT_LABEL=.*/SSH_CLIENT_LABEL=\"${WIZ_C_LABEL}\"/" "$config_file"
            sed -i "s/^SSH_CLIENT_USER=.*/SSH_CLIENT_USER=\"${WIZ_C_USER}\"/" "$config_file"
            sed -i "s/^SSH_SERVER_HOSTNAME=.*/SSH_SERVER_HOSTNAME=\"${WIZ_S_HOST}\"/" "$config_file"
            sed -i "s/^SSH_SERVER_USER=.*/SSH_SERVER_USER=\"${WIZ_S_USER}\"/" "$config_file"
            sed -i "s/^SSH_SERVER_PORT=.*/SSH_SERVER_PORT=\"${WIZ_S_PORT}\"/" "$config_file"
            [[ -n "$WIZ_S_IP" ]] && sed -i "s/^SSH_SERVER_IP=.*/SSH_SERVER_IP=\"${WIZ_S_IP}\"/" "$config_file"
        fi
        
        log_success "Saved configuration to ${config_file}"
    else
        log_warn "Configuration not saved."
    fi
}

# Run main if executed directly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main
fi
