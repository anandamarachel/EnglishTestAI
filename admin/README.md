# English Day Admin (Web)

Web admin untuk memantau aktivitas belajar siswa SMAN 10 Gowa: ringkasan sekolah,
direktori siswa dan kelas, performa per modul, riwayat latihan, dan hasil evaluasi AI.
Perencanaan halaman mengikuti dokumen PM "Perencanaan Web Admin – English Day";
tampilan mengacu ke referensi Stitch (warna `#1D4ED8`, font Plus Jakarta Sans + Inter).

> **Status: tersambung ke backend** (`/auth/login` + endpoint `/admin/*`). Data demo
> (`DemoAdminRepository`, ±500 siswa, 12 kelas) masih bisa dipakai dengan `DEMO=true`.

## Menjalankan

Butuh Flutter 3.41.x (sama dengan aplikasi siswa).

1. Jalankan backend (`cd backend && make start`) dan izinkan web admin di
   `backend/.env`: tambahkan `"http://localhost:5001"` ke `CORS_ORIGINS`, lalu `make restart`.
2. Buat kelas dan akun admin (sekali saja; password ditanya di terminal):

   ```bash
   cd backend
   make classes ARGS="add X-A --grade 10"
   make create-admin EMAIL=admin@sman10gowa.sch.id NAME="Admin Sekolah"
   ```

3. Jalankan web admin:

   ```bash
   cd admin
   cp .env.example .env        # API_BASE_URL sudah mengarah ke backend lokal
   flutter pub get
   flutter run -d chrome --web-port 5001 --dart-define-from-file=.env
   ```

Tanpa backend: `flutter run -d chrome --dart-define=DEMO=true`, login demo
**admin@sman10gowa.sch.id** / **admin123** (tertulis di halaman login saat mode debug).

Akun siswa atau guru tidak bisa masuk ("This account is not an admin"). Sesi disimpan di
tab browser (sessionStorage): reload tetap masuk, menutup tab berarti keluar.

## Halaman

| URL | Halaman | Dokumen PM |
|---|---|---|
| `/login` | Login (email + password, show/hide, validasi) | 3.A |
| `/dashboard` | Total/Active Students, Total Classes, Average Score, Learning Activity per modul, Student Performance per grade, Recent Activity | 3.B |
| `/students` | Tab **Students**: cari nama/ID, filter grade, tabel, pagination | 3.C.1 |
| `/students?tab=classes` | Tab **Classes**: filter grade, kartu kelas per grade | 3.C.2 |
| `/classes/:id` | Detail kelas: ringkasan, performa modul, daftar siswa | 3.C.2 ("View Class") |
| `/students/:id` | Student Detail: info, Learning Overview, Module Performance, Learning History per modul | 3.D |
| `/students/:id/exercises/:id` | Exercise Detail sesuai modul (Writing: teks + koreksi; Reading/Listening: jawaban; Speaking: transkrip) + evaluasi AI | 3.E |

Profil dan **Logout** ada di menu avatar kanan atas (dokumen PM bagian 5). Setiap halaman
punya URL sendiri, jadi bisa di-bookmark dan tombol back browser berfungsi. Di layar
< 1000 px sidebar berubah menjadi menu laci.

Elemen Stitch yang **tidak** dibuat karena tidak ada di dokumen PM: Export Roster,
Sync Directory, lonceng notifikasi, pencarian global, Curriculum Benchmark, statistik
pemasaran di halaman login.

## Struktur kode

```
lib/
├── main.dart, app.dart          # Router (go_router) + redirect ke /login
├── core/
│   ├── app_info.dart            # Nama sekolah, tahun ajaran
│   ├── format.dart              # Format tanggal, skor, durasi
│   ├── theme/admin_theme.dart   # Warna & font dari referensi Stitch
│   └── widgets/                 # Shell (sidebar/top bar), tabel, kartu, pagination
├── data/
│   ├── models.dart              # Student, SchoolClass, ExerciseRecord/Detail, Dashboard
│   ├── admin_repository.dart    # Interface yang dipakai semua halaman
│   ├── demo_admin_repository.dart  # Data demo (sementara)
│   └── providers.dart           # Riverpod: repository, sesi admin, data per halaman
└── features/                    # auth, dashboard, students (list, kelas, siswa, latihan)
```

Halaman hanya mengenal `AdminRepository`. Saat endpoint backend siap, buat
`ApiAdminRepository` (pola koneksi sama dengan aplikasi siswa: dio + token + refresh)
dan ganti satu baris di `adminRepositoryProvider`. Tidak ada halaman yang perlu diubah.

## Menyambungkan ke backend

`ApiAdminRepository` (`lib/data/api_admin_repository.dart`) memakai endpoint ini
(kontrak lengkap: `docs/api/openapi.json`, tag **Admin**):

| Halaman | Endpoint |
|---|---|
| Login | `POST /auth/login`, lalu `GET /admin/me` (403 = bukan admin) |
| Dashboard | `GET /admin/dashboard` |
| Students | `GET /admin/students?query=&grade=&class_id=&page=&page_size=` |
| Classes / detail kelas | `GET /admin/classes?grade=`, `GET /admin/classes/{id}` |
| Student Detail | `GET /admin/students/{id}` |
| Exercise Detail | `GET /admin/students/{id}/attempts/{attempt_id}` |

- **Tidak ada Student ID (NIS).** Siswa dikenali dari nama, email, dan kelas; pencarian
  mencocokkan nama atau email. Kelas dipilih siswa saat mendaftar di aplikasi.
- **Skor 0–100** untuk semua modul (band Writing/Speaking dan nilai kuis dinormalkan
  backend). Speaking tanpa band keseluruhan memakai rata-rata kriteria yang dinilai.
- **Active** = berlatih dalam 7 hari terakhir. **Learning Time** = waktu mulai sampai
  submit tiap latihan, maksimal 60 menit per latihan.
- Rekaman suara siswa tidak pernah dikirim ke web admin; Speaking menampilkan transkrip.
- Access token diperbarui otomatis (`/auth/refresh`); jika sesi berakhir, kembali ke login.

## Test

```bash
flutter analyze
flutter test    # data demo, alur halaman, dan ApiAdminRepository terhadap respons asli backend
```

`test/fixtures/*.json` adalah respons asli `/admin/*` (database test, AI pengganti).
Jika bentuk respons backend berubah, rekam ulang dan jalankan test lagi.
