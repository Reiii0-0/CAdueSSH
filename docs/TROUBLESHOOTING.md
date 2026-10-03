# 🔧 Troubleshooting Guide

Berikut adalah panduan penyelesaian masalah yang sering ditemui saat menggunakan CAdueSSH.

## ❌ Connection Refused
**Gejala:** `ssh: connect to host 100.x.y.z port 22: Connection refused`
**Penyebab:** 
1. SSH daemon (sshd) tidak berjalan di laptop.
2. Tailscale tidak aktif di laptop.
3. Firewall (UFW) menolak koneksi (aturan terblokir atau salah).
**Solusi:**
1. Di laptop, pastikan Tailscale jalan dengan perintah `tailscale status`.
2. Pastikan sshd jalan: `sudo systemctl status sshd`.
3. Cek rule UFW: `sudo ufw status`. Pastikan ada aturan yang mengizinkan port 22 dari subnet/IP Tailscale Anda.
**Perintah Diagnostik (Laptop):**
```bash
sudo ss -tlpn | grep sshd
tailscale status
```
**Perintah Diagnostik (Termux):**
```bash
tailscale ping 100.x.y.z
```

## 🚫 Permission Denied (publickey)
**Gejala:** `rei@100.x.y.z: Permission denied (publickey).`
**Penyebab:**
1. Public key Ed25519 dari HP (Termux) belum dimasukkan ke dalam `~/.ssh/authorized_keys` di laptop.
2. Hak akses file (permissions) di direktori `~/.ssh` laptop terlalu terbuka.
**Solusi:**
1. Copy seluruh isi `~/.ssh/id_ed25519.pub` dari HP, kemudian *append* ke file `~/.ssh/authorized_keys` di laptop Anda.
2. Perbaiki permission di laptop:
```bash
chmod 700 ~/.ssh
chmod 600 ~/.ssh/authorized_keys
```

## ⚠️ Host Key Verification Failed
**Gejala:**
```text
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
```
**Penyebab:**
1. Laptop telah di-install ulang sehingga host key OpenSSH berubah.
2. **Kemungkinan Serangan MITM** (Seseorang sedang mencoba membajak koneksi Anda).
3. Host Certificate yang di-sign oleh CA di laptop sudah kadaluarsa (expired) atau file CA di HP salah.
**Solusi:**
- Jika Anda **baru saja menginstall ulang OS**, Anda perlu men-sign ulang host key baru dengan perintah `setup.sh sign`.
- Cek file `~/.ssh/known_hosts` di Termux. Pastikan deklarasi `@cert-authority` menunjuk ke kunci publik CA yang valid.

## 🐢 SSH Terasa Lambat / Laggy
**Gejala:** Saat mengetik di Termux, ada jeda beberapa milidetik atau detik sebelum muncul di layar.
**Penyebab:** Koneksi Tailscale Anda melewati **DERP Relay Server**, bukan direct Peer-to-Peer connection. Hal ini biasanya terjadi karena aturan NAT yang terlalu ketat (Symmetric NAT) di jaringan rumah (laptop) atau seluler.
**Solusi:**
- Cek status di laptop: `tailscale status`. Jika ada tulisan "relay", berarti jalur tidak langsung.
- Aktifkan fitur **UPnP** di router rumah, atau lakukan port forwarding manual untuk port UDP 41641 ke IP lokal laptop.

## 🔒 Terkunci oleh Fail2Ban
**Gejala:** Anda tidak bisa terhubung sama sekali (Connection Timeout), dan gagal ping setelah beberapa kali salah otentikasi.
**Penyebab:** Anda gagal login lebih dari 3 kali. Akibatnya, IP Tailscale HP Anda (100.x.x.x) di-ban secara otomatis di firewall via Fail2Ban.
**Solusi:**
Akses laptop secara fisik (atau via terminal lokal), lalu eksekusi:
```bash
sudo fail2ban-client set sshd unbanip <IP_Tailscale_HP>
```

## 🌐 DNS Not Resolving (Di Laptop)
**Gejala:** Saat menjalankan `ping google.com` atau `sudo pacman -Syu`, muncul error "Temporary failure in name resolution".
**Penyebab:** Konfigurasi DNS-over-TLS (DoT) di `systemd-resolved` terblokir oleh ISP, atau Anda sedang terhubung ke WiFi publik yang mengharuskan login *captive portal*.
**Solusi:**
1. Buka konfigurasi: `sudo nano /etc/systemd/resolved.conf`
2. Ubah sementara `DNSOverTLS=yes` menjadi `DNSOverTLS=opportunistic` atau `no`.
3. Restart service: `sudo systemctl restart systemd-resolved`.

## 🎫 Certificate Errors
**Gejala:** `Certificate invalid: name is not a listed principal`
**Penyebab:** Host certificate dibuat dengan nama principal yang salah, atau Anda memanggil SSH dengan IP/Hostname yang tidak sesuai dengan principal di dalam sertifikat host CA.
**Solusi:**
Buat ulang host certificate. Pastikan nama principal cocok dengan IP Tailscale atau hostname laptop Anda.
