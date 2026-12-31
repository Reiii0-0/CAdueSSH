#!/usr/bin/env bash
# ============================================================
# CAdueSSH — Isolated Peer Workspace Manager (bind-mount based)
# Keeps /home/<owner> sealed (0700, NO traverse ACL for agent user)
# so sibling project folders stay inaccessible by default.
# Explicit extra folders are exposed via kernel bind mounts (ro/rw).
# ============================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

if [[ -f "$PROJECT_DIR/config.env" ]]; then
    # shellcheck disable=SC1091
    source "$PROJECT_DIR/config.env"
fi

DEFAULT_AGENT_USER="${PEER_AGENT_USER:-muse-agent}"
DEFAULT_OWNER_USER="$(get_real_user)"
DEFAULT_OWNER_HOME="$(get_real_home)"
DEFAULT_WORKSPACE="${PEER_WORKSPACE_DIR:-${DEFAULT_OWNER_HOME}/Workspace/Project/muse-workspace}"
FSTAB_FILE="/etc/fstab"
FSTAB_MARKER="caduessh-workspace"

usage() {
    cat <<EOF
Usage: $(basename "$0") <subcommand> [options]

Subcommands:
  init      [--workspace DIR] [--agent-user USER] [--owner USER] [--mount-point DIR] [--persist-fstab] [--dry-run]
            Create isolated workspace, bind-mount it into agent HOME, and keep owner HOME sealed.

  share     --src DIR [--name NAME] [--mode ro|rw] [--workspace DIR] [--agent-user USER] [--persist-fstab] [--dry-run]
            Expose one extra directory inside the workspace via kernel bind mount (default: ro).

  unshare   --name NAME [--workspace DIR] [--agent-user USER] [--dry-run]
            Unmount and remove a shared directory from the workspace and /etc/fstab.

  list      [--workspace DIR] [--agent-user USER]
            Show workspace mount state and all shared bind mounts.

  check     [--workspace DIR] [--agent-user USER] [--owner-home DIR]
            Verify real kernel isolation as the agent user (write inside workspace, deny owner HOME).
EOF
}

validate_share_name() {
    local name="$1"
    if [[ ! "$name" =~ ^[A-Za-z0-9._-]+$ || "$name" == "." || "$name" == ".." ]]; then
        log_error "Invalid share name '$name'. Use letters, digits, '.', '_', or '-' only."
        exit 1
    fi
}

is_forbidden_src() {
    local src="$1"
    local owner_home="$2"
    case "$src" in
        "/"|"/etc"|"/etc/"*|"/root"|"/root/"*|"/boot"|"/boot/"*|"/proc"|"/proc/"*|"/sys"|"/sys/"*|"/dev"|"/dev/"*)
            return 0
            ;;
    esac
    if [[ "$src" == "$owner_home" || "$src" == "$owner_home/.ssh" || "$src" == "$owner_home/.ssh/"* ]]; then
        return 0
    fi
    if [[ "$src" == "${PROJECT_DIR}/ca" || "$src" == "${PROJECT_DIR}/ca/"* ]]; then
        return 0
    fi
    return 1
}

fstab_upsert() {
    local src="$1" dst="$2" opts="$3" tag="$4"
    local line="${src} ${dst} none ${opts} 0 0 # ${tag}"
    local tmp
    tmp="$(mktemp)"
    grep -vF " # ${tag}" "$FSTAB_FILE" > "$tmp" || true
    printf "%s\n" "$line" >> "$tmp"
    cat "$tmp" > "$FSTAB_FILE"
    rm -f "$tmp"
}

fstab_remove_tag() {
    local tag="$1"
    local tmp
    tmp="$(mktemp)"
    grep -vF " # ${tag}" "$FSTAB_FILE" > "$tmp" || true
    cat "$tmp" > "$FSTAB_FILE"
    rm -f "$tmp"
}

resolve_agent_home() {
    local agent_user="$1"
    getent passwd "$agent_user" | cut -d: -f6
}

