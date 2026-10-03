# 🏛️ Arsitektur Sistem CAdueSSH

Dokumen ini menjelaskan arsitektur lengkap, topologi jaringan, dan tumpukan teknologi (technology stack) dari proyek CAdueSSH.

## 🌐 System Overview & Network Topology

Koneksi SSH tidak diekspos ke internet publik maupun jaringan lokal (LAN/WiFi). Semua trafik dialirkan melalui **Tailscale mesh VPN**.

```mermaid
graph TD
    subgraph Internet
        TailscaleControl["Tailscale Coordination Server\n(Key Exchange)"]
        Cloudflare["Cloudflare DNS (1.1.1.1)\nDoT + DNSSEC"]
    end

    subgraph Android["HP Android (Termux)"]
        TS_Client["Tailscale Client\n(100.x.x.2)"]
        TermuxSSH["OpenSSH Client"]
        KnownHosts["~/.ssh/known_hosts\n(@cert-authority)"]
    end

    subgraph CachyOS["Laptop (Arete)"]
        TS_Node["Tailscale Node\n(100.x.x.1)"]
        UFW["UFW Firewall"]
        Fail2Ban["Fail2Ban Daemon"]
        SSHD["OpenSSH 10.5p1 Server"]
        Resolved["systemd-resolved\n(No LLMNR/mDNS)"]
    end

    TS_Client <-->|WireGuard P2P\nUDP NAT Traversal| TS_Node
    TS_Client -.->|Auth & Key Exchange| TailscaleControl
    TS_Node -.->|Auth & Key Exchange| TailscaleControl
    Resolved -->|TLS Port 853| Cloudflare
    
    TermuxSSH -->|TCP/22| TS_Client
    TS_Node -->|TCP/22| UFW
    UFW -->|Allow 100.x.x.0/24| Fail2Ban
    Fail2Ban --> SSHD
    SSHD --> KnownHosts: Validasi Host Cert
```

## 🔄 SSH Connection Flow

Langkah-langkah di balik layar saat Termux mencoba melakukan koneksi ke Laptop:
1. **Routing**: Termux memanggil `ssh rei@100.x.x.1`. OS Android merouting IP 100.x.x.1 ke virtual network interface (TUN) milik aplikasi Tailscale.
2. **Encapsulation**: Tailscale mengenkripsi paket SSH ke dalam paket UDP WireGuard.
3. **Transport**: Paket UDP dikirim via koneksi WiFi/Cellular Android, melewati internet, masuk ke koneksi internet Laptop.
4. **Decapsulation**: Tailscale di Laptop menerima paket UDP WireGuard, mendekripsinya kembali menjadi paket TCP/22 (SSH).
5. **Firewall Filter**: UFW memeriksa alamat IP asal paket (dari 100.x.x.2). Karena berada dalam whitelist Tailscale subnet, paket diizinkan lewat. Paket dari eth0/wlan0 biasa akan di-drop.
6. **Authentication**:
   - Server SSH (Laptop) mengirimkan *Host Certificate* yang telah di-sign oleh CA.
   - Client SSH (Termux) memvalidasi sertifikat tersebut menggunakan CA public key yang ada di `known_hosts`.
   - Client mengirimkan public key miliknya untuk otentikasi user (tanpa password).
7. **Session Established**: Koneksi aman terbentuk.

## 🔐 SSH CA Certificate Flow

```mermaid
sequenceDiagram
    participant Admin
    participant CA as Offline CA (Air-gapped)
    participant Laptop as Arete (SSHD)
    participant Termux as Termux (Client)

    Note over Admin,CA: Tahap 1: Setup (Satu Kali)
    Admin->>CA: Buat CA Key Pair
    Admin->>Laptop: Ambil ssh_host_ed25519_key.pub
    Laptop-->>CA: Berikan Public Host Key
    CA->>CA: Sign Public Key menjadi Certificate
    CA-->>Laptop: Kembalikan ssh_host_ed25519_key-cert.pub
    Admin->>Termux: Distribusikan CA Public Key
    Termux->>Termux: Tambahkan ke known_hosts sebagai @cert-authority
    
    Note over Laptop,Termux: Tahap 2: Koneksi
    Termux->>Laptop: Request Koneksi SSH
    Laptop-->>Termux: Kirim Host Certificate
    Termux->>Termux: Verifikasi Cert dengan CA Public Key
    Note over Termux: Validasi Berhasil (Bukan MITM)
    Termux->>Laptop: Autentikasi Ed25519 Client Key
    Laptop-->>Termux: Akses Diberikan
```

