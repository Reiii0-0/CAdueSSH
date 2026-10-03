#!/usr/bin/env bash
# CAdueSSH - CA Key Transfer Utility (v2.0)

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PROJECT_DIR/scripts/common.sh"

log_step "CA Key Transfer Guide"

echo "To securely transfer the CA public key to clients, you can:"
echo "1. Display it locally and copy-paste it:"
echo "   cat $PROJECT_DIR/ca/ca_host_key.pub"
echo ""
echo "2. Serve it temporarily over HTTP (requires python3):"
echo "   cd $PROJECT_DIR/ca && python3 -m http.server 8080"
echo "   (Then download on client using: curl -O http://<server-ip>:8080/ca_host_key.pub)"
echo ""
echo "3. Use standard scp if you have password auth temporarily enabled."
echo ""
log_success "Done."
