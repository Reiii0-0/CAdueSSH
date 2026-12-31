#!/usr/bin/env bash
# ============================================================
# CAdueSSH — Workspace Guardrail Tests (no root required)
# Verifies forbidden path refusal, share name validation,
# and dry-run output for init/share/unshare.
# ============================================================

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WS_SCRIPT="$REPO_DIR/scripts/peer-workspace.sh"
FAIL=0

pass() { echo "[PASS] $1"; }
fail() { echo "[FAIL] $1"; FAIL=1; }

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
mkdir -p "$TMP_DIR/sample-proj" "$TMP_DIR/muse-workspace"

# 1. init --dry-run succeeds and promises no owner HOME ACL grant
out="$("$WS_SCRIPT" init --workspace "$TMP_DIR/muse-workspace" --agent-user muse-agent --persist-fstab --dry-run 2>&1)"
if [[ "$out" == *"mount --bind"* && "$out" == *"Ensure NO ACL grants 'muse-agent' access"* ]]; then
    pass "init --dry-run plans bind mount with sealed owner HOME"
else
    fail "init --dry-run output unexpected: $out"
fi

# 2. share --dry-run defaults to read-only remount
out="$("$WS_SCRIPT" share --src "$TMP_DIR/sample-proj" --name demo --workspace "$TMP_DIR/muse-workspace" --persist-fstab --dry-run 2>&1)"
if [[ "$out" == *"remount,bind,ro"* ]]; then
    pass "share --dry-run enforces read-only bind mount by default"
else
    fail "share --dry-run missing remount,bind,ro: $out"
fi

# 3. share refuses invalid traversal names
if "$WS_SCRIPT" share --src "$TMP_DIR/sample-proj" --name "../escape" --workspace "$TMP_DIR/muse-workspace" --dry-run >/dev/null 2>&1; then
    fail "share accepted path traversal name '../escape'"
else
    pass "share rejected invalid name '../escape'"
fi

# 4. share refuses sensitive system / CA / .ssh paths
for bad_src in "/etc" "/root" "$REPO_DIR/ca" "$HOME"; do
    if [[ -d "$bad_src" ]]; then
        if "$WS_SCRIPT" share --src "$bad_src" --name bad --workspace "$TMP_DIR/muse-workspace" --dry-run >/dev/null 2>&1; then
            fail "share accepted forbidden path '$bad_src'"
        else
            pass "share refused forbidden path '$bad_src'"
        fi
    fi
done

# 5. unshare --dry-run succeeds cleanly
out="$("$WS_SCRIPT" unshare --name demo --workspace "$TMP_DIR/muse-workspace" --dry-run 2>&1)"
if [[ "$out" == *"umount"* && "$out" == *"Remove caduessh-workspace:share:demo"* ]]; then
    pass "unshare --dry-run plans unmount and fstab cleanup"
else
    fail "unshare --dry-run output unexpected: $out"
fi

if [[ $FAIL -ne 0 ]]; then
    exit 1
fi
echo "=== ALL WORKSPACE TESTS PASSED ==="
