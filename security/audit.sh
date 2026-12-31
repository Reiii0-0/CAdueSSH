#!/usr/bin/env bash
# CAdueSSH - Security Audit (v2.0)

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PROJECT_DIR/scripts/common.sh"
require_root
load_config

log_step "Running Security Audit for ${SSH_SERVER_HOSTNAME}"

SCORE=10

echo "----------------------------------------"
echo "        SECURITY AUDIT REPORT           "
echo "----------------------------------------"

# Check SSH service
SSH_SVC=$(get_ssh_service_name)
if systemctl is-active --quiet "$SSH_SVC"; then
    echo "[PASS] SSH Service running"
else
    echo "[FAIL] SSH Service inactive"
    SCORE=$((SCORE-2))
fi

# Check Root Login disabled
if grep -q "^PermitRootLogin no" /etc/ssh/sshd_config /etc/ssh/sshd_config.d/* 2>/dev/null; then
    echo "[PASS] Root login disabled"
else
    echo "[FAIL] Root login may be enabled"
    SCORE=$((SCORE-2))
fi

# Check password auth disabled
if grep -q "^PasswordAuthentication no" /etc/ssh/sshd_config /etc/ssh/sshd_config.d/* 2>/dev/null; then
    echo "[PASS] Password authentication disabled"
else
    echo "[FAIL] Password authentication may be enabled"
    SCORE=$((SCORE-3))
fi

# Check CA user key and signed host certificate
if [[ -f "/etc/ssh/ca_user_key.pub" && -f "/etc/ssh/ssh_host_ed25519_key-cert.pub" ]]; then
    echo "[PASS] CA user public key and signed host certificate deployed"
else
    echo "[FAIL] CA user key (/etc/ssh/ca_user_key.pub) or host cert (/etc/ssh/ssh_host_ed25519_key-cert.pub) missing"
    SCORE=$((SCORE-2))
fi

# Optional bidirectional peer hardening check
if [[ -f "/etc/ssh/sshd_config.d/60-caduessh-peer.conf" ]]; then
    if grep -q "AuthorizedKeysFile none" /etc/ssh/sshd_config.d/60-caduessh-peer.conf \
        && [[ -f "/etc/ssh/ca/revoked_keys" ]]; then
        echo "[PASS] Peer agent cert-only enforcement and KRL active"
    else
        echo "[WARN] Peer drop-in present but missing AuthorizedKeysFile none or KRL"
        SCORE=$((SCORE-1))
    fi
fi

echo "----------------------------------------"
echo "Overall Security Score: $SCORE/10"
if [[ $SCORE -ge 8 ]]; then
    log_success "Security posture is GOOD."
else
    log_warn "Security posture needs IMPROVEMENT. Run security/doctor.sh"
fi

