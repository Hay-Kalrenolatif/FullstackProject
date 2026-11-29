# SIBAL — Sistem Inventaris Barang & Administrasi Lab

Aplikasi manajemen inventaris laboratorium komputer: pendataan PC dan barang
pendukung, pelacakan riwayat pemeliharaan, dan **pelaporan kerusakan dengan alur
persetujuan admin**. Dibangun sebagai satu package Flutter yang menghasilkan dua
aplikasi dengan identitas login dan model data yang sama:


## ⚙️ Engineering Workflow & AI-Assisted Development

Dalam alur kerja pengembangan sehari-hari, saya mengintegrasikan berbagai alat berbasis AI untuk mempercepat fase eksplorasi dan implementasi, dengan tetap berpegang pada prinsip **fundamental rekayasa perangkat lunak**:

- **Architecture-First Approach:** Perancangan struktur data, relasi *database* (PostgreSQL/SQL), serta alur *state management* dirancang secara manual terlebih dahulu sebelum masuk ke tahap generasi kode.
- **Contextual Code Acceleration:** Memanfaatkan **GitHub Copilot**, **Qoder**, dan **OpenCode CLI** di lingkungan VS Code untuk mempercepat penulisan *boilerplate*, *refactoring* modul, serta pembuatan *unit test*.
- **Second-Opinion & Debugging:** Menggunakan **Google Gemini (AI Studio)**, **Claude**, dan **DeepSeek** (via OpenRouter) sebagai *technical sounding board* untuk membedah *edge cases*, menganalisis kompleksitas algoritma, dan mengoptimalkan performa kueri.
- **Strict Verification & Code Ownership:** Setiap baris kode yang dibantu oleh AI selalu melalui proses *code review* mandiri, pengujian lokal, dan validasi keamanan untuk memastikan kode tetap bersih, terstruktur, dan mudah dipelihara (*maintainable*).


## Target dan Bentuk

| Target | Untuk siapa | Bentuk |
| --- | --- | --- |
| **Mobile** (`lib/main.dart`) | Siswa / pengelola lab | APK Android, 5 tab |
| **Panel admin** (`lib/admin_main.dart`) | Admin / teknisi lab | Web (Flutter Web), 6 tab, responsif sampai layar HP |

Backend memakai **Supabase (PostgreSQL) plan Free** dan panel web di-host statis
di Netlify — seluruh biaya proyek **Rp 0**.

**Demo langsung:** panel admin https://dancing-arithmetic-238ac5.netlify.app
(login diperlukan; akun demo tersedia atas permintaan). APK mobile siap pasang
berada di `build/app/outputs/flutter-apk/app-debug.apk`, teruji di Redmi 9.

---

## 1. Tentang aplikasi

### Masalah yang diselesaikan

Di lab komputer, kerusakan sering dilaporkan lisan atau lewat chat: tidak
tercatat, tidak jelas siapa yang menangani, dan stok barang habis tanpa jejak.
SIBAL menggantinya dengan **satu antrean tiket yang terstruktur** — setiap
laporan punya status, penanggung jawab, dan riwayat pekerjaan yang bisa diaudit.

### Prinsip utama

**Pengguna tidak pernah mengubah data master secara langsung.** Laporan pengguna
masuk sebagai *pengajuan*; hanya admin yang menyetujui, menolak, atau mengubah
data — dan setiap perubahan tercatat. Ini bukan sekadar aturan UI: database
menolak tulisan langsung dari klien di lapis privilege dan RLS.

### Fitur

**Mobile — siswa / pengelola lab**

- **Beranda** — kesiapan tiap lab, prioritas penanganan, aktivitas terkini,
  pengumuman (broadcast) admin.
- **Unit PC & Inventaris** — spesifikasi, status aset, stok barang pendukung;
  tetap terbaca saat offline berkat cache lokal baca-saja.
