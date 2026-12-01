# Jadwal Les

Aplikasi jadwal les satu file (`index.html`) yang terhubung ke Supabase. Bisa dibuka lewat browser, dipasang sebagai aplikasi dari browser (PWA), atau dipasang sebagai APK Android. Tampilan dan datanya sama karena semuanya memakai `index.html` dan database yang sama.

Folder `ver2/` adalah aplikasi lama dan tidak diubah. Aplikasi ini memakai tabel baru berawalan `jl_` di project Supabase yang sama, jadi data `ver2` tidak tersentuh.

## Menu
- **Siswa**: nama, WA siswa, WA orang tua, harga per pertemuan atau per bulan, bayar di awal atau di akhir.
- **Guru**: nama dan WA guru.
- **Jadwal les**: satu siswa bisa langsung diberi beberapa hari dan jam. Sistem menolak jadwal yang bentrok.
- **Reminder**: ulangan, PR, tugas, dan sejenisnya per siswa dengan tanggal dan keterangan.
- **Cek jadwal**: jadwal per hari, absensi, ganti jadwal (digabung ke hari yang sudah ada sesi, atau dibagi ke beberapa hari), dan log notifikasi.
- **Laporan**: jam pertemuan per bulan, biaya (bayar di akhir), tombol kirim tagihan, dan pengingat bayar (bayar di awal).
- **Pengaturan**: nama lembaga, aturan bentrok, tagihan alpa, templat pesan, token Fonnte.

## Pertama kali dipakai
1. Buka alamat GitHub Pages repo ini. Login memakai akun yang sama dengan `ver2`.
2. Isi guru, siswa, lalu jadwal les. Sesi dibuat otomatis dari jadwal mingguan.
3. Untuk WA otomatis: daftar di [Fonnte](https://fonnte.com), sambungkan nomor pengirim, lalu tempel token di **Pengaturan** dan nyalakan **WA otomatis**. Klik **Kirim pesan tes** dulu. Pengingat dikirim 30 menit sebelum les ke siswa dan guru, tiap menit dicek oleh pg_cron di Supabase, jadi tetap jalan walau aplikasi tertutup.
4. Tanpa token, tombol kirim di aplikasi membuka WhatsApp dengan pesan yang sudah terisi (kirim manual).

## Berkas SQL
Folder `supabase/` berisi salinan migrasi yang sudah dijalankan di Supabase (tabel, fungsi, pengingat otomatis, ubah jadwal). Jalankan berurutan 1 sampai 4 bila membuat project baru.

## APK Android
Workflow `.github/workflows/build-apk.yml` membuat APK dengan Capacitor.
- Otomatis jalan saat `index.html` atau folder `apk/` berubah di `main`, atau jalankan manual dari tab **Actions → Build APK → Run workflow**.
- Hasilnya ada di **Releases → Jadwal Les (APK terbaru)**, berkas `JadwalLes.apk`. Pasang di HP (izinkan pemasangan dari sumber lain).
- APK memuat salinan `index.html` saat dibuat. Bila `index.html` berubah, build ulang lalu pasang APK baru.
- Kunci tanda tangan dibuat baru tiap build, sehingga memasang di atas versi lama bisa gagal. Hapus aplikasi lama dulu (data aman di Supabase, cukup login ulang). Agar bisa langsung menimpa, simpan `debug.keystore` sebagai secret `ANDROID_DEBUG_KEYSTORE_BASE64`.

## Jadwal Les 2 (salinan terpisah untuk pengguna lain)
Folder `les2/` adalah aplikasi yang sama, tetapi memakai tabel `jl2_*` dan akun login sendiri di project Supabase yang sama. Data dan akun kedua aplikasi tidak saling terlihat (dijaga oleh RLS, akun Jadwal Les 2 membawa tanda `app_metadata.app = "les2"`).
- Alamat web: `/les2/` (https://nikokusuma.github.io/hmc/les2/).
- APK: Releases, tag `apk2-latest`, berkas `JadwalLes2.apk` (id aplikasi `com.hmc.jadwalles2`, bisa dipasang berdampingan dengan APK pertama).
- `les2/` dibuat otomatis dari `index.html` oleh `python3 bangun-les2.py`. Jalankan setelah mengubah `index.html`, lalu commit keduanya.
- Akun baru Jadwal Les 2 dibuat dengan menambah pengguna di Supabase Auth (email `nama@les2.app`) dan mengisi App Metadata `{"app":"les2"}`. SQL: `supabase/jadwal-les2-skema.sql` dan `supabase/jadwal-les-5-pisahkan-akun.sql`.

## Jadwal Les Siska
Folder `siska/` adalah salinan ketiga: tabel `js_*`, akun `@siska.app` (`app_metadata.app = "siska"`), tabel terpisah dari dua aplikasi lain di project Supabase yang sama.
- Alamat web: https://nikokusuma.github.io/hmc/siska/
- APK: Releases, tag `apk-siska-latest`, berkas `JadwalLesSiska.apk` (id `com.hmc.jadwalsiska`).
- Dibuat dari `index.html` oleh `python3 bangun-siska.py` (jalankan bersama `bangun-les2.py`). SQL: `supabase/jadwal-les-siska-skema.sql`.
