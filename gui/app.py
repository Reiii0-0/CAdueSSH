#!/usr/bin/env python3
"""
CAdueSSH — Local-Only Web Control Panel (zero external dependencies).

Security guarantees:
- Binds strictly to 127.0.0.1 (refuses non-loopback addresses).
- Per-launch cryptographic session token checked via hmac.compare_digest.
- Validates Host & Origin headers to prevent DNS rebinding and CSRF.
- Invokes bash scripts with shell=False and strict input validation.
- Never reads, returns, or logs CA private keys or passphrases.
"""

from __future__ import annotations

import argparse
import hmac
import json
import os
import re
import secrets
import shutil
import stat
import subprocess
import tempfile
import webbrowser
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

REPO_DIR = Path(__file__).resolve().parent.parent
GUI_DIR = Path(__file__).resolve().parent
INDEX_PATH = GUI_DIR / "index.html"
PEER_CA_SCRIPT = REPO_DIR / "scripts" / "peer-ca.sh"
END_SESSION_SCRIPT = REPO_DIR / "scripts" / "end-session.sh"

RE_TTL = re.compile(r"^\+?[0-9]+[smhdw]$")
RE_IDENT = re.compile(r"^[A-Za-z0-9._@-]{1,64}$")
RE_HOSTNAME = re.compile(r"^[A-Za-z0-9._-]{1,128}$")
RE_IP_CIDR = re.compile(r"^[0-9]{1,3}(\.[0-9]{1,3}){3}(/[0-9]{1,2})?$")
RE_SERIAL = re.compile(r"^[0-9]+$")


def parse_env_file(path: Path) -> dict[str, str]:
    data: dict[str, str] = {}
    if not path.is_file():
        return data
    for raw in path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.strip()
        v = v.split("#", 1)[0].strip().strip('"').strip("'")
        data[k] = v
    return data


def read_tsv(path: Path) -> list[dict[str, str]]:
    if not path.is_file():
        return []
    lines = [ln for ln in path.read_text(encoding="utf-8", errors="ignore").splitlines() if ln.strip()]
    if len(lines) < 2:
        return []
    headers = lines[0].split("\t")
    rows: list[dict[str, str]] = []
    for ln in lines[1:]:
        parts = ln.split("\t")
        rows.append({headers[i]: (parts[i] if i < len(parts) else "") for i in range(len(headers))})
    rows.reverse()
    return rows


def check_key_encrypted(key_path: Path) -> bool | None:
    if not key_path.is_file():
        return None
    try:
        res = subprocess.run(
            ["ssh-keygen", "-y", "-P", "", "-f", str(key_path)],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
            check=False,
        )
        return res.returncode != 0
    except OSError:
        return None


def validate_pubkey_text(text: str) -> str:
    cleaned = text.strip()
    if not cleaned:
        raise ValueError("Public key is required.")
    if "PRIVATE KEY" in cleaned:
        raise ValueError("Refusing private key input! Paste ONLY the *.pub public key.")
    lines = [ln.strip() for ln in cleaned.splitlines() if ln.strip()]
    if len(lines) != 1:
        raise ValueError("Provide exactly one OpenSSH public key line.")
    allowed_prefixes = (
        "ssh-ed25519 ",
        "ecdsa-sha2-nistp256 ",
        "ecdsa-sha2-nistp384 ",
        "ecdsa-sha2-nistp521 ",
        "ssh-rsa ",
    )
    if not lines[0].startswith(allowed_prefixes):
        raise ValueError("Unsupported or invalid OpenSSH public key format.")
    return lines[0]


def run_with_optional_passphrase(cmd: list[str], passphrase: str | None = None, timeout: int = 20) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    askpass_path: Path | None = None
    try:
        if passphrase:
            fd, raw_path = tempfile.mkstemp(prefix="caduessh-askpass-")
            askpass_path = Path(raw_path)
            os.write(fd, b"#!/bin/sh\nprintf '%s\\n' \"$CADUESSH_ASKPASS_SECRET\"\n")
            os.close(fd)
            os.chmod(askpass_path, stat.S_IRWXU)
            env["CADUESSH_ASKPASS_SECRET"] = passphrase
            env["SSH_ASKPASS"] = str(askpass_path)
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["DISPLAY"] = env.get("DISPLAY", ":0")
        return subprocess.run(
            cmd,
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            timeout=timeout,
            check=False,
        )
    finally:
        env.pop("CADUESSH_ASKPASS_SECRET", None)
        if askpass_path and askpass_path.exists():
            try:
                askpass_path.unlink()
            except OSError:
                pass


