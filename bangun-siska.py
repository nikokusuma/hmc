"""Membuat folder siska/ (Jadwal Les Siska) dari index.html.
Aplikasi ini memakai tabel js_*, akun @siska.app, dan penyimpanan sesi terpisah.
Jalankan setiap kali index.html berubah:  python3 bangun-siska.py
"""
import re, shutil, os

NAMA = 'Jadwal Les Siska'
s = open('index.html', encoding='utf-8').read()
s = s.replace('jl_', 'js_')
s = s.replace("'@les.app'", "'@siska.app'")
s = s.replace('Masuk dengan akun yang sama seperti sistem les.', 'Masuk dengan akun Jadwal Les Siska Anda.')
s = s.replace('<title>Jadwal Les</title>', '<title>%s</title>' % NAMA)
assert 'jl_' not in s and 'siska.app' in s

os.makedirs('siska', exist_ok=True)
open('siska/index.html', 'w', encoding='utf-8').write(s)

m = open('manifest.webmanifest', encoding='utf-8').read()
m = m.replace('"name": "Jadwal Les"', '"name": "%s"' % NAMA).replace('"short_name": "Jadwal Les"', '"short_name": "%s"' % NAMA)
open('siska/manifest.webmanifest', 'w', encoding='utf-8').write(m)

w = open('sw.js', encoding='utf-8').read()
w = re.sub(r"const V = '[^']*';", "const V = 'jadwal-siska-v%s';" % re.search(r"VERSI='([^']+)'", s).group(1), w)
open('siska/sw.js', 'w', encoding='utf-8').write(w)

for f in ['icon-192.png', 'icon-512.png', 'icon-512-maskable.png', 'apple-touch-icon.png']:
    shutil.copy(f, 'siska/' + f)
print('siska/ dibuat dari index.html')