- **Laporkan kerusakan** — satu tiket terbuka per aset; aset yang sudah punya
  tiket terbuka tidak menghasilkan duplikat, pengguna ikut mengonfirmasi.
  Pengajuan bisa dibatalkan selama belum diproses, dan dinonaktifkan saat offline.
- **Pengajuan saya** — lacak status tiket:
  `menunggu → diperiksa/diproses → selesai/ditolak/batal`.
- **Akun** — edit profil, ganti password, logout dengan konfirmasi.

**Panel admin — web**

- **Dashboard** — KPI antrean, pekerjaan terbuka, kesiapan PC, stok, pengguna;
  tabel kesiapan per lab.
- **Antrean** — periksa → setujui → tolak; status aset dipulihkan saat reject.
- **Aset** — koreksi data PC/barang, ubah status aset, penyesuaian stok dengan
  alasan wajib (setiap delta menulis baris riwayat).
- **Riwayat** — CRUD pemeliharaan mandiri di luar pengajuan (catat/ubah/hapus),
  selesaikan pekerjaan dengan delta stok, buka lagi tiket yang ditutup.
- **Broadcast** — buat/ubah/terbitkan/tarik pengumuman untuk semua pengguna.
- **Pengguna** — angkat/turunkan peran, aktif/nonaktifkan akun.

### Alur kerja satu laporan

1. **Lapor** — pengguna memilih aset dan menulis keluhan; RPC atomik membuat
   tiket dan memindahkan status aset ke `dalam_pengajuan`.
2. **Periksa** — admin menandai tiket `diperiksa` (aset ikut berstatus diperiksa).
3. **Setujui / Tolak** — approve membuka satu pekerjaan pemeliharaan dan
   mengubah status aset (`rusak`/`diperiksa`); reject memulihkan status aset
   semula. Approve memakai ulang pekerjaan yang sudah ada — tidak bisa ganda.
4. **Selesaikan** — pekerjaan ditutup, aset kembali `baik` (atau status akhir
   lain), barang yang terpakai menggerakkan stok, dan tiket menjadi `selesai`.
5. **Pantau** — pelapor melihat perkembangan di tab Pengajuan; tiket yang
   ditutup masih bisa dibuka lagi oleh admin dengan alasan.

## 2. Arsitektur sistem

```
┌─────────────────────┐        ┌─────────────────────┐
│  Flutter Mobile     │        │  Flutter Web Admin  │
│  (APK, 5 tab)       │        │  (Netlify, 6 tab)   │
│  Hive CE: cache     │        │  tanpa cache        │
│  baca-saja          │        │  (data harus segar) │
└──────────┬──────────┘        └──────────┬──────────┘
           │  JWT Supabase Auth (peran dibaca server)  │
           ▼                                           ▼
┌────────────────────────────────────────────────────────────┐
│  Supabase                                                  │
│  • PostgREST — baca tabel (RLS: SELECT saja utk klien)     │
│  • RPC security-definer — SEMUA tulisan, atomik,           │
│    diverifikasi app.resolve_admin() / kepemilikan sesi     │
│  • PostgreSQL — sumber kebenaran, trigger penjaga status   │
│  • pg_cron + pg_net — keepalive harian (masa demo)         │
└────────────────────────────────────────────────────────────┘
```

### Satu package, dua target

`lib/main.dart` (mobile) dan `lib/admin_main.dart` (web) berbagi model domain,
repository cloud, dan tema. Kode admin lives di `lib/admin/` dan **tidak
diimpor shell mobile**, sehingga tidak ikut ter-compile ke APK. Konfigurasi
(URL + publishable key) disuntikkan saat compile lewat `--dart-define`;
launcher `run.js` membacanya dari `.env` yang di-gitignore.

### Local-first, cloud sebagai kebenaran

1. Perubahan data di cloud hanya terjadi lewat **persetujuan pengajuan** atau
   **tindakan admin** — keduanya RPC, tidak ada jalur ketiga.
