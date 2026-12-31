#!/usr/bin/env bash
# ============================================================
# CAdueSSH — Peer CA & Short-Lived Certificate Manager
# Master CA stays on the laptop; never copy CA private keys to peer VMs.
# ============================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

DEFAULT_CA_DIR="${CADUESSH_CA_DIR:-$PROJECT_DIR/ca}"

usage() {
    cat <<EOF
Usage: $(basename "$0") <subcommand> [options]

Subcommands:
  init        [--ca-dir DIR] [--no-passphrase]
              Initialize CA host & user keys, serial counter, log, and empty KRL.

  sign-host   --pubkey FILE --hostname NAME --ip IP [--ttl 90d] [--out FILE] [--ca-dir DIR]
              Sign a peer's Ed25519 host public key (anti-MITM).

  approve     --role <agent|operator> --pubkey FILE --principal USER
              [--ttl 2h|8h] [--source-ip IP[/CIDR]] [--force-command CMD]
              [--no-pty] [--out FILE] [--ca-dir DIR]
              Mint a short-lived, least-privilege user certificate (Factor 2 approval).

  revoke      (--pubkey FILE | --serial NUM) [--ca-dir DIR] [--deploy-system]
              Revoke a peer key or certificate serial via OpenSSH KRL.

  list        [--ca-dir DIR]
              Display issued certificate audit log.

  inspect     <cert-file>
              Inspect an OpenSSH certificate.

  export-pub  [--ca-dir DIR] [--out-dir DIR]
              Export public-only CA files (ca_host_key.pub, ca_user_key.pub, revoked_keys).
EOF
}

validate_ttl() {
    local ttl="$1"
    # Strip optional leading '+'
    ttl="${ttl#+}"
    if [[ ! "$ttl" =~ ^[0-9]+[smhdw]$ ]]; then
        log_error "Invalid TTL '$1'. Use format like 30m, 2h, 1d, 90d, 52w."
        exit 1
    fi
    echo "$ttl"
}

ttl_to_seconds() {
    local ttl="${1#+}"
    local num="${ttl%[smhdw]}"
    local unit="${ttl: -1}"
    case "$unit" in
        s) echo "$num" ;;
        m) echo "$((num * 60))" ;;
        h) echo "$((num * 3600))" ;;
        d) echo "$((num * 86400))" ;;
        w) echo "$((num * 604800))" ;;
    esac
}

ensure_ca_state() {
    local ca_dir="$1"
    mkdir -p "$ca_dir"
    chmod 700 "$ca_dir"
    if [[ ! -f "$ca_dir/serial" ]]; then
        echo "1" > "$ca_dir/serial"
        chmod 600 "$ca_dir/serial"
    fi
    if [[ ! -f "$ca_dir/issued.log" ]]; then
        printf "timestamp\tserial\ttype\trole\tprincipal\tsource_ip\tvalidity\tcert_id\tpubkey_fp\n" > "$ca_dir/issued.log"
        chmod 600 "$ca_dir/issued.log"
    fi
    if [[ ! -f "$ca_dir/revoked_keys" ]]; then
        ssh-keygen -k -f "$ca_dir/revoked_keys" >/dev/null
        chmod 644 "$ca_dir/revoked_keys"
    fi
}

next_serial() {
    local ca_dir="$1"
    ensure_ca_state "$ca_dir"
    local current
    current="$(tr -d '[:space:]' < "$ca_dir/serial")"
    if [[ ! "$current" =~ ^[0-9]+$ ]]; then
        current=1
    fi
    echo "$((current + 1))" > "$ca_dir/serial"
    echo "$current"
}

log_issued() {
    local ca_dir="$1" serial="$2" ctype="$3" role="$4" principal="$5" source_ip="$6" validity="$7" cert_id="$8" pubkey="$9"
    local ts fp
    ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    fp="$(ssh-keygen -lf "$pubkey" 2>/dev/null | awk '{print $2}' || echo "unknown")"
    printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" \
        "$ts" "$serial" "$ctype" "$role" "$principal" "${source_ip:-any}" "$validity" "$cert_id" "$fp" \
        >> "$ca_dir/issued.log"
}

