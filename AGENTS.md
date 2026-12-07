# Spesifikasi Arsitektur & Instruksi Proyek — SIBAL

## Stack Teknologi
- **Flutter Mobile** — frontend pengguna (siswa/pengelola lab).
- **Hive CE** — cache baca-saja di perangkat (`lib/services/local_cache.dart`; box generik, tanpa adapter).
- **Supabase (PostgreSQL)** — cloud DB, sumber kebenaran data. Plan **Free**; database ini
  dipakai untuk tes dan demo tugas, jadi seluruh rencana harus tetap di Rp 0.
- **Flutter Web** — panel admin, **satu package yang sama** dengan target build terpisah
  (`-t lib/admin_main.dart`). Retool **ditinggalkan** (keputusan 2026-11-03).

## Pola Arsitektur
**Local-First / Offline-First** dengan **Approval Workflow**: pengguna tidak pernah menulis ke data master; semua perubahan pengguna masuk antrean pengajuan dan hanya admin yang menyetujui atau mengubah langsung.

## Gaya Komunikasi (wajib)
Hemat konteks: jawaban singkat dan langsung ke inti. Jangan mengulang isi file, menempel ulang
kode yang sudah ada, atau menulis ringkasan langkah yang baru saja dikerjakan. Tanpa pembuka
("Baik, saya akan..."), tanpa penutup yang mengulang. Sebut hanya yang berubah dan apa langkah
berikutnya. Kutip kode hanya bila memang perlu dibahas.

---

## Bagian 1 — Desain & Struktur Database (Supabase Cloud)

Skema **bertipe**, bukan dua tabel generik. Draf awal rencana ini memakai `tabel_utama`
(`nama_data`, `konten_data`) + `tabel_pengajuan` (`data_perubahan` JSONB); itu **sudah
digantikan** karena inventaris lab ini relasional (tiket→PC, stok→barang, riwayat→tiket) dan
panel admin butuh kolom nyata untuk filter/sort.

Implementasi ada di `supabase/migrations/`:

| File | Isi |
| --- | --- |
| `0001_init.sql` | domain enum, tabel, constraint, index |
| `0002_security.sql` | grants, RLS, function atomik, trigger, view, Storage, realtime |
| `0003_seed.sql` | data awal 3 Lab (menggantikan seed dari kode) |
| `0004_hardening.sql` | tutup eskalasi role lewat signup, perbaiki ambiguitas kolom di `sibal_report_issue` |
| `0005_workflow_fixes.sql` | perbaiki alur periksa→approve, pemulihan status saat reject, buku stok di `complete` |
| `0006_admin_rpc.sql` | jalur tulis panel web: `sibal_update_pc`, `sibal_update_supporting_item`, `sibal_upsert_announcement`, `sibal_delete_announcement` + helper `app.text_field` |
| `0007_email_domain.sql` | domain email sintetis dipindah dari `.invalid` ke `.my.id` karena GoTrue menolak signup ber-domain dicadangkan |
| `0008_keepalive.sql` | pg_cron + pg_net menyentuh DB tiap hari supaya project Free tidak di-pause; berhenti sendiri 21 Des |
| `0009_maintenance_crud.sql` | CRUD riwayat mandiri (di luar pengajuan): `sibal_create_maintenance`, `sibal_update_maintenance`, `sibal_delete_maintenance` |

Tabel: `labs`, `profiles`, `pcs`, `supporting_items`, `reports`, `report_witness`,
`maintenance_histories`, `announcements`.

- **`reports` adalah antrean pengajuan.** `status`: `menunggu` → `diperiksa` / `diproses` →
  `selesai`, atau `ditolak`, plus `batal` oleh pelapor. Satu tiket terbuka per aset ditegakkan
  partial unique index.
- **`maintenance_histories` adalah riwayat pekerjaan**; `report_id` boleh NULL untuk inspeksi
  rutin, dan satu tiket hanya boleh punya satu pekerjaan terbuka.
- **Status aset (`asset_status`) bukan teks bebas.** Domain: `baik`, `dalam_pengajuan`,
  `diperiksa`, `rusak`, `habis`, `purnatugas`.
- Semua timestamp `timestamptz`; hanya `maintenance_date` berupa `date` kalender WIB.

---

## Bagian 2 — Implementasi Logika Flutter Mobile & Hive CE

Sisi mobile fokus pada kecepatan akses via lokal (cache), deteksi koneksi, dan pembatasan fitur saat offline.

### Langkah 1: Hive CE sebagai cache lokal
- **Online:** `AppState.refresh()` fetch `labs`, `pcs`, `supporting_items`,
  `maintenance_histories` (60 terbaru), `announcements`, `v_lab_stats`, dan `myReports`,
  lalu **overwrite** box cache — kecuali `myReports`.
- **Offline:** `refresh()` tidak mengirim request (kecuali web, lihat Bagian 9).
  Halaman yang punya padanan cache — Beranda, Unit PC, Inventaris, aktivitas — membaca
  salinan terakhir Box Hive CE. **Pengajuan Saya tidak di-cache**: selama aplikasi masih
  terbuka daftar di memori tetap tampil, tetapi setelah aplikasi dibuka ulang daftar itu
  kosong.
- **Cold start offline tidak sampai ke shell.** `main.dart` memulihkan sesi lalu membaca ulang
  profil dari cloud (`AuthService.requireProfile`). Bila bacaan itu gagal (offline), kode
  memanggil `AuthService.signOut()`, padahal `signOut()` juga menembak `/auth/v1/logout`:
  SDK melempar `AuthRetryableFetchException` (statusCode `null`) dan exception itu keluar dari
  `main()` sebelum `runApp`. Sesi lokal sudah dihapus lebih dulu, jadi pembukaan berikutnya
  mendarat di login. Cache hanya berguna bila sesi sudah aktif sebelum koneksi hilang
  (mis. login dulu, baru airplane mode). Ini bug yang diketahui — catat, jangan diperbaiki
  di sesi uji.
- Yang di-cache hanya **baca**. Tidak ada antrean tulis offline: pengajuan butuh koneksi.

### Langkah 2: Deteksi koneksi jaringan
Pakai package seperti `connectivity_plus` untuk memantau status internet real-time.