2. Aplikasi online mengambil data terbaru pada fetch berikutnya.
3. Hasil fetch **menimpa penuh** cache Hive CE (baca-saja, tanpa antrean tulis).
4. Saat offline, cache menjadi penyelamat: data terakhir tetap terbaca, form
   pengajuan dikunci dan banner offline tampil (`connectivity_plus`).

Panel admin sengaja **tidak** memakai cache: menyetujui tiket berdasarkan data
basi adalah kesalahan desain.

### Desain database bertipe

Skema relasional nyata (bukan tabel generik JSON): `labs`, `profiles`, `pcs`,
`supporting_items`, `reports`, `report_witness`, `maintenance_histories`,
`announcements` — plus view `v_lab_stats`. Status adalah **enum Postgres**,
bukan teks bebas, sehingga nilai mustahil menyimpang dari domain:

- Tiket: `menunggu / diperiksa / diproses / selesai / ditolak / batal`.
- Aset: `baik / dalam_pengajuan / diperiksa / rusak / habis / purnatugas`.
- Pekerjaan: `tertunda / berjalan / selesai / dibatalkan`, dengan 7 jenis
  pemeliharaan (perbaikan, penggantian, pembersihan, pelengkapan, inspeksi,
  pemindahan, purnatugas).

Invariant ditegakkan di database, bukan di klien:

- **Satu tiket terbuka per aset** (partial unique index).
- **Satu pekerjaan terbuka per tiket**; `report_id` boleh NULL untuk inspeksi
  rutin di luar pengajuan.
- **Trigger penjaga status** menolak perubahan status di luar RPC yang sah.
- **Buku stok**: setiap delta qty wajib beralasan dan menulis baris riwayat;
  qty negatif ditolak; delta untuk PC ditolak (stok hanya barang).
- Kolom teks memakai konvensi `app.text_field`: `null` = jangan ubah,
  `''` = kosongkan — membedakan "tidak disentuh" dan "dikosongkan" sampai ke SQL.

### Keamanan berlapis

- **Privilege sempit**: klien `authenticated` hanya SELECT tabel bisnis +
  UPDATE tiga kolom profil miliknya (`full_name`, `description`, `avatar_path`).
  Tidak ada grant INSERT/UPDATE tabel bisnis — jalur tulis hanya RPC.
- **RPC security-definer** memverifikasi peran di server
  (`app.resolve_admin()`); layar "bukan admin" di klien hanyalah kosmetik.
- **Signup selalu berperan `user`** — eskalasi lewat `raw_user_meta_data`
  ditutup di migration `0004` (metadata signup adalah input musuh).
- **Login username** dipetakan ke email sintetis `username@sibal.my.id`,
  kembaran di SQL (`app.email_for_username()`) dan Dart (`AppEnv.emailDomain`).
- **Tidak ada rahasia di bundle** web/APK — hanya publishable key; secret key
  tidak pernah masuk kode, aset, atau `--dart-define`.
- Admin pertama di-bootstrap manual lewat SQL Editor (satu-satunya jalur
  bypass RLS, atas nama manusia); admin berikutnya diangkat dari panel.

### RPC atomik, bukan rangkaian tulisan klien

Approve dan complete masing-masing **satu transaksi**: status tiket, status
aset, stok, dan baris riwayat berubah bersama atau tidak sama sekali. Pola
"dua RPC beruntun dari klien" dilarang oleh desain — bila panggilan pertama
sukses dan kedua gagal, aset berubah tapi tiket tetap terbuka dan bisa
disetujui ulang.

## 3. Teknik pembuatan proyek

Cara proyek ini dibangun, dan pelajaran yang membentuknya:

