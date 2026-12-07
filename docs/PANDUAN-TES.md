# Panduan Tes SIBAL — Role User (HP) & Role Admin (PC)

Tujuan: memastikan seluruh sistem berjalan normal tanpa bug — pengajuan dari HP,
persetujuan dari panel admin, dan data berubah benar di kedua sisi.

Data demo (tiket & riwayat) diisi manual lewat alur tes di bawah. Lab/PC/barang
sudah ter-seed oleh `0003_seed.sql`. Migration di repo adalah `0001`–`0009`;
pastikan semuanya sudah di-apply ke project sebelum tes.

---

## 0. Persiapan sekali (Supabase dashboard)

1. **Matikan Confirm email** agar pendaftaran mandiri dari aplikasi tidak
   tersangkut batas kirim email:
   `Authentication → Providers → Email → Confirm email → OFF`.
2. **Bootstrap admin pertama** (tidak ada jalur resmi mengangkat diri sendiri).
   Buka `SQL Editor`, jalankan sebagai pemilik database:
   ```sql
   update public.profiles set role = 'admin' where username = 'nama_admin_kamu';
   ```
   Akun admin harus sudah ada lebih dulu (bisa dibuat lewat signup di HP, atau
   `Authentication → Add user`).
3. Pastikan `.env` di root proyek berisi `SUPABASE_URL` dan
   `SUPABASE_PUBLISHABLE_KEY` (skrip launcher membacanya; nilai tidak pernah
   dicetak). Jangan memakai `SUPABASE_SECRET_KEY`.
   Cek cepat: `node run.js check` → harus mencetak
   `OK · SUPABASE_URL & publishable key terbaca dari .env.`
4. Pastikan migration `0001`–`0009` sudah di-apply. Khususnya
   `0009_maintenance_crud.sql` dipakai tab **Riwayat** untuk mencatat
   pemeliharaan mandiri. Kalau belum: `supabase db push --remote`.

---

## 1. Role USER — di HP (Android)

**Pasang aplikasi**

Semua perintah dijalankan dari **root proyek** (`D:\botan`), bukan dari folder
`run/` atau `builder/`. Pembungkus `run\run_*.cmd` dan `builder\build_*.cmd` hanya
memanggil `node run.js <mode>` yang sama, dan keduanya tidak di-commit; perintah
`node run.js` di bawah selalu tersedia.

- Build APK debug dengan kredensial tertanam: `node run.js build-mobile`.
  Hasilnya di `build\app\outputs\flutter-apk\app-debug.apk`.
- Salin APK ke HP lalu pasang (izinkan "install dari sumber tidak dikenal"),
  **atau** colok HP via USB (USB debugging aktif) lalu `node run.js mobile`
  untuk `flutter run` (mendukung hot reload, cocok untuk iterasi).

**Langkah tes**

1. Buka aplikasi → onboarding sekali → **Daftar** dengan username & kata sandi
   (role otomatis `user`, tidak bisa jadi admin).
2. Cek **Beranda**: chip Lab, kartu kesiapan, kategori inventaris, aktivitas —
   datanya dari seed, bukan kosong. Shell mobile punya 5 tab:
   **Beranda, Unit PC, Inventaris, Pengajuan, Akun**.
3. **Unit PC** → pilih PC → **Ajukan Kerusakan** → isi **Kerusakan yang
   terjadi** + **Tingkat urgensi** → **Kirim Pengajuan**. Pastikan muncul pesan
   sukses dan PC berubah jadi "dalam pengajuan".
4. **Pengajuan** → tiket baru tampil berstatus **Menunggu**. Coba
   **Batalkan Pengajuan** (hanya bisa selama belum diproses admin).
5. Ajukan lagi satu tiket dan **biarkan** untuk diproses admin (lihat bagian 2).
6. **Uji offline** (Android) — lakukan **setelah login**, jangan dari cold start:
   matikan internet → banner oranye "Anda sedang offline..." muncul, tombol
   berubah menjadi "Butuh koneksi untuk melapor", dan data Beranda/Unit
   PC/Inventaris masih tampil dari cache. Hidupkan kembali → banner kembali
   normal dan tombol aktif lagi.
   Dua keterbatasan yang diketahui, bukan bug:
   - **Pengajuan Saya tidak di-cache.** Selama aplikasi masih terbuka daftarnya
     tetap tampil dari memori; setelah aplikasi ditutup lalu dibuka ulang tab itu
     kosong.
   - **Cold start saat offline berhenti di layar kosong.** `main()` membaca ulang
     profil dari cloud lalu memanggil `signOut()`, yang juga butuh jaringan;
     exception-nya keluar sebelum `runApp`. Sesi lokal sudah terhapus, jadi
     pembukaan berikutnya (saat online) mendarat di login. Catat sebagai bug,
     jangan diperbaiki di sesi uji.

