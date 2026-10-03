# 🔒 Security Analysis & Threat Model

Dokumen ini membedah model ancaman (Threat Model) dari setup CAdueSSH, vektor serangan yang mungkin terjadi, dan bagaimana 7 lapisan pertahanan memitigasi risiko-risiko tersebut.

## 🎯 Threat Model Overview
Dalam merancang sistem ini, kita mengasumsikan penyerang memiliki kemampuan berikut:
- **Kemampuan Jaringan Lokal**: Penyerang berada di satu jaringan WiFi yang sama dengan Laptop atau HP (misalnya WiFi Publik/Cafe).
- **Kemampuan ISP/Telco**: ISP jahat atau disusupi yang dapat menyadap seluruh paket internet.
- **Kemampuan Phishing/Spoofing**: Penyerang dapat membuat server SSH palsu untuk mencuri kredensial.
- **Keterbatasan**: Penyerang *TIDAK* memiliki akses fisik ke perangkat yang dalam kondisi tidak terkunci (unlocked state).

## ⚔️ Attack Vectors & Mitigations

| No | Vektor Serangan | Dampak Potensial | Mitigasi CAdueSSH |
|----|-----------------|------------------|-------------------|
| 1 | **Brute-force Password SSH** | Pengambilalihan sistem | **Layer 2**: Password auth sepenuhnya dinonaktifkan (`PasswordAuthentication no`). Hanya Ed25519 keys yang diizinkan. |
| 2 | **Local Network Port Scan** | Menemukan port terbuka untuk exploitasi | **Layer 4**: UFW men-drop semua paket TCP/22 dari network interface fisik (wlan0/eth0). Port seolah-olah "stealth". |
| 3 | **MITM di Public WiFi (ARP Spoofing)** | Mencuri sesi / kredensial | **Layer 1 & 3**: Enkripsi ganda WireGuard + SSH. Jika penyerang menyamar sebagai laptop (IP spoof), **SSH CA** akan menolak koneksi karena host certificate palsu/tidak ada. |
| 4 | **DNS Spoofing / Poisoning** | Mengarahkan update OS ke repo palsu | **Layer 6**: systemd-resolved menggunakan DNS-over-TLS dan DNSSEC ke 1.1.1.1. ISP/Hacker lokal tidak bisa melihat maupun memanipulasi hasil DNS. |
| 5 | **LLMNR/mDNS Poisoning (Responder)** | Mencuri NTLM/kredensial lokal jaringan | **Layer 7**: LLMNR dan multicast DNS dinonaktifkan secara eksplisit. Laptop kebal terhadap serangan WPAD/Responder lokal. |
| 6 | **Tailscale Node Compromise (Pivot)** | Akses lateral dari node Tailscale lain yang ter-hack | **Layer 5**: Meskipun paket lolos UFW, gagal otentikasi SSH 3 kali akan membuat **Fail2Ban** memblokir IP Tailscale penyerang tersebut. |
| 7 | **ISP Deep Packet Inspection (DPI)** | Sensor atau metadata collection oleh ISP | **Layer 1**: Seluruh trafik SSH dibungkus dalam UDP WireGuard. ISP hanya melihat trafik UDP acak ke berbagai IP, tidak tahu itu adalah SSH. |
| 8 | **Theft of SSH Private Key di HP** | Penyerang bisa login sebagai user | HP harus diamankan dengan PIN/Biometrik. Private key bisa diberi passphrase (opsional). Jika HP dicuri, pubkey HP segera dihapus dari `authorized_keys`. |
| 9 | **BGP Hijacking** | Trafik VPN dibelokkan ke router penyerang | Enkripsi WireGuard dan SSH Ed25519 menolak koneksi karena kegagalan dekripsi cryptokey. Data tetap rahasia. |
| 10 | **Quantum Computer Attack** | Mendekripsi trafik di masa depan | OpenSSH 10.5 menggunakan *sntrup761x25519-sha512@openssh.com* (Post-Quantum KEX) secara default. Sangat tahan terhadap dekripsi kuantum. |
| 11 | **TOFU (Trust On First Use) Exploitation** | Menipu admin saat pertama kali koneksi | **Layer 3**: SSH CA mengeliminasi TOFU sama sekali. Host certificate dari CA wajib ada dan tervalidasi sebelum trust diberikan. |
| 12 | **Tailscale Central Server Hack** | Serangan infrastruktur Tailscale | Tailscale TIDAK memegang private key WireGuard node Anda (Control plane terpisah dari Data plane). Enkripsi end-to-end tetap terjamin. |