**Spesifikasi hidup.** `AGENTS.md` adalah sumber keputusan: stack, skema, alur,
batasan yang tidak boleh dilanggar, dan status pengerjaan — diperbarui tiap
keputusan berubah (mis. Retool ditinggalkan → Flutter Web, 2026-11-03).
Diagram perancangan (ERD, use case, activity, sequence, class di
`docs/perancangan/`) direkonsiliasi terhadap migration dan kode nyata, bukan
dibiarkan basi; riwayat koreksinya tercatat di `CATATAN-REKONSILIASI.md`.

**Desain dulu, kode kemudian.** Mockup HTML+PNG dari desainer disimpan di
`docs/design/` dan dipetakan selisihnya terhadap kode di `PETA-REVISI-UI.md`
sebelum lapisan presentasi disentuh. Nilai mockup yang tidak punya kolom di
skema (uptime, garansi, kapasitas lab) **tidak dipalsukan** di UI — skema tetap
acuan data, mockup acuan tampilan.

**Migration bertahap, dieksekusi sebelum diklaim selesai.** Skema tumbuh lewat
`0001`–`0009` (skema → keamanan → seed → hardening → perbaikan alur → RPC admin
→ domain email → keepalive → CRUD riwayat). Tiga cacat nyata lolos parser dan
hanya muncul saat dieksekusi: ambiguitas kolom OUT (42702), eskalasi peran lewat
signup, dan typo enum `perlengkapan` vs `pelengkapan`. Pelajarannya jadi aturan:
**jangan anggap SQL selesai sebelum dijalankan di database sungguhan.**

**Uji kontrak lewat jalur klien nyata.** Harness SQL/HTTP menjalankan assertion
terhadap project live sebagai role `authenticated` dengan JWT — bukan role
`postgres` yang mem-bypass RLS. Yang dibuktikan: RLS untuk `authenticated`/`anon`,
penolakan eskalasi, siklus penuh report→check→approve→complete,
anti-double-approve, buku stok, konvensi `null`/`''`, guard CRUD, dan pembersihan
data uji yang **diassertion kembali persis seperti seed** (bukan diasumsikan).
Di sisi Flutter, 36 assertion menguji round-trip model `fromRow ↔ toJson`
(jalur cache) dan kontrak parameter RPC panel.

**Jebakan SDK didokumentasikan, bukan ditemukan ulang.** Empat perilaku yang
lolos `flutter analyze` tapi gagal saat request nyata dicatat di spesifikasi:
`order()` postgrest-dart default descending; PostgREST mencocokkan RPC dari
argumen yang dikirim (parameter opsional wajib punya DEFAULT); RPC `void`
menjawab 204; dan `refresh()` sebelum login hanya menghasilkan error palsu.
Setelah mengubah function di luar `db push`, cache skema PostgREST di-reload
lewat `notify pgrst, 'reload schema'`.

**UI iteratif bersama pengguna.** Panel dan layar mobile direvisi lewat
feedback langsung (tabel ditolak scroll samping → kembali ke tabel asli dengan
menu titik-3; di HP tabel jadi daftar kartu berlabel + drawer hamburger).
Keputusan bentuk yang mengikat dicatat: form hanya mengirim kolom yang diubah,
dialog tidak menutup sebelum RPC sukses, dan stok disebut eksplisit
absolut (Aset) vs delta (Riwayat) supaya tidak bergerak dua kali.

**Operasi Rp 0 yang sadar retensi.** Project Free di-pause setelah 7 hari tanpa
aktivitas, maka `0008_keepalive.sql` memasang `pg_cron` + `pg_net` harian yang
berhenti sendiri setelah masa demo. Panel web = file statis (Netlify Drop,
tanpa server); APK debug dengan kredensial tertanam bisa dibagikan langsung
sebagai file untuk demo.

---

*Dokumentasi teknis mendalam: `AGENTS.md` (spesifikasi & keputusan),
`docs/PANDUAN-TES.md` (skenario uji dua peran), `docs/perancangan/` (diagram),
`docs/design/` (mockup & peta revisi UI).*