### Langkah 3: Aturan status offline pada UI/UX
- **Offline terdeteksi:**
  - Tampilkan banner di atas layar: *"Anda sedang offline. Menampilkan data terakhir
    (<waktu sinkron>). Pengajuan dinonaktifkan."* (`lib/widgets/sync_banner.dart`).
  - Kunci tombol **"Ajukan Kerusakan"** — labelnya berubah menjadi
    **"Butuh koneksi untuk melapor"** (`lib/pages/pc_management_page.dart`), dan sheet
    pengajuan menjelaskan bahwa pengajuan tidak bisa diantrekan.
- **Online terdeteksi:**
  - Hilangkan banner dan buka kembali tombol pengajuan.

### Langkah 4: Alur pengiriman pengajuan (saat online)
Pengguna **tidak pernah menulis tabel** lewat SDK. Saat tombol "Ajukan Kerusakan" ditekan
(sheet yang terbuka berjudul "Laporkan Kerusakan"), panggil
`supabase.rpc('sibal_report_issue', {...})`. Function itu memutuskan tiket baru atau
konfirmasi atas tiket yang sudah terbuka, dan memindahkan status aset ke `dalam_pengajuan`.
Klien tidak punya hak INSERT/UPDATE di `pcs`, `supporting_items`, `reports`, maupun `labs`.

### Struktur klien yang sudah ada (jangan dibuat ulang)

| Berkas | Isi |
| --- | --- |
| `lib/core/app_env.dart` | `--dart-define`, `emailDomain`, `emailForUsername`, bentuk username |
| `lib/core/app_bootstrap.dart` | `Supabase.initialize` untuk kedua shell |
| `lib/models/asset_enums.dart` | domain enum dengan `wire` (label Postgres) + `label` (UI) |
| `lib/models/{row,assets,tickets,people}.dart` | pembaca baris toleran + kelas domain + `toJson` untuk cache |
| `lib/services/auth_service.dart` | login/signup/pemulihan sesi, baca/update `profiles` milik sendiri, pesan error diterjemahkan |
| `lib/services/supabase_repository.dart` | jalur utama data bisnis: baca PostgREST, tulis RPC. Bukan satu-satunya file yang menyentuh cloud — lihat `auth_service.dart` |
| `lib/services/local_cache.dart` | Box Hive baca-saja, overwrite penuh saat sinkron |
| `lib/services/connectivity_service.dart` | `ValueNotifier<bool> online` (non-web) |
| `lib/state/app_state.dart` | daftar + keadaan muat, refresh, fallback cache, submitReport |
| `lib/pages/*.dart`, `lib/widgets/*.dart` | 5 tab: Beranda (`summary_page`), Unit PC (`pc_management_page`), Inventaris (`support_inventory_page`), Pengajuan (`my_reports_page`), Akun (`profile_page`), plus `login_page` dan sheet pengajuan (`report_sheet`) |

`lib/services/hive_database_service.dart` dan model `PCItem`/`SupportItem`/`RepairLog`
**sudah dihapus** — sumber kebenaran sekarang cloud, cache lewat `local_cache.dart`.

Catatan struktur: `auth_service.dart` juga menembak cloud langsung untuk membaca dan
memperbarui `profiles` serta memanggil Auth API. `supabase_repository.dart` masih
menyisakan `updateOwnProfile` yang tidak dipakai; jalur yang dipakai halaman profil
adalah `AuthService.updateOwnProfile`.

---

## Bagian 3 — Panel Admin (Flutter Web, satu package)

**Keputusan 2026-11-03:** panel admin dibangun sebagai target Flutter Web di package yang sama,
bukan Retool. Yang didapat: satu identitas login (tidak ada lagi akun ganda `botan` + email
asli), RLS **berlaku** di jalur admin karena klien membawa JWT Supabase Auth (tidak ada lagi
koneksi role `postgres` dengan BYPASSRLS), tanpa batas plan pihak ketiga, dan model domain tidak
diduplikasi. Yang ditanggung: UI keenam halaman ditulis sendiri dan di-host sendiri — keduanya
tetap Rp 0.

### Struktur & build

```
lib/main.dart                              shell mobile (siswa)   → flutter build apk
lib/admin_main.dart                        shell panel admin      → flutter build web -t lib/admin_main.dart
lib/admin/                                 halaman admin; TIDAK diimpor main.dart → tidak ikut ke APK
lib/models/                                enum status + kelas domain, dipakai berdua
lib/services/supabase_repository.dart      cloud-only, tanpa Hive; dipakai berdua
```

Admin **tidak** memakai cache Hive: panel yang menampilkan data basi adalah panel yang
menyetujui tiket berdasarkan kenyataan yang salah. Kedua target hanya boleh menggendong
`SUPABASE_URL` + `SUPABASE_PUBLISHABLE_KEY` (lewat `--dart-define`).

### Langkah 0 — RPC tulis untuk admin (`0006_admin_rpc.sql`, sudah ada di repo)

`authenticated` hanya punya SELECT atas tabel bisnis (`0002` §3) plus UPDATE tiga kolom
miliknya sendiri di `profiles`. Tanpa empat function berikut, panel web tidak punya jalur sama
sekali untuk Broadcast dan untuk mengoreksi kolom deskriptif aset. Semuanya ada di migration.
44 assertion terakhir adalah catatan harness eksternal, bukan test di repo ini; harness itu
memakai `set role authenticated` + `request.jwt.claim.sub`, bukan role `postgres`:

- `sibal_update_pc(p_pc_id, p_processor, p_ram, p_storage, p_gpu, p_mouse_spec, p_keyboard_spec, p_location, p_notes, p_operator_email)`
- `sibal_update_supporting_item(p_supporting_item_id, p_name, p_category, p_specifications, p_unit, p_location, p_notes, p_qty, p_reason, p_operator_email)`
- `sibal_upsert_announcement(p_id, p_title, p_body, p_level, p_is_published, p_expires_at, p_operator_email) → uuid`
- `sibal_delete_announcement(p_id, p_operator_email)`

Tiga hal yang harus diketahui klien saat memanggilnya:

1. **Konvensi kolom teks** (helper `app.text_field`): `null` = jangan ubah, `''` = kosongkan,
   nilai = ditulis (trim). Artinya form Flutter harus mengirim kolom yang memang diubah dan
   `null` untuk yang tidak — bukan mengirim string kosong untuk semuanya.
2. **Stok hanya lewat `p_qty` + `p_reason`.**Delta apa pun tanpa alasan ≥3 karakter ditolak,
   dan setiap delta menulis baris `maintenance_histories` (`pelengkapan` bila masuk, `purnatugas`
   bila keluar, `qty_delta` bertanda). `qty` negatif ditolak.