## 🕵️ SSH MITM Deep Dive & The SSH CA Fix
Dalam skenario SSH biasa, saat Anda connect ke IP baru, Anda mendapat prompt `The authenticity of host '100.x.y.z' can't be established`. Kebanyakan user mengetik `yes`. Jika pada momen tersebut hacker melakukan ARP Spoofing atau BGP Hijack, Anda baru saja memberikan trust pada public key milik hacker.

**Solusi CAdueSSH:**
Sistem CA (Certificate Authority) CAdueSSH menghapus konsep "percaya secara buta" ini. Laptop memiliki *Host Certificate* yang ditandatangani secara kriptografis oleh kunci CA. Termux di Android dikonfigurasi untuk HANYA mempercayai host yang memiliki sertifikat dari CA tersebut (`@cert-authority`). Jika hacker mencoba membajak IP, SSH akan gagal dengan *hard error* karena hacker tidak memiliki sertifikat host yang valid.

## 📡 DNS Security: Mengapa ISP DNS Berbahaya
Banyak ISP di Indonesia melakukan *Transparent DNS Proxy* (memaksa semua port 53 melewati server mereka untuk Injeksi Iklan, pemblokiran, atau tracking).
Dengan mengkonfigurasi `systemd-resolved` menggunakan **DNS-over-TLS (DoT)** di port 853, kita membentuk terowongan TLS ke Cloudflare (1.1.1.1). ISP hanya melihat koneksi terenkripsi port 853 dan tidak bisa lagi meracuni maupun mengintip domain apa yang kita kunjungi. Ini melindungi OS dari kerentanan update sistem melalui repositori palsu.

## 🔑 Key Management Best Practices
- **CA Private Key** (untuk host certificate) *tidak boleh* berada di laptop yang sedang menyala atau terkoneksi internet. Harus disimpan di flashdisk terenkripsi (air-gapped) atau password manager (seperti Bitwarden).
- **Client Private Key** di Termux sebaiknya diamankan dengan passphrase jika perangkat Android Anda tidak memiliki fitur FBE (File-Based Encryption) yang kuat.

## 👁️ What The Attacker Sees
- **Attacker di satu WiFi publik dengan Laptop**: Hanya melihat laptop melakukan koneksi UDP acak (WireGuard) dan TCP port 853 ke 1.1.1.1. Jika di-scan (Nmap), laptop terlihat mati / tidak ada port yang terbuka.
- **Attacker (ISP) melihat trafik HP**: Hanya melihat paket UDP (Tailscale) ke alamat IP peer-to-peer / relay server tanpa bisa melihat layer SSH.
- **Attacker dari Internet ke IP publik Laptop**: Semua port tertutup. Router melakukan NAT dan firewall men-drop semua paket yang tidak diundang (unsolicited).

## 📈 Security Audit Scoring
Dalam repositori ini, terdapat skrip `setup.sh audit` yang dapat mengecek dan memberikan skor berdasarkan konfigurasi keamanan di laptop Anda. Pastikan semua checklist lulus audit (Pass/Hijau).

## 🚨 Incident Response Quick Guide
Jika Anda mencurigai terjadi pembobolan:
1. Segera putuskan koneksi internet di laptop.
2. Cabut/Revoke HP dari Tailscale Admin panel (`tailscale down`).
3. Baca dokumen [EMERGENCY.md](EMERGENCY.md) untuk langkah-langkah lockdown.