---

## 2. Role ADMIN — di komputer ini

**Jalankan panel**

- Dari root proyek: `node run.js admin` → server web aktif di
  `http://localhost:8080` (dari perangkat lain di jaringan lab:
  `http://<IP-PC>:8080`).
- Login dengan username + kata sandi akun yang sudah di-promote admin.
- Akun non-admin yang login akan melihat layar "Akun ini bukan admin" (kosmetik;
  penegakan aslinya di server).
- Panel punya 6 tab: **Dashboard, Antrean, Aset, Riwayat, Broadcast, Pengguna**.

**Langkah tes (siklus penuh)**

1. **Antrean** → tiket dari HP tampil, urut berdasarkan urgensi. Antrean memuat
   tiket `menunggu`, `diperiksa`, dan `diproses` (chip status bisa menyaring).
   Klik **Periksa** (status → Diperiksa), lalu **Setujui** — pilih status aset
   `Rusak` atau `Diperiksa` (kembali `Baik` adalah tugas Selesai, bukan Setujui).
2. Cek di HP: status tiket dan status aset ikut berubah setelah refresh.
3. **Riwayat** → pekerjaan dari tiket itu muncul. Klik **Selesaikan**
   (isi `qty_delta = 0` kecuali ada barang keluar/masuk tambahan) → aset kembali
   **Baik**, tiket **Selesai**.
   ⚠ Jangan isi `qty_delta` di Setujui **dan** Selesaikan — stok bergerak dua kali.
4. **Riwayat mandiri** (0009, di luar pengajuan) — klik **Catat pemeliharaan**,
   lalu isi target, kategori, tindakan, tanggal, dan status selesai. Dipakai
   untuk inspeksi rutin/perbaikan langsung. Kalau ditandai selesai, delta stok
   barang pendukung ikut bergerak sekarang; kalau dibiarkan terbuka, stok
   bergeser saat pekerjaan ditutup.
   - **Ubah** hanya mengoreksi kategori, tindakan, catatan, dan tanggal. Status,
     target, dan stok tidak bisa diubah dari sini.
   - **Hapus** hanya tersedia untuk riwayat mandiri tanpa gerakan stok.
5. **Aset** → coba koreksi spek PC / barang, ubah status, dan penyesuaian stok
   (angka absolut `p_qty` + alasan minimal 3 karakter).
6. **Broadcast** → buat/terbitkan pengumuman → muncul di Beranda HP.
7. **Pengguna** → angkat/turunkan peran, aktif/nonaktif akun. Uji dengan akun
   `user` lain untuk memastikan non-admin memang ditolak.

**Uji penolakan (pastikan tidak ada celah)**

- Login panel dengan akun `user` → hanya layar "Akun ini bukan admin".
- Coba daftar akun baru via HP dengan harapan jadi admin → tetap `user`.
- Setujui tiket yang sudah diproses dua kali → ditolak server.
- Isi `qty_delta ≠ 0` untuk tiket PC → ditolak server.
- Ubah stok tanpa alasan ≥3 karakter → ditolak server; tidak ada baris riwayat.

---

## 3. Cek "normal tanpa bug" — ringkasan

- Beranda/Unit PC/Inventaris menampilkan data seed (tidak kosong).
- Siklus report → periksa → setujui → selesai mengubah status tiket & aset di
  kedua sisi, dan konsisten setelah refresh.
- Batalkan hanya berhasil saat tiket masih `menunggu`; ditolak setelah diproses.
- Stok hanya bergerak lewat panel admin — baik lewat jalur pengajuan (Setujui /
  Selesaikan) maupun riwayat mandiri 0009 — dan selalu meninggalkan baris riwayat.
- Offline (Android): baca dari cache, ajukan terkunci; online: banner hilang.
  Cold start saat offline berhenti sebelum shell (lihat catatan di bagian 1), dan
  setelah aplikasi ditutup lalu dibuka ulang tab Pengajuan kosong karena
  `myReports` tidak di-cache.
- Jangan membuat data demo dengan `INSERT` mentah; gunakan RPC
  `sibal_report_issue` → `sibal_check_report` → `sibal_approve_report` →
  `sibal_complete_maintenance` agar trigger status dan invariant "satu tiket
  terbuka per aset" tidak dilanggar.
- Selama sesi tes, jangan mengubah migration, RPC, RLS, atau `lib/onboarding/`.
  Kalau ada bug, catat dulu; perbaikan dilakukan di commit terpisah.

Jika ada langkah yang menyimpang dari ini, catat pesannya (teks persis) dan
laporkan — jangan perbaiki sendiri dulu agar akar masalahnya tidak tertutup.