cmd_init() {
    local ca_dir="$DEFAULT_CA_DIR"
    local no_passphrase=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --ca-dir) ca_dir="$2"; shift 2 ;;
            --no-passphrase) no_passphrase=1; shift ;;
            *) log_error "Unknown option for init: $1"; exit 1 ;;
        esac
    done

    ensure_ca_state "$ca_dir"
    local hostname_label
    hostname_label="$(hostname 2>/dev/null || echo caduessh)"

    if [[ ! -f "$ca_dir/ca_host_key" ]]; then
        log_step "Generating CA Host Key in $ca_dir"
        if [[ $no_passphrase -eq 1 ]]; then
            ssh-keygen -t ed25519 -f "$ca_dir/ca_host_key" -N "" -C "CAdueSSH-Host-CA-${hostname_label}" -q
        else
            log_info "Set a strong passphrase for ca_host_key (keep it only on your laptop)."
            ssh-keygen -t ed25519 -f "$ca_dir/ca_host_key" -C "CAdueSSH-Host-CA-${hostname_label}"
        fi
        chmod 600 "$ca_dir/ca_host_key"
        chmod 644 "$ca_dir/ca_host_key.pub"
    else
        log_info "CA host key already exists at $ca_dir/ca_host_key"
    fi

    if [[ ! -f "$ca_dir/ca_user_key" ]]; then
        log_step "Generating CA User Key in $ca_dir"
        if [[ $no_passphrase -eq 1 ]]; then
            ssh-keygen -t ed25519 -f "$ca_dir/ca_user_key" -N "" -C "CAdueSSH-User-CA-${hostname_label}" -q
        else
            log_info "Set a strong passphrase for ca_user_key (this unlocks Factor 2 session approval)."
            ssh-keygen -t ed25519 -f "$ca_dir/ca_user_key" -C "CAdueSSH-User-CA-${hostname_label}"
        fi
        chmod 600 "$ca_dir/ca_user_key"
        chmod 644 "$ca_dir/ca_user_key.pub"
    else
        log_info "CA user key already exists at $ca_dir/ca_user_key"
    fi

    log_success "CA initialized in $ca_dir (never copy *_key private files off this laptop)."
}

cmd_sign_host() {
    local ca_dir="$DEFAULT_CA_DIR"
    local pubkey="" host_name="" host_ip="" ttl="90d" out_file=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --ca-dir) ca_dir="$2"; shift 2 ;;
            --pubkey) pubkey="$2"; shift 2 ;;
            --hostname) host_name="$2"; shift 2 ;;
            --ip) host_ip="$2"; shift 2 ;;
            --ttl) ttl="$2"; shift 2 ;;
            --out) out_file="$2"; shift 2 ;;
            *) log_error "Unknown option for sign-host: $1"; exit 1 ;;
        esac
    done

    if [[ -z "$pubkey" || -z "$host_name" ]]; then
        log_error "sign-host requires --pubkey and --hostname."
        exit 1
    fi
    if [[ ! -f "$pubkey" ]]; then
        log_error "Host public key not found: $pubkey"
        exit 1
    fi
    if [[ ! -f "$ca_dir/ca_host_key" ]]; then
        log_error "CA host private key not found at $ca_dir/ca_host_key. Run 'peer-ca.sh init' first."
        exit 1
    fi

    ttl="$(validate_ttl "$ttl")"
    local host_lower principals
    host_lower="$(tr '[:upper:]' '[:lower:]' <<< "$host_name")"
    principals="$host_name"
    [[ "$host_lower" != "$host_name" ]] && principals="${principals},${host_lower}"
    [[ -n "$host_ip" ]] && principals="${principals},${host_ip}"

    local serial cert_id validity
    serial="$(next_serial "$ca_dir")"
    validity="-5m:+${ttl}"
    cert_id="host-${host_name}-s${serial}-$(date -u +%Y%m%d%H%M%S)"

    local tmp_dir tmp_pub expected_cert
    tmp_dir="$(mktemp -d)"
    tmp_pub="$tmp_dir/host_key.pub"
    cp "$pubkey" "$tmp_pub"

    log_step "Signing host certificate for $host_name (principals: $principals, validity: $validity, serial: $serial)"
    if ! ssh-keygen -s "$ca_dir/ca_host_key" \
        -I "$cert_id" \
        -h \
        -n "$principals" \
        -z "$serial" \
        -V "$validity" \
        "$tmp_pub"; then
        rm -rf "$tmp_dir"
        exit 1
    fi

    expected_cert="${tmp_pub%.pub}-cert.pub"
    if [[ -z "$out_file" ]]; then
        out_file="${pubkey%.pub}-cert.pub"
    fi
    cp "$expected_cert" "$out_file"
    chmod 644 "$out_file"
    rm -rf "$tmp_dir"

    log_issued "$ca_dir" "$serial" "host" "peer-host" "$principals" "${host_ip:-any}" "$validity" "$cert_id" "$pubkey"
    log_success "Signed host certificate saved to: $out_file"
}

