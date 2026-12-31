#!/usr/bin/env bash
# ============================================================
# CAdueSSH — Persistent User-Space Peer Setup (for Ephemeral VMs)
# Designed for systemd-nspawn / managed VMs where ONLY $HOME persists.
# Never requires root; never stores any CA private key.
# ============================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

DEFAULT_PERSIST_DIR="${CADUESSH_PERSIST_DIR:-$HOME/.caduessh}"

usage() {
    cat <<EOF
Usage: $(basename "$0") <subcommand> [options]

Subcommands:
  init          --vm-host NAME --vm-user USER --laptop-host NAME --laptop-ip IP
                [--laptop-user USER] [--vm-port 2222] [--listen IP] [--persist-dir DIR]
                Initialize persistent \$HOME/.caduessh/ keys, sshd_config, and start helper.

  install-trust --ca-host-pub FILE --ca-user-pub FILE [--revoked-keys FILE]
                [--persist-dir DIR] [--known-hosts FILE] [--ssh-config FILE]
                Install public-only CA bundle (rejects private keys!) and scoped @cert-authority.

  install-cert  --type <host|user> --cert FILE [--persist-dir DIR]
                Validate and install CA-signed host or short-lived user certificate.

  start         [--persist-dir DIR] [--listen IP]
                Start persistent unprivileged sshd (re-runnable after VM rebuild).

  stop          [--persist-dir DIR]
                Stop persistent user-space sshd.

  status        [--persist-dir DIR]
                Show sshd status, Tailscale IP, and certificate validity windows.

  csr           [--persist-dir DIR]
                Print VM host & client public keys to send to the laptop for signing.
EOF
}

upsert_block() {
    local file="$1" begin_marker="$2" end_marker="$3" content="$4"
    mkdir -p "$(dirname "$file")"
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

find_sshd_bin() {
    if command -v sshd >/dev/null 2>&1; then
        command -v sshd
    elif [[ -x /usr/sbin/sshd ]]; then
        echo /usr/sbin/sshd
    else
        echo ""
    fi
}

render_sshd_config() {
    local persist_dir="$1" vm_user="$2" vm_port="$3" listen_ip="$4"
    local template="$CONFIGS_DIR/sshd_config.peer-vm"
    local host_cert="$persist_dir/sshd/ssh_host_ed25519_key-cert.pub"
    local host_cert_line="# HostCertificate will be enabled after install-cert --type host"
    if [[ -f "$host_cert" ]]; then
        host_cert_line="HostCertificate ${host_cert}"
    fi

    sed \
        -e "s|{{PEER_PERSIST_DIR}}|${persist_dir}|g" \
        -e "s|{{PEER_VM_USER}}|${vm_user}|g" \
        -e "s|{{PEER_VM_PORT}}|${vm_port}|g" \
        -e "s|{{PEER_VM_LISTEN}}|${listen_ip}|g" \
        -e "s|{{HOST_CERT_LINE}}|${host_cert_line}|g" \
        "$template" > "$persist_dir/sshd/sshd_config"
    chmod 600 "$persist_dir/sshd/sshd_config"
}

cmd_init() {
    local persist_dir="$DEFAULT_PERSIST_DIR"
    local vm_host="" vm_user vm_port="2222" listen_ip=""
    vm_user="$(whoami)"
    local laptop_host="" laptop_ip="" laptop_user="" laptop_port="22" agent_user="muse-agent"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --persist-dir) persist_dir="$2"; shift 2 ;;
            --vm-host) vm_host="$2"; shift 2 ;;
            --vm-user) vm_user="$2"; shift 2 ;;
            --vm-port) vm_port="$2"; shift 2 ;;
            --listen) listen_ip="$2"; shift 2 ;;
            --laptop-host) laptop_host="$2"; shift 2 ;;
            --laptop-ip) laptop_ip="$2"; shift 2 ;;
            --laptop-user) laptop_user="$2"; shift 2 ;;
            --laptop-port) laptop_port="$2"; shift 2 ;;
            --agent-user) agent_user="$2"; shift 2 ;;
            *) log_error "Unknown option for init: $1"; exit 1 ;;
        esac
    done

    if [[ -z "$vm_host" || -z "$laptop_host" || -z "$laptop_ip" ]]; then
        log_error "init requires --vm-host, --laptop-host, and --laptop-ip."
        exit 1
    fi
    if [[ -z "$laptop_user" ]]; then
        log_error "init requires --laptop-user (allowed operator cert principal)."
        exit 1
    fi
    if [[ "$vm_user" == "root" ]]; then
        log_warn "PEER_VM_USER is 'root', while sshd_config.peer-vm sets 'PermitRootLogin no'. Outbound VM -> Laptop works, but inbound Laptop -> VM will reject root login."
    fi
    if [[ "$vm_port" -lt 1024 ]]; then
        log_warn "Port $vm_port < 1024 usually requires root; use 2222 for unprivileged sshd."
    fi

    if [[ -z "$listen_ip" ]]; then
        if command -v tailscale >/dev/null 2>&1; then
            listen_ip="$(tailscale ip -4 2>/dev/null || tailscale ip 2>/dev/null | head -n1 || true)"
        fi
        listen_ip="${listen_ip:-127.0.0.1}"
    fi

    log_step "Initializing persistent VM peer state in $persist_dir"
    mkdir -p "$persist_dir"/{ca,sshd,client}
    chmod 700 "$persist_dir" "$persist_dir/ca" "$persist_dir/sshd" "$persist_dir/client"

    cat > "$persist_dir/peer.env" <<EOF
