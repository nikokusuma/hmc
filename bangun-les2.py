"""Membuat folder les2/ (Jadwal Les 2) dari index.html.
Aplikasi kedua memakai tabel jl2_*, akun @les2.app, dan penyimpanan sesi terpisah.
Jalankan setiap kali index.html berubah:  python3 bangun-les2.py
"""
import re, shutil, os

NAMA = 'Jadwal Les 2'
s = open('index.html', encoding='utf-8').read()
s = s.replace('jl_', 'jl2_')
s = s.replace("'@les.app'", "'@les2.app'")
s = s.replace('Masuk dengan akun yang sama seperti sistem les.', 'Masuk dengan akun Jadwal Les Anda.')
s = s.replace('<title>Jadwal Les</title>', '<title>%s</title>' % NAMA)
assert 'jl_' not in s and 'les2.app' in s

os.makedirs('les2', exist_ok=True)
open('les2/index.html', 'w', encoding='utf-8').write(s)

m = open('manifest.webmanifest', encoding='utf-8').read()
m = m.replace('"name": "Jadwal Les"', '"name": "%s"' % NAMA).replace('"short_name": "Jadwal Les"', '"short_name": "%s"' % NAMA)
open('les2/manifest.webmanifest', 'w', encoding='utf-8').write(m)

w = open('sw.js', encoding='utf-8').read()
w = re.sub(r"const V = '[^']*';", "const V = 'jadwal-les2-v%s';" % re.search(r"VERSI='([^']+)'", s).group(1), w)
open('les2/sw.js', 'w', encoding='utf-8').write(w)

for f in ['icon-192.png', 'icon-512.png', 'icon-512-maskable.png', 'apple-touch-icon.png']:
    shutil.copy(f, 'les2/' + f)
print('les2/ dibuat dari index.html')