cmd_approve() {
    local ca_dir="$DEFAULT_CA_DIR"
    local role="" pubkey="" principal="" ttl="" source_ip="" force_cmd="" no_pty=0 out_file=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --ca-dir) ca_dir="$2"; shift 2 ;;
            --role) role="$2"; shift 2 ;;
            --pubkey) pubkey="$2"; shift 2 ;;
            --principal) principal="$2"; shift 2 ;;
            --ttl) ttl="$2"; shift 2 ;;
            --source-ip) source_ip="$2"; shift 2 ;;
            --force-command) force_cmd="$2"; shift 2 ;;
            --no-pty) no_pty=1; shift ;;
            --out) out_file="$2"; shift 2 ;;
            *) log_error "Unknown option for approve: $1"; exit 1 ;;
        esac
    done

    if [[ "$role" != "agent" && "$role" != "operator" ]]; then
        log_error "approve requires --role agent or --role operator."
        exit 1
    fi
    if [[ -z "$pubkey" || -z "$principal" ]]; then
        log_error "approve requires --pubkey and --principal."
        exit 1
    fi
    if [[ ! -f "$pubkey" ]]; then
        log_error "User public key not found: $pubkey"
        exit 1
    fi
    if [[ ! -f "$ca_dir/ca_user_key" ]]; then
        log_error "CA user private key not found at $ca_dir/ca_user_key. Run 'peer-ca.sh init' first."
        exit 1
    fi

    if [[ -z "$ttl" ]]; then
        if [[ "$role" == "agent" ]]; then
            ttl="2h"
        else
            ttl="8h"
        fi
    fi
    ttl="$(validate_ttl "$ttl")"

    local ttl_secs
    ttl_secs="$(ttl_to_seconds "$ttl")"
    if [[ "$role" == "agent" && "$ttl_secs" -gt 86400 ]]; then
        log_warn "Agent cert TTL (${ttl}) exceeds 24h! Prefer short-lived sessions (e.g. 2h)."
    fi

    local -a cert_opts=("-O" "clear")
    if [[ $no_pty -eq 0 ]]; then
        cert_opts+=("-O" "permit-pty")
    fi
    if [[ -n "$source_ip" ]]; then
        if [[ "$source_ip" != */* ]]; then
            source_ip="${source_ip}/32"
        fi
        cert_opts+=("-O" "source-address=${source_ip}")
    fi
    if [[ -n "$force_cmd" ]]; then
        cert_opts+=("-O" "force-command=${force_cmd}")
    fi

    local serial cert_id validity
    serial="$(next_serial "$ca_dir")"
    validity="-5m:+${ttl}"
    cert_id="${role}-${principal}-s${serial}-$(date -u +%Y%m%d%H%M%S)"

    local tmp_dir tmp_pub expected_cert
    tmp_dir="$(mktemp -d)"
    tmp_pub="$tmp_dir/user_key.pub"
    cp "$pubkey" "$tmp_pub"

    log_step "Approving short-lived ${role} cert for principal '${principal}'"
    log_info "Serial: $serial | Validity: $validity | Source: ${source_ip:-any} | PTY: $([[ $no_pty -eq 1 ]] && echo no || echo yes)"
    if [[ -n "$force_cmd" ]]; then
        log_info "Forced command: $force_cmd"
    fi

    if ! ssh-keygen -s "$ca_dir/ca_user_key" \
        -I "$cert_id" \
        -n "$principal" \
        -z "$serial" \
        -V "$validity" \
        "${cert_opts[@]}" \
        "$tmp_pub"; then
        rm -rf "$tmp_dir"
        exit 1
    fi

    expected_cert="${tmp_pub%.pub}-cert.pub"
    if [[ -z "$out_file" ]]; then
        out_file="${pubkey%.pub}-cert.pub"
    fi
    cp "$expected_cert" "$out_file"
    chmod 644 "$out_file"
    rm -rf "$tmp_dir"

    log_issued "$ca_dir" "$serial" "user" "$role" "$principal" "${source_ip:-any}" "$validity" "$cert_id" "$pubkey"
    log_success "Approved certificate saved to: $out_file (expires in ${ttl})"
}

cmd_revoke() {
    local ca_dir="$DEFAULT_CA_DIR"
    local pubkey="" serial="" deploy_system=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --ca-dir) ca_dir="$2"; shift 2 ;;
            --pubkey) pubkey="$2"; shift 2 ;;
            --serial) serial="$2"; shift 2 ;;
            --deploy-system) deploy_system=1; shift ;;
            *) log_error "Unknown option for revoke: $1"; exit 1 ;;
        esac
    done

    if [[ -z "$pubkey" && -z "$serial" ]]; then
        log_error "revoke requires --pubkey FILE or --serial NUM."
        exit 1
    fi
    ensure_ca_state "$ca_dir"

    local krl="$ca_dir/revoked_keys"
    if [[ -n "$pubkey" ]]; then
        if [[ ! -f "$pubkey" ]]; then
            log_error "Public key file not found: $pubkey"
            exit 1
        fi
        log_step "Revoking public key in KRL: $krl"
        ssh-keygen -k -f "$krl" -u "$pubkey"
        log_success "Revoked public key: $pubkey"
    fi

    if [[ -n "$serial" ]]; then
        if [[ ! "$serial" =~ ^[0-9]+$ ]]; then
            log_error "Serial must be numeric, got: $serial"
            exit 1
        fi
        if [[ ! -f "$ca_dir/ca_user_key.pub" ]]; then
            log_error "Missing $ca_dir/ca_user_key.pub (required to bind serial revocation to CA)."
            exit 1
        fi
        local spec_file
        spec_file="$(mktemp)"
        echo "serial: ${serial}" > "$spec_file"
        log_step "Revoking certificate serial #${serial} in KRL: $krl"
        if ! ssh-keygen -k -f "$krl" -u -s "$ca_dir/ca_user_key.pub" "$spec_file"; then
            rm -f "$spec_file"
            exit 1
        fi
        rm -f "$spec_file"
        log_success "Revoked certificate serial #${serial}"
    fi

    chmod 644 "$krl"
    if [[ $deploy_system -eq 1 ]]; then
        require_root
        mkdir -p /etc/ssh/ca
        cp "$krl" /etc/ssh/ca/revoked_keys
        chmod 644 /etc/ssh/ca/revoked_keys
        log_success "Deployed updated KRL to /etc/ssh/ca/revoked_keys"
    fi
}

cmd_list() {
    local ca_dir="$DEFAULT_CA_DIR"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --ca-dir) ca_dir="$2"; shift 2 ;;
            *) log_error "Unknown option for list: $1"; exit 1 ;;
        esac
    done

    if [[ ! -f "$ca_dir/issued.log" ]]; then
        log_info "No issued certificates recorded in $ca_dir/issued.log"
        exit 0
    fi
    if command -v column >/dev/null 2>&1; then
        column -t -s $'\t' "$ca_dir/issued.log"
    else
        cat "$ca_dir/issued.log"
    fi
}

cmd_inspect() {
    local cert_file="${1:-}"
    if [[ -z "$cert_file" || ! -f "$cert_file" ]]; then
        log_error "Usage: $(basename "$0") inspect <cert-file>"
        exit 1
    fi
    ssh-keygen -L -f "$cert_file"
}

cmd_export_pub() {
    local ca_dir="$DEFAULT_CA_DIR"
    local out_dir=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --ca-dir) ca_dir="$2"; shift 2 ;;
            --out-dir) out_dir="$2"; shift 2 ;;
            *) log_error "Unknown option for export-pub: $1"; exit 1 ;;
        esac
    done

    if [[ -z "$out_dir" ]]; then
        out_dir="$ca_dir/export-pub"
    fi
    ensure_ca_state "$ca_dir"
    mkdir -p "$out_dir"
    chmod 755 "$out_dir"

    for f in ca_host_key.pub ca_user_key.pub revoked_keys; do
        if [[ ! -f "$ca_dir/$f" ]]; then
            log_error "Missing expected public file: $ca_dir/$f"
            exit 1
        fi
        cp "$ca_dir/$f" "$out_dir/$f"
        chmod 644 "$out_dir/$f"
    done

    log_success "Exported public-only CA bundle to $out_dir (safe to copy to peer VM)."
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
        sign-host) cmd_sign_host "$@" ;;
        approve) cmd_approve "$@" ;;
        revoke) cmd_revoke "$@" ;;
        list) cmd_list "$@" ;;
        inspect) cmd_inspect "$@" ;;
        export-pub) cmd_export_pub "$@" ;;
        -h|--help|help) usage ;;
        *) log_error "Unknown subcommand: $subcmd"; usage; exit 1 ;;
    esac
}

main "$@"
