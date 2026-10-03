# CAdueSSH Security Analysis & Threat Model

## Threat Model Overview
CAdueSSH assumes the underlying local network (LAN) and the wider public internet are fundamentally untrustworthy. It is designed to mitigate attacks from hostile networks, compromised local devices, and internet-wide scanning.

## Attack Vectors and Mitigations

| Attack Type | Mitigation |
| :--- | :--- |
| MITM (Man-in-the-Middle) | SSH Certificate Authority eliminates TOFU. |
| Password Brute-force | Password authentication disabled; Pubkey only. |
| Port Scanning | UFW drops all non-Tailscale traffic. |
| DoS (Denial of Service) | Fail2Ban automatically blocks abusive IPs. |
| DNS Spoofing | DoT (DNS-over-TLS) encrypts and authenticates DNS. |
| ISP Snooping | All traffic is WireGuard encrypted; DoT masks DNS. |
| LLMNR/mDNS Poisoning | Protocols explicitly disabled in systemd-resolved. |
| Host Key Spoofing | SSH CA validation. |
| Unauthorized Access | Tailscale ACLs + SSH keys. |
| Eavesdropping | End-to-end WireGuard encryption. |
| Tailscale Subnet Hijacking | UFW rules bound to specific interface/IPs. |
| Replay Attacks | WireGuard and SSH protocol native protections. |

## SSH MITM Deep Dive
Traditional SSH prompts the user to verify a host key hash on the first connection (TOFU). If intercepted, a malicious actor can present a fake key. CAdueSSH uses an SSH CA. The client is pre-configured to only trust host keys signed by this CA. If an attacker intercepts the connection, they cannot forge a valid signature, and the connection is immediately terminated without user intervention.

## DNS Security
Unencrypted DNS allows ISPs and network operators to log queries and potentially inject malicious responses. CAdueSSH forces DNS-over-TLS (DoT), ensuring queries are encrypted and the DNS resolver's identity is verified.

## LLMNR/mDNS Poisoning
Local Link Multicast Name Resolution (LLMNR) and Multicast DNS (mDNS) are often used by attackers to spoof local resources. Disabling these protocols prevents local network poisoning attacks.

## Fail2Ban Configuration
In v2.0, Fail2Ban is configured to monitor the Tailscale interface. The Tailscale subnet is *not* whitelisted, ensuring that a compromised node within the Tailscale network cannot launch brute-force attacks against the server.

## Key Management Best Practices
- Protect your private keys with strong passphrases.
- Never share the CA private key.
- Rotate keys periodically.

## Incident Response Guide
See `EMERGENCY.md` for detailed procedures.
