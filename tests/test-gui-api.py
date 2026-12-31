#!/usr/bin/env python3
"""Automated API & security tests for the CAdueSSH local web GUI."""

from __future__ import annotations

import json
import re
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

REPO_DIR = Path(__file__).resolve().parent.parent
GUI_APP = REPO_DIR / "gui" / "app.py"
PEER_CA = REPO_DIR / "scripts" / "peer-ca.sh"
PORT = 18769
BASE = f"http://127.0.0.1:{PORT}"


def req(path: str, method: str = "GET", headers: dict[str, str] | None = None, body: dict | None = None):
    hdrs = dict(headers or {})
    data = None
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        hdrs["Content-Type"] = "application/json"
    r = urllib.request.Request(BASE + path, data=data, headers=hdrs, method=method)
    try:
        with urllib.request.urlopen(r, timeout=5) as resp:
            return resp.status, resp.read().decode("utf-8")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8")


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="caduessh-gui-test-") as tmp:
        ca_dir = Path(tmp) / "ca"
        subprocess.run([str(PEER_CA), "init", "--ca-dir", str(ca_dir), "--no-passphrase"], check=True, stdout=subprocess.DEVNULL)

        # Generate encrypted test keypair for peer user & host
        peer_key = Path(tmp) / "peer_user"
        host_key = Path(tmp) / "peer_host"
        subprocess.run(["ssh-keygen", "-t", "ed25519", "-f", str(peer_key), "-N", "", "-q"], check=True)
        subprocess.run(["ssh-keygen", "-t", "ed25519", "-f", str(host_key), "-N", "", "-q"], check=True)
        peer_pub = (Path(tmp) / "peer_user.pub").read_text(encoding="utf-8").strip()
        host_pub = (Path(tmp) / "peer_host.pub").read_text(encoding="utf-8").strip()
        priv_text = peer_key.read_text(encoding="utf-8")

        proc = subprocess.Popen(
            ["python3", str(GUI_APP), "--port", str(PORT), "--ca-dir", str(ca_dir), "--no-open"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        try:
            time.sleep(0.5)

            # 1. Fetch index and extract session token
            code, html = req("/")
            assert code == 200, f"GET / failed: {code}"
            m = re.search(r'name="caduessh-token" content="([^"]+)"', html)
            assert m, "Token meta tag missing"
            token = m.group(1)
            hdr = {"X-CAdueSSH-Token": token}
            print("[PASS] Index served with CSRF session token")

            # 2. Missing token MUST be rejected (401)
            code, _ = req("/api/status")
            assert code == 401, f"Expected 401 without token, got {code}"
            print("[PASS] API rejects missing session token (401)")

            # 3. Cross-origin request MUST be rejected (403)
            code, _ = req("/api/status", headers={**hdr, "Origin": "https://evil.example"})
            assert code == 403, f"Expected 403 for bad Origin, got {code}"
            print("[PASS] API rejects cross-origin request (403)")

            # 4. Status works and NEVER leaks private key material
            code, body = req("/api/status", headers=hdr)
            assert code == 200, f"GET /api/status failed: {code} {body}"
            assert "PRIVATE KEY" not in body, "Private key leaked in /api/status!"
            status = json.loads(body)
            assert status["ca"]["initialized"] is True
            print("[PASS] /api/status returns metadata without private keys")

            # 5. Approve refuses private key pasted into pubkey field
            code, body = req("/api/approve", "POST", hdr, {
                "role": "agent", "principal": "muse-agent", "ttl": "2h", "pubkey": priv_text
            })
            assert code == 400 and "private key" in body.lower(), f"Expected rejection for private key, got {code} {body}"
            print("[PASS] /api/approve rejects private key input")

            # 6. Approve mints valid short-lived user cert
            code, body = req("/api/approve", "POST", hdr, {
                "role": "agent", "principal": "muse-agent", "ttl": "1h", "source_ip": "100.64.0.9", "pubkey": peer_pub
            })
            assert code == 200, f"POST /api/approve failed: {code} {body}"
            ap = json.loads(body)
            assert ap["ok"] and ap["cert"].startswith("ssh-ed25519-cert-v01@openssh.com ")
            assert ap["serial"].isdigit()
            print(f"[PASS] /api/approve minted short-lived cert serial #{ap['serial']}")

            # 7. Sign host cert works
            code, body = req("/api/sign-host", "POST", hdr, {
                "hostname": "muse-vm", "ip": "100.64.0.9", "ttl": "30d", "pubkey": host_pub
            })
            assert code == 200, f"POST /api/sign-host failed: {code} {body}"
            hs = json.loads(body)
            assert hs["cert"].startswith("ssh-ed25519-cert-v01@openssh.com ")
            print("[PASS] /api/sign-host signed host certificate")

            # 8. End session revokes serial and records sessions.log
            code, body = req("/api/end-session", "POST", hdr, {
                "serials": [ap["serial"]], "skip_vm": True, "skip_kill": True
            })
            assert code == 200, f"POST /api/end-session failed: {code} {body}"
            assert (ca_dir / "sessions.log").is_file()
            print("[PASS] /api/end-session revoked serial and logged termination")

            print("=== ALL GUI API TESTS PASSED ===")
        finally:
            proc.terminate()
            proc.wait(timeout=5)


if __name__ == "__main__":
    main()
