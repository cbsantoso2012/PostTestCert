# Checklist penerimaan V1 (jalankan setelah instalasi)

| No | Pengujian | Hasil yang diharapkan | Status |
|---|---|---|---|
| 1 | INSTALL_DATABASE pada project existing | sukses; tabel lama tetap tersedia | Belum diuji produksi |
| 2 | VERIFY_DATABASE | 18 tabel IPS RLS aktif, anon tidak memiliki akses langsung, bucket privat | Belum |
| 3 | Login presenter, logout, user bukan presenter | presenter masuk, non-presenter ditolak | Belum |
| 4 | Buat deck, import PPTX sederhana dan PDF kompleks | thumbnail tampil, PDF setia layout | Belum |
| 5 | Edit, urutkan, simpan, buka kembali dan duplikat deck | versi baru; versi lama tetap | Belum |
| 6 | Impor template Excel dan bank soal | soal masuk, kunci benar; input invalid ditolak | Belum |
| 7 | Sesi kelas A/B dari versi sama | PIN berbeda, QR menuju sesi sesuai | Belum |
| 8 | Scan QR; isi NIM dengan nol depan; reload | NIM utuh, tidak ganda, token reconnect | Belum |
| 9 | NIM sama pada browser berbeda | ditolak pada sesi yang sama; diizinkan sesi berbeda | Belum |
| 10 | Buka proyektor dan navigasi | presenter/display/participant sinkron | Belum |
| 11 | Polling single, multi, dropdown, Ya/Tidak, rating | respons valid tersimpan, grafik sesuai | Belum |
| 12 | Free text dan word cloud | hanya jawaban approved terlihat; reject tidak terlihat | Belum |
| 13 | Polling hide result | tidak ada hasil hingga ditutup | Belum |
| 14 | Quiz single, multi, true/false, short | penilaian sesuai kunci, multi exact-set, short trim/case insensitive | Belum |
| 15 | Submit sebelum buka, saat 3 detik countdown, dan lewat deadline | semua ditolak server | Belum |
| 16 | Refresh setelah submit, klik dua kali, token salah | satu respons, tidak kehilangan data; token salah ditolak | Belum |
| 17 | Inspect RPC participant sebelum hasil | kunci, penjelasan, skor dan data peserta lain tidak bocor | Belum |
| 18 | Timer, close, pause/resume, revisi konflik | hasil muncul, tidak bisa menjawab ulang | Belum |
| 19 | Leaderboard top 10/20; skor seri; streak | rank sesuai poin, benar, waktu; podium dan confetti | Belum |
| 20 | Aktifkan suara di proyektor, mute, volume | audio bekerja setelah interaksi browser | Belum |
| 21 | Laporan kelas A dan B, filter NIM, ekspor .xlsx | hasil tidak tercampur, NIM sebagai teks, nilai tanpa speed bonus | Belum |
| 22 | Akun presenter kedua | tidak dapat membaca sesi, jawaban, media akun pertama | Belum |
| 23 | 30-60 peserta simulasi/pilot | cek latency, quota realtime dan storage; naik bertahap | Belum |
| 24 | Aplikasi PostTestCert asli | tetap login dan post-test seperti sebelumnya | Belum |

Jika error, catat tahap, URL halaman (tanpa token), nama RPC/error console, dan pesan SQL. Jangan bagikan password, service role key, atau data NIM peserta.
