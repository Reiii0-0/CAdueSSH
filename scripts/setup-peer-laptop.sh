#!/usr/bin/env bash
# ============================================================
# CAdueSSH — Laptop Bidirectional Peer Setup
# Configures the laptop as:
#   1. Hardened host accepting ONLY short-lived CA-signed certs for a dedicated
#      low-privilege agent account (e.g. muse-agent), scoped by AuthorizedPrincipalsFile
#      and KRL revocation.
#   2. Operator client trusting the peer VM's CA-signed host certificate via scoped
#      @cert-authority (never wildcard '*').
# ============================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

# Load config.env if available (non-fatal so CLI flags work standalone)
if [[ -f "$PROJECT_DIR/config.env" ]]; then
    # shellcheck disable=SC1091
    source "$PROJECT_DIR/config.env"
fi

AGENT_USER="${PEER_AGENT_USER:-muse-agent}"
AGENT_PRINCIPAL="${PEER_AGENT_PRINCIPAL:-$AGENT_USER}"
VM_HOST="${PEER_VM_HOSTNAME:-muse-vm}"
VM_IP="${PEER_VM_IP:-}"
VM_USER="${PEER_VM_USER:-}"
VM_PORT="${PEER_VM_PORT:-2222}"
WORKSPACE_DIR="${PEER_WORKSPACE_DIR:-}"
WORKSPACE_MODE="${PEER_WORKSPACE_MODE:-ro}"
CA_DIR_LOCAL="${CADUESSH_CA_DIR:-$PROJECT_DIR/ca}"
DRY_RUN=0

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --agent-user USER       Restricted laptop account for VM -> Laptop access (default: muse-agent)
  --agent-principal NAME  Required SSH cert principal (default: same as --agent-user)
  --workspace DIR         Optional project directory shared with agent via ACL
  --workspace-mode ro|rw  ACL mode for --workspace (default: ro)
  --vm-host NAME          Peer VM HostKeyAlias (default: muse-vm)
  --vm-ip IP              Peer VM Tailscale IP (100.x.y.z)
  --vm-user USER          Username inside the peer VM
  --vm-port PORT          Unprivileged sshd port on the peer VM (default: 2222)
  --ca-dir DIR            Master CA directory on laptop (default: \$PROJECT_DIR/ca)
  --dry-run               Print planned actions without modifying system or ~/.ssh
  -h, --help              Show this help
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --agent-user) AGENT_USER="$2"; shift 2 ;;
        --agent-principal) AGENT_PRINCIPAL="$2"; shift 2 ;;
        --workspace) WORKSPACE_DIR="$2"; shift 2 ;;
        --workspace-mode) WORKSPACE_MODE="$2"; shift 2 ;;
        --vm-host) VM_HOST="$2"; shift 2 ;;
        --vm-ip) VM_IP="$2"; shift 2 ;;
        --vm-user) VM_USER="$2"; shift 2 ;;
        --vm-port) VM_PORT="$2"; shift 2 ;;
        --ca-dir) CA_DIR_LOCAL="$2"; shift 2 ;;
        --dry-run) DRY_RUN=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) log_error "Unknown option: $1"; usage; exit 1 ;;
    esac
done

if [[ "$WORKSPACE_MODE" != "ro" && "$WORKSPACE_MODE" != "rw" ]]; then
    log_error "--workspace-mode must be 'ro' or 'rw', got '$WORKSPACE_MODE'."
    exit 1
fi

run_cmd() {
    if [[ $DRY_RUN -eq 1 ]]; then
        echo "[DRY-RUN] $*"
    else
        "$@"
    fi
}

upsert_block() {
    local file="$1" begin_marker="$2" end_marker="$3" content="$4"
    touch "$file"
    local tmp
    tmp="$(mktemp)"
    awk -v b="$begin_marker" -v e="$end_marker" '
        $0 == b { skip=1; next }
        $0 == e { skip=0; next }
        !skip { print }
    ' "$file" > "$tmp"
    printf "\n%s\n" "$content" >> "$tmp"
    cat "$tmp" > "$file"
    rm -f "$tmp"
}

