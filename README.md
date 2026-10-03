# 🛡️ CAdueSSH: Ultimate Secure SSH Tunnel

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Security: Defense in Depth](https://img.shields.io/badge/Security-7_Layers-blue.svg)]()
[![Tailscale](https://img.shields.io/badge/Network-Tailscale-orange.svg)]()
[![OS: CachyOS](https://img.shields.io/badge/OS-CachyOS-green.svg)]()

## 📌 Apa ini? (What is this?)
CAdueSSH adalah solusi dan panduan lengkap untuk membangun koneksi SSH remote access yang sangat aman dari HP Android (Termux) ke Laptop CachyOS. 
Proyek ini menghilangkan kebutuhan akan VPS (Virtual Private Server) dan public IP dengan memanfaatkan **Tailscale mesh VPN (WireGuard)**. Sistem ini juga menggunakan **SSH Certificate Authority (CA)** untuk mencegah serangan *Man-in-The-Middle (MITM)* secara mutlak, sehingga menghilangkan proses Trust On First Use (TOFU).

## 🛡️ Fitur Keamanan (7-Layer Defense-in-Depth)
Sistem ini menggunakan pendekatan keamanan berlapis (defense-in-depth):
1. **Transport Layer Security**: VPN mesh WireGuard via Tailscale.
2. **Authentication Layer**: Ed25519 SSH Keys (Tanpa password).
3. **Trust Layer**: SSH Certificate Authority (CA) untuk verifikasi host (Anti-MITM).
4. **Network Layer Isolation**: UFW Firewall hanya mengizinkan SSH dari subnet Tailscale (`100.x.y.z`).
5. **Intrusion Prevention**: Fail2Ban (Auto-ban setelah 3 kali percobaan gagal).
6. **DNS Security**: Cloudflare DNS-over-TLS (DoT) + DNSSEC (mencegah DNS spoofing).
7. **Protocol Hardening**: Menonaktifkan LLMNR/mDNS, OpenSSH hardened config.

## 🚀 Quick Start

### 1. Laptop Setup (CachyOS)
Jalankan di laptop (Lenovo LOQ 15ARP9):
```bash
git clone https://github.com/Reiii0-0/CAdueSSH
cd CAdueSSH
sudo bash setup.sh laptop
```

### 2. Phone Setup (Android/Termux)
Jalankan di Termux HP Android Anda:
```bash
git clone https://github.com/Reiii0-0/CAdueSSH
cd CAdueSSH
bash setup.sh phone
```

## 🏗️ Arsitektur

```mermaid
flowchart LR
    subgraph Android["📱 HP Android (Termux)"]
        SSHClient["SSH Client"]
    end
    
    subgraph Tailscale["🌐 Tailscale Mesh (WireGuard)"]
        Tunnel["Encrypted Tunnel\n(100.x.y.z)"]
    end
    
    subgraph Laptop["💻 Laptop (CachyOS / Arete)"]
        UFW["UFW Firewall\n(Allow 100.x.y.z)"]
        Fail2Ban["Fail2Ban"]
        SSHD["OpenSSH 10.5p1"]
    end
    
    SSHClient -->|Connect TCP/22| Tunnel
    Tunnel --> UFW
    UFW -->|Pass| Fail2Ban
    Fail2Ban --> SSHD
```

## 🕵️ Anti-MITM (SSH CA)
Dengan SSH tradisional, Anda harus melakukan Trust On First Use (TOFU), yang rentan terhadap spoofing jaringan saat pertama kali connect. CAdueSSH menggunakan Certificate Authority (CA):

```mermaid
sequenceDiagram
    participant User as Termux
    participant Laptop as Arete (SSHD)
    participant CA as Offline CA Key

    Note over CA,Laptop: 1. CA men-sign Host Key Arete (Sekali)
    User->>Laptop: 2. Connect ke SSH
    Laptop-->>User: 3. Kirim Host Certificate
    Note over User: 4. Cek CA Pub Key di known_hosts
    User->>User: 5. Validasi Sertifikat Sukses!
    User->>Laptop: 6. Koneksi aman tanpa prompt TOFU
```

## 📋 Prerequisites
- Laptop dengan OS CachyOS (Arch Linux based).
- HP Android dengan aplikasi Termux.
- Akun Tailscale (Gratis).
- Koneksi Internet.

## 📱 Penggunaan Harian
Setelah setup selesai, Anda cukup menjalankan perintah ini dari Termux untuk masuk ke laptop Anda kapan saja dan dari mana saja:
```bash
ssh rei@100.x.y.z
# Ganti 100.x.y.z dengan IP Tailscale Laptop (Arete)
```

## 🛠️ Command Reference Table (`setup.sh`)

| Command | Subcommand | Deskripsi |
|---------|------------|-----------|
| `setup.sh` | `laptop` | Inisialisasi UFW, Fail2Ban, SSHD config, DNS DoT di laptop |
| `setup.sh` | `phone` | Setup SSH client config dan import CA public key di Termux |
| `setup.sh` | `ca-init` | Membuat SSH Certificate Authority (Lakukan di mesin offline/aman) |
| `setup.sh` | `sign` | Men-sign host key laptop dengan CA |
| `setup.sh` | `audit` | Menjalankan security check / audit di laptop |

## ✅ Security Checklist
- [x] Tailscale installed and authenticated
- [x] SSH password authentication disabled
- [x] UFW active and blocking port 22 from public/LAN IP
- [x] Fail2Ban running and monitoring sshd
- [x] `systemd-resolved` configured for DNS-over-TLS
- [x] LLMNR and mDNS disabled in systemd-resolved
- [x] Host keys signed by CA

## 🔧 Troubleshooting Quick Reference
- **Connection Refused**: Cek apakah Tailscale berjalan (`tailscale status`) dan UFW mengizinkan IP Tailscale.
- **Host Key Verification Failed**: Pastikan file `@cert-authority` ada di `~/.ssh/known_hosts` Termux Anda.
- **Locked out by Fail2Ban**: Di laptop, jalankan `sudo fail2ban-client set sshd unbanip <IP_HP>`.

Selengkapnya baca [TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

## 📄 License
Proyek ini dilisensikan di bawah [MIT License](LICENSE).

## 🤝 Contributing
Issues dan Pull Requests sangat dipersilakan! Silakan baca panduan di repositori GitHub ini.
