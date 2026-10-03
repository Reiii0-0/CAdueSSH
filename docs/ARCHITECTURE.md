# CAdueSSH Architecture

This document provides a technical overview of the CAdueSSH infrastructure.

## System Overview

```mermaid
graph TD
    Client(Client Device)
    TailscaleMesh((Tailscale Mesh Network))
    Server(Server Node)

    Client <-->|WireGuard| TailscaleMesh
    TailscaleMesh <-->|WireGuard| Server
    
    subgraph Server Internals
    UFW[UFW Firewall]
    SSHD[SSH Daemon]
    Fail2Ban[Fail2Ban]
    UFW --> SSHD
    SSHD --> Fail2Ban
    end
```

## Network Topology
CAdueSSH utilizes a peer-to-peer overlay network provided by Tailscale. No inbound ports are exposed to the public internet. All traffic routes over an encrypted WireGuard tunnel.

## SSH Connection Flow

```mermaid
sequenceDiagram
    participant Client
    participant Network as Tailscale Mesh
    participant Server as Server (SSHD)
    
    Client->>Network: Initiate WireGuard connection
    Network->>Server: Route traffic to Server
    Client->>Server: SSH Handshake (Presents CA-signed Cert)
    Server-->>Client: Validate CA signature
    Server->>Server: Verify Public Key Auth
    Server-->>Client: Connection Established
```

## SSH CA Certificate Flow
1. **CA Generation:** A local Certificate Authority is created.
2. **Host Key Signing:** The server's host key is signed by the CA.
3. **Client Configuration:** The client is configured to trust the CA's public key (via `@cert-authority` in `known_hosts`).
4. **Authentication:** The server presents its signed certificate during connection. The client verifies the signature against the trusted CA.

## Security Layers
1. **WireGuard Tunnel:** End-to-end encryption.
2. **UFW Firewall:** Drop by default; only allow SSH over Tailscale interface.
3. **SSH CA:** Zero TOFU.
4. **Public-Key Only Auth:** No brute-forcing passwords.
5. **Fail2Ban:** Intrusion prevention.
6. **DNS-over-TLS (DoT):** Secures DNS queries.
7. **LLMNR/mDNS Disabled:** Prevents local spoofing.

## Port Mapping

| Service | Interface | Port | Status |
| :--- | :--- | :--- | :--- |
| SSH | tailscale0 | 22 (or custom) | Open (to Tailscale only) |
| All other | all | * | Dropped |

## Data Flow Diagram
Data is encapsulated at the IP layer by WireGuard, then routed to the destination node where the payload (SSH) is decrypted.

## Technology Stack

| Component | Technology |
| :--- | :--- |
| Mesh VPN | Tailscale (WireGuard) |
| Secure Shell | OpenSSH |
| Firewall | UFW (Uncomplicated Firewall) |
| IPS | Fail2Ban |
| DNS | systemd-resolved (DoT) |
