# CAdueSSH usage guide

This guide covers running `caduessh` from any terminal directory, every CLI subcommand, the local web GUI, and the documentation index.

## Run from any directory

`setup.sh` resolves symlinks via `readlink -f`, so a symlink in `~/.local/bin` works from any working directory.

```bash
ln -sf /path/to/CAdueSSH/setup.sh ~/.local/bin/caduessh
caduessh --version
```

Check that `~/.local/bin` is in your `PATH`. On `fish`, run `fish_add_path ~/.local/bin` once if `caduessh` is not found.

When you run `caduessh` from another directory, `PROJECT_DIR` still resolves to the repository directory. Local files such as `config.env` and `ca/` stay inside that repository directory.

## Commands

| Command | Purpose |
| :--- | :--- |
| `caduessh server` | Configure this host as a hardened SSH server (aliases `laptop`, `host`). |
| `caduessh client` | Configure this host as an SSH client (alias `phone`). |
| `caduessh wizard` | Create `config.env` interactively. |
| `caduessh peer-ca <subcommand>` | Manage the master SSH CA (`init`, `sign-host`, `approve`, `revoke`, `list`, `inspect`, `export-pub`). |
| `caduessh peer-laptop [options]` | Configure the laptop side with a restricted user, cert-only drop-in, and scoped `@cert-authority`. |
| `caduessh workspace <subcommand>` | Create an isolated bind-mounted workspace and manage `ro`/`rw` shared folders (`init`, `share`, `unshare`, `list`, `check`). |
| `caduessh peer-vm <subcommand>` | Configure an ephemeral VM inside persistent `$HOME/.caduessh/` (`init`, `install-trust`, `install-cert`, `start`, `stop`, `status`, `csr`). |
| `caduessh sign-host [options]` | Shorthand for `peer-ca sign-host`. |
| `caduessh approve [options]` | Shorthand for `peer-ca approve`. |
| `caduessh end-session [options]` | Revoke certificate serials or keys, terminate laptop agent sessions (with `sudo`), sync the KRL to the VM, and stop the VM `sshd`. |
| `caduessh certs` | Shorthand for `peer-ca list`. |
| `caduessh revoke [options]` | Revoke a certificate serial or key via KRL. With no arguments, run `security/revoke-access.sh`. |
| `caduessh gui [--port 8765] [--no-open]` | Launch the localhost-only (`127.0.0.1`) web control panel. |
| `caduessh connect` | Connect to the server defined in `config.env`. |
| `caduessh audit` | Run `security/audit.sh`. |
| `caduessh doctor` | Run `security/doctor.sh`. |
| `caduessh status` | Run `utils/health-check.sh`. |
| `caduessh --help` | Show CLI usage. |
| `caduessh --version` | Show the installed version. |

## Peer mode flags

### `peer-ca`

- `peer-ca init [--ca-dir DIR] [--no-passphrase]` creates `ca_host_key`, `ca_user_key`, `serial`, `issued.log`, and an empty `revoked_keys` KRL. Passphrase prompts are on by default.
- `peer-ca export-pub [--ca-dir DIR] [--out-dir DIR]` copies only `ca_host_key.pub`, `ca_user_key.pub`, and `revoked_keys`.
- `peer-ca sign-host --pubkey FILE --hostname NAME --ip IP [--ttl 90d] [--out FILE] [--ca-dir DIR]` signs an Ed25519 host key.
- `peer-ca approve --role <agent|operator> --pubkey FILE --principal USER [--ttl 2h|8h] [--source-ip IP] [--force-command CMD] [--no-pty] [--out FILE] [--ca-dir DIR]` mints a short-lived user certificate with `-O clear`.
- `peer-ca revoke (--pubkey FILE | --serial NUM) [--ca-dir DIR] [--deploy-system]` updates the KRL.
- `peer-ca list [--ca-dir DIR]` prints `issued.log`.
- `peer-ca inspect <cert-file>` runs `ssh-keygen -L -f`.

### `peer-laptop`

Run with `--dry-run` first, then with `sudo` when ready to modify `/etc/ssh` and create the restricted account.

- `--agent-user USER` sets the low-privilege laptop user (default `muse-agent`).
- `--agent-principal NAME` sets the required certificate principal.
- `--workspace DIR` and `--workspace-mode <ro|rw>` delegate to `peer-workspace.sh init` (bind mount) so `/home/<owner>` stays sealed (`700`).
- `--vm-host NAME`, `--vm-ip IP`, `--vm-user USER`, and `--vm-port PORT` configure the operator client entry for the peer VM.
- `--ca-dir DIR` overrides the master CA directory.