cmd_init() {
    local workspace="$DEFAULT_WORKSPACE"
    local agent_user="$DEFAULT_AGENT_USER"
    local owner_user="$DEFAULT_OWNER_USER"
    local mount_point=""
    local persist_fstab=0
    local dry_run=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --workspace) workspace="$2"; shift 2 ;;
            --agent-user) agent_user="$2"; shift 2 ;;
            --owner) owner_user="$2"; shift 2 ;;
            --mount-point) mount_point="$2"; shift 2 ;;
            --persist-fstab) persist_fstab=1; shift ;;
            --dry-run) dry_run=1; shift ;;
            *) log_error "Unknown option for init: $1"; exit 1 ;;
        esac
    done

    local owner_home agent_home
    owner_home="$(getent passwd "$owner_user" | cut -d: -f6)"
    if [[ -z "$owner_home" ]]; then
        log_error "Owner user '$owner_user' not found."
        exit 1
    fi

    if [[ $dry_run -eq 0 ]]; then
        require_root
        if ! id "$agent_user" >/dev/null 2>&1; then
            log_error "Agent user '$agent_user' does not exist. Run 'setup-peer-laptop.sh' first."
            exit 1
        fi
        agent_home="$(resolve_agent_home "$agent_user")"
    else
        agent_home="$(resolve_agent_home "$agent_user" 2>/dev/null || echo "/home/${agent_user}")"
    fi
    mount_point="${mount_point:-${agent_home}/workspace}"

    local fstab_tag="${FSTAB_MARKER}:root:${agent_user}"

    log_step "Initializing isolated workspace '$workspace' -> '$mount_point'"
    if [[ $dry_run -eq 1 ]]; then
        echo "[DRY-RUN] mkdir -p '$workspace' '$mount_point'"
        echo "[DRY-RUN] chown '${owner_user}:${agent_user}' '$workspace' && chmod 2770 '$workspace'"
        echo "[DRY-RUN] setfacl -m u:${owner_user}:rwX,u:${agent_user}:rwX,g:${agent_user}:rwX,o::--- '$workspace'"
        echo "[DRY-RUN] Ensure NO ACL grants '${agent_user}' access to '${owner_home}'"
        echo "[DRY-RUN] mount --bind '$workspace' '$mount_point'"
        [[ $persist_fstab -eq 1 ]] && echo "[DRY-RUN] Upsert bind mount entry into $FSTAB_FILE ($fstab_tag)"
        echo "[DRY-RUN] Write auto-cd to workspace in ${agent_home}/.bash_profile & .bashrc"
        return 0
    fi

    mkdir -p "$workspace" "$mount_point"
    chown "${owner_user}:${agent_user}" "$workspace"
    chmod 2770 "$workspace"

    if command -v setfacl >/dev/null 2>&1; then
        setfacl -m "u:${owner_user}:rwX,u:${agent_user}:rwX,g:${agent_user}:rwX,o::---" "$workspace"
        setfacl -d -m "u:${owner_user}:rwX,u:${agent_user}:rwX,g:${agent_user}:rwX,o::---" "$workspace"
        # Guarantee owner HOME stays sealed from agent_user
        setfacl -x "u:${agent_user}" "$owner_home" 2>/dev/null || true
        chmod 700 "$owner_home"
    fi

    chown "${agent_user}:${agent_user}" "$agent_home"
    chmod 700 "$agent_home"

    if mountpoint -q "$mount_point"; then
        log_info "'$mount_point' is already mounted."
    else
        mount --bind "$workspace" "$mount_point"
        log_success "Bind-mounted '$workspace' -> '$mount_point'"
    fi

    if [[ $persist_fstab -eq 1 ]]; then
        safe_backup "$FSTAB_FILE"
        fstab_upsert "$workspace" "$mount_point" "bind,nofail" "$fstab_tag"
        log_success "Persisted workspace bind mount in $FSTAB_FILE"
    fi

    # Keep interactive and login shells starting inside ~/workspace
    local bashrc="${agent_home}/.bashrc"
    local bashprof="${agent_home}/.bash_profile"
    local marker="# CADUESSH_WORKSPACE_CD"
    for rc in "$bashrc" "$bashprof"; do
        touch "$rc"
        if ! grep -qF "$marker" "$rc"; then
            printf '\n%s\ncd "%s" 2>/dev/null || true\n' "$marker" "$mount_point" >> "$rc"
        fi
        chown "${agent_user}:${agent_user}" "$rc"
        chmod 600 "$rc"
    done

    # Deploy a workspace-locked info README inside the workspace
    local readme="${workspace}/README_WORKSPACE.txt"
    if [[ ! -f "$readme" ]]; then
        cat > "$readme" <<EOF
