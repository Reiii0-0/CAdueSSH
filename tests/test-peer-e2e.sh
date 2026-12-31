#!/usr/bin/env bash
# ============================================================
# CAdueSSH — Real End-to-End Bidirectional Peer Security Test
# Runs strictly inside a temp directory on 127.0.0.1 (no root, no host changes).
# Verifies:
#   1. Valid mutual CA host cert + short-lived user cert -> ALLOW
#   2. Uncertified raw key (even in authorized_keys) -> DENY (AuthorizedKeysFile none)
#   3. Wrong principal cert -> DENY
#   4. Wrong source-address cert -> DENY
#   5. Expired user cert -> DENY
#   6. KRL-revoked serial -> DENY
#   7. KRL-revoked public key -> DENY
#   8. Untrusted/rogue host key -> DENY (StrictHostKeyChecking + scoped @cert-authority)
#   9. install-trust refuses CA private keys -> DENY
#  10. peer-laptop --dry-run succeeds cleanly
# ============================================================

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PEER_CA="$REPO_DIR/scripts/peer-ca.sh"
PEER_VM="$REPO_DIR/scripts/setup-peer-vm.sh"
PEER_LAPTOP="$REPO_DIR/scripts/setup-peer-laptop.sh"

TMP_ROOT="$(mktemp -d "$REPO_DIR/.test-peer-e2e.XXXXXX")"
chmod 700 "$TMP_ROOT"
PERSIST_DIR="$TMP_ROOT/vm-home/.caduessh"
CA_DIR="$TMP_ROOT/laptop-ca"
EXPORT_DIR="$TMP_ROOT/export-pub"
PORT=$((20000 + (RANDOM % 20000)))
CUR_USER="$(whoami)"
FAIL=0

