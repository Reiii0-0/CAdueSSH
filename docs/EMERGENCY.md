# 🚨 Emergency Procedures (Prosedur Darurat)

Dokumen ini berisi panduan *lockdown* dan respons darurat ketika salah satu rantai keamanan sistem Anda (HP, Laptop, atau Keys) dikompromikan (diretas, bocor, atau dicuri).

---

## 📱 Skenario A: HP (Android/Termux) Hilang atau Dicuri
**Tingkat Keparahan:** 🟡 Sedang hingga 🟠 Tinggi
**Risiko:** Penyerang yang dapat membobol layar HP Anda bisa membuka Termux dan menggunakan SSH Private Key untuk masuk ke Laptop Anda (sebagai user `rei`).

**Langkah Mitigasi Segera:**
1. **Putuskan Koneksi Jaringan:** Segera login ke [Tailscale Admin Console](https://login.tailscale.com/admin/machines) melalui browser di perangkat lain yang aman.
2. **Revoke Device:** Temukan perangkat HP Anda yang hilang di daftar "Machines". Klik ikon tiga titik di sebelah kanan, lalu pilih **Remove / Delete**. Ini secara seketika memutuskan IP Tailscale HP tersebut.
3. **Di Laptop (Lokal):** Segera hapus baris otorisasi public key milik HP tersebut dari file `~/.ssh/authorized_keys` menggunakan editor teks (seperti nano/vim).
   ```bash
   nano ~/.ssh/authorized_keys
   # Hapus baris yang diakhiri dengan nama/identifier HP Anda
   ```

---

## 💻 Skenario B: Laptop Dicurigai Mengandung Malware/Di-hack
**Tingkat Keparahan:** 🔴 Kritis
**Risiko:** Sistem operasi CachyOS Anda terinfeksi malware, atau ada pihak eksternal/internal yang berhasil membypass 7 layer keamanan Anda.

**Langkah Mitigasi Segera (Lockdown):**
1. **Isolasi Fisik (Air-Gap):** Segera matikan koneksi WiFi atau cabut kabel ethernet fisik pada laptop.
2. **Matikan Daemon Komunikasi:**
   ```bash
   sudo systemctl stop tailscaled
   sudo systemctl stop sshd
   ```
3. **Audit Log Akses Secara Mendalam:**
   ```bash
   # Cek riwayat pihak mana saja yang berhasil login via SSH:
   sudo journalctl -u sshd | grep "Accepted"
   
   # Cek penggunaan sudo yang tidak wajar:
   sudo cat /var/log/auth.log
   ```
4. **Tindakan Pemulihan:** Jika terbukti OS sudah *compromised* (terutama akses root), solusi paling aman dan mutlak adalah **Install Ulang (Wipe) CachyOS**. Jangan mencoba membersihkan malware secara manual karena rootkit dapat bersembunyi di kernel.

---

## 🔑 Skenario C: SSH Client Private Key Bocor
**Tingkat Keparahan:** 🟠 Tinggi
**Risiko:** Seseorang mencuri file konfigurasi Termux Anda (`~/.ssh/id_ed25519`) baik dari HP, backup cloud yang terekspos, atau skrip berbahaya.

**Langkah Mitigasi Segera:**
1. **Di Laptop (Lokal):** Segera hapus public key HP tersebut dari file `~/.ssh/authorized_keys`.
2. **Buat Key Baru:** Di Termux HP Anda, buat key pair Ed25519 yang benar-benar baru. Jangan pernah mendaur ulang atau memakai key lama.
   ```bash
   ssh-keygen -t ed25519 -C "Termux-Baru"
   ```

---

## ☠️ Skenario D: CA Private Key Bocor (WORST CASE)
**Tingkat Keparahan:** 🚨 BENCANA (Catastrophic)
**Risiko:** Kunci rahasia *Certificate Authority* Anda bocor (kunci yang dipakai men-sign Host Certificate laptop). Penyerang kini bisa membuat kloningan server palsu dan berpura-pura menjadi laptop Anda, lalu mencegat dan membongkar koneksi SSH Anda secara *Man-in-the-Middle*.

**Langkah Mitigasi Segera:**
1. **Rotasi Total (CA Key Rotation):** Kunci lama tidak boleh dipercaya lagi.
2. **Di HP (Termux):** Hapus file atau deklarasi `@cert-authority` lama dari `~/.ssh/known_hosts`.
3. **Buat Ulang CA Key:** Siapkan lingkungan komputer yang offline (Air-gapped). Buat *Certificate Authority* Key Pair yang baru.
4. **Sign Ulang Host Key:** Lakukan penandatanganan ulang (`sign`) untuk file `ssh_host_ed25519_key.pub` milik Laptop dengan CA Key yang baru.
5. **Update Trust HP:** Distribusikan dan impor CA Public Key yang baru tersebut ke Termux HP Anda.

> **💡 Tips Pencegahan:** Simpan file Private CA Key (`ca_key`) di Flashdisk terenkripsi (LUKS / VeraCrypt) atau di dalam Password Manager bereputasi tinggi. **JANGAN PERNAH** meletakkan private CA key di laptop operasional, server, atau cloud yang terkoneksi internet 24/7.

---

## 🕵️ Melihat Login atau Upaya Serangan
Jika Anda ingin memantau kesehatan keamanan server:
```bash
# Melihat status dan daftar IP yang sedang diblokir oleh Fail2Ban
sudo fail2ban-client status sshd

# Melihat log upaya otentikasi SSH yang gagal/ditolak
sudo journalctl -u sshd | grep "Failed"
```