This is the isolated Muse workspace.
Host path:  ${workspace}
Agent path: ${mount_point}
Other folders in ${owner_home} are blocked by Linux kernel permissions.
To share another folder explicitly, run on the laptop:
  sudo caduessh workspace share --src /path/to/folder --name <alias> --mode ro --persist-fstab
EOF
        chown "${owner_user}:${agent_user}" "$readme"
        chmod 660 "$readme"
    fi

    log_success "Isolated workspace ready. Owner HOME '$owner_home' remains sealed (700)."
}

cmd_share() {
    local src="" name="" mode="ro"
    local workspace="$DEFAULT_WORKSPACE"
    local agent_user="$DEFAULT_AGENT_USER"
    local owner_user="$DEFAULT_OWNER_USER"
    local persist_fstab=0
    local dry_run=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --src) src="$2"; shift 2 ;;
            --name) name="$2"; shift 2 ;;
            --mode) mode="$2"; shift 2 ;;
            --workspace) workspace="$2"; shift 2 ;;
            --agent-user) agent_user="$2"; shift 2 ;;
            --owner) owner_user="$2"; shift 2 ;;
            --persist-fstab) persist_fstab=1; shift ;;
            --dry-run) dry_run=1; shift ;;
            *) log_error "Unknown option for share: $1"; exit 1 ;;
        esac
    done

    if [[ -z "$src" ]]; then
        log_error "share requires --src DIR."
        exit 1
    fi
    if [[ "$mode" != "ro" && "$mode" != "rw" ]]; then
        log_error "--mode must be 'ro' or 'rw', got '$mode'."
        exit 1
    fi
    if [[ ! -d "$src" ]]; then
        log_error "Source directory does not exist: $src"
        exit 1
    fi
    src="$(readlink -f "$src")"
    name="${name:-$(basename "$src")}"
    validate_share_name "$name"

    local owner_home
    owner_home="$(getent passwd "$owner_user" | cut -d: -f6)"
    if is_forbidden_src "$src" "$owner_home"; then
        log_error "Refusing to share sensitive system/CA/HOME root path: $src"
        exit 1
    fi

    local target="${workspace}/${name}"
    local fstab_tag="${FSTAB_MARKER}:share:${name}"

    if [[ $dry_run -eq 1 ]]; then
        echo "[DRY-RUN] mkdir -p '$target'"
        echo "[DRY-RUN] mount --bind '$src' '$target'"
        if [[ "$mode" == "ro" ]]; then
            echo "[DRY-RUN] mount -o remount,bind,ro '$target'"
        else
            echo "[DRY-RUN] setfacl -R -m u:${agent_user}:rwX '$src'"
            echo "[DRY-RUN] setfacl -R -d -m u:${agent_user}:rwX '$src'"
        fi
        [[ $persist_fstab -eq 1 ]] && echo "[DRY-RUN] Persist $fstab_tag in $FSTAB_FILE"
        return 0
    fi

    require_root
    if [[ ! -d "$workspace" ]]; then
        log_error "Workspace '$workspace' does not exist. Run 'init' first."
        exit 1
    fi
    if mountpoint -q "$target"; then
        log_info "'$target' is already mounted. Unshare first to change source or mode."
        return 0
    fi

    mkdir -p "$target"
    mount --bind "$src" "$target"
    if [[ "$mode" == "ro" ]]; then
        mount -o remount,bind,ro "$target"
        if command -v setfacl >/dev/null 2>&1; then
            setfacl -R -m "u:${agent_user}:rX" "$src" 2>/dev/null || true
        fi
    else
        if command -v setfacl >/dev/null 2>&1; then
            setfacl -R -m "u:${agent_user}:rwX" "$src"
            setfacl -R -d -m "u:${agent_user}:rwX" "$src"
        fi
    fi

    if [[ $persist_fstab -eq 1 ]]; then
        safe_backup "$FSTAB_FILE"
        local opts="bind,nofail"
        [[ "$mode" == "ro" ]] && opts="bind,ro,nofail"
        fstab_upsert "$src" "$target" "$opts" "$fstab_tag"
    fi

    log_success "Shared '$src' at '$target' (mode: $mode)."
}

