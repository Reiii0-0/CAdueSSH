# CA Key Management

This directory (`ca/`) is dedicated to managing the SSH Certificate Authority keys for the SSH secure tunnel project.

## Files

- `ca_host_key` (PRIVATE KEY - DO NOT COMMIT): The private key used to sign SSH host certificates. Must be kept secure and restricted (e.g., `chmod 600`).
- `ca_host_key.pub`: The public key of the CA. This is distributed to clients to verify host identities.
- `ca_user_key` (PRIVATE KEY - DO NOT COMMIT): The private key used to sign user certificates, if user certificates are used.
- `ca_user_key.pub`: The public key for user certificates.

## Rotating CA Keys

If a CA key is compromised, it must be rotated:
1. Generate a new key: `ssh-keygen -t ed25519 -f ca_host_key_new -C "New CA Host Key"`
2. Sign all host keys with the new CA key.
3. Distribute the new `ca_host_key_new.pub` to all clients' `known_hosts` (replacing the old one).
4. Remove the old keys securely.

## Revoking a Certificate

Certificates can be revoked using a Key Revocation List (KRL):
1. Create/update a KRL with the compromised cert or key.
   `ssh-keygen -k -f revoked_keys /path/to/compromised_cert.pub`
2. Update the SSH server configuration (`sshd_config`) to point to the KRL:
   `RevokedKeys /etc/ssh/revoked_keys`
3. Restart `sshd`.

## Signing a New Host Key

To sign a new server host key with this CA:
```bash
ssh-keygen -s ca/ca_host_key -I "host-arete" -h -V +52w /etc/ssh/ssh_host_ed25519_key.pub
```
This generates an `/etc/ssh/ssh_host_ed25519_key-cert.pub` valid for 52 weeks.

> **WARNING**: NEVER COMMIT PRIVATE KEYS (`ca_host_key`, `ca_user_key`) TO VERSION CONTROL. Ensure they are explicitly added to `.gitignore`.
