# Bidirectional Peer Mode: Laptop <-> Ephemeral AI VM (Muse)

This guide sets up **two-way mutual SSH authentication** with **human-approved short-lived certificates** between your laptop (`Arete`) and an ephemeral Linux AI VM (`systemd-nspawn`, where only `$HOME` persists across VM rebuilds).

## Security Model (Mutual CA + Factor 2 Approval)

| Layer | Protection |
| :--- | :--- |
| **Root of Trust** | Master CA (`ca_host_key`, `ca_user_key`) stays **only on your laptop** (passphrase-protected). Private CA keys are **never** copied to the VM. |
| **Factor 1 (Possession)** | Each peer owns its own Ed25519 key pair. |
| **Factor 2 (Approval)** | No static `authorized_keys` are accepted (`AuthorizedKeysFile none`). Every session requires a **short-lived CA-signed user certificate** (`2h` default for the VM agent, `8h` for operator) unlocked by your laptop CA passphrase. |
| **Anti-MITM (Both Ways)** | Both sides verify peer host certificates using **scoped** `@cert-authority <host>,<tailscale-ip>` entries (never wildcard `*`). |
| **Least Privilege** | VM -> Laptop connects only as a dedicated locked-password user (`muse-agent`, no `sudo`) with optional `ro`/`rw` POSIX ACL access to one workspace directory. |
| **Instant Revocation** | Every issued cert gets a monotonic serial logged in `ca/issued.log` and can be revoked immediately via OpenSSH KRL (`revoked_keys`). |
| **Ephemeral VM Persistence** | All VM keys, certs, `sshd_config`, and start helpers live inside `$HOME/.caduessh/` and survive container rebuilds. |

## Architecture

```mermaid
flowchart LR
    subgraph Laptop["Laptop (Master CA + Hardened Host)"]
        CA["Master CA (passphrase)\nca_host_key / ca_user_key"]
        LSSHD["sshd :22\nMatch User muse-agent\n(cert-only, KRL, no sudo)"]
        WS["Workspace Dir\n(ACL ro/rw)"]
        LSSHD --> WS
    end

    subgraph VM["Ephemeral Muse VM (systemd-nspawn)"]
        VHOME["$HOME/.caduessh/ (persistent)\n*.pub only (NO CA private keys)"]
        VSSHD["unprivileged sshd :2222\n(cert-only, Tailscale IP)"]
    end

    Laptop -- "1. Host cert + short-lived operator cert (8h)" --> VSSHD
    VM -- "2. Host cert + short-lived agent cert (2h, IP-locked)" --> LSSHD
```

## One-Time Setup

### 1. Initialize the Master CA (Laptop)

> If you already have unencrypted keys in `ca/`, rotate them or generate a fresh passphrase-protected CA before granting AI VM access.

```bash
./setup.sh peer-ca init
./setup.sh peer-ca export-pub --out-dir ./ca/export-pub
```

Copy **only** `ca/export-pub/*` (`ca_host_key.pub`, `ca_user_key.pub`, `revoked_keys`) to the Muse VM. Never copy `ca_host_key` or `ca_user_key`.

### 2. Initialize Persistent Peer State (Muse VM)

Inside the Muse VM (no root required):

```bash
./setup.sh peer-vm init \
  --vm-host muse-vm \
  --vm-user "$(whoami)" \
  --vm-port 2222 \
  --laptop-host Arete \
  --laptop-ip 100.97.196.111 \
  --laptop-user rei \
  --agent-user muse-agent

./setup.sh peer-vm install-trust \
  --ca-host-pub ./export-pub/ca_host_key.pub \
  --ca-user-pub ./export-pub/ca_user_key.pub \
  --revoked-keys ./export-pub/revoked_keys
```

Save/copy the two **public** keys printed by `peer-vm csr`:
- `~/.caduessh/sshd/ssh_host_ed25519_key.pub`
- `~/.caduessh/client/id_ed25519.pub`

### 3. Configure the Laptop Side (Restricted User + Scoped Trust)

Preview first with `--dry-run`:

```bash
./setup.sh peer-laptop --dry-run \
  --agent-user muse-agent \
  --workspace /path/to/shared/project \
  --workspace-mode ro \
  --vm-host muse-vm \
  --vm-ip <MUSE_TAILSCALE_IP> \
  --vm-user <MUSE_USER> \
  --vm-port 2222
```

