# Riwayat versi Jadwal Les

## 1.7.0 (1 Des 2026)
- Cek jadwal (Jadwal dan Absensi): tombol "Ubah jam" langsung di setiap sesi terjadwal. Berlaku di ketiga aplikasi (Jadwal Les, Les 2, Siska).

## 1.6.0 (1 Des 2026)
- Aplikasi baru Jadwal Les Siska: salinan terpisah di `siska/` dengan tabel `js_*`, akun login sendiri (@siska.app), dan APK ketiga. Tidak bercampur dengan Jadwal Les maupun Jadwal Les 2.
- Database: migrasi `jadwal_siska_1..4` (tabel, fungsi, hak akses, isolasi).

## 1.5.0 (30 Nov 2026)
- Absensi: kolom keterangan per sesi (boleh kosong), tersimpan otomatis. Tampil di jadwal harian dan rincian laporan.
- Database: kolom `keterangan` di sesi (migrasi `jadwal_les_9_keterangan_absensi`).

## 1.4.0 (30 Nov 2026)
- Cek jadwal: tombol "Jam extra" untuk menambah jam les di luar jadwal mingguan. Jam extra ikut dihitung di biaya siswa per pertemuan, tidak mengubah biaya siswa per bulan.
- Database: jenis sesi baru `extra` (migrasi `jadwal_les_8_jenis_sesi_extra`).

## 1.3.0 (30 Nov 2026)
- Cek jadwal > Ganti jadwal: tombol "Ubah jam" untuk mengubah jam mulai sesi saja (tanggal dan durasi tetap), dengan pengecekan bentrok dan tombol kabari lewat WhatsApp.

## 1.2.0 (29 Nov 2026)
- Jadwal Les 2: salinan terpisah di `les2/` dengan tabel `jl2_*` dan akun login sendiri (tidak bercampur dengan data lama), plus APK kedua.
- Akun Jadwal Les 2 tidak bisa membaca data lama, dan sebaliknya.

## 1.1.0 (28 Nov 2026)
- Laporan: klik nama siswa untuk melihat detail hari les bulan itu.
- Perbaikan hak akses tabel database (migrasi `jadwal_les_6_hak_akses_tabel`).
- Versi aplikasi tampil di header dan Pengaturan.

## 1.0.0 (28 Nov 2026)
- Rilis awal: siswa, guru, jadwal les, reminder, cek jadwal, laporan, WA otomatis, PWA, APK.