cmd_unshare() {
    local name=""
    local workspace="$DEFAULT_WORKSPACE"
    local agent_user="$DEFAULT_AGENT_USER"
    local dry_run=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --name) name="$2"; shift 2 ;;
            --workspace) workspace="$2"; shift 2 ;;
            --agent-user) agent_user="$2"; shift 2 ;;
            --dry-run) dry_run=1; shift ;;
            *) log_error "Unknown option for unshare: $1"; exit 1 ;;
        esac
    done

    if [[ -z "$name" ]]; then
        log_error "unshare requires --name NAME."
        exit 1
    fi
    validate_share_name "$name"

    local target="${workspace}/${name}"
    local fstab_tag="${FSTAB_MARKER}:share:${name}"

    if [[ $dry_run -eq 1 ]]; then
        echo "[DRY-RUN] umount '$target'"
        echo "[DRY-RUN] rmdir '$target'"
        echo "[DRY-RUN] Remove $fstab_tag from $FSTAB_FILE"
        return 0
    fi

    require_root
    local src=""
    if mountpoint -q "$target"; then
        src="$(findmnt -no SOURCE --target "$target" 2>/dev/null | sed 's/.*\[\(.*\)\]/\1/' || true)"
        umount "$target"
        log_success "Unmounted '$target'."
    fi
    if [[ -d "$target" ]]; then
        rmdir "$target" 2>/dev/null || log_warn "Could not remove '$target' (not empty)."
    fi
    if grep -qF " # ${fstab_tag}" "$FSTAB_FILE" 2>/dev/null; then
        safe_backup "$FSTAB_FILE"
        fstab_remove_tag "$fstab_tag"
        log_info "Removed $fstab_tag from $FSTAB_FILE."
    fi
    if [[ -n "$src" && -d "$src" ]] && command -v setfacl >/dev/null 2>&1; then
        setfacl -R -x "u:${agent_user}" "$src" 2>/dev/null || true
        setfacl -R -d -x "u:${agent_user}" "$src" 2>/dev/null || true
        log_info "Removed '$agent_user' ACL from '$src'."
    fi
}

cmd_list() {
    local workspace="$DEFAULT_WORKSPACE"
    local agent_user="$DEFAULT_AGENT_USER"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --workspace) workspace="$2"; shift 2 ;;
            --agent-user) agent_user="$2"; shift 2 ;;
            *) log_error "Unknown option for list: $1"; exit 1 ;;
        esac
    done

    local agent_home
    agent_home="$(resolve_agent_home "$agent_user" 2>/dev/null || echo "/home/${agent_user}")"
    local mount_point="${agent_home}/workspace"

    log_step "Workspace status"
    echo "Host dir:   $workspace"
    echo "Agent dir:  $mount_point"
    if mountpoint -q "$mount_point" 2>/dev/null; then
        echo "Mount:      active"
    else
        echo "Mount:      inactive"
    fi
    echo ""
    echo "Shared subdirectories:"
    findmnt -rno TARGET,SOURCE,OPTIONS 2>/dev/null | awk -v ws="${workspace}/" 'index($1, ws) == 1 { print "  " $1 " <- " $2 " (" $3 ")" }' || true
}