PEER_VM_HOSTNAME="${vm_host}"
PEER_VM_USER="${vm_user}"
PEER_VM_PORT="${vm_port}"
PEER_VM_LISTEN="${listen_ip}"
LAPTOP_HOSTNAME="${laptop_host}"
LAPTOP_IP="${laptop_ip}"
LAPTOP_PORT="${laptop_port}"
LAPTOP_OPERATOR_PRINCIPAL="${laptop_user}"
LAPTOP_AGENT_USER="${agent_user}"
EOF
    chmod 600 "$persist_dir/peer.env"

    if [[ ! -f "$persist_dir/sshd/ssh_host_ed25519_key" ]]; then
        ssh-keygen -t ed25519 -f "$persist_dir/sshd/ssh_host_ed25519_key" -N "" -C "${vm_host}-host" -q
        chmod 600 "$persist_dir/sshd/ssh_host_ed25519_key"
        chmod 644 "$persist_dir/sshd/ssh_host_ed25519_key.pub"
        log_success "Generated persistent host key."
    else
        log_info "Persistent host key already exists; keeping it."
    fi

    if [[ ! -f "$persist_dir/client/id_ed25519" ]]; then
        ssh-keygen -t ed25519 -f "$persist_dir/client/id_ed25519" -N "" -C "${vm_host}-agent" -q
        chmod 600 "$persist_dir/client/id_ed25519"
        chmod 644 "$persist_dir/client/id_ed25519.pub"
        log_success "Generated persistent VM client key."
    else
        log_info "Persistent VM client key already exists; keeping it."
    fi

    printf "%s\n" "$laptop_user" > "$persist_dir/sshd/auth_principals"
    chmod 600 "$persist_dir/sshd/auth_principals"

    if [[ ! -f "$persist_dir/sshd/revoked_keys" ]]; then
        ssh-keygen -k -f "$persist_dir/sshd/revoked_keys" >/dev/null
        chmod 600 "$persist_dir/sshd/revoked_keys"
    fi

    render_sshd_config "$persist_dir" "$vm_user" "$vm_port" "$listen_ip"

    cat > "$persist_dir/start-sshd.sh" <<EOF
#!/usr/bin/env bash
exec "${SCRIPT_DIR}/setup-peer-vm.sh" start --persist-dir "${persist_dir}" "\$@"
EOF
    chmod 700 "$persist_dir/start-sshd.sh"

    log_success "Persistent VM peer initialized at $persist_dir"
    cmd_csr --persist-dir "$persist_dir"
}

