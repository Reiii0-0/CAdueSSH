# CAdueSSH
> Secure SSH tunneling between any two devices with zero-trust architecture.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://opensource.org/licenses/MIT)
[![Shell](https://img.shields.io/badge/Shell-Bash-green.svg)](https://gnu.org/software/bash)
[![Platform](https://img.shields.io/badge/Platform-Linux%20%7C%20Android-lightgrey.svg)]()
[![Security](https://img.shields.io/badge/Security-7--Layer-red.svg)]()

CAdueSSH is a zero-configuration, secure-by-default mesh SSH networking solution. It creates an impenetrable tunnel between devices using Tailscale's WireGuard mesh and enforces strict access controls with an SSH Certificate Authority (CA). By eliminating Trust On First Use (TOFU) and leveraging defense-in-depth, CAdueSSH allows you to safely connect to your devices from anywhere without exposing ports to the public internet or relying on traditional VPS relays.

## Features
CAdueSSH implements a 7-layer defense-in-depth security model:
1. **WireGuard Tunnel (Tailscale):** Encrypted mesh networking without open ports.
2. **UFW Firewall:** Strict ingress/egress filtering, only allowing Tailscale traffic.
3. **SSH Certificate Authority:** Eliminates MITM attacks and TOFU completely.
4. **Public-Key Only Auth:** Password authentication is strictly disabled.
5. **Fail2Ban:** Active monitoring and automated banning of malicious actors.
6. **DNS-over-TLS (DoT):** Prevents DNS spoofing and ISP snooping.
7. **LLMNR/mDNS Disabled:** Mitigates local network poisoning attacks.

## Supported Platforms

| OS Family | Architectures | Status | Notes |
| :--- | :--- | :--- | :--- |
| Arch Linux | x86_64, aarch64 | ✅ Supported | Includes CachyOS, EndeavourOS |
| Debian/Ubuntu | x86_64, aarch64 | ✅ Supported | Full support for APT-based distros |
| Fedora | x86_64, aarch64 | ✅ Supported | DNF-based environments |
| Android | aarch64 | ✅ Supported | Via Termux |

## Quick Start

### Server Setup (The host you want to access)
```bash
git clone https://github.com/Reiii0-0/CAdueSSH.git
cd CAdueSSH
sudo bash setup.sh server
```

### Client Setup (The device you are connecting from)
```bash
git clone https://github.com/Reiii0-0/CAdueSSH.git
cd CAdueSSH
bash setup.sh client
```

## Architecture
```mermaid
graph LR
    Client[Client Device] -->|WireGuard Tunnel| Tailscale[Tailscale Mesh]
    Tailscale -->|Encrypted SSH| Server[Server Node]
```

## How It Works
Traditional SSH relies on Trust On First Use (TOFU), leaving the initial connection vulnerable to Man-In-The-Middle (MITM) attacks. CAdueSSH generates a local SSH Certificate Authority (CA). The server trusts certificates signed by the CA, and the client receives a signed certificate. This guarantees cryptographic trust from the very first connection attempt.

## Command Reference

| Command / Flag | Description |
| :--- | :--- |
| `bash setup.sh server` | Installs and configures CAdueSSH in Server mode |
| `bash setup.sh client` | Installs and configures CAdueSSH in Client mode |
| `bash setup.sh peer-ca init` | Initializes the master SSH CA (passphrase-protected by default) |
| `bash setup.sh peer-laptop` | Sets up laptop side for 2-way mutual CA + restricted agent user |
| `bash setup.sh peer-vm init` | Sets up ephemeral VM side inside persistent `$HOME/.caduessh/` |
| `bash setup.sh approve` | Mints a short-lived user certificate (Factor 2 session grant) |
| `sudo bash setup.sh end-session` | Revokes cert(s), terminates laptop agent sessions & stops VM `sshd` |
| `bash setup.sh gui` | Launches the zero-dependency localhost (`127.0.0.1`) control panel |
| `bash setup.sh --help` | Displays help information |

For bidirectional laptop and ephemeral AI VM (Muse) setup, read [docs/PEER-MUSE.md](docs/PEER-MUSE.md). For every command and global terminal usage, read [docs/USAGE.md](docs/USAGE.md).

## Daily Usage
Once setup is complete, you can connect normally via SSH using your device's Tailscale IP or hostname:
```bash
ssh your-username@your-hostname
```

## Project Structure
```text
CAdueSSH/
├── setup.sh            # Main installer script
├── ca/                 # SSH Certificate Authority management
├── docs/               # Documentation (Architecture, Security, etc.)
└── tests/              # Sandbox test environments
```

## Configuration
The `setup.sh` wizard interactively detects your environment and generates a `config.env` file. This file stores essential variables like your Tailscale IP, ports, and usernames, ensuring reproducibility.

## Contributing
Contributions are welcome. Please read our contributing guidelines before submitting pull requests. Ensure all code changes pass the provided sandbox tests.

## License
This project is licensed under the MIT License - see the LICENSE file for details.
