# Emergency Procedures

## Device lost or stolen
1. Log into the Tailscale Admin Console from a secure device.
2. Locate the lost device in the Machines list.
3. Click the menu and select **Remove**.
4. Remove the lost device's public key from the server's `~/.ssh/authorized_keys`.

## Server compromised
1. Immediately disconnect the server from Tailscale: `sudo tailscale down`.
2. Analyze logs (Fail2Ban, Auth logs, UFW logs) to determine the vector.
3. Reinstall the OS from scratch if a root compromise is suspected.

## SSH key compromised
1. Generate a new SSH key pair on your client.
2. Replace the old public key in the server's `~/.ssh/authorized_keys` with the new one.
3. Securely delete the compromised private key.

## Suspicious login detected
1. Identify the offending IP in Tailscale and remove the machine.
2. Check `~/.ssh/authorized_keys` for unauthorized entries.
3. Verify the SSH CA hasn't been tampered with.

## CA key compromised (worst case)
1. Delete the CA keys completely.
2. Remove the `@cert-authority` line from all clients' `~/.ssh/known_hosts`.
3. Generate a new CA.
4. Resign all server host keys.
5. Distribute the new CA public key to all clients.