## 🛡️ 7 Security Layers (Defense in Depth)

1. **Layer 1 - VPN Mesh (WireGuard)**: Enkripsi outer-layer menggunakan Noise Protocol Framework via Tailscale. Bahkan jika enkripsi SSH dijebol, data masih terbungkus WireGuard.
2. **Layer 2 - SSH Key Authentication (Ed25519)**: Tidak ada akses menggunakan password. Brute-force terhadap private key Ed25519 secara komputasi tidak mungkin dengan teknologi saat ini.
3. **Layer 3 - SSH Certificate Authority**: Menghapus konsep Trust On First Use (TOFU). Mencegah serangan di mana penyerang mengambil alih IP Tailscale atau melakukan spoofing, karena penyerang tidak memiliki sertifikat host yang valid.
4. **Layer 4 - UFW (Network Isolation)**: SSH daemon (port 22) di-binding atau setidaknya dilindungi UFW untuk hanya menerima dari antarmuka Tailscale (`tailscale0`). Akses dari public WiFi cafe (wlan0) langsung di-drop.
5. **Layer 5 - Fail2Ban**: Jika ada pihak internal di mesh Tailscale yang mencoba brute-force, Fail2Ban akan otomatis memblokir IP mereka di level firewall setelah 3 kali gagal.
6. **Layer 6 - Secure DNS (DoT)**: DNS query dari laptop dienkripsi menggunakan DNS-over-TLS (Port 853) ke Cloudflare. Mencegah ISP atau hacker di cafe meracuni DNS cache (DNS Spoofing).
7. **Layer 7 - Protocol Hardening (No LLMNR/mDNS)**: Protokol broadcast lokal seperti LLMNR dan mDNS rentan terhadap peracunan di jaringan lokal (WPAD/Responder attacks). Fitur ini dimatikan secara eksplisit di `systemd-resolved`.

## 🚪 Port Mapping Table

| Service | Port | Protocol | Interface Binding | Keterangan |
|---------|------|----------|-------------------|------------|
| SSHD | `22` | TCP | `ANY` (Filtered UFW) | Hanya menerima dari subnet Tailscale |
| Tailscale | `41641` | UDP | `ANY` | Port standar WireGuard untuk NAT Traversal |
| DNS-over-TLS | `853` | TCP | Outbound | Koneksi keluar systemd-resolved ke 1.1.1.1 |

## 📊 Data Flow Encryption

| Segmen | Lapisan Enkripsi |
|--------|------------------|
| Termux ke Android Network Stack | Clear text (Internal OS) |
| Android ke Udara (WiFi/4G) | SSH Encryption (Inner) + WireGuard Encryption (Outer) + WPA2/3 (Link layer) |
| Internet Cloud | SSH Encryption (Inner) + WireGuard Encryption (Outer) |
| Laptop WiFi ke Kernel | SSH + WireGuard |
| Laptop Kernel ke SSHD | SSH Encryption |

## 💻 Technology Stack

| Komponen | Teknologi Pilihan | Alasan Pemilihan |
|----------|-------------------|------------------|
| **OS Laptop** | CachyOS (Arch Linux) | Performa tinggi, kernel BORE, rolling release modern |
| **OS Phone** | Android + Termux | Lingkungan Linux native di user-space Android |
| **VPN Tunnel** | Tailscale (WireGuard) | Zero-config NAT traversal, hemat baterai, end-to-end terenkripsi |
| **SSH Daemon** | OpenSSH 10.5p1 | Standar industri, post-quantum crypto support |
| **Firewall** | UFW (iptables/nftables) | Mudah dikonfigurasi, integrasi kuat dengan OS |
| **IPS** | Fail2Ban | Eksekusi otomatis ban rules berbasis log file |
| **DNS Resolver** | systemd-resolved | Bawaan systemd, support DoT dan DNSSEC out-of-the-box |
