# Frequently Asked Questions

## Can my ISP see my SSH traffic?
No. All SSH traffic is encapsulated within Tailscale's WireGuard tunnel. Your ISP only sees encrypted UDP packets flowing to Tailscale endpoints.

## What's the difference between Tailscale and a regular VPN?
Tailscale is a mesh VPN. Instead of routing all traffic through a central choke point, devices connect directly to each other (peer-to-peer) whenever possible, improving latency and bandwidth.

## Why not use Ngrok/Cloudflare Tunnel?
Ngrok and Cloudflare Tunnels route traffic through third-party servers and expose endpoints to the public internet (even if authenticated). CAdueSSH keeps ports hidden entirely.

## What if my phone is lost/stolen?
Revoke the device's access from the Tailscale admin console immediately. See `EMERGENCY.md` for full procedures.

## Can I connect when my laptop is sleeping?
No. The device must be awake to maintain the Tailscale connection and run the SSH daemon.

## How much bandwidth does Tailscale use?
Tailscale has very minimal overhead. It only uses bandwidth when active connections are transmitting data.

## Is this legal?
Yes. Using VPNs and SSH for personal administration is legal in most jurisdictions.

## Can I connect from multiple devices?
Yes. Run the client setup on any device you wish to connect from and authorize it in your Tailscale network.

## What is post-quantum cryptography in this setup?
Tailscale is actively researching/deploying post-quantum protections. OpenSSH also supports hybrid post-quantum key exchange (e.g., `sntrup761x25519-sha512@openssh.com`).

## How do I update/maintain this?
Update your OS packages normally. Keep Tailscale updated via its package manager.

## Can I use this for server-to-server connections?
Yes. The architecture supports arbitrary node-to-node connections within the Tailnet.
