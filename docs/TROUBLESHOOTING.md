# Troubleshooting Guide

## Connection refused
**Symptoms:** `ssh: connect to host ... port 22: Connection refused`
**Cause:** SSH daemon is not running, or UFW is blocking the connection.
**Diagnostic Commands:**
- `sudo systemctl status ssh`
- `sudo ufw status verbose`
**Solution:** Ensure SSH is running and UFW allows traffic on the Tailscale interface.

## Permission denied (publickey)
**Symptoms:** `Permission denied (publickey).`
**Cause:** The server does not recognize your public key.
**Diagnostic Commands:**
- `ssh -v user@host`
**Solution:** Ensure your public key is added to `~/.ssh/authorized_keys` on the server.

## Host key verification failed
**Symptoms:** `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!`
**Cause:** The server's host key changed, or a MITM attack is underway.
**Diagnostic Commands:** N/A
**Solution:** In CAdueSSH, this usually means the CA configuration is missing or incorrect. If using custom ports/aliases, ensure `HostKeyAlias` is configured correctly in `~/.ssh/config`.

## Tailscale not connecting
**Symptoms:** Cannot ping the server's Tailscale IP.
**Cause:** Tailscale daemon stopped, or device is logged out.
**Diagnostic Commands:**
- `tailscale status`
**Solution:** Run `sudo tailscale up` and re-authenticate.

## Tailscale SSH conflict
**Symptoms:** SSH connection behaves strangely; Tailscale intercepts SSH.
**Cause:** Tailscale SSH is enabled, conflicting with system SSHD.
**Diagnostic Commands:**
- `tailscale status`
**Solution:** Run `sudo tailscale up --ssh=false`.

## SSH slow/laggy
**Symptoms:** Noticeable latency typing in the terminal.
**Cause:** Poor connection routing (relay instead of direct).
**Diagnostic Commands:**
- `tailscale ping <hostname>`
**Solution:** Check Tailscale NAT traversal status.

## Fail2Ban locked me out
**Symptoms:** Connection times out immediately, but Tailscale is up.
**Cause:** You failed authentication too many times.
**Diagnostic Commands:**
- `sudo fail2ban-client status sshd` (run via console/local access)
**Solution:** Unban IP: `sudo fail2ban-client set sshd unbanip <your-ip>`.

## DNS not resolving
**Symptoms:** Cannot resolve internet hostnames on the server.
**Cause:** DoT configuration failed or upstream DNS is unreachable.
**Diagnostic Commands:**
- `resolvectl status`
**Solution:** Check `/etc/systemd/resolved.conf`.

## Certificate errors
**Symptoms:** `Certificate invalid.`
**Cause:** The SSH CA certificate expired or was not signed correctly.
**Diagnostic Commands:**
- `ssh-keygen -L -f /etc/ssh/ssh_host_ed25519_key-cert.pub`
**Solution:** Regenerate and sign the host keys.