### `workspace`

`workspace` keeps `/home/<owner>` at mode `700` with no traverse ACL for `muse-agent`. Instead of pointing symlinks outside a sealed home directory (which `muse-agent` cannot follow when `/home/<owner>` is `700`), extra project folders are exposed inside the workspace with kernel bind mounts.

- `workspace init [--workspace DIR] [--agent-user USER] [--persist-fstab] [--dry-run]` creates the workspace (`2770`, default ACLs for owner and agent) and bind-mounts it to `/home/<agent-user>/workspace`.
- `workspace share --src DIR [--name NAME] [--mode ro|rw] [--persist-fstab] [--dry-run]` bind-mounts one folder inside the workspace. Mode `ro` uses `remount,bind,ro` so the kernel rejects writes. Sensitive paths (`/`, `/etc`, `/root`, owner home root, `.ssh`, `ca/`) are refused.
- `workspace unshare --name NAME [--dry-run]` unmounts the share, removes the empty mountpoint, drops its `/etc/fstab` line, and strips the agent ACL from the source folder.
- `workspace list` prints mount state and active shared subdirectories.
- `workspace check` verifies isolation directly as `muse-agent` (can write inside workspace, cannot list owner home, `Workspace/Project`, or `SSH/ca`, and cannot write to `ro` shares).

### `peer-vm`

Every file lives under `$HOME/.caduessh/` so state survives container or VM rebuilds. No root privilege is required.

- `peer-vm init --vm-host NAME --vm-user USER --laptop-host NAME --laptop-ip IP --laptop-user USER [--vm-port 2222] [--listen IP] [--agent-user muse-agent]`
- `peer-vm install-trust --ca-host-pub FILE --ca-user-pub FILE [--revoked-keys FILE]` rejects any input that contains `PRIVATE KEY`.
- `peer-vm install-cert --type <host|user> --cert FILE` validates and installs a signed certificate.
- `peer-vm start [--listen IP]` binds unprivileged `sshd` to the Tailscale IP and refuses `0.0.0.0` and `::`.
- `peer-vm stop` stops the daemon tracked in `sshd.pid`.
- `peer-vm status` reports daemon state, Tailscale IP, and certificate validity windows.
- `peer-vm csr` prints both public keys to send to the laptop for signing.

### `end-session`

OpenSSH does not drop already-open SSH sessions when a certificate expires or enters a KRL. Run `end-session` to close both sides.

```bash
caduessh end-session --serial 4 --dry-run
sudo caduessh end-session --serial 4
```

- `--serial NUM` and `--pubkey FILE` are repeatable.
- `--agent-user USER` selects the laptop account to terminate with `loginctl terminate-user` and `pkill`.
- `--vm-host ALIAS` selects the peer VM to contact over SSH.
- `--keep-vm-sshd` syncs the KRL without stopping the VM `sshd`.
- `--skip-vm` stops only the laptop side.
- `--skip-kill` updates the KRL without killing local user processes.
- `--deploy-system` copies the KRL to `/etc/ssh/ca/revoked_keys` when running as root.

Remote VM commands run through `sh -c`, so `end-session` works when the remote login shell is `fish`, `zsh`, or `bash`.

## Local web GUI

```bash
caduessh gui
sudo caduessh gui
```

The GUI listens only on `127.0.0.1` (default port `8765`), validates `Host`, `Origin`, and a per-launch `X-CAdueSSH-Token` header, and never reads or displays CA private keys. Use `sudo` when you need the GUI to kill `muse-agent` sessions or update `/etc/ssh/ca/revoked_keys`.

## Verification scripts

- `./tests/test-peer-e2e.sh` runs an isolated loopback OpenSSH test covering valid mutual CA login, raw key rejection, wrong principal, wrong source IP, expiry, KRL serial and pubkey revocation, rogue host CA rejection, and `end-session`.
- `./tests/test-gui-api.py` verifies token auth, origin checks, private key rejection, certificate signing, and `end-session` via the GUI HTTP API.

## Documentation index

- [docs/PEER-MUSE.md](PEER-MUSE.md) covers one-time setup, daily session approval, and VM rebuild recovery.
- [docs/ARCHITECTURE.md](ARCHITECTURE.md) covers network topology and security layers.
- [docs/SECURITY.md](SECURITY.md) covers the threat model and mitigations.
- [docs/TROUBLESHOOTING.md](TROUBLESHOOTING.md) covers common SSH, Tailscale, firewall, and certificate errors.
- [docs/EMERGENCY.md](EMERGENCY.md) covers lost devices and compromised keys.
- [docs/FAQ.md](FAQ.md) covers common questions.