cmd_check() {
    local workspace="$DEFAULT_WORKSPACE"
    local agent_user="$DEFAULT_AGENT_USER"
    local owner_user="$DEFAULT_OWNER_USER"
    local fail=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --workspace) workspace="$2"; shift 2 ;;
            --agent-user) agent_user="$2"; shift 2 ;;
            --owner) owner_user="$2"; shift 2 ;;
            *) log_error "Unknown option for check: $1"; exit 1 ;;
        esac
    done

    require_root
    local owner_home agent_home mount_point
    owner_home="$(getent passwd "$owner_user" | cut -d: -f6)"
    agent_home="$(resolve_agent_home "$agent_user")"
    mount_point="${agent_home}/workspace"

    pass() { echo "[PASS] $1"; }
    bad() { echo "[FAIL] $1"; fail=1; }

    local agent_groups
    agent_groups="$(id -nG "$agent_user")"
    if grep -qwE 'wheel|sudo|root|adm' <<< "$agent_groups"; then
        bad "$agent_user belongs to privileged group: $agent_groups"
    else
        pass "$agent_user has no privileged group membership ($agent_groups)"
    fi

    if runuser -u "$agent_user" -- sh -c "ls '$owner_home' >/dev/null 2>&1"; then
        bad "$agent_user can list '$owner_home'"
    else
        pass "$agent_user cannot list '$owner_home'"
    fi

    if runuser -u "$agent_user" -- sh -c "ls '${owner_home}/Workspace/Project' >/dev/null 2>&1"; then
        bad "$agent_user can list '${owner_home}/Workspace/Project'"
    else
        pass "$agent_user cannot list '${owner_home}/Workspace/Project'"
    fi

    if runuser -u "$agent_user" -- sh -c "ls '${owner_home}/Workspace/Project/SSH/ca' >/dev/null 2>&1"; then
        bad "$agent_user can access SSH CA directory"
    else
        pass "$agent_user cannot access SSH CA directory"
    fi

    local probe="${mount_point}/.caduessh-write-probe.$$"
    if runuser -u "$agent_user" -- sh -c "touch '$probe' && rm -f '$probe'"; then
        pass "$agent_user can read and write inside '$mount_point'"
    else
        bad "$agent_user cannot write inside '$mount_point'"
    fi

    # Verify probe created from agent side matches host workspace bind mount
    local host_probe="${workspace}/.caduessh-sync-probe.$$"
    touch "$host_probe"
    chown "${owner_user}:${agent_user}" "$host_probe"
    chmod 660 "$host_probe"
    if runuser -u "$agent_user" -- test -r "${mount_point}/$(basename "$host_probe")"; then
        pass "Host '$workspace' and agent '$mount_point' stay in sync"
    else
        bad "Host '$workspace' and agent '$mount_point' are NOT synced"
    fi
    rm -f "$host_probe"

    # Confirm no agent process holds write on ro shares
    while read -r tgt opts; do
        if [[ ",${opts}," == *",ro,"* ]]; then
            local ro_probe="${tgt}/.caduessh-ro-probe.$$"
            if runuser -u "$agent_user" -- touch "$ro_probe" 2>/dev/null; then
                rm -f "$ro_probe"
                bad "Read-only share '$tgt' allowed write!"
            else
                pass "Read-only share '$tgt' rejected write"
            fi
        fi
    done < <(findmnt -rno TARGET,OPTIONS 2>/dev/null | awk -v ws="${workspace}/" 'index($1, ws) == 1 { print $1, $2 }')

    if [[ $fail -ne 0 ]]; then
        exit 1
    fi
    log_success "All workspace isolation checks passed."
}

main() {
    if [[ $# -lt 1 ]]; then
        usage
        exit 1
    fi
    local sub="$1"
    shift
    case "$sub" in
        init) cmd_init "$@" ;;
        share) cmd_share "$@" ;;
        unshare) cmd_unshare "$@" ;;
        list) cmd_list "$@" ;;
        check) cmd_check "$@" ;;
        -h|--help|help) usage ;;
        *) log_error "Unknown subcommand: $sub"; usage; exit 1 ;;
    esac
}

main "$@"
