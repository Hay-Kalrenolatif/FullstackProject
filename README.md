# SIBAL — Sistem Inventaris Barang & Administrasi Lab

Aplikasi manajemen inventaris laboratorium komputer untuk pendataan PC, barang pendukung, riwayat pemeliharaan, serta **pelaporan kerusakan dengan alur persetujuan admin**. Dibangun dalam satu *codebase* Flutter yang terhubung ke satu basis data terpusat di **Supabase (PostgreSQL)**.

## Demo & Dokumentasi
- **Web Admin Panel:** [sibal-admin.netlify.app](https://sibal-admin.netlify.app) *(login diperlukan; akun demo tersedia atas permintaan)*
- **APK Mobile:** Tersedia di `build/app/outputs/flutter-apk/app-debug.apk` *(teruji di Android / Redmi 9)*
- **Dokumentasi Antarmuka:** [Lihat folder Interface](./docs/interface/)
- **Perancangan Sistem (UML & ERD):** [Lihat folder Perancangan](./docs/perancangan/)

## Preview Antarmuka

| Mobile App (Siswa / Pengelola Lab) | Web Admin Panel (Admin / Teknisi) |
| --- | --- |
| ![Mobile App](./docs/interface/mobile/beranda.jpeg) | ![Web Admin Panel](./docs/interface/web/Dashboard.png) |

## Target Aplikasi

| Target | Pengguna | Bentuk & Entry Point |
| --- | --- | --- |
| **Mobile** | Siswa / pengelola lab | APK Android, 5 tab (`lib/main.dart`) |
| **Panel Admin** | Admin / teknisi lab | Flutter Web di Netlify, 6 tab responsif (`lib/admin_main.dart`) |

Seluruh proyek dioperasikan dengan biaya **Rp 0** menggunakan **Supabase Free Plan** dan **Netlify Static Hosting**.

## Tech Stack
- **Frontend & Mobile:** Flutter, Dart (Multiplatform: Android & Web)
- **Local Cache (Mobile):** Hive CE (baca-saja), `connectivity_plus`
- **Backend & Database:** Supabase (PostgreSQL, PostgREST, Supabase Auth, PL/pgSQL RPC, `pg_cron` + `pg_net`)
- **Hosting:** Netlify (Flutter Web Statis)
- **Testing:** 53 test `flutter_test` — round-trip model & cache Hive, kontrak form admin, perilaku dialog; ditambah harness uji RLS/HTTP di luar repo

## Fitur Utama

### Mobile (Siswa / Pengelola Lab)
- **Beranda:** Kesiapan tiap lab, prioritas penanganan, aktivitas terkini, dan pengumuman (*broadcast*) admin.
- **Unit PC & Inventaris:** Spesifikasi perangkat, status aset, dan stok barang pendukung; tetap terbaca saat *offline* berkat cache lokal baca-saja.
- **Laporkan Kerusakan:** Satu tiket terbuka per aset (mencegah laporan duplikat), dapat dibatalkan sebelum diproses, dan otomatis terkunci saat *offline*.
- **Pengajuan Saya:** Pelacakan status tiket secara bertahap (`menunggu` → `diperiksa`/`diproses` → `selesai`/`ditolak`/`batal`).
- **Akun:** Edit profil, ganti *password*, dan *logout* dengan konfirmasi.

### Web Admin Panel
- **Dashboard:** KPI antrean tiket, pekerjaan terbuka, kesiapan PC per lab, stok, dan pengguna.
- **Antrean Pengajuan:** Alur `periksa` → `setujui` / `tolak` (menolak otomatis memulihkan status aset).
- **Manajemen Aset:** Koreksi data PC/barang, ubah status aset, serta penyesuaian stok dengan alasan wajib.
- **Riwayat Pemeliharaan:** CRUD pemeliharaan mandiri di luar pengajuan, penyelesaian pekerjaan dengan delta stok, dan buka ulang tiket.
- **Broadcast & Pengguna:** Manajemen pengumuman dan pengaturan peran/aktivasi akun.

### Alur Kerja Pelaporan
1. **Lapor:** Pengguna memilih aset dan mengirim keluhan; RPC atomik membuat tiket dan mengubah status aset menjadi `dalam_pengajuan`.
2. **Periksa:** Admin menandai tiket `diperiksa` (status aset ikut diperbarui).
3. **Setujui / Tolak:** Persetujuan (*approve*) membuka satu pekerjaan pemeliharaan; penolakan (*reject*) mengembalikan status aset semula.
4. **Selesaikan:** Pekerjaan ditutup, aset kembali `baik`, pemakaian barang memotong stok, dan status tiket menjadi `selesai`.

## Arsitektur & Keamanan

```text
┌─────────────────────┐                   ┌─────────────────────┐
│  Flutter Mobile     │                   │  Flutter Web Admin  │
│  (APK, 5 tab)       │                   │  (Netlify, 6 tab)   │
│  Hive CE: cache     │                   │  tanpa cache        │
│  baca-saja          │                   │  (data selalu segar)│
└──────────┬──────────┘                   └──────────┬──────────┘
           │ JWT Supabase Auth (peran dibaca server) │
           ▼                                         ▼
┌────────────────────────────────────────────────────────────┐
│  Supabase                                                  │
│  • PostgREST — baca tabel (RLS: SELECT saja untuk klien)   │
│  • RPC security-definer — semua operasi tulis atomik       │
│  • PostgreSQL — enum domain, partial index & trigger       │
│  • pg_cron + pg_net — keepalive harian (masa demo)         │
└────────────────────────────────────────────────────────────┘
```
## Cara Menjalankan Secara Lokal

 ### **Prasyarat**
- **Flutter SDK & Dart**
- **Node.js (jika menjalankan lewat launcher run.js)**
- **Akun & proyek Supabase aktif**
  
### **Langkah Setup**
Clone
```text
git clone (https://github.com/Hay-Kalrenolatif/FullstackProject.git)
cd FullstackProject
```
```text
cd FullstackProject
```
Install Dependensi
```text
flutter pub get
```
Konfigurasi Environment
```text
# Menjalankan target Mobile
flutter run -t lib/main.dart --dart-define=SUPABASE_URL=URL_ANDA --dart-define=SUPABASE_PUBLISHABLE_KEY=KEY_ANDA

# Menjalankan target Web Admin
flutter run -d chrome -t lib/admin_main.dart --dart-define=SUPABASE_URL=URL_ANDA --dart-define=SUPABASE_PUBLISHABLE_KEY=KEY_ANDA
```
Menjalankan Automated Test:
```text
flutter test
```