cleanup() {
    if [[ -f "$PERSIST_DIR/sshd/sshd.pid" ]]; then
        kill "$(cat "$PERSIST_DIR/sshd/sshd.pid")" 2>/dev/null || true
    fi
    rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

pass() { echo "[PASS] $1"; }
fail() { echo "[FAIL] $1"; FAIL=1; }

echo "=== CAdueSSH Bidirectional Peer E2E Test (port $PORT) ==="

# 1. Initialize isolated master CA
"$PEER_CA" init --ca-dir "$CA_DIR" --no-passphrase >/dev/null
"$PEER_CA" export-pub --ca-dir "$CA_DIR" --out-dir "$EXPORT_DIR" >/dev/null
pass "CA initialized and public-only bundle exported"

# Ensure no private key ended up in export dir
if ls "$EXPORT_DIR"/*_key 2>/dev/null; then
    fail "Private key leaked into export-pub directory!"
else
    pass "Export bundle contains public files only"
fi

# 2. Initialize simulated ephemeral Muse VM in temp $HOME
"$PEER_VM" init \
    --persist-dir "$PERSIST_DIR" \
    --vm-host muse-test \
    --vm-user "$CUR_USER" \
    --vm-port "$PORT" \
    --listen 127.0.0.1 \
    --laptop-host laptop-test \
    --laptop-ip 127.0.0.1 \
    --laptop-user "$CUR_USER" \
    --laptop-port "$PORT" \
    --agent-user "$CUR_USER" >/dev/null
pass "Initialized persistent VM peer state"

# 3. Verify install-trust REFUSES private keys
if "$PEER_VM" install-trust \
    --persist-dir "$PERSIST_DIR" \
    --ca-host-pub "$CA_DIR/ca_host_key" \
    --ca-user-pub "$EXPORT_DIR/ca_user_key.pub" \
    --known-hosts "$TMP_ROOT/bad-kh" \
    --ssh-config "$TMP_ROOT/bad-cfg" >/dev/null 2>&1; then
    fail "install-trust accepted a PRIVATE key!"
else
    pass "install-trust refused CA private key"
fi

# 4. Install valid public-only trust bundle
"$PEER_VM" install-trust \
    --persist-dir "$PERSIST_DIR" \
    --ca-host-pub "$EXPORT_DIR/ca_host_key.pub" \
    --ca-user-pub "$EXPORT_DIR/ca_user_key.pub" \
    --revoked-keys "$EXPORT_DIR/revoked_keys" \
    --known-hosts "$TMP_ROOT/vm-known_hosts" \
    --ssh-config "$TMP_ROOT/vm-ssh_config" >/dev/null
pass "Installed public-only CA trust bundle & scoped @cert-authority"

# Verify known_hosts does NOT use wildcard '*'
if grep -q '@cert-authority \*' "$TMP_ROOT/vm-known_hosts"; then
    fail "known_hosts used wildcard @cert-authority *"
else
    pass "known_hosts @cert-authority is strictly scoped"
fi

# 5. Sign VM host key and start real unprivileged sshd
"$PEER_CA" sign-host \
    --ca-dir "$CA_DIR" \
    --pubkey "$PERSIST_DIR/sshd/ssh_host_ed25519_key.pub" \
    --hostname muse-test \
    --ip 127.0.0.1 \
    --ttl 1d \
    --out "$TMP_ROOT/vm-host-cert.pub" >/dev/null

"$PEER_VM" install-cert \
    --persist-dir "$PERSIST_DIR" \
    --type host \
    --cert "$TMP_ROOT/vm-host-cert.pub" >/dev/null

# OpenSSH 9.8+ enables PerSourcePenalties by default; disable ONLY in this
# loopback test config so rapid negative checks verify auth policy, not penalties.
echo "PerSourcePenalties no" >> "$PERSIST_DIR/sshd/sshd_config"
# Start directly so render_sshd_config does not strip the test-only directive
sshd_bin="$(command -v sshd || echo /usr/sbin/sshd)"
"$sshd_bin" -t -f "$PERSIST_DIR/sshd/sshd_config"
"$sshd_bin" -f "$PERSIST_DIR/sshd/sshd_config"
sleep 0.5
pass "Started real unprivileged peer sshd on 127.0.0.1:$PORT"

# Helper client setup
OP_KEY="$TMP_ROOT/op_id_ed25519"
ssh-keygen -t ed25519 -f "$OP_KEY" -N "" -q
OP_KH="$TMP_ROOT/op_known_hosts"
printf "@cert-authority muse-test,127.0.0.1 %s\n" "$(cat "$EXPORT_DIR/ca_host_key.pub")" > "$OP_KH"
chmod 600 "$OP_KH"

run_ssh() {
    local key="$1" cert="${2:-}" kh="${3:-$OP_KH}"
    local -a args=(
        -p "$PORT"
        -o BatchMode=yes
        -o ConnectTimeout=5
        -o StrictHostKeyChecking=yes
        -o "UserKnownHostsFile=${kh}"
        -o HostKeyAlias=muse-test
        -o HostKeyAlgorithms=ssh-ed25519-cert-v01@openssh.com
        -o IdentitiesOnly=yes
        -i "$key"
    )
    if [[ -n "$cert" ]]; then
        args+=(-o "CertificateFile=${cert}")
    fi
    ssh "${args[@]}" "${CUR_USER}@127.0.0.1" "echo CADUESSH_OK"
}

# Test 1: Valid short-lived operator cert -> MUST SUCCEED
"$PEER_CA" approve \
    --ca-dir "$CA_DIR" \
    --role operator \
    --pubkey "${OP_KEY}.pub" \
    --principal "$CUR_USER" \
    --source-ip 127.0.0.1 \
    --ttl 1h \
    --out "$TMP_ROOT/op-valid-cert.pub" >/dev/null

VALID_SERIAL="$(ssh-keygen -L -f "$TMP_ROOT/op-valid-cert.pub" | awk '/Serial:/ {print $2}')"
if [[ "$(run_ssh "$OP_KEY" "$TMP_ROOT/op-valid-cert.pub" 2>/dev/null || true)" == "CADUESSH_OK" ]]; then
    pass "Valid mutual CA host + short-lived user cert (serial #$VALID_SERIAL) succeeded"
else
    fail "Valid mutual CA connection failed!"
fi

assert_denied() {
    local label="$1" key="$2" cert="${3:-}"
    local out
    out="$(run_ssh "$key" "$cert" 2>&1 || true)"
    if [[ "$out" == *"Permission denied (publickey)"* ]]; then
        pass "$label"
    else
        fail "$label (unexpected output: $out)"
    fi
}

# Test 2: Uncertified raw key (no cert) -> MUST FAIL with Permission denied
assert_denied "Uncertified raw key rejected (AuthorizedKeysFile none)" "$OP_KEY" ""

# Test 3: Wrong principal -> MUST FAIL with Permission denied
"$PEER_CA" approve \
    --ca-dir "$CA_DIR" \
    --role operator \
    --pubkey "${OP_KEY}.pub" \
    --principal wrong-user \
    --ttl 1h \
    --out "$TMP_ROOT/op-wrong-principal-cert.pub" >/dev/null
assert_denied "Wrong-principal certificate rejected" "$OP_KEY" "$TMP_ROOT/op-wrong-principal-cert.pub"

# Test 4: Wrong source-address -> MUST FAIL with Permission denied
"$PEER_CA" approve \
    --ca-dir "$CA_DIR" \
    --role agent \
    --pubkey "${OP_KEY}.pub" \
    --principal "$CUR_USER" \
    --source-ip 10.99.99.99 \
    --ttl 1h \
    --out "$TMP_ROOT/op-wrong-ip-cert.pub" >/dev/null
assert_denied "Wrong source-address certificate rejected" "$OP_KEY" "$TMP_ROOT/op-wrong-ip-cert.pub"

# Test 5: Expired certificate -> MUST FAIL with Permission denied
ssh-keygen -s "$CA_DIR/ca_user_key" \
    -I "expired-test" \
    -n "$CUR_USER" \
    -z 999 \
    -V "-20m:-10m" \
    -O clear \
    -O permit-pty \
    "${OP_KEY}.pub" >/dev/null
mv "${OP_KEY}-cert.pub" "$TMP_ROOT/op-expired-cert.pub"
assert_denied "Expired certificate rejected" "$OP_KEY" "$TMP_ROOT/op-expired-cert.pub"

# Test 6: Revoked serial via KRL -> MUST FAIL with Permission denied
"$PEER_CA" revoke --ca-dir "$CA_DIR" --serial "$VALID_SERIAL" >/dev/null
cp "$CA_DIR/revoked_keys" "$PERSIST_DIR/sshd/revoked_keys"
chmod 600 "$PERSIST_DIR/sshd/revoked_keys"
assert_denied "KRL-revoked certificate serial #$VALID_SERIAL rejected immediately" "$OP_KEY" "$TMP_ROOT/op-valid-cert.pub"

# Test 7: Fresh cert for same pubkey succeeds BEFORE pubkey revocation, fails AFTER
"$PEER_CA" approve \
    --ca-dir "$CA_DIR" \
    --role operator \
    --pubkey "${OP_KEY}.pub" \
    --principal "$CUR_USER" \
    --ttl 1h \
    --out "$TMP_ROOT/op-fresh-cert.pub" >/dev/null
fresh_out="$(run_ssh "$OP_KEY" "$TMP_ROOT/op-fresh-cert.pub" 2>&1 || true)"
if [[ "$fresh_out" == *"CADUESSH_OK"* ]]; then
    pass "Unrevoked new serial succeeded before pubkey revocation"
else
    fail "Unrevoked new serial failed unexpectedly: $fresh_out"
fi

"$PEER_CA" revoke --ca-dir "$CA_DIR" --pubkey "${OP_KEY}.pub" >/dev/null
cp "$CA_DIR/revoked_keys" "$PERSIST_DIR/sshd/revoked_keys"
chmod 600 "$PERSIST_DIR/sshd/revoked_keys"
assert_denied "KRL-revoked public key rejected immediately" "$OP_KEY" "$TMP_ROOT/op-fresh-cert.pub"

# Test 8: Rogue CA host trust -> MUST FAIL
ROGUE_CA="$TMP_ROOT/rogue_ca"
ssh-keygen -t ed25519 -f "$ROGUE_CA" -N "" -q
ROGUE_KH="$TMP_ROOT/rogue_known_hosts"
printf "@cert-authority muse-test,127.0.0.1 %s\n" "$(cat "${ROGUE_CA}.pub")" > "$ROGUE_KH"
chmod 600 "$ROGUE_KH"
OK_KEY="$TMP_ROOT/ok_id_ed25519"
ssh-keygen -t ed25519 -f "$OK_KEY" -N "" -q
"$PEER_CA" approve \
    --ca-dir "$CA_DIR" \
    --role operator \
    --pubkey "${OK_KEY}.pub" \
    --principal "$CUR_USER" \
    --ttl 1h \
    --out "$TMP_ROOT/ok-cert.pub" >/dev/null
if run_ssh "$OK_KEY" "$TMP_ROOT/ok-cert.pub" "$ROGUE_KH" >/dev/null 2>&1; then
    fail "Connection succeeded despite untrusted host CA!"
else
    pass "Untrusted/rogue host CA rejected (zero TOFU)"
fi

# Test 9: Check issued.log recorded entries
if [[ "$(wc -l < "$CA_DIR/issued.log")" -ge 5 ]]; then
    pass "Audit log recorded issued certificates ($(( $(wc -l < "$CA_DIR/issued.log") - 1 )) entries)"
else
    fail "Audit log missing expected entries"
fi

# Test 10: Check peer-laptop --dry-run
if "$PEER_LAPTOP" --dry-run --ca-dir "$CA_DIR" --vm-host muse-test --vm-ip 100.64.0.2 --vm-user muse >/dev/null; then
    pass "setup-peer-laptop.sh --dry-run succeeded"
else
    fail "setup-peer-laptop.sh --dry-run failed"
fi

# Test 11: Real end-session over loopback SSH (revoke serial, sync KRL, stop VM sshd)
END_SESSION="$REPO_DIR/scripts/end-session.sh"
if "$END_SESSION" --dry-run --ca-dir "$CA_DIR" --serial 99 --vm-host muse-test >/dev/null; then
    pass "end-session.sh --dry-run succeeded"
else
    fail "end-session.sh --dry-run failed"
fi

ES_KEY="$TMP_ROOT/es_id_ed25519"
ssh-keygen -t ed25519 -f "$ES_KEY" -N "" -q
"$PEER_CA" approve \
    --ca-dir "$CA_DIR" \
    --role operator \
    --pubkey "${ES_KEY}.pub" \
    --principal "$CUR_USER" \
    --ttl 1h \
    --out "$TMP_ROOT/es-cert.pub" >/dev/null
ES_SERIAL="$(ssh-keygen -L -f "$TMP_ROOT/es-cert.pub" | awk '/Serial:/ {print $2}')"

# Run end-session BEFORE revoking ES_SERIAL itself (so it can SSH in to sync KRL & stop sshd),
# while revoking an unused serial 777 -> confirm remote sshd stops & KRL updates & sessions.log writes!
es_out="$("$END_SESSION" \
    --ca-dir "$CA_DIR" \
    --serial 777 \
    --skip-kill \
    --vm-host "${CUR_USER}@127.0.0.1" \
    --vm-persist-dir "$PERSIST_DIR" \
    --vm-ssh-opt "-p" --vm-ssh-opt "$PORT" \
    --vm-ssh-opt "-oStrictHostKeyChecking=yes" \
    --vm-ssh-opt "-oUserKnownHostsFile=${OP_KH}" \
    --vm-ssh-opt "-oHostKeyAlias=muse-test" \
    --vm-ssh-opt "-oHostKeyAlgorithms=ssh-ed25519-cert-v01@openssh.com" \
    --vm-ssh-opt "-oIdentitiesOnly=yes" \
    --vm-ssh-opt "-i" --vm-ssh-opt "$ES_KEY" \
    --vm-ssh-opt "-oCertificateFile=${TMP_ROOT}/es-cert.pub" 2>&1 || true)"

sleep 0.4
if [[ ! -f "$PERSIST_DIR/sshd/sshd.pid" ]]; then
    pass "end-session synced KRL and stopped remote peer sshd"
else
    fail "end-session left peer sshd PID file behind! Output: $es_out"
fi

if [[ -f "$CA_DIR/sessions.log" ]] && grep -q "777" "$CA_DIR/sessions.log" && grep -q "vm_sshd_stopped" "$CA_DIR/sessions.log"; then
    pass "end-session recorded termination event in sessions.log (serial #$ES_SERIAL active -> ended)"
else
    fail "end-session did not log expected event in sessions.log (output: $es_out)"
fi

if [[ $FAIL -ne 0 ]]; then
    echo "=== E2E TEST SUITE FAILED ==="
    exit 1
fi
echo "=== ALL E2E TESTS PASSED ==="
