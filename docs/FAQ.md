# ❓ Frequently Asked Questions (FAQ)

### Q: Apakah ISP (Indihome/Biznet/Telkomsel, dll.) bisa melihat aktivitas SSH saya?
**A:** **Tidak.** Seluruh koneksi Anda menggunakan perlindungan enkripsi ganda (2 lapis). Lapisan terluar dibungkus oleh VPN WireGuard (melalui Tailscale), dan lapisan di dalamnya dienkripsi oleh protokol OpenSSH. ISP hanya dapat melihat arus lalu lintas data berupa paket UDP acak, tanpa bisa mengetahui isi pesan, password, atau command yang Anda ketik.

### Q: Apa bedanya menggunakan Tailscale dibandingkan VPN konvensional seperti OpenVPN?
**A:** Tailscale adalah *Mesh VPN* yang dibangun di atas protokol WireGuard. Berbeda dengan OpenVPN yang memerlukan arsitektur Hub-and-Spoke (1 server pusat publik), node Tailscale (HP dan Laptop) akan membuat koneksi Peer-to-Peer (langsung satu sama lain) menggunakan teknologi *NAT Traversal*. Hasilnya: latensi (ping) jauh lebih rendah, setup nyaris instan, dan Anda tidak perlu menyewa server VPS.

### Q: Kenapa proyek ini tidak menggunakan Ngrok atau Cloudflare Tunnel saja?
**A:** Ngrok dan Cloudflare Tunnel merouting trafik data Anda melewati server perusahaan mereka. Dalam beberapa konfigurasi, data bisa di dekripsi pada *edge node* mereka, atau metadatanya terekam. CAdueSSH berfokus pada **privasi mutlak dan kontrol penuh**. Tailscale hanya menggunakan server koordinasi mereka untuk *handshake* kunci (control plane), namun aliran data (data plane) dikirimkan secara *end-to-end* antara HP dan Laptop Anda.

### Q: Bagaimana jika HP Android saya hilang atau dicuri?
**A:** Karena SSH Private Key (Ed25519) berada di Termux HP tersebut, pihak yang menguasai HP tersebut berpotensi mengakses laptop Anda. Anda harus melakukan tindakan darurat:
1. Revoke/hapus HP tersebut dari **Tailscale Admin Console** via web browser.
2. Hapus public key dari HP tersebut dari file `~/.ssh/authorized_keys` di Laptop Anda.
(Lihat panduan selengkapnya di [EMERGENCY.md](EMERGENCY.md)).

### Q: Apakah saya bisa connect ke laptop saat laptop sedang mode Sleep / Suspend?
**A:** Secara default, **Tidak bisa**. Saat laptop berada dalam mode *sleep*, sistem mematikan suplai daya ke CPU dan kartu jaringan (Wi-Fi/LAN), sehingga daemon Tailscale dan SSH ikut mati. Jika Anda memerlukan fitur ini, Anda harus mengaktifkan **Wake-on-LAN (WoL)**. Namun, WoL via Tailscale membutuhkan perangkat *Subnet Router* tambahan yang selalu menyala di jaringan lokal Anda (misal: Raspberry Pi atau router OpenWrt).

### Q: Berapa banyak kuota bandwidth yang dipakai Tailscale / SSH?
**A:** Sangat minim. Protokol SSH dirancang untuk teks (CLI) sehingga sangat efisien—hanya beberapa kilobyte (KB) per menit pemakaian. Tailscale sendiri hanya memakan sejumlah kecil bandwidth di latar belakang untuk menjaga *heartbeat* koneksi agar tidak diputus oleh NAT router.

### Q: Apakah legal menggunakan enkripsi tingkat tinggi dan tunnel seperti ini?
**A:** Di Indonesia, penggunaan alat enkripsi standar dan VPN komersial/pribadi untuk tujuan pengamanan akses ke server sendiri adalah sepenuhnya legal.

### Q: Bisakah saya mengatur sistem ini untuk lebih dari satu HP/perangkat?
**A:** Tentu saja. Anda hanya perlu menginstall Tailscale di HP/perangkat baru tersebut, men-generate SSH keypair baru (di Termux atau SSH client lainnya), lalu men-copy isi file `.pub` dari perangkat tersebut dan menambahkannya ke baris baru pada file `~/.ssh/authorized_keys` di Laptop CachyOS Anda.

### Q: Apa maksudnya "post-quantum cryptography" di sistem ini?
**A:** Metode pertukaran kunci kriptografi konvensional (seperti RSA atau Elliptic Curve biasa) berpotensi ditembus oleh komputer kuantum dalam beberapa dekade ke depan. Proyek CAdueSSH menggunakan OpenSSH 10.5 yang secara bawaan telah mengaktifkan algoritma hibrida (*sntrup761x25519-sha512@openssh.com*). Algoritma ini menggabungkan pertukaran kunci tradisional yang sudah teruji dengan algoritma Post-Quantum *Streamlined NTRU Prime*, sehingga sistem Anda sangat aman bahkan terhadap ancaman *Harvest Now, Decrypt Later*.

### Q: Bagaimana cara melakukan update/maintenance sistem ini?
**A:** Mengingat arsitektur ini dibangun menggunakan komponen natif Linux, Anda cukup menjalankan pembaruan sistem rutin pada CachyOS Anda (`sudo pacman -Syu`). Ini akan memastikan kernel WireGuard, OpenSSH, dan daemon Tailscale Anda selalu mendapat perbaikan bug dan patch keamanan terbaru. Jangan lupa juga untuk selalu meng-update aplikasi Termux di HP Anda via F-Droid.