3. **Keduanya sengaja tidak punya parameter status.** Trigger `trg_pcs_status_guard` hanya
   menyala untuk `update of status`, jadi jalur ini secara struktural tidak bisa mengubah
   status; itu tetap tugas `sibal_set_asset_status`.

Enum yang dipakai adalah `pelengkapan` (bukan *perlengkapan*) — salah satu penyebab tes pertama
gagal, dan bukti aturan "jangan anggap SQL selesai sebelum dieksekusi".
**Jangan** menyelesaikan kebutuhan tulis panel dengan `grant insert/update on <tabel bisnis> to
authenticated`: itu membuka jalur tulis tanpa jejak dan menghapus seluruh alasan function ini ada.

### Halaman (enam) — baca lewat PostgREST, tulis lewat RPC

| Tab | Baca | Aksi (RPC) |
| --- | --- | --- |
| Antrean | `reports` join `labs`/`pcs`/`supporting_items`, filter terbuka `status in ('menunggu','diperiksa','diproses')`, urut `severity` lalu `created_at` | `sibal_check_report` · `sibal_approve_report` · `sibal_reject_report` |
| Aset | `pcs`, `supporting_items` (admin juga melihat `is_active = false`) | `sibal_update_pc` · `sibal_update_supporting_item` · `sibal_set_asset_status` |
| Riwayat | `maintenance_histories` (tiket dicari di klien dari `reports`, bukan SQL join) | `sibal_complete_maintenance` · `sibal_reopen_report` · `sibal_create_maintenance` · `sibal_update_maintenance` · `sibal_delete_maintenance` |
| Broadcast | `announcements` | `sibal_upsert_announcement` · `sibal_delete_announcement` |
| Pengguna | `public.profiles` | `sibal_set_user_role` · `sibal_set_user_active` |
| Dashboard | `v_lab_stats` + hitungan antrean | — |

Dua aturan alur yang tidak boleh lupa: `p_asset_status` pada **Approve** hanya menerima `rusak`
atau `diperiksa` (kembali `baik` adalah pekerjaan `sibal_complete_maintenance`), dan `p_qty_delta`
bergerak dua kali kalau diisi di Approve **dan** Complete — isi di Approve, biarkan `0` di Complete
kecuali ada barang keluar/masuk tambahan saat penutupan. Periksa lalu Approve adalah urutan normal
dan aman karena approve memakai ulang pekerjaan `tertunda` milik tiket itu.

### Panel sudah ditulis (2026-11-05)

```
lib/admin_main.dart          entrypoint panel (bootstrap → sesi → shell/login)
lib/admin/admin_shell.dart   sidebar enam tab + layar "Akun ini bukan admin"
lib/admin/admin_login.dart   login username/password, tanpa jalur daftar
lib/admin/admin_state.dart   keadaan data panel; TIDAK mengimpor Hive/AppState
lib/admin/dashboard_page.dart  KPI + tabel v_lab_stats + antrean teratas + pekerjaan terbuka
lib/admin/queue_page.dart    Periksa / Setujui / Tolak / Buka lagi + detail tiket
lib/admin/assets_page.dart   koreksi PC & barang, ubah status, penyesuaian stok
lib/admin/history_page.dart  Selesaikan pekerjaan (delta stok) + buka lagi tiket
                              + tambah/ubah/hapus riwayat mandiri (0009)
lib/admin/broadcast_page.dart buat / ubah / terbit-tarik / hapus pengumuman
lib/admin/users_page.dart    angkat-turunkan peran, aktif-nonaktif akun
lib/admin/widgets/admin_ui.dart  AdminPage, AdminTable, AdminButton, KpiCard, AdminEmpty,
                                 adminDialog, adminFormDialog + AdminForm, runAdminAction,
                                 textFieldValue, qtyIfChanged
```

Yang sudah terbukti: `flutter analyze` bersih, **53 test** lolos (`cloud_model_test` 29,
`admin_contract_test` 15 — termasuk konvensi `null`/`''`, stok absolut, dan daftar status
yang boleh dipilih — `local_cache_test` 5, `admin_dialog_test` 4), dan
`flutter build web -t lib/admin_main.dart` berhasil (~41.9 MB di `build/web`). Artefak
hasil build pernah diboot di browser tanpa `--dart-define` dan hanya menampilkan layar
"konfigurasi belum lengkap" — itu jalur yang benar, dan konsolnya bersih.

Yang **belum** terbukti: panel dijalankan dengan kredensial nyata dan satu siklus aksi
admin (report → check → approve → complete) diklik lewat UI. Harness HTTP yang dulu
dipakai (`restclient.js`) tidak ada di repo ini, jadi klaim 19/19 adalah catatan
eksternal, bukan test yang bisa dijalankan dari proyek.

Tiga keputusan bentuk yang diambil saat menulis panel, supaya tidak "ditemukan ulang"
nanti:

1. **Form selalu mengirim kolom yang diubah saja** lewat `textFieldValue(asli, sekarang)`;
   bedanya "tidak disentuh" dan "dikosongkan" dipertahankan sampai ke RPC.
2. **Dialog tidak menutup sebelum RPC sukses.** `adminFormDialog` menutup hanya bila
   `submit` mengembalikan `true`, jadi isian tidak hilang ketika server menolak.
3. **Stok dua bentuk, dan UI menyebutnya.** Tab Aset mengirim angka **absolut**
   (`p_qty`), tab Riwayat mengirim **delta** (`p_qty_delta` saat penutupan). Hint di
   kedua form mengingatkan bahwa mengisi keduanya menggerakkan stok dua kali.

### Aturan implementasi sisi klien

- **`p_operator_email` tidak perlu dikirim.** Dengan sesi Supabase Auth, `auth.uid()` terisi dan
  `app.resolve_admin()` menuntut `profiles.role = 'admin' and is_active` untuk uid itu; admin palsu
  ditolak di server. Jalur email hanya ada untuk memetakan sesi Retool dan sudah tidak dipakai —
  pertahankan parameternya (default `null`) supaya migration lama tidak diutak-atik.
- **Jangan menyentuh schema `auth`.** Tidak ada `supabase.auth.admin.*` di web: memanggilnya
  menuntut `service_role`/secret key, dan apa pun yang masuk bundle `flutter build web` bisa dibaca
  siapa pun. Daftar pengguna dibaca dari `public.profiles` (policy `profiles_read` sudah
  `using (true)`); konsekuensinya kolom `last_sign_in_at` dan bentuk email tidak tersedia.