cmd_install_trust() {
    local persist_dir="$DEFAULT_PERSIST_DIR"
    local ca_host_pub="" ca_user_pub="" revoked_keys="" proxy_cmd=""
    local known_hosts="" ssh_config="$HOME/.ssh/config"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --persist-dir) persist_dir="$2"; shift 2 ;;
            --ca-host-pub) ca_host_pub="$2"; shift 2 ;;
            --ca-user-pub) ca_user_pub="$2"; shift 2 ;;
            --revoked-keys) revoked_keys="$2"; shift 2 ;;
            --proxy-command) proxy_cmd="$2"; shift 2 ;;
            --known-hosts) known_hosts="$2"; shift 2 ;;
            --ssh-config) ssh_config="$2"; shift 2 ;;
            *) log_error "Unknown option for install-trust: $1"; exit 1 ;;
        esac
    done

    if [[ -z "$ca_host_pub" || -z "$ca_user_pub" ]]; then
        log_error "install-trust requires --ca-host-pub and --ca-user-pub."
        exit 1
    fi
    if [[ ! -f "$persist_dir/peer.env" ]]; then
        log_error "Missing $persist_dir/peer.env. Run 'init' first."
        exit 1
    fi
    # shellcheck disable=SC1091
    source "$persist_dir/peer.env"

    # Refuse private keys unconditionally!
    for f in "$ca_host_pub" "$ca_user_pub"; do
        if [[ ! -f "$f" ]]; then
            log_error "File not found: $f"
            exit 1
        fi
        if grep -q "PRIVATE KEY" "$f"; then
            log_error "REFUSING to install private key '$f' on peer VM! Only *.pub files belong here."
            exit 1
        fi
    done

    cp "$ca_host_pub" "$persist_dir/ca/ca_host_key.pub"
    cp "$ca_user_pub" "$persist_dir/ca/ca_user_key.pub"
    chmod 644 "$persist_dir/ca/ca_host_key.pub" "$persist_dir/ca/ca_user_key.pub"

    if [[ -n "$revoked_keys" && -f "$revoked_keys" ]]; then
        cp "$revoked_keys" "$persist_dir/sshd/revoked_keys"
        chmod 600 "$persist_dir/sshd/revoked_keys"
    fi

    if [[ -z "$known_hosts" ]]; then
        known_hosts="$persist_dir/known_hosts"
    fi
    mkdir -p "$(dirname "$known_hosts")"
    touch "$known_hosts"
    chmod 600 "$known_hosts"

    local tmp_kh
    tmp_kh="$(mktemp)"
    grep -vE "^@cert-authority ${LAPTOP_HOSTNAME}(,| )" "$known_hosts" > "$tmp_kh" || true
    printf "@cert-authority %s,%s %s\n" "$LAPTOP_HOSTNAME" "$LAPTOP_IP" "$(cat "$persist_dir/ca/ca_host_key.pub")" >> "$tmp_kh"
    cat "$tmp_kh" > "$known_hosts"
    rm -f "$tmp_kh"
    chmod 600 "$known_hosts"

    local proxy_line=""
    if [[ -n "$proxy_cmd" ]]; then
        proxy_line="    ProxyCommand ${proxy_cmd}"
    fi
    local client_tpl="$CONFIGS_DIR/ssh_config.peer"
    local rendered
    rendered="$(sed \
        -e "s|{{PEER_ALIAS}}|${LAPTOP_HOSTNAME}|g" \
        -e "s|{{PEER_IP}}|${LAPTOP_IP}|g" \
        -e "s|{{PEER_USER}}|${LAPTOP_AGENT_USER}|g" \
        -e "s|{{PEER_PORT}}|${LAPTOP_PORT}|g" \
        -e "s|{{PEER_PROXY_LINE}}|${proxy_line}|g" \
        -e "s|{{PEER_IDENTITY_FILE}}|${persist_dir}/client/id_ed25519|g" \
        -e "s|{{PEER_CERT_FILE}}|${persist_dir}/client/id_ed25519-cert.pub|g" \
        -e "s|{{PEER_KNOWN_HOSTS}}|${known_hosts}|g" \
        "$client_tpl")"
    upsert_block "$ssh_config" "# BEGIN CADUESSH PEER ${LAPTOP_HOSTNAME}" "# END CADUESSH PEER ${LAPTOP_HOSTNAME}" "$rendered"
    chmod 600 "$ssh_config"

    log_success "Installed public CA trust & scoped @cert-authority for ${LAPTOP_HOSTNAME} (${LAPTOP_IP})."
}

