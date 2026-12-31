#!/usr/bin/env bash
# ============================================================
# CAdueSSH — Bidirectional Session Terminator (end-session)
# Stops an active session cleanly across BOTH sides when the host
# (laptop) declares the session ended:
#   1. Revokes cert serial(s) / public key in the Master CA KRL
#   2. Deploys updated KRL to /etc/ssh/ca/revoked_keys (when root)
#   3. Terminates active VM -> Laptop sessions for the restricted agent user
#   4. Syncs KRL to the peer VM and stops its unprivileged sshd (if reachable)
# ============================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

if [[ -f "$PROJECT_DIR/config.env" ]]; then
    # shellcheck disable=SC1091
    source "$PROJECT_DIR/config.env"
fi

CA_DIR_LOCAL="${CADUESSH_CA_DIR:-$PROJECT_DIR/ca}"
AGENT_USER="${PEER_AGENT_USER:-muse-agent}"
VM_HOST="${PEER_VM_HOSTNAME:-muse-vm}"
VM_PERSIST_DIR="\$HOME/.caduessh"
SERIALS=()
PUBKEYS=()
DEPLOY_SYSTEM=0
STOP_VM_SSHD=1
SKIP_VM=0
SKIP_KILL=0
DRY_RUN=0
SSH_EXTRA_OPTS=()

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --serial NUM           Revoke certificate serial (repeatable)
  --pubkey FILE          Revoke peer public key file (repeatable)
  --agent-user USER      Restricted laptop user whose sessions will be terminated (default: muse-agent)
  --vm-host ALIAS        SSH host alias for the peer VM (default: muse-vm)
  --vm-persist-dir DIR   Remote persistent directory on the VM (default: \$HOME/.caduessh)
  --vm-ssh-opt OPT       Extra ssh option passed when contacting VM (repeatable, e.g. "-o Port=2222")
  --ca-dir DIR           Master CA directory (default: \$PROJECT_DIR/ca)
  --deploy-system        Copy updated KRL to /etc/ssh/ca/revoked_keys (requires root)
  --keep-vm-sshd         Sync updated KRL to VM without stopping its user-space sshd
  --skip-vm              Only terminate & revoke on the laptop side
  --skip-kill            Only revoke KRL (do not kill active OS user sessions)
  --dry-run              Show planned actions without executing changes
  -h, --help             Show this help
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --serial) SERIALS+=("$2"); shift 2 ;;
        --pubkey) PUBKEYS+=("$2"); shift 2 ;;
        --agent-user) AGENT_USER="$2"; shift 2 ;;
        --vm-host) VM_HOST="$2"; shift 2 ;;
        --vm-persist-dir) VM_PERSIST_DIR="$2"; shift 2 ;;
        --vm-ssh-opt) SSH_EXTRA_OPTS+=("$2"); shift 2 ;;
        --ca-dir) CA_DIR_LOCAL="$2"; shift 2 ;;
        --deploy-system) DEPLOY_SYSTEM=1; shift ;;
        --keep-vm-sshd) STOP_VM_SSHD=0; shift ;;
        --skip-vm) SKIP_VM=1; shift ;;
        --skip-kill) SKIP_KILL=1; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) log_error "Unknown option: $1"; usage; exit 1 ;;
    esac
done

for s in "${SERIALS[@]}"; do
    if [[ ! "$s" =~ ^[0-9]+$ ]]; then
        log_error "Serial must be numeric, got: '$s'"
        exit 1
    fi
done