When ready, run with `sudo` (remove `--dry-run`), and ensure `sudo systemctl reload sshd`.

### 4. Sign Host Certificates (Both Sides)

On the laptop:

```bash
# Sign the VM's host key (anti-MITM for Laptop -> VM)
./setup.sh sign-host \
  --pubkey ./muse-host.pub \
  --hostname muse-vm \
  --ip <MUSE_TAILSCALE_IP> \
  --ttl 90d \
  --out ./muse-host-cert.pub
```

Copy `muse-host-cert.pub` to the VM and install it, then start the unprivileged `sshd`:

```bash
./setup.sh peer-vm install-cert --type host --cert ./muse-host-cert.pub
~/.caduessh/start-sshd.sh
./setup.sh peer-vm status
```

## Daily Workflow (Session Approval / Factor 2)

### Grant Muse VM temporary access to Laptop (`2h` default, IP-locked)

On the laptop:

```bash
./setup.sh approve \
  --role agent \
  --pubkey ./muse-agent.pub \
  --principal muse-agent \
  --source-ip <MUSE_TAILSCALE_IP> \
  --ttl 2h \
  --out ./muse-agent-cert.pub
```

Install `./muse-agent-cert.pub` on the VM:

```bash
./setup.sh peer-vm install-cert --type user --cert ./muse-agent-cert.pub
ssh Arete
```

Optional hard restriction (read-only command or wrapper):

```bash
./setup.sh approve \
  --role agent \
  --pubkey ./muse-agent.pub \
  --principal muse-agent \
  --source-ip <MUSE_TAILSCALE_IP> \
  --ttl 1h \
  --no-pty \
  --force-command "/usr/local/bin/muse-env-read"
```

### Grant Laptop temporary access to Muse VM (`8h` default)

On the laptop:

```bash
./setup.sh approve \
  --role operator \
  --pubkey ~/.ssh/id_ed25519.pub \
  --principal <MUSE_USER> \
  --ttl 8h \
  --out ~/.ssh/id_ed25519-cert.pub

ssh muse-vm
```

## After the Muse VM Rebuilds

Because `systemd-nspawn` keeps `$HOME` persistent, your keys, certs, and trust stay intact. Just reconnect Tailscale and run:

```bash
~/.caduessh/start-sshd.sh
```

If the VM's Tailscale IP changed, re-sign the host cert and approve a fresh agent cert with the new `--source-ip`.

## Audit, Instant Revocation & End Session (Both Sides)

```bash
# View issued certificates and serial numbers
./setup.sh certs

# End a session completely across BOTH sides (revokes serial in KRL,
# kills active laptop agent sessions when run with sudo, syncs KRL to VM,
# and stops the VM's user-space sshd if reachable)
sudo ./setup.sh end-session --serial 4

# Preview what end-session would do without making changes
./setup.sh end-session --serial 4 --dry-run

# Revoke a single session cert without killing running processes
sudo ./setup.sh revoke --serial 4 --deploy-system

# Revoke an entire VM public key
sudo ./setup.sh revoke --pubkey ./muse-agent.pub --deploy-system
```

## Simple Local GUI

Launch the zero-dependency, localhost-only (`127.0.0.1`) control panel to monitor Tailscale peers, approve short-lived certificates, sign host keys, inspect issued certs, and terminate sessions:

```bash
./setup.sh gui
# Or run with sudo when you also need to kill laptop agent processes / deploy system KRL:
sudo ./setup.sh gui
```

The GUI binds strictly to `127.0.0.1`, enforces a per-launch session token plus `Host`/`Origin` checks, and never reads or displays CA private keys.

## Note on Managed `systemd-nspawn` Networking

- If Tailscale runs in userspace mode or blocks inbound connections to the VM, **VM -> Laptop** (`ssh Arete`) still works directly whenever the VM has outbound Tailscale access.
- For **Laptop -> VM**, ensure `openssh-server` (`sshd` binary) is available inside the VM so `~/.caduessh/start-sshd.sh` can bind to the VM's Tailscale IP on port `2222`.