cmd_install_cert() {
    local persist_dir="$DEFAULT_PERSIST_DIR"
    local ctype="" cert_file=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --persist-dir) persist_dir="$2"; shift 2 ;;
            --type) ctype="$2"; shift 2 ;;
            --cert) cert_file="$2"; shift 2 ;;
            *) log_error "Unknown option for install-cert: $1"; exit 1 ;;
        esac
    done

    if [[ "$ctype" != "host" && "$ctype" != "user" ]]; then
        log_error "install-cert requires --type host or --type user."
        exit 1
    fi
    if [[ -z "$cert_file" || ! -f "$cert_file" ]]; then
        log_error "Certificate file not found: $cert_file"
        exit 1
    fi
    if ! ssh-keygen -L -f "$cert_file" >/dev/null 2>&1; then
        log_error "Invalid OpenSSH certificate: $cert_file"
        exit 1
    fi
    # shellcheck disable=SC1091
    source "$persist_dir/peer.env"

    if [[ "$ctype" == "host" ]]; then
        cp "$cert_file" "$persist_dir/sshd/ssh_host_ed25519_key-cert.pub"
        chmod 644 "$persist_dir/sshd/ssh_host_ed25519_key-cert.pub"
        render_sshd_config "$persist_dir" "$PEER_VM_USER" "$PEER_VM_PORT" "$PEER_VM_LISTEN"
        log_success "Installed VM host certificate and enabled HostCertificate in sshd_config."
    else
        cp "$cert_file" "$persist_dir/client/id_ed25519-cert.pub"
        chmod 644 "$persist_dir/client/id_ed25519-cert.pub"
        log_success "Installed short-lived VM user certificate."
    fi
}

cmd_start() {
    local persist_dir="$DEFAULT_PERSIST_DIR"
    local listen_override=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --persist-dir) persist_dir="$2"; shift 2 ;;
            --listen) listen_override="$2"; shift 2 ;;
            *) log_error "Unknown option for start: $1"; exit 1 ;;
        esac
    done

    if [[ ! -f "$persist_dir/peer.env" ]]; then
        log_error "Missing $persist_dir/peer.env. Run 'init' first."
        exit 1
    fi
    # shellcheck disable=SC1091
    source "$persist_dir/peer.env"

    local sshd_bin
    sshd_bin="$(find_sshd_bin)"
    if [[ -z "$sshd_bin" ]]; then
        log_error "sshd binary not found. Install openssh-server (or provide sshd in PATH)."
        exit 1
    fi
    if [[ ! -f "$persist_dir/ca/ca_user_key.pub" ]]; then
        log_error "Missing ca_user_key.pub in $persist_dir/ca/. Run 'install-trust' first."
        exit 1
    fi
    if [[ ! -f "$persist_dir/sshd/ssh_host_ed25519_key-cert.pub" ]]; then
        log_error "Missing signed host certificate in $persist_dir/sshd/. Run 'install-cert --type host' first."
        exit 1
    fi

    local listen_ip="${listen_override:-$PEER_VM_LISTEN}"
    if [[ -z "$listen_override" ]] && command -v tailscale >/dev/null 2>&1; then
        local ts_ip
        ts_ip="$(tailscale ip -4 2>/dev/null || tailscale ip 2>/dev/null | head -n1 || true)"
        [[ -n "$ts_ip" ]] && listen_ip="$ts_ip"
    fi
    if [[ "$listen_ip" == "0.0.0.0" || "$listen_ip" == "::" ]]; then
        log_error "Refusing wildcard ListenAddress ($listen_ip). Bind to Tailscale IP or 127.0.0.1."
        exit 1
    fi

    render_sshd_config "$persist_dir" "$PEER_VM_USER" "$PEER_VM_PORT" "$listen_ip"

    local conf="$persist_dir/sshd/sshd_config"
    if ! "$sshd_bin" -t -f "$conf"; then
        log_error "sshd config validation failed for $conf"
        exit 1
    fi

    local pid_file="$persist_dir/sshd/sshd.pid"
    if [[ -f "$pid_file" ]] && kill -0 "$(cat "$pid_file")" 2>/dev/null; then
        log_info "Peer sshd already running (PID $(cat "$pid_file"))."
        return 0
    fi

    "$sshd_bin" -f "$conf"
    log_success "Started unprivileged peer sshd on ${listen_ip}:${PEER_VM_PORT}"
}