main() {
    log_step "Configuring Laptop Peer Mode (agent='$AGENT_USER', vm='$VM_HOST')"

    if [[ $DRY_RUN -eq 0 ]]; then
        require_root
    fi

    for req in "$CA_DIR_LOCAL/ca_host_key.pub" "$CA_DIR_LOCAL/ca_user_key.pub"; do
        if [[ ! -f "$req" ]]; then
            log_error "Missing $req. Run './setup.sh peer-ca init' (or scripts/peer-ca.sh init) first."
            exit 1
        fi
    done

    # 1. Dedicated low-privilege account for Muse VM -> Laptop
    log_step "Step 1: Restricted account '$AGENT_USER'"
    if id "$AGENT_USER" >/dev/null 2>&1; then
        log_info "User '$AGENT_USER' already exists."
    else
        run_cmd useradd -m -s /bin/bash -U "$AGENT_USER"
        run_cmd passwd -l "$AGENT_USER"
        log_success "Created locked-password user '$AGENT_USER' (no sudo/wheel membership)."
    fi

    # 2. Optional isolated workspace via bind mount (keeps owner HOME sealed 700)
    if [[ -n "$WORKSPACE_DIR" ]]; then
        log_step "Step 2: Setting up isolated workspace '$WORKSPACE_DIR' (mode: $WORKSPACE_MODE)"
        local ws_args=("init" "--workspace" "$WORKSPACE_DIR" "--agent-user" "$AGENT_USER" "--persist-fstab")
        [[ $DRY_RUN -eq 1 ]] && ws_args+=("--dry-run")
        "$SCRIPT_DIR/peer-workspace.sh" "${ws_args[@]}"
        if [[ "$WORKSPACE_MODE" == "ro" ]]; then
            log_info "Note: workspace itself is writable for exchanging files. Use 'caduessh workspace share --src <dir> --mode ro' for read-only project mounts."
        fi
    fi

    # 3. Deploy CA public key, KRL, principals, and Match User drop-in
    log_step "Step 3: Deploying sshd peer drop-in"
    local template="$CONFIGS_DIR/sshd_config.peer-laptop-match"
    if [[ ! -f "$template" ]]; then
        log_error "Template not found: $template"
        exit 1
    fi

    run_cmd mkdir -p /etc/ssh/ca /etc/ssh/auth_principals /etc/ssh/sshd_config.d
    run_cmd chmod 755 /etc/ssh/auth_principals
    run_cmd cp "$CA_DIR_LOCAL/ca_user_key.pub" /etc/ssh/ca_user_key.pub
    run_cmd chmod 644 /etc/ssh/ca_user_key.pub

    if [[ -f "$CA_DIR_LOCAL/revoked_keys" ]]; then
        run_cmd cp "$CA_DIR_LOCAL/revoked_keys" /etc/ssh/ca/revoked_keys
    else
        run_cmd ssh-keygen -k -f /etc/ssh/ca/revoked_keys
    fi
    run_cmd chmod 644 /etc/ssh/ca/revoked_keys

    if [[ $DRY_RUN -eq 1 ]]; then
        echo "[DRY-RUN] Write '$AGENT_PRINCIPAL' to /etc/ssh/auth_principals/$AGENT_USER"
        echo "[DRY-RUN] Render $template -> /etc/ssh/sshd_config.d/60-caduessh-peer.conf"
        echo "[DRY-RUN] Validate with: sshd -t"
    else
        printf "%s\n" "$AGENT_PRINCIPAL" > "/etc/ssh/auth_principals/${AGENT_USER}"
        chmod 644 "/etc/ssh/auth_principals/${AGENT_USER}"

        sed "s|{{PEER_AGENT_USER}}|${AGENT_USER}|g" "$template" \
            > /etc/ssh/sshd_config.d/60-caduessh-peer.conf
        chmod 644 /etc/ssh/sshd_config.d/60-caduessh-peer.conf

        # Ensure AllowUsers in main sshd_config includes the agent user if AllowUsers is active
        local allow_users_line
        allow_users_line="$(grep -E '^AllowUsers ' /etc/ssh/sshd_config || true)"
        if [[ -n "$allow_users_line" ]] && ! grep -qw "$AGENT_USER" <<< "$allow_users_line"; then
            safe_backup /etc/ssh/sshd_config
            sed -i -E "s|^(AllowUsers .*)|\1 ${AGENT_USER}|" /etc/ssh/sshd_config
            log_info "Added '$AGENT_USER' to AllowUsers in /etc/ssh/sshd_config"
        fi

        # Ensure /etc/ssh/sshd_config includes drop-in directory (sshd_config.hardened omits it)
        if ! grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' /etc/ssh/sshd_config; then
            safe_backup /etc/ssh/sshd_config
            # Append Include so Match User block in 60-caduessh-peer.conf takes effect without overriding top-level defaults
            printf "\n# CAdueSSH drop-in support\nInclude /etc/ssh/sshd_config.d/*.conf\n" >> /etc/ssh/sshd_config
            log_info "Added 'Include /etc/ssh/sshd_config.d/*.conf' to /etc/ssh/sshd_config"
        fi

        # Warn if host certificate is missing or signed by an older/different CA
        local expected_ca_fp current_host_ca_fp
        expected_ca_fp="$(ssh-keygen -lf "$CA_DIR_LOCAL/ca_host_key.pub" 2>/dev/null | awk '{print $2}' || echo "")"
        if [[ ! -f /etc/ssh/ssh_host_ed25519_key-cert.pub ]]; then
            log_warn "Missing /etc/ssh/ssh_host_ed25519_key-cert.pub! Re-sign /etc/ssh/ssh_host_ed25519_key.pub with $CA_DIR_LOCAL/ca_host_key."
        elif [[ -n "$expected_ca_fp" ]]; then
            current_host_ca_fp="$(ssh-keygen -L -f /etc/ssh/ssh_host_ed25519_key-cert.pub 2>/dev/null | awk '/Signing CA:/ {print $4}' || echo "")"
            if [[ -n "$current_host_ca_fp" && "$current_host_ca_fp" != "$expected_ca_fp" ]]; then
                log_warn "Host cert Signing CA ($current_host_ca_fp) does NOT match $CA_DIR_LOCAL/ca_host_key.pub ($expected_ca_fp)! Re-sign /etc/ssh/ssh_host_ed25519_key.pub."
            fi
        fi

        if ! sshd -t; then
            log_error "sshd configuration validation failed! Check /etc/ssh/sshd_config.d/60-caduessh-peer.conf"
            exit 1
        fi
        log_success "sshd configuration validated."
    fi

    # 4. Configure operator client trust (scoped @cert-authority + peer ssh config)
    log_step "Step 4: Configuring operator SSH client trust for '$VM_HOST'"
    local real_user real_home ssh_dir known_hosts ssh_config ca_host_pub cert_hosts
    real_user="$(get_real_user)"
    real_home="$(get_real_home)"
    ssh_dir="$real_home/.ssh"
    known_hosts="$ssh_dir/known_hosts"
    ssh_config="$ssh_dir/config"
    ca_host_pub="$(cat "$CA_DIR_LOCAL/ca_host_key.pub")"
    cert_hosts="$VM_HOST"
    [[ -n "$VM_IP" ]] && cert_hosts="${cert_hosts},${VM_IP}"

    if [[ $DRY_RUN -eq 1 ]]; then
        echo "[DRY-RUN] Add scoped '@cert-authority ${cert_hosts} <ca_host_key.pub>' to $known_hosts"
        if [[ -n "$VM_IP" && -n "$VM_USER" ]]; then
            echo "[DRY-RUN] Upsert Host ${VM_HOST} block (${VM_USER}@${VM_IP}:${VM_PORT}) in $ssh_config"
        else
            echo "[DRY-RUN] Skipping Host ${VM_HOST} block (pass --vm-ip and --vm-user to enable)"
        fi
    else
        mkdir -p "$ssh_dir"
        chmod 700 "$ssh_dir"
        touch "$known_hosts"
        chmod 600 "$known_hosts"

        # Remove previous scoped entry for this VM alias before adding fresh one
        local tmp_kh
        tmp_kh="$(mktemp)"
        grep -vE "^@cert-authority ${VM_HOST}(,| )" "$known_hosts" > "$tmp_kh" || true
        printf "@cert-authority %s %s\n" "$cert_hosts" "$ca_host_pub" >> "$tmp_kh"
        cat "$tmp_kh" > "$known_hosts"
        rm -f "$tmp_kh"
        chmod 600 "$known_hosts"

        if [[ -n "$VM_IP" && -n "$VM_USER" ]]; then
            local client_tpl="$CONFIGS_DIR/ssh_config.peer"
            local rendered
            rendered="$(sed \
                -e "s|{{PEER_ALIAS}}|${VM_HOST}|g" \
                -e "s|{{PEER_IP}}|${VM_IP}|g" \
                -e "s|{{PEER_USER}}|${VM_USER}|g" \
                -e "s|{{PEER_PORT}}|${VM_PORT}|g" \
                -e "s|{{PEER_PROXY_LINE}}||g" \
                -e "s|{{PEER_IDENTITY_FILE}}|~/.ssh/id_ed25519|g" \
                -e "s|{{PEER_CERT_FILE}}|~/.ssh/id_ed25519-cert.pub|g" \
                -e "s|{{PEER_KNOWN_HOSTS}}|~/.ssh/known_hosts|g" \
                "$client_tpl")"
            upsert_block "$ssh_config" "# BEGIN CADUESSH PEER ${VM_HOST}" "# END CADUESSH PEER ${VM_HOST}" "$rendered"
            chmod 600 "$ssh_config"
        fi
        chown -R "${real_user}:${real_user}" "$ssh_dir"
        log_success "Operator SSH trust configured for '$VM_HOST'."
    fi

    log_success "Laptop peer setup $([[ $DRY_RUN -eq 1 ]] && echo 'dry-run ' || true)complete."
    echo ""
    echo "Next steps:"
    echo "  1. Export public-only CA bundle:  ./scripts/peer-ca.sh export-pub --out-dir ./ca/export-pub"
    echo "  2. Copy ONLY ca/export-pub/* to the Muse VM and run setup-peer-vm.sh install-trust."
    echo "  3. Sign the VM host key:         ./setup.sh sign-host --pubkey <vm-host.pub> --hostname $VM_HOST --ip <vm-tailscale-ip>"
    echo "  4. Approve Laptop -> VM session: ./setup.sh approve --role operator --pubkey ~/.ssh/id_ed25519.pub --principal <vm-user>"
    echo "  5. Approve VM -> Laptop session: ./setup.sh approve --role agent --pubkey <vm-user.pub> --principal $AGENT_PRINCIPAL --source-ip <vm-tailscale-ip> --ttl 2h"
    if [[ $DRY_RUN -eq 0 ]]; then
        echo "  6. Reload sshd when ready:       sudo systemctl reload $(get_ssh_service_name)"
    fi
}

main