- **Membuat akun tetap di luar panel:** signup dari aplikasi mobile (`role` selalu `user`) atau
  dashboard Supabase → Authentication → Add user.
- `status` aset dan `qty` tidak masuk form edit bebas; `target_kind` adalah generated column dan
  jangan pernah masuk daftar kolom INSERT/UPDATE.
- Layar "Akun ini bukan admin" untuk pengguna non-admin hanyalah kosmetik; penegaknya `resolve_admin`
  + RLS + privilege, dan itu harus tetap diuji dengan akun `user`.

### Empat jebakan SDK yang baru terbukti saat aplikasi dijalankan

Keempatnya lolos `flutter analyze` dan hanya muncul ketika request sungguhan dikirim:

1. **`order()` di postgrest-dart defaultnya DESCENDING** (`ascending = false`), kebalikan dari SQL
   dan postgrest-js. `.order('code')` menghasilkan LAB3→LAB1, `PC-04`→`PC-01`. Semua `order()`
   di `supabase_repository.dart` sekarang menulis `ascending:` secara eksplisit — jangan dihapus.
2. **PostgREST mencocokkan RPC dari nama argumen yang DIKIRIM klien.** Parameter tanpa `DEFAULT`
   yang tidak dikirim membuat panggilan gagal `PGRST202` ("Searched for the function ... with
   parameters ..."), bukan dengan pesan yang jelas. Karena itu `p_id`/`p_title`/`p_body` di
   `sibal_upsert_announcement` diberi default NULL dan panjangnya divalidasi di badan function.
   Aturan turunannya: setiap parameter RPC yang boleh tidak dikirim **wajib** punya default.
3. **RPC `returns void` menjawab 204, bukan 200.** Uji yang mengharapkan 200 akan melaporkan
   kegagalan palsu; terima 200/201/204.
4. **Jangan panggil `refresh()` sebelum login.** Semua tabel bisnis menolak role `anon` dengan 401
   (itu memang benar), jadi menarik data saat belum ada sesi hanya menghasilkan deretan error di
   konsol dan keadaan `error` palsu. `AppState.refresh()` sekarang keluar lebih dulu bila tidak ada
   sesi.

Perubahan function juga perlu memberi tahu cache skema PostgREST: setelah menerapkan SQL di luar
`supabase db push` (mis. lewat harness node), jalankan `notify pgrst, 'reload schema'` — tanpa itu
tanda tangan baru tidak terlihat oleh `/rest/v1/rpc/...`.

### Menjalankan & menyerahkan tanpa biaya

- Development: `flutter run -d web-server --web-hostname 0.0.0.0 --web-port 8080 -t lib/admin_main.dart`
  di laptop → panel bisa dibuka dari perangkat lain di jaringan lab. Tidak perlu hosting, tidak
  perlu akun Retool, tidak ada langganan.
- Kalau memang diminta URL publik: `flutter build web -t lib/admin_main.dart` lalu Netlify
  Drop / Cloudflare Pages / GitHub Pages (gratis, HTTPS). Jangan lupa `--dart-define` saat build.
- **Biaya seluruh rencana ini Rp 0.** Yang perlu diwaspadai bukan uang, tapi retensi: project Free
  **di-pause setelah 7 hari tanpa aktivitas database**. Datanya tidak hilang (volume dibekukan) dan
  restore dari dashboard, tapi restore butuh login + internet — cek status project H-1 demo.
  Menyentuh DB (mis. `node C:/Users/Administrator/.qoder/tmp/D--botan/pgtest/sig.js`) setiap
  beberapa hari menggeser jam pause.
- Karena DB hanya untuk tes/demo: **tidak ada migrasi data Hive → cloud** (keputusan terbuka
  #1 terjawab). Perlu `0003_seed.sql` dengan dataset demo yang meyakinkan — tiket di tiap status,
  beberapa riwayat, stok pernah bergerak — atau `supabase/seed_demo.sql` terpisah kalau tidak mau
  migration terisi data palsu.

---

## Bagian 4 — Alur Sinkronisasi Data Akhir (Data Lifecycle)

1. Perubahan data di cloud terjadi lewat RPC: **pengajuan disetujui admin**, **admin mengubah langsung via panel admin**, atau **admin mencatat/mengubah/menghapus riwayat mandiri** (0009; bisa menggeser stok). Tidak ada jalur tulis langsung dari klien ke tabel bisnis.
2. Begitu data master berubah, aplikasi Flutter yang online menerima data termutakhir pada request/fetch berikutnya.
3. Flutter menyimpan data baru tersebut ke Hive CE.
4. Ketika perangkat offline, data di Hive CE yang menjadi penyelamat agar pengguna tetap melihat data terbaru sebelum kehilangan koneksi.

---

## Bagian 5 — Batasan yang Harus Dijaga

Aturan ini hasil pembahasan desain dan tidak boleh dilanggar saat implementasi.

- **Hive CE berhenti menjadi sumber kebenaran — sudah selesai.** Write lokal lama
  (`togglePCStatus`, `updateSupportQty`) dan seed `_seedInitialDataIfNeeded` sudah tidak ada;
  `lib/services/hive_database_service.dart` dihapus. Box Hive hanya cache baca di
  `local_cache.dart`; satu-satunya seed ada di `supabase/migrations/0003_seed.sql`.
- **Approve atomik — sudah diimplementasikan sebagai satu function.** `sibal_approve_report` dan
  `sibal_complete_maintenance` masing-masing satu transaksi: status tiket, status aset, stok, dan
  baris riwayat berubah bersama atau tidak sama sekali. Jangan pernah mengembalikan pola
  "dua RPC beruntun dari klien" — bila panggilan pertama sukses dan kedua gagal, aset berubah tapi
  tiket tetap terbuka dan bisa disetujui ulang.
- **Peran ditegakkan di server, di kedua sisi.** Mobile maupun panel web masuk sebagai role
  `authenticated` dengan JWT Supabase Auth, dan hak tulis atas tabel bisnis nol di lapis privilege
  (kolom `profiles` yang bisa diubah pemiliknya hanya `full_name`, `description`, `avatar_path` —
  itu yang mencegah user menaikkan dirinya jadi admin, bukan policy RLS). Aksi admin juga
  diverifikasi `app.resolve_admin()` di dalam setiap RPC. Satu-satunya jalur yang men-bypass RLS
  adalah SQL Editor/Table Editor dashboard, atas nama manusia, bukan kode.
- **Tidak ada rahasia di bundle web.** `SUPABASE_SECRET_KEY` / `service_role` tidak pernah masuk
  `--dart-define`, kode, atau `assets/`. Yang boleh hanya publishable key.
- **`raw_user_meta_data` adalah input musuh.** `app.handle_new_user()` dulu membaca `role` dari
  sana, padahal field itu datang dari klien lewat `signUp(options.data)` — jadi siapa pun bisa
  mendaftar sebagai admin. Sudah ditutup di `0004_hardening.sql`: signup selalu menghasilkan
  `role = 'user'`. Jangan pernah mengembalikannya.
- **Admin pertama di-bootstrap manual**, karena tidak ada jalur resmi untuk mengangkat diri
  sendiri. Jalankan di SQL Editor dashboard sebagai pemilik database:
  `update public.profiles set role = 'admin' where username = 'namaadmin';`
  Setelah itu admin pertama mengangkat admin lain lewat `sibal_set_user_role`.
- **Login memakai email sintetis:** `lower(username) || '@sibal.my.id'`. Kembarannya ada di dua
  tempat yang harus diubah berbarengan: `app.email_for_username()` di SQL (0002 §2, domain
  dipindah oleh `0007`) dan `AppEnv.emailDomain` di Dart. **Domain `.invalid` tidak bisa dipakai** —
  terbukti lewat percobaan: Supabase Auth menjawab `email_address_invalid` untuk domain dicadangkan
  RFC 2606, jadi pendaftaran mandiri dari aplikasi selalu gagal. Akun lama (`botan`) sudah
  dipindahkan lewat Admin API (`PUT /auth/v1/admin/users/{id}`), bukan UPDATE mentah `auth.users`.
  **Matikan "Confirm email"** di dashboard → Authentication → Providers → Email; selama
  `mailer_autoconfirm = false`, setiap signup mencoba mengirim surat dan berhenti di
  `over_email_send_rate_limit`.
- **Tanggal pakai `timestamptz`**, bukan string ISO hasil `toIso8601String()` seperti model lama.
  Pengecualian yang disengaja: `maintenance_histories.maintenance_date` berupa `date` kalender WIB.
- **Jangan ubah area yang tidak diminta.** Pekerjaan onboarding di `lib/onboarding/` sudah selesai
  dan ter-commit (`46643b8`); perubahan cloud/admin tidak boleh merusaknya.

---

## Bagian 6 — Status Pengerjaan

- **Database sudah berdiri dan terverifikasi (catatan harness eksternal).** Project Supabase
  region `ap-southeast-1` (ref & connection string ada di `.env`, tidak di-commit). Repo berisi
  migration `0001`–`0009`. Catatan lama menyebut `0001`–`0007` sudah di-apply; status
  `0008`/`0009` tidak tercatat, jadi cek di project sebelum demo (0009 dipakai tab Riwayat). Verifikasi
  45 tes alur kerja + 22 tes berbentuk panggilan Retool
  (sudah tidak dipakai, tetap relevan sebagai uji tanda tangan RPC) + **44 tes `0006` lewat jalur
  klien `authenticated`**: RLS untuk `authenticated` dan `anon`, penolakan eskalasi hak, alur
  report → check → approve → complete, anti-double-approve, satu tiket terbuka per aset, pemulihan
  status saat reject/batal, buku stok, guard edit status di luar RPC, konvensi `null`/`''` pada
  `app.text_field`, penolakan stok tanpa alasan, dan penolakan eksekusi oleh `anon` — semuanya lolos.
- **Klaim "database kembali persis seperti seed" pernah ditulis sambil salah.** Dua run ditemukan
  meninggalkan sisa: satu baris `maintenance_histories` dari smoke test sesi sebelumnya, dan
  harness `verify.js` yang selalu menyisakan satu riwayat yatim. Penyebabnya struktural:
  `performed_by ... on delete set null` membuat baris riwayat kehilangan kaitannya begitu pengguna
  tes dihapus, sehingga cleanup berbasis id pengguna tidak lagi menjangkaunya. Pembersih itu
  (harness eksternal, **tidak ada di repo ini**) lalu diubah agar menyapu
  `performed_by_name like 'Verif %'` lebih dulu dan membandingkan `qty` total terhadap seed (9);
  saat terakhir dijalankan dua kali berturut-turut, keduanya berakhir persis seperti seed
  (`reports=0, histories=0, announcements=1, profiles=2`). Pelajaran tambahan: klaim kebersihan
  data harus berupa assertion, bukan asumsi.
- **Dua cacat nyata ditemukan hanya karena dijalankan.** `sibal_report_issue` selalu gagal 42702
  (kolom OUT `status` bentrok dengan nama kolom) dan signup bisa meminta `role: 'admin'`. Keduanya
  lolos parser grammar. Yang ketiga menyusul: `0006` menulis kategori `'perlengkapan'` padahal
  enum-nya `'pelengkapan'`, typo yang hanya muncul saat dieksekusi. Pelajarannya tetap sama:
  jangan anggap SQL selesai sebelum dieksekusi.
- **Fondasi + halaman mobile sudah ditulis dan lolos periksa statis.** `flutter analyze` bersih,
  `flutter test` 53 test lolos (`cloud_model_test` 29, `admin_contract_test` 15,
  `local_cache_test` 5, `admin_dialog_test` 4) — cakupan 45.9%. Struktur berkas didaftar di
  Bagian 2. Yang **belum terbukti** adalah jalan di perangkat: `flutter run` dengan
  `--dart-define` belum pernah dijalankan. Harness HTTP (`restclient.js`) yang dulu dipakai
  untuk uji kontrak tidak ada di repo ini; klaim 19/19 hanya catatan eksternal.
- **Dua penemuan dari percobaan nyata di Auth:** (1) domain sintetis `.invalid` ditolak
  `email_address_invalid` saat signup → ditutup dengan `0007_email_domain.sql` dan akun `botan`
  dipindahkan lewat Admin API; (2) `mailer_autoconfirm = false` (Confirm email masih **ON**) membuat
  setiap signup mencoba mengirim surat lalu kena `over_email_send_rate_limit`. Matikan di
  dashboard → Authentication → Sign In / Providers → Email → **Confirm email** sebelum jalur
  pendaftaran mandiri bisa dipakai.
- **Retool ditinggalkan** (lihat Bagian 3). Koneksi pooler dan setelan SSL-nya pernah diuji,
  tetapi panduan `docs/retool-admin-panduan.md` **tidak ada lagi di repo**; kalau catatan itu
  dibutuhkan, ambil dari riwayat git.
- **Belum dikerjakan:** (a) menjalankan mobile di perangkat/emulator dengan `--dart-define`;
  (b) **verifikasi panel admin di browser dengan kredensial nyata** — kodenya sudah ditulis,
  analyze bersih, build web berhasil, 15 test kontrak lolos; yang tersisa menjalankan
  satu siklus report → check → approve → complete lewat UI;
  (c) unggah foto bukti ke Storage (`evidence_paths` sudah ada di skema dan RPC,
  UI-nya sengaja belum, di mobile maupun panel); (d) revisi UI mobile mengikuti screenshot
  di `docs/interface/` (lihat Bagian 7) — lapisan presentasi saja, fondasi data tidak berubah.
- **Urutan kerja yang disepakati**: setup → migration → seed → panel admin → mobile → uji.
  Urutannya dibalik di tengah (user, 2026-11-03): fondasi + halaman mobile lebih dulu, karena
  keduanya memakai `supabase_repository.dart` yang sama dan panel admin tinggal menambah
  enam halaman di atas fondasi yang sudah terbukti. **Selesai (repo):** setup, migration
  `0001`–`0009`, seed, fondasi klien, halaman mobile, panel admin (kode + kontrak teruji).
  **Berikutnya:**
  menjalankan kedua target dengan `--dart-define` nyata dan menguji satu siklus penuh lewat UI,
  lalu revisi tampilan mobile. Yang masih tertunda dari Langkah 0 plan lama
  adalah uji `Test-NetConnection aws-0-ap-southeast-1.pooler.supabase.com -Port 5432` **dari
  perangkat di lab** — yang terverifikasi sejauh ini hanya egress mesin pengembangan.
- **Data demo belum ada di database live.** `0003_seed.sql` hanya mengisi `labs`, `pcs`,
  `supporting_items`, dan satu `announcements`; setelah harness pembersih dijalankan,
  `reports = 0` dan `maintenance_histories = 0` (catatan terakhir; isi tabel tidak bisa
  diperiksa dari repo). `panel_probe.js` yang dulu
  dipakai untuk memeriksa bacaan tidak ada di repo; 18 assertion-nya adalah catatan eksternal.
  Konsekuensinya panel Antrean/Riwayat dan Beranda mobile tampil kosong. Perlu
  `supabase/seed_demo.sql` terpisah yang diisi **lewat RPC** (`sibal_report_issue` →
  `sibal_check_report` → `sibal_approve_report` → `sibal_complete_maintenance`) supaya
  `trg_*_status_guard` dan invariant "satu tiket terbuka per aset" tidak dilanggar oleh
  INSERT mentah.
- **Keputusan terbuka:** admin satu orang atau tim (klaim tiket); dan apakah fitur "pengambilan
  barang oleh user" masih diinginkan (skema sekarang hanya menyiapkan pengajuan kerusakan).
  Yang sudah terjawab: migrasi data lama → **tidak, seed ulang**; platform panel → **Flutter Web**;
  anggaran → **Rp 0, plan Free saja**.

---

## Bagian 7 — Aset UI (screenshot acuan)

Screenshot dari user (2026-11-05) sekarang ada di **`docs/interface/`**:

- `mobile/`: `beranda.jpeg`, `datapc.jpeg`, `inventaris.jpeg`,
  `pengajuanKerusakan.jpeg`, `akun.jpeg` — lima layar: empat sepadan tab shell
  (Beranda, Unit PC, Inventaris, Akun) dan satu sheet pengajuan.
- `web/`: `Dashboard.png`, `antreanlaporan.png`, `kelolaAset.png`,
  `riwayatPemeliharaan.png`, `pengumuman.png`, `kelolaPengguna.png` — enam tab panel admin.

Tidak ada lagi mockup HTML, `DESIGN.md`, atau `docs/design/PETA-REVISI-UI.md`; semuanya
dihapus di commit `c2a2a5e`. Yang tersisa hanya gambar, jadi dokumen itu tidak bisa dipakai
sebagai spesifikasi komponen. Kalau butuh peta revisi, susun ulang dari screenshot + kode
`lib/pages/` dan `lib/widgets/`.

Tiga hal yang mengikat saat memakai screenshot: (1) screenshot adalah acuan **tampilan**,
skema Supabase tetap acuan **data** — nama lab, id tiket, dan semua hitungan harus berasal
dari query; (2) revisi tampilan tidak boleh mengubah RPC, RLS, alur approval, maupun
`lib/onboarding/`; (3) palet yang benar-benar dipakai ada di `lib/theme.dart`: kanvas
`#0E0E10`, kartu `#1A1A1D`, mint `#58E2C2`, lime `#C1D045`, lilac `#C084FC`, amber
`#F59E0B`. Font **Inter sudah dibundel** (`assets/fonts/Inter-400/500/600/700.ttf`,
`pubspec.yaml`), bukan lagi pekerjaan tertunda.

Nilai yang tampil di screenshot tetapi tidak punya kolom di skema — kapasitas/foto lab,
uptime, estimasi selesai, garansi, nomor telepon, kategori masalah — tidak boleh dipalsukan
di UI.

---

## Bagian 8 — Diagram perancangan (UML/ERD)

Diagram dari user (2026-11-05) ada di **`docs/Perancangan UML/`**: hasil draw.io berupa PNG
(`class_diagram`, `use_case`, `activityD/`, `sequence/`, `sequenceD/`) dan `skenario_uc.docx`.
**Tidak ada sumber Mermaid (`.mmd`) di repo**, dan `docs/perancangan/` beserta
`CATATAN-REKONSILIASI.md` sudah dihapus di commit `d294f46`. Artinya diagram tidak bisa
dirender ulang dari teks dan tidak bisa di-diff; yang ada hanya gambar.

Yang mengikat tetap `supabase/migrations/0001`–`0009` dan kode di `lib/`. Sebelum memakai
diagram di laporan, verifikasi ulang kolom/relasi/urutan tulis terhadap migration dan
repository — jangan menjadikan PNG lama sebagai bukti skema. Kalau diagram perlu diperbarui,
buat sumber baru (draw.io atau Mermaid) dan simpan bersama PNG-nya.

---

## Bagian 9 — Tugas uji & demo, Senin 7 Desember 2026

Status yang bisa diverifikasi dari repo per 7 Desember 2026: `flutter test` **53/53 lolos**
(29 `cloud_model_test`, 15 `admin_contract_test`, 5 `local_cache_test`, 4
`admin_dialog_test`), `flutter analyze` bersih, coverage 45.9%. Status Supabase
(`auth/v1/health`, `mailer_autoconfirm`) adalah pengecekan runtime, bukan fakta yang bisa
dibuktikan dari repo. Yang masih terbuka: **satu siklus admin lewat UI dengan kredensial
nyata**, bukti tangkapan layar, serta data demo (`reports = 0`, `maintenance_histories = 0`).
Sesi Senin ini menutup ketiganya tanpa mengubah skema. Panduan langkah-per-langkah
ada di `docs/PANDUAN-TES.md`.

### Batasan yang harus diingat sebelum mulai

- **Offline hanya diuji di Android.** Di web, `ConnectivityService.start()` sengaja
  keluar lebih dulu (`kIsWeb`) dan `AppState.refresh()` tidak melempar `_Offline`.
  Konsekuensinya Chrome tidak menampilkan banner offline dan tombol tetap aktif;
  kegagalan request muncul sebagai pesan mentah (mis. `Received an empty response
  with status code 404` dari GoTrue). Itu **bukan bug** yang perlu diperbaiki di sesi uji.
- **Cache mobile tidak memuat tiket pribadi.** `CacheKind` hanya menyimpan `labs`, `pcs`,
  `support`, `jobs`, `announcements`, `stats`; `myReports` tidak ikut. Setelah aplikasi
  dibuka ulang saat offline, Beranda/Unit PC/Inventaris masih tampil dari cache, tetapi
  tab Pengajuan kosong. Itu keterbatasan yang diketahui, bukan bug sesi uji.
- **Jangan pakai `SUPABASE_SECRET_KEY`** di `--dart-define`, kode, atau `assets/`.
- **APK/AAB tidak di-commit.** `dist/` di-gitignore dan CI (`.github/workflows/test.yml`)
  menolak push bila ada `dist/*`, `*.apk`, atau `*.aab` yang ter-track. Artefak dirilis
  lewat GitHub Releases, bukan lewat repo.
- **CI menyematkan Flutter 3.47.4** (`flutter-version`). Flutter stable yang lebih baru
  menandai `package:flutter/material.dart` sebagai deprecated (info), dan `flutter analyze`
  gagal walau kode tidak berubah. Naikkan versi itu bersama migrasi ke `material_ui`,
  jangan hanya mengandalkan `channel: stable`.
- **Jangan membuat data demo dengan INSERT mentah.** Jalur yang sah hanya RPC
  `sibal_report_issue` → `sibal_check_report` → `sibal_approve_report` →
  `sibal_complete_maintenance`, supaya trigger status dan invariant “satu tiket
  terbuka per aset” tidak dilanggar.
- Project Free bisa di-pause setelah 7 hari tanpa aktivitas. `0008_keepalive.sql`
  menyentuh DB tiap hari sampai 21 Desember; tetap cek `/auth/v1/health` sebelum demo.
- Akun admin pertama tidak bisa diangkat dari panel. Kalau belum ada:
  `update public.profiles set role = 'admin' where username = '<nama>';` di SQL Editor.

### Definisi selesai (Definition of Done)

Sesi dianggap selesai hanya bila semua ini ada:

1. Satu tiket menyelesaikan siklus penuh `menunggu → diperiksa → diproses → selesai`
   dengan id tiket yang dicatat.
2. Satu tiket `menunggu` dan satu pengumuman tertinggal di DB sebagai data demo.
3. Tangkapan layar tiap tahap tersimpan di `docs/uji/2026-12-07/`.
4. Output query verifikasi (bagian U6) ditempel ke catatan sesi.
5. `flutter analyze` bersih, `flutter test` 53/53, CI hijau setelah push.
6. Bagian 6 `AGENTS.md` diperbarui: butir “belum terbukti” ditandai terbukti
   beserta tanggal dan id tiket.

### Daftar tugas

| ID | Tugas | Konteks & alasan | Langkah | Bukti / acceptance | Estimasi |
|---|---|---|---|---|---|
| **U0** | Cek prasyarat | DB pause dan Confirm email adalah dua kegagalan demo yang paling mahal; keduanya bisa dicek tanpa membuka dashboard | `Invoke-RestMethod "$($cfg.SUPABASE_URL)/auth/v1/health" -Headers @{apikey=$cfg.SUPABASE_PUBLISHABLE_KEY}`; cek `/auth/v1/settings` → `mailer_autoconfirm`; `flutter devices`; `flutter test` | health 200, `mailer_autoconfirm=true`, 53 test lolos, emulator muncul | 15 m |
| **U1** | Jalankan mobile Android | Target produksi mobile, bukan Chrome; Hive/connectivity hanya berjalan di sini | `flutter emulators --launch Pixel_7`; `flutter run -d <id> --dart-define=...`; signup satu akun `user` baru; login | Aplikasi terbuka, sesi langsung aktif tanpa email, data Lab/PC tampil | 20 m |
| **U2** | Buat tiket dari mobile | Titik awal siklus; membuktikan RPC `sibal_report_issue` dan status aset `dalam_pengajuan` | Tab Unit PC → pilih PC → **Ajukan Kerusakan** (sheet "Laporkan Kerusakan") → isi keluhan + severity → kirim; ulangi sekali pada aset yang sama | Tiket `menunggu` di Pengajuan Saya; aset `dalam_pengajuan`; percobaan kedua mengembalikan `reused = true`, bukan tiket baru; catat 8 karakter id | 10 m |
| **U3** | Admin **Periksa** | Membuktikan tiket masuk antrean, status aset ikut berubah, dan pekerjaan `tertunda` lahir dalam transaksi yang sama | Login admin → tab **Antrean** → buka detail → aksi **Periksa** → catatan opsional → **Tandai diperiksa** | Tiket `diperiksa`; aset `diperiksa`; **tepat satu** riwayat `tertunda` kategori `inspeksi`; KPI pekerjaan terbuka +1; screenshot | 10 m |
| **U4** | Admin **Setujui** | Membuktikan reuse pekerjaan `tertunda` (bukan baris kedua), pembatasan status, dan stok tidak bergerak ganda | Antrean → **Setujui** → tindakan ≥3 karakter → kategori → status aset `rusak` → delta stok `0` untuk PC | Tiket `diproses`; pekerjaan `tertunda` berubah `berjalan` (tetap satu baris); opsi `baik` tidak tersedia; stok tidak berubah; screenshot | 10 m |
| **U5** | Admin **Selesaikan** | Pekerjaan penutup adalah satu-satunya jalan aset kembali `baik` lewat tiket | Tab **Riwayat** → pekerjaan `berjalan` → **Selesaikan** → outcome `baik` → delta `0` | Pekerjaan `selesai` + `completed_at`; tiket `selesai`; aset `baik`; delta stok tetap 0; screenshot | 10 m |
| **U6** | Verifikasi silang | Memastikan UI tidak berbohong: state DB, mobile, dan panel harus sepakat | Refresh mobile (Pengajuan Saya + status aset); cek Dashboard/Antrean/Riwayat; jalankan query di bawah | Query menunjukkan `tiket=selesai`, `aset=baik`, `pekerjaan=selesai`, `qty_delta=0`; antrean kosong; mobile menampilkan `selesai` | 10 m |
| **U7** | Uji negatif | Membuktikan penolakan terjadi di server, bukan hanya di UI | Lihat matriks U7 di bawah | Semua kasus ditolak dengan pesan yang benar; tidak ada perubahan state | 20 m |
| **U8** | Data demo | DB sekarang kosong; demo butuh tiket hidup dan riwayat stok yang terlihat | Buat tiket barang pendukung lewat mobile → check → approve dengan `qty_delta` **atau** complete dengan delta, jangan dua-duanya; sisakan satu tiket `menunggu` | Minimal satu riwayat dengan `qty_delta ≠ 0`, satu tiket `menunggu` untuk demo Antrean, satu pengumuman | 20 m |
| **U9** | Dokumentasi & commit | Tanpa bukti dan catatan, hasil sesi tidak bisa dipakai di laporan | Simpan screenshot; perbarui Bagian 6; `flutter analyze && flutter test`; commit; push; cek CI | `docs/uji/2026-12-07/` terisi, AGENTS diperbarui, CI hijau | 20 m |

### Matriks uji negatif (U7)

| Kasus | Cara | Hasil yang harus terjadi |
|---|---|---|
| Akun non-admin membuka panel | Login panel dengan akun `user` | Layar "Akun ini bukan admin"; tidak ada data bisnis yang bisa diubah |
| Setujui dua kali | Approve tiket yang sudah `diproses`, atau klik ulang | Ditolak server: “Pengajuan sudah diproses” |
| Approve dengan status `baik` | Pilih `baik` bila opsi bisa dipaksa lewat request | Ditolak: “Status hasil persetujuan hanya bisa rusak atau diperiksa” |
| Delta stok pada PC | Isi `p_qty_delta ≠ 0` untuk tiket PC | Ditolak: “Perubahan stok hanya untuk barang pendukung” |
| Stok tanpa alasan | Tab Aset → ubah qty tanpa alasan ≥3 karakter | Ditolak server; tidak ada baris riwayat stok |
| Laporan ganda | Laporkan aset yang sama dua kali | Tiket pertama dipakai ulang (`reused=true`), bukan tiket baru |
| Offline di Android | Airplane mode / `adb shell svc wifi disable` + `svc data disable`, **setelah login** (cold start offline berhenti sebelum shell) | Banner offline, data cache tetap tampil, tombol berubah “Butuh koneksi untuk melapor”; setelah online kembali normal |
| Offline di Chrome | Matikan jaringan saat `-d chrome` | **Tidak diuji sebagai acceptance**; perilaku web memang tanpa banner (lihat batasan) |

### Perintah yang dipakai

```powershell
cd D:\botan
$cfg = Get-Content .env | Where-Object { $_ -match '^[A-Za-z0-9_]+=' } | ConvertFrom-StringData

# cek .env tanpa membangun apa pun
node run.js check

# mobile (setara: node run.js mobile)
flutter emulators --launch Pixel_7
flutter devices
flutter run -d <device-id> --dart-define=SUPABASE_URL=$cfg.SUPABASE_URL --dart-define=SUPABASE_PUBLISHABLE_KEY=$cfg.SUPABASE_PUBLISHABLE_KEY

# panel admin (setara: node run.js admin, port 8080)
flutter run -d chrome -t lib/admin_main.dart --dart-define=SUPABASE_URL=$cfg.SUPABASE_URL --dart-define=SUPABASE_PUBLISHABLE_KEY=$cfg.SUPABASE_PUBLISHABLE_KEY

# automatis
flutter analyze
flutter test

# offline Android
adb shell svc wifi disable
adb shell svc data disable
```

Query verifikasi U6 (ganti `<id-tiket>`):

```sql
select r.status as tiket,
       p.status as aset,
       m.status as pekerjaan,
       m.category,
       m.qty_delta,
       p.qty
from public.reports r
join public.pcs p on p.id = r.pc_id
left join public.maintenance_histories m on m.report_id = r.id
where r.id = '<id-tiket>';
```

Untuk tiket barang, ganti join `pcs` dengan `supporting_items` dan kolom `p.codename` dengan `p.name`.

<!-- ### Jadwal Senin 7 Desember

| Waktu | Agenda |
|---|---|
| 09.00–09.15 | U0 prasyarat + `flutter test` |
| 09.15–09.35 | U1 jalankan mobile, signup/login |
| 09.35–09.45 | U2 buat tiket dan catat id |
| 09.45–09.55 | U3 Periksa |
| 09.55–10.05 | U4 Setujui |
| 10.05–10.15 | U5 Selesaikan |
| 10.15–10.25 | U6 verifikasi silang + query |
| 10.25–10.45 | U7 uji negatif (termasuk offline Android) |
| 10.45–11.05 | U8 data demo |
| 11.05–11.25 | U9 screenshot, dokumentasi, commit, push |
| 11.25–12.00 | Buffer: ulang langkah yang gagal, jangan menambah fitur |

### Aturan pencatatan bukti

- Nama file screenshot: `U3-antrean.png`, `U4-approve.png`, dst. di
  `docs/uji/2026-12-07/`.
- Catat id tiket lengkap di catatan sesi; screenshot saja tidak cukup untuk
  mencocokkan baris DB.
- Klaim “berhasil” hanya boleh ditulis setelah output query/CI ditempel. Ini
  pelajaran dari insiden “database kembali seperti seed” yang ternyata menyisakan
  baris riwayat.
- Jangan mengubah migration, RPC, RLS, atau `lib/onboarding/` selama sesi uji.
  Kalau ada bug, catat dulu; perbaikan dilakukan di commit terpisah. -->