cmd_stop() {
    local persist_dir="$DEFAULT_PERSIST_DIR"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --persist-dir) persist_dir="$2"; shift 2 ;;
            *) log_error "Unknown option for stop: $1"; exit 1 ;;
        esac
    done

    local pid_file="$persist_dir/sshd/sshd.pid"
    if [[ -f "$pid_file" ]]; then
        local pid
        pid="$(cat "$pid_file")"
        if kill -0 "$pid" 2>/dev/null; then
            kill "$pid"
            rm -f "$pid_file"
            log_success "Stopped peer sshd (PID $pid)."
            return 0
        fi
        rm -f "$pid_file"
    fi
    log_info "Peer sshd is not running."
}

cmd_status() {
    local persist_dir="$DEFAULT_PERSIST_DIR"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --persist-dir) persist_dir="$2"; shift 2 ;;
            *) log_error "Unknown option for status: $1"; exit 1 ;;
        esac
    done

    log_step "CAdueSSH Peer VM Status ($persist_dir)"
    local pid_file="$persist_dir/sshd/sshd.pid"
    if [[ -f "$pid_file" ]] && kill -0 "$(cat "$pid_file")" 2>/dev/null; then
        log_success "sshd: running (PID $(cat "$pid_file"))"
    else
        log_warn "sshd: not running (run '$persist_dir/start-sshd.sh' after VM rebuild)"
    fi

    if command -v tailscale >/dev/null 2>&1; then
        log_info "Tailscale IP: $(tailscale ip -4 2>/dev/null || tailscale ip 2>/dev/null | head -n1 || echo 'disconnected')"
    fi

    for cert in "$persist_dir/sshd/ssh_host_ed25519_key-cert.pub" "$persist_dir/client/id_ed25519-cert.pub"; do
        if [[ -f "$cert" ]]; then
            echo "--- $(basename "$cert") ---"
            ssh-keygen -L -f "$cert" | grep -E "Type:|Key ID:|Valid:|Principals:" || true
        else
            log_warn "Missing cert: $cert"
        fi
    done
}

cmd_csr() {
    local persist_dir="$DEFAULT_PERSIST_DIR"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --persist-dir) persist_dir="$2"; shift 2 ;;
            *) log_error "Unknown option for csr: $1"; exit 1 ;;
        esac
    done

    echo ""
    echo "=== Send these PUBLIC keys to your laptop for signing (safe to share) ==="
    echo "# 1. VM Host Public Key ($persist_dir/sshd/ssh_host_ed25519_key.pub):"
    cat "$persist_dir/sshd/ssh_host_ed25519_key.pub"
    echo ""
    echo "# 2. VM Agent User Public Key ($persist_dir/client/id_ed25519.pub):"
    cat "$persist_dir/client/id_ed25519.pub"
    echo "========================================================================="
}

main() {
    if [[ $# -lt 1 ]]; then
        usage
        exit 1
    fi
    local subcmd="$1"
    shift
    case "$subcmd" in
        init) cmd_init "$@" ;;
        install-trust) cmd_install_trust "$@" ;;
        install-cert) cmd_install_cert "$@" ;;
        start) cmd_start "$@" ;;
        stop) cmd_stop "$@" ;;
        status) cmd_status "$@" ;;
        csr) cmd_csr "$@" ;;
        -h|--help|help) usage ;;
        *) log_error "Unknown subcommand: $subcmd"; usage; exit 1 ;;
    esac
}

main "$@"