def get_service_active(units: list[str]) -> str:
    if not shutil.which("systemctl"):
        return "unknown"
    for unit in units:
        res = subprocess.run(
            ["systemctl", "is-active", unit],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=3,
            check=False,
        )
        state = res.stdout.strip()
        if state == "active":
            return "active"
    return "inactive"


def get_tailscale_info() -> dict[str, Any]:
    if not shutil.which("tailscale"):
        return {"installed": False, "ip": "", "peers": []}
    try:
        res = subprocess.run(
            ["tailscale", "status", "--json"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=4,
            check=False,
        )
        if res.returncode != 0 or not res.stdout.strip():
            return {"installed": True, "ip": "", "peers": []}
        payload = json.loads(res.stdout)
        self_ips = payload.get("Self", {}).get("TailscaleIPs", [])
        self_ip = next((ip for ip in self_ips if "." in ip), self_ips[0] if self_ips else "")
        peers = []
        for peer in (payload.get("Peer") or {}).values():
            pips = peer.get("TailscaleIPs", [])
            pip = next((ip for ip in pips if "." in ip), pips[0] if pips else "")
            peers.append({
                "hostname": peer.get("HostName", ""),
                "os": peer.get("OS", ""),
                "ip": pip,
                "online": bool(peer.get("Online", False)),
            })
        peers.sort(key=lambda p: (not p["online"], p["hostname"].lower()))
        return {"installed": True, "ip": self_ip, "peers": peers}
    except Exception:
        return {"installed": True, "ip": "", "peers": []}


class AppState:
    def __init__(self, ca_dir: Path, port: int, token: str) -> None:
        self.ca_dir = ca_dir.resolve()
        self.port = port
        self.token = token
        self.allowed_hosts = {f"127.0.0.1:{port}", f"localhost:{port}"}
        self.allowed_origins = {f"http://127.0.0.1:{port}", f"http://localhost:{port}"}

    def build_status(self) -> dict[str, Any]:
        cfg = parse_env_file(REPO_DIR / "config.env")
        ca_host_pub_file = self.ca_dir / "ca_host_key.pub"
        ca_user_pub_file = self.ca_dir / "ca_user_key.pub"
        ca_host_key_file = self.ca_dir / "ca_host_key"
        ca_user_key_file = self.ca_dir / "ca_user_key"
        krl_file = self.ca_dir / "revoked_keys"

        return {
            "ca": {
                "dir": str(self.ca_dir),
                "initialized": ca_host_key_file.is_file() and ca_user_key_file.is_file(),
                "host_key_encrypted": check_key_encrypted(ca_host_key_file),
                "user_key_encrypted": check_key_encrypted(ca_user_key_file),
                "krl_present": krl_file.is_file(),
                "ca_host_pub": ca_host_pub_file.read_text(encoding="utf-8").strip() if ca_host_pub_file.is_file() else "",
                "ca_user_pub": ca_user_pub_file.read_text(encoding="utf-8").strip() if ca_user_pub_file.is_file() else "",
            },
            "system": {
                "hostname": os.uname().nodename,
                "sshd": get_service_active(["sshd", "ssh"]),
                "is_root": os.geteuid() == 0,
                "tailscale": get_tailscale_info(),
            },
            "defaults": {
                "vm_host": cfg.get("PEER_VM_HOSTNAME", "muse-vm"),
                "vm_ip": cfg.get("PEER_VM_IP", ""),
                "vm_user": cfg.get("PEER_VM_USER", ""),
                "vm_port": cfg.get("PEER_VM_PORT", "2222"),
                "agent_user": cfg.get("PEER_AGENT_USER", "muse-agent"),
                "agent_principal": cfg.get("PEER_AGENT_PRINCIPAL", "muse-agent"),
                "agent_ttl": cfg.get("PEER_AGENT_CERT_TTL", "2h"),
                "operator_ttl": cfg.get("PEER_OPERATOR_CERT_TTL", "8h"),
                "host_ttl": cfg.get("PEER_HOST_CERT_TTL", "90d"),
            },
            "certs": read_tsv(self.ca_dir / "issued.log"),
            "sessions": read_tsv(self.ca_dir / "sessions.log"),
        }


def make_handler(state: AppState):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
            return

        def _send_security_headers(self) -> None:
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("X-Frame-Options", "DENY")
            self.send_header("Cache-Control", "no-store")
            self.send_header(
                "Content-Security-Policy",
                "default-src 'self'; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; connect-src 'self'; img-src 'self' data:",
            )

        def _send_json(self, code: int, payload: dict[str, Any]) -> None:
            body = json.dumps(payload).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self._send_security_headers()
            self.end_headers()
            self.wfile.write(body)

        def _check_host_and_origin(self) -> bool:
            host = self.headers.get("Host", "")
            if host not in state.allowed_hosts:
                self._send_json(HTTPStatus.FORBIDDEN, {"ok": False, "error": "Invalid Host header."})
                return False
            origin = self.headers.get("Origin")
            if origin is not None and origin not in state.allowed_origins:
                self._send_json(HTTPStatus.FORBIDDEN, {"ok": False, "error": "Invalid Origin header."})
                return False
            return True

        def _check_token(self) -> bool:
            token = self.headers.get("X-CAdueSSH-Token", "")
            if not token or not hmac.compare_digest(token, state.token):
                self._send_json(HTTPStatus.UNAUTHORIZED, {"ok": False, "error": "Missing or invalid session token."})
                return False
            return True

        def _read_json(self) -> dict[str, Any]:
            length = int(self.headers.get("Content-Length", "0"))
            if length > 65536:
                raise ValueError("Payload too large.")
            raw = self.rfile.read(length) if length > 0 else b"{}"
            data = json.loads(raw.decode("utf-8"))
            if not isinstance(data, dict):
                raise ValueError("JSON object expected.")
            return data

        def do_GET(self) -> None:  # noqa: N802
            if not self._check_host_and_origin():
                return
            path = self.path.split("?", 1)[0]
            if path == "/":
                html = INDEX_PATH.read_text(encoding="utf-8")
                html = html.replace("__CADUESSH_TOKEN__", state.token)
                body = html.encode("utf-8")
                self.send_response(HTTPStatus.OK)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self._send_security_headers()
                self.end_headers()
                self.wfile.write(body)
                return
            if path == "/api/status":
                if not self._check_token():
                    return
                self._send_json(HTTPStatus.OK, {"ok": True, **state.build_status()})
                return
            self._send_json(HTTPStatus.NOT_FOUND, {"ok": False, "error": "Not found."})

        def do_POST(self) -> None:  # noqa: N802
            if not self._check_host_and_origin() or not self._check_token():
                return
            path = self.path.split("?", 1)[0]
            try:
                data = self._read_json()
                if path == "/api/approve":
                    self._handle_approve(data)
                elif path == "/api/sign-host":
                    self._handle_sign_host(data)
                elif path == "/api/revoke":
                    self._handle_revoke(data)
                elif path == "/api/end-session":
                    self._handle_end_session(data)
                else:
                    self._send_json(HTTPStatus.NOT_FOUND, {"ok": False, "error": "Not found."})
            except ValueError as exc:
                self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": str(exc)})
            except Exception as exc:
                self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"ok": False, "error": f"Internal error: {exc}"})

        def _handle_approve(self, data: dict[str, Any]) -> None:
            role = str(data.get("role", "")).strip()
            if role not in ("agent", "operator"):
                raise ValueError("role must be 'agent' or 'operator'.")
            pubkey = validate_pubkey_text(str(data.get("pubkey", "")))
            principal = str(data.get("principal", "")).strip()
            if not RE_IDENT.match(principal):
                raise ValueError("Invalid principal name.")
            ttl = str(data.get("ttl", "2h" if role == "agent" else "8h")).strip()
            if not RE_TTL.match(ttl):
                raise ValueError("Invalid TTL format (use e.g. 30m, 2h, 8h, 1d).")
            source_ip = str(data.get("source_ip", "")).strip()
            if source_ip and not RE_IP_CIDR.match(source_ip):
                raise ValueError("Invalid source IP/CIDR.")
            force_cmd = str(data.get("force_command", "")).strip()
            if any(c in force_cmd for c in ("\n", "\r", "\0")):
                raise ValueError("Invalid characters in force_command.")
            no_pty = bool(data.get("no_pty", False))
            passphrase = str(data.get("passphrase", ""))

            with tempfile.TemporaryDirectory(prefix="caduessh-gui-") as tmp:
                pub_path = Path(tmp) / "user.pub"
                out_path = Path(tmp) / "user-cert.pub"
                pub_path.write_text(pubkey + "\n", encoding="utf-8")
                cmd = [
                    str(PEER_CA_SCRIPT),
                    "approve",
                    "--ca-dir", str(state.ca_dir),
                    "--role", role,
                    "--pubkey", str(pub_path),
                    "--principal", principal,
                    "--ttl", ttl,
                    "--out", str(out_path),
                ]
                if source_ip:
                    cmd += ["--source-ip", source_ip]
                if force_cmd:
                    cmd += ["--force-command", force_cmd]
                if no_pty:
                    cmd += ["--no-pty"]

                res = run_with_optional_passphrase(cmd, passphrase=passphrase or None)
                if res.returncode != 0 or not out_path.is_file():
                    self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": res.stdout.strip() or "Signing failed."})
                    return

                cert_text = out_path.read_text(encoding="utf-8").strip()
                insp = subprocess.run(
                    ["ssh-keygen", "-L", "-f", str(out_path)],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    timeout=5,
                    check=False,
                )
                serial_match = re.search(r"Serial:\s+([0-9]+)", insp.stdout)
                self._send_json(HTTPStatus.OK, {
                    "ok": True,
                    "serial": serial_match.group(1) if serial_match else "",
                    "cert": cert_text,
                    "cert_info": insp.stdout.strip(),
                    "output": res.stdout.strip(),
                })

        def _handle_sign_host(self, data: dict[str, Any]) -> None:
            pubkey = validate_pubkey_text(str(data.get("pubkey", "")))
            hostname = str(data.get("hostname", "")).strip()
            if not RE_HOSTNAME.match(hostname):
                raise ValueError("Invalid hostname.")
            ip = str(data.get("ip", "")).strip()
            if ip and not RE_IP_CIDR.match(ip.split("/")[0]):
                raise ValueError("Invalid IP address.")
            ttl = str(data.get("ttl", "90d")).strip()
            if not RE_TTL.match(ttl):
                raise ValueError("Invalid TTL format (use e.g. 30d, 90d).")
            passphrase = str(data.get("passphrase", ""))

            with tempfile.TemporaryDirectory(prefix="caduessh-gui-") as tmp:
                pub_path = Path(tmp) / "host.pub"
                out_path = Path(tmp) / "host-cert.pub"
                pub_path.write_text(pubkey + "\n", encoding="utf-8")
                cmd = [
                    str(PEER_CA_SCRIPT),
                    "sign-host",
                    "--ca-dir", str(state.ca_dir),
                    "--pubkey", str(pub_path),
                    "--hostname", hostname,
                    "--ttl", ttl,
                    "--out", str(out_path),
                ]
                if ip:
                    cmd += ["--ip", ip]

                res = run_with_optional_passphrase(cmd, passphrase=passphrase or None)
                if res.returncode != 0 or not out_path.is_file():
                    self._send_json(HTTPStatus.BAD_REQUEST, {"ok": False, "error": res.stdout.strip() or "Host signing failed."})
                    return

                cert_text = out_path.read_text(encoding="utf-8").strip()
                insp = subprocess.run(
                    ["ssh-keygen", "-L", "-f", str(out_path)],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    timeout=5,
                    check=False,
                )
                self._send_json(HTTPStatus.OK, {
                    "ok": True,
                    "cert": cert_text,
                    "cert_info": insp.stdout.strip(),
                    "output": res.stdout.strip(),
                })

        def _handle_revoke(self, data: dict[str, Any]) -> None:
            serial = str(data.get("serial", "")).strip()
            pubkey_raw = str(data.get("pubkey", "")).strip()
            if not serial and not pubkey_raw:
                raise ValueError("Provide a serial or public key to revoke.")

            cmd = [str(PEER_CA_SCRIPT), "revoke", "--ca-dir", str(state.ca_dir)]
            with tempfile.TemporaryDirectory(prefix="caduessh-gui-") as tmp:
                if serial:
                    if not RE_SERIAL.match(serial):
                        raise ValueError("Serial must be numeric.")
                    cmd += ["--serial", serial]
                if pubkey_raw:
                    pk = validate_pubkey_text(pubkey_raw)
                    pk_path = Path(tmp) / "revoke.pub"
                    pk_path.write_text(pk + "\n", encoding="utf-8")
                    cmd += ["--pubkey", str(pk_path)]
                if os.geteuid() == 0:
                    cmd += ["--deploy-system"]
                res = run_with_optional_passphrase(cmd)
                self._send_json(
                    HTTPStatus.OK if res.returncode == 0 else HTTPStatus.BAD_REQUEST,
                    {"ok": res.returncode == 0, "output": res.stdout.strip()},
                )

        def _handle_end_session(self, data: dict[str, Any]) -> None:
            serials = data.get("serials") or []
            if not isinstance(serials, list):
                raise ValueError("serials must be a list.")
            cmd = [str(END_SESSION_SCRIPT), "--ca-dir", str(state.ca_dir)]
            for raw_s in serials:
                s = str(raw_s).strip()
                if not s:
                    continue
                if not RE_SERIAL.match(s):
                    raise ValueError(f"Invalid serial: {s}")
                cmd += ["--serial", s]

            agent_user = str(data.get("agent_user", "")).strip()
            if agent_user:
                if not RE_IDENT.match(agent_user):
                    raise ValueError("Invalid agent_user.")
                cmd += ["--agent-user", agent_user]
            vm_host = str(data.get("vm_host", "")).strip()
            if vm_host:
                if not RE_HOSTNAME.match(vm_host):
                    raise ValueError("Invalid vm_host.")
                cmd += ["--vm-host", vm_host]
            if data.get("skip_vm"):
                cmd += ["--skip-vm"]
            if data.get("skip_kill"):
                cmd += ["--skip-kill"]
            if data.get("keep_vm_sshd"):
                cmd += ["--keep-vm-sshd"]
            if os.geteuid() == 0:
                cmd += ["--deploy-system"]

            res = run_with_optional_passphrase(cmd, timeout=30)
            self._send_json(
                HTTPStatus.OK if res.returncode == 0 else HTTPStatus.BAD_REQUEST,
                {"ok": res.returncode == 0, "output": res.stdout.strip()},
            )

    return Handler


def main() -> None:
    parser = argparse.ArgumentParser(description="CAdueSSH local-only web control panel")
    parser.add_argument("--port", type=int, default=8765, help="Localhost port (default: 8765)")
    parser.add_argument("--ca-dir", default=str(REPO_DIR / "ca"), help="Master CA directory")
    parser.add_argument("--no-open", action="store_true", help="Do not auto-open browser")
    args = parser.parse_args()

    token = secrets.token_urlsafe(32)
    state = AppState(ca_dir=Path(args.ca_dir), port=args.port, token=token)
    server = ThreadingHTTPServer(("127.0.0.1", args.port), make_handler(state))
    url = f"http://127.0.0.1:{args.port}/"
    print(f"CAdueSSH GUI running locally at {url}")
    print("Bound strictly to 127.0.0.1 — press Ctrl+C to stop.")
    if not args.no_open:
        try:
            webbrowser.open(url)
        except Exception:
            pass
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopping CAdueSSH GUI.")
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
