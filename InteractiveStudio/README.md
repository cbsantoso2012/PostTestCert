# Interactive Studio V1 — Paket 1 (Foundation)

Fondasi aplikasi terpisah dari PostTestCert: login presenter, dashboard dengan statistik nyata, skema database dan pembatasan akses. Polling/quiz/leaderboard masih roadmap, bukan fitur aktif. Case Method dan Team Battle ditunda.

## 1. Pasang di GitHub

Ekstrak ZIP. Salin **folder InteractiveStudio** (beserta semua subfolder) ke root repository `cbsantoso2012/PostTestCert`, branch `main`, sejajar dengan `index.html` lama dan folder `js`. Jangan menimpa file existing. GitHub Desktop: clone repo, copy folder, commit dan push. Alternatif: Upload files pada GitHub web menggunakan folder/file yang mempertahankan struktur relatif. Jangan unggah ZIP sebagai satu file. Setelah Pages berhasil deploy, target `https://cbsantoso2012.github.io/PostTestCert/InteractiveStudio/`.

Konfigurasi dibaca dari `../js/config.js` yang sudah ada pada repo. Tidak ada service-role key atau password dalam paket. Hanya anon JWT atau publishable key yang diterima adapter. Auth storage key IPS berbeda dengan aplikasi lama; logout scope lokal. Kedua aplikasi memakai proyek dan layanan Auth yang sama, bukan isolasi infrastruktur penuh.

## 2. Pasang skema Supabase existing

1. Buka SQL Editor pada proyek yang sama dengan PostTestCert.
2. Jalankan `supabase/00_preflight.sql`. Jika instalasi pertama dan hasil tidak kosong, hentikan dan periksa benturan nama sebelum melanjutkan. Backup data/config sesuai prosedur Anda.
3. Jalankan `supabase/01_foundation.sql` seluruhnya. Transaksi membuat 16 tabel, constraint, indeks, RLS. Tidak menghapus data atau mengubah tabel lama. Untuk instalasi awal; jangan jalankan ulang setelah migrasi paket berikutnya karena paket tersebut akan membuka hak akses baru secara terkontrol.
4. Di Authentication > Users, gunakan akun email/password yang sudah tersedia atau buat akun presenter baru dan konfirmasikan. Jangan menaruh password di repository. Login mahasiswa tidak menggunakan akun ini.
5. Buka `supabase/02_register_presenter.sql`, ganti email contoh dengan email akun presenter yang tepat, jalankan di SQL Editor. Hanya admin SQL dapat mengizinkan presenter. Jangan memberikan akses kepada semua akun.
6. Jalankan `supabase/03_verify_foundation.sql`: 16 tabel, RLS true, anon_read false, authenticated_read true, authenticated_write false, minimal satu presenter. Hasil ini memeriksa konfigurasi dasar, bukan audit keamanan menyeluruh.

Paket 1 sengaja tidak membuat bucket storage, mengaktifkan Realtime, membuka akses mahasiswa, atau mengizinkan penulisan data aplikasi dari browser. Fitur tersebut ditambahkan ketika diperlukan pada P2/P3 dan P4/P5. Tidak ada perubahan pengaturan proyek Auth/Realtime global. Tidak ada service-role di browser.

## 3. Uji penerimaan setelah deploy

- URL aplikasi lama tetap dapat dibuka.
- Buka URL IPS; login salah ditolak, akun bukan presenter ditolak, akun presenter yang valid masuk dashboard.
- Dashboard menampilkan 0 untuk tabel kosong, bukan angka contoh. Jika gagal, muncul pesan koneksi/instalasi.
- Refresh mempertahankan sesi; logout menutup akses dashboard; buka langsung dashboard tanpa login harus diarahkan ke login.
- Uji akun kedua: hanya data miliknya yang boleh dibaca (RLS); anonim tidak boleh membaca tabel IPS. SQL Editor menggunakan hak admin, jadi bukan pengganti uji dari klien.
- Uji layar HP/desktop. Uji juga aplikasi lama setelah login/logout IPS.

## 4. Arsitektur data

Satu presentation -> beberapa version -> slides/options/keys. Satu versi bisa dipakai beberapa sessions. Sesi memiliki class_name, tahun akademik, semester, pertemuan, PIN 6 digit; PIN aktif unik. Satu session participant menyimpan NIM (teks, trim+uppercase) dan nama; tidak ada master mahasiswa, institusi atau master kelas. Unik (session_id,nim). Jawaban dibatasi satu per participant/slide/session; kunci jawaban terpisah. Composite foreign keys memastikan peserta dan slide berada di sesi/versi/owner yang benar. Skor akademik dan poin permainan dipisahkan. Leaderboard akan dihitung dari jawaban sah, bukan tabel peringkat yang mudah tidak konsisten.

Paket mendatang wajib menjaga versi yang telah dipublikasikan tetap immutable, membuat PIN secara server-side dengan retry atas collision, menerapkan token sesi/reconnect serta rate limiting, validasi waktu & skor di RPC, membatasi akses data pribadi, memoderasi teks bebas, dan mengaktifkan Realtime secara selektif. PIN/NIM bukan autentikasi identitas formal; kuis berisiko tinggi memerlukan verifikasi tambahan. Semua file/tabel baru memakai namespace IPS; kapasitas proyek Supabase tetap dipakai bersama.

## 5. Roadmap

P2 library, editor, import PPTX/PDF, bucket privat; P3 session, QR/PIN, peserta dan Realtime; P4 polling; P5 quiz; P6 leaderboard/visual/audio; P7 laporan; P8 QC. PPTX kompleks mungkin membutuhkan konversi eksternal; PDF menjadi alternatif. Tidak ada fitur V2 dalam paket ini.