log_session_event() {
    local status="$1" note="$2"
    mkdir -p "$CA_DIR_LOCAL"
    chmod 700 "$CA_DIR_LOCAL"
    local log_file="$CA_DIR_LOCAL/sessions.log"
    if [[ ! -f "$log_file" ]]; then
        printf "timestamp\tserials\tagent_user\tvm_host\tstatus\tnote\n" > "$log_file"
        chmod 600 "$log_file"
    fi
    local serial_str="none"
    [[ ${#SERIALS[@]} -gt 0 ]] && serial_str="$(IFS=,; echo "${SERIALS[*]}")"
    printf "%s\t%s\t%s\t%s\t%s\t%s\n" \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$serial_str" "$AGENT_USER" "${VM_HOST:-none}" "$status" "$note" \
        >> "$log_file"
}

main() {
    log_step "Ending bidirectional peer session"

    local laptop_status="ok"
    local vm_status="skipped"
    local notes=()

    # 1. Revoke serials & pubkeys in Master CA KRL
    if [[ ${#SERIALS[@]} -eq 0 && ${#PUBKEYS[@]} -eq 0 ]]; then
        log_warn "No --serial or --pubkey provided; active sessions will be terminated without updating KRL."
        notes+=("no_krl_revocation")
    else
        for s in "${SERIALS[@]}"; do
            if [[ $DRY_RUN -eq 1 ]]; then
                echo "[DRY-RUN] $SCRIPT_DIR/peer-ca.sh revoke --ca-dir $CA_DIR_LOCAL --serial $s"
            else
                "$SCRIPT_DIR/peer-ca.sh" revoke --ca-dir "$CA_DIR_LOCAL" --serial "$s"
            fi
        done
        for pk in "${PUBKEYS[@]}"; do
            if [[ $DRY_RUN -eq 1 ]]; then
                echo "[DRY-RUN] $SCRIPT_DIR/peer-ca.sh revoke --ca-dir $CA_DIR_LOCAL --pubkey $pk"
            else
                "$SCRIPT_DIR/peer-ca.sh" revoke --ca-dir "$CA_DIR_LOCAL" --pubkey "$pk"
            fi
        done
        notes+=("krl_updated")
    fi

    # 2. Deploy KRL to system sshd directory when requested or running as root
    if [[ $DEPLOY_SYSTEM -eq 1 || $EUID -eq 0 ]]; then
        if [[ -f "$CA_DIR_LOCAL/revoked_keys" || $DRY_RUN -eq 1 ]]; then
            if [[ $DRY_RUN -eq 1 ]]; then
                echo "[DRY-RUN] cp $CA_DIR_LOCAL/revoked_keys /etc/ssh/ca/revoked_keys && chmod 644 /etc/ssh/ca/revoked_keys"
            elif [[ $EUID -eq 0 ]]; then
                mkdir -p /etc/ssh/ca
                cp "$CA_DIR_LOCAL/revoked_keys" /etc/ssh/ca/revoked_keys
                chmod 644 /etc/ssh/ca/revoked_keys
                log_success "Deployed updated KRL to /etc/ssh/ca/revoked_keys"
            else
                log_warn "Not running as root; skipped copying KRL to /etc/ssh/ca/revoked_keys (re-run with sudo)."
                laptop_status="partial"
                notes+=("system_krl_needs_root")
            fi
        fi
    fi

    # 3. Terminate active VM -> Laptop sessions for restricted agent user
    if [[ $SKIP_KILL -eq 1 ]]; then
        log_info "Skipping local session termination (--skip-kill)."
        notes+=("local_kill_skipped")
    elif [[ $DRY_RUN -eq 1 ]]; then
        echo "[DRY-RUN] Terminate active sessions for user '$AGENT_USER' (loginctl terminate-user / pkill -TERM & -KILL)"
    elif ! id "$AGENT_USER" >/dev/null 2>&1; then
        log_info "Restricted user '$AGENT_USER' does not exist locally yet; nothing to kill."
        notes+=("agent_user_absent")
    elif [[ $EUID -ne 0 ]]; then
        log_warn "Not running as root; cannot terminate processes owned by '$AGENT_USER'. Run with sudo to kill active sessions."
        laptop_status="partial"
        notes+=("local_kill_needs_root")
    else
        log_step "Terminating active sessions for '$AGENT_USER' on laptop"
        if command -v loginctl >/dev/null 2>&1; then
            loginctl terminate-user "$AGENT_USER" 2>/dev/null || true
        fi
        pkill -TERM -u "$AGENT_USER" 2>/dev/null || true
        sleep 1
        pkill -KILL -u "$AGENT_USER" 2>/dev/null || true
        log_success "All active laptop sessions for '$AGENT_USER' terminated."
        notes+=("local_sessions_killed")
    fi

    # 4. Sync updated KRL to peer VM and stop its user-space sshd (if reachable)
    if [[ $SKIP_VM -eq 1 || -z "$VM_HOST" ]]; then
        log_info "Skipping peer VM shutdown (--skip-vm or empty VM host)."
    elif [[ $DRY_RUN -eq 1 ]]; then
        if [[ -f "$CA_DIR_LOCAL/revoked_keys" ]]; then
            echo "[DRY-RUN] Sync $CA_DIR_LOCAL/revoked_keys -> ${VM_HOST}:${VM_PERSIST_DIR}/sshd/revoked_keys"
        fi
        if [[ $STOP_VM_SSHD -eq 1 ]]; then
            echo "[DRY-RUN] Stop peer sshd on ${VM_HOST} via PID file ${VM_PERSIST_DIR}/sshd/sshd.pid"
        fi
        vm_status="dry-run"
    else
        log_step "Contacting peer VM '${VM_HOST}' to sync KRL & close VM side"
        local -a ssh_cmd=(ssh -o BatchMode=yes -o ConnectTimeout=5 "${SSH_EXTRA_OPTS[@]}" "$VM_HOST")
        local remote_synced=0

        if [[ -f "$CA_DIR_LOCAL/revoked_keys" ]]; then
            local remote_sync_cmd="mkdir -p \"${VM_PERSIST_DIR}/sshd\" && cat > \"${VM_PERSIST_DIR}/sshd/revoked_keys\" && chmod 600 \"${VM_PERSIST_DIR}/sshd/revoked_keys\""
            # Escape single quotes for sh -c so it works on fish/zsh/bash alike
            remote_sync_cmd="${remote_sync_cmd//\'/\'\\\'\'}"
            if "${ssh_cmd[@]}" "sh -c '${remote_sync_cmd}'" < "$CA_DIR_LOCAL/revoked_keys" 2>/dev/null; then
                log_success "Synced updated KRL to ${VM_HOST}."
                remote_synced=1
                notes+=("vm_krl_synced")
            else
                log_warn "Could not reach ${VM_HOST} to sync KRL (VM may be offline or operator cert already expired)."
                vm_status="unreachable"
                notes+=("vm_unreachable")
            fi
        fi

        if [[ $STOP_VM_SSHD -eq 1 && ( $remote_synced -eq 1 || ! -f "$CA_DIR_LOCAL/revoked_keys" ) ]]; then
            local remote_stop_cmd="pidf=\"${VM_PERSIST_DIR}/sshd/sshd.pid\"; if [ -f \"\$pidf\" ]; then pid=\$(cat \"\$pidf\"); rm -f \"\$pidf\"; kill \"\$pid\" 2>/dev/null || true; echo STOPPED; else echo ALREADY_STOPPED; fi"
            remote_stop_cmd="${remote_stop_cmd//\'/\'\\\'\'}"
            local stop_out
            if stop_out="$("${ssh_cmd[@]}" "sh -c '${remote_stop_cmd}'" 2>&1)"; then
                log_success "Peer VM sshd stopped on ${VM_HOST} (${stop_out})."
                vm_status="stopped"
                notes+=("vm_sshd_stopped")
            else
                log_warn "Failed to stop peer sshd on ${VM_HOST}: ${stop_out}"
                vm_status="unreachable"
                notes+=("vm_stop_failed")
            fi
        elif [[ $remote_synced -eq 1 ]]; then
            vm_status="krl_synced"
        fi
    fi

    local final_status="ended"
    if [[ "$laptop_status" == "partial" || "$vm_status" == "unreachable" ]]; then
        final_status="partial"
    fi
    if [[ $DRY_RUN -eq 0 ]]; then
        local note_str
        note_str="$(IFS=,; echo "${notes[*]}")"
        log_session_event "$final_status" "$note_str"
    fi

    echo ""
    log_success "Session termination summary: laptop=${laptop_status} | vm=${vm_status}"
    if [[ "$final_status" == "partial" ]]; then
        log_warn "Some actions could not complete automatically. Check warnings above."
    fi
}

main
