-- Jadwal Les 2: salinan terpisah (awalan jl2_) untuk pengguna lain.
-- Akses hanya untuk akun yang punya app_metadata {"app":"les2"} di JWT.
create or replace function public.jl2_ok() returns boolean
language sql stable set search_path = '' as $$
  select coalesce(((select auth.jwt()) -> 'app_metadata') ->> 'app', '') = 'les2' $$;
grant execute on function public.jl2_ok() to authenticated;

-- =====================================================================
-- JADWAL LES - bagian 1: tabel, aturan bentrok, keamanan (RLS)
-- Semua objek berawalan jl2_ . TIDAK menyentuh les_data / kv milik ver2.
-- =====================================================================
create extension if not exists pg_net with schema extensions;
create extension if not exists pg_cron;

create or replace function public.jl2_menit(t time) returns int
language sql immutable set search_path = ''
as $$ select (extract(hour from t) * 60 + extract(minute from t))::int $$;

create or replace function public.jl2_hari_ini() returns date
language sql stable set search_path = ''
as $$ select (now() at time zone 'Asia/Jakarta')::date $$;

-- ---------- pengaturan (satu baris) ----------
create table public.jl2_pengaturan (
  id int primary key default 1 check (id = 1),
  nama_lembaga text not null default 'Lembaga Les',
  bentrok_global boolean not null default true,      -- true: satu slot waktu hanya boleh satu siswa
  alpa_ditagih boolean not null default true,        -- alpa tetap ditagih (bayar di akhir)
  wa_otomatis boolean not null default false,        -- saklar pengiriman WA otomatis
  pengingat_menit int not null default 30 check (pengingat_menit between 5 and 240),
  reminder_hari_sebelum int not null default 1 check (reminder_hari_sebelum between 0 and 14),
  reminder_jam int not null default 17 check (reminder_jam between 0 and 23),
  reminder_ke_ortu boolean not null default true,
  tpl_les_siswa text not null default 'Halo {siswa}, pengingat jadwal les di {lembaga}: {hari}, {tanggal} pukul {jam} ({durasi}) bersama {guru}. Sampai jumpa!',
  tpl_les_guru text not null default 'Halo {guru}, pengingat mengajar {lembaga}: {siswa} pada {hari}, {tanggal} pukul {jam} ({durasi}).',
  tpl_reminder text not null default 'Halo {siswa}, pengingat {jenis} pada {hari}, {tanggal}: {ket}. Semangat belajar! - {lembaga}',
  tpl_tagihan_akhir text not null default 'Yth. orang tua/wali {siswa}, rincian les {lembaga} bulan {bulan}: {jam} jam ({pertemuan} pertemuan). Total biaya {total}. Mohon pembayarannya. Terima kasih.',
  tpl_tagihan_awal text not null default 'Yth. orang tua/wali {siswa}, bulan {bulan} telah dimulai. Mohon pembayaran les {lembaga} bulan {bulan} sebesar {total} ({pertemuan} pertemuan). Terima kasih.',
  updated_at timestamptz not null default now()
);
insert into public.jl2_pengaturan (id) values (1);

-- token gateway WA: tidak bisa dibaca dari aplikasi (RLS tanpa policy)
create table public.jl2_rahasia (
  kunci text primary key,
  nilai text not null
);

-- ---------- data utama ----------
create table public.jl2_siswa (
  id uuid primary key default gen_random_uuid(),
  nama text not null,
  wa_siswa text,
  wa_ortu text,
  harga numeric(12,0) not null default 0 check (harga >= 0),
  harga_jenis text not null default 'per_pertemuan' check (harga_jenis in ('per_pertemuan','per_bulan')),
  bayar_jenis text not null default 'akhir' check (bayar_jenis in ('awal','akhir')),
  aktif boolean not null default true,
  catatan text,
  created_at timestamptz not null default now()
);

create table public.jl2_guru (
  id uuid primary key default gen_random_uuid(),
  nama text not null,
  wa text,
  aktif boolean not null default true,
  created_at timestamptz not null default now()
);

-- jadwal berulang mingguan. hari: 1=Senin ... 7=Minggu
create table public.jl2_jadwal (
  id uuid primary key default gen_random_uuid(),
  siswa_id uuid not null references public.jl2_siswa(id) on delete cascade,
  guru_id uuid not null references public.jl2_guru(id) on delete restrict,
  hari smallint not null check (hari between 1 and 7),
  jam time not null,
  durasi int not null default 60 check (durasi between 15 and 480),
  mulai date not null default public.jl2_hari_ini(),
  aktif boolean not null default true,
  created_at timestamptz not null default now()
);
create index jl2_jadwal_siswa_idx on public.jl2_jadwal (siswa_id);
create index jl2_jadwal_hari_idx on public.jl2_jadwal (hari) where aktif;

-- sesi nyata per tanggal (dibuat dari jadwal, juga untuk sesi pengganti)
create table public.jl2_sesi (
  id uuid primary key default gen_random_uuid(),
  jadwal_id uuid references public.jl2_jadwal(id) on delete set null,
  siswa_id uuid not null references public.jl2_siswa(id) on delete cascade,
  guru_id uuid not null references public.jl2_guru(id) on delete restrict,
  tanggal date not null,
  jam time not null,
  durasi int not null check (durasi between 5 and 480),
  durasi_dasar int not null default 60 check (durasi_dasar > 0),  -- lama 1 pertemuan standar
  jenis text not null default 'reguler' check (jenis in ('reguler','pengganti')),
  status text not null default 'terjadwal' check (status in ('terjadwal','hadir','izin','sakit','alpa','diganti','batal')),
  asal_sesi_id uuid references public.jl2_sesi(id) on delete set null,
  catatan text,
  rem_siswa_at timestamptz,
  rem_guru_at timestamptz,
  created_at timestamptz not null default now(),
  check (public.jl2_menit(jam) + durasi <= 1440)
);
create unique index jl2_sesi_reguler_uq on public.jl2_sesi (jadwal_id, tanggal)
  where jenis = 'reguler' and jadwal_id is not null;
create index jl2_sesi_tanggal_idx on public.jl2_sesi (tanggal);
create index jl2_sesi_siswa_tgl_idx on public.jl2_sesi (siswa_id, tanggal);

-- catatan penggantian jadwal (agar bisa dibatalkan)
create table public.jl2_penggantian (
  id uuid primary key default gen_random_uuid(),
  asal_sesi_id uuid not null references public.jl2_sesi(id) on delete cascade,
  ke_sesi_id uuid not null references public.jl2_sesi(id) on delete cascade,
  mode text not null check (mode in ('baru','tambah')),
  posisi text check (posisi in ('awal','akhir')),
  menit int not null check (menit > 0),
  created_at timestamptz not null default now()
);
create index jl2_penggantian_asal_idx on public.jl2_penggantian (asal_sesi_id);
create index jl2_penggantian_ke_idx on public.jl2_penggantian (ke_sesi_id);

-- ulangan, PR, tugas, dll
create table public.jl2_reminder (
  id uuid primary key default gen_random_uuid(),
  siswa_id uuid not null references public.jl2_siswa(id) on delete cascade,
  jenis text not null default 'Ulangan',
  tanggal date not null,
  keterangan text,
  selesai boolean not null default false,
  notif_at timestamptz,
  created_at timestamptz not null default now()
);
create index jl2_reminder_tanggal_idx on public.jl2_reminder (tanggal);

-- riwayat WA (otomatis dan manual lewat gateway)
create table public.jl2_notif_log (
  id uuid primary key default gen_random_uuid(),
  kunci text unique,
  tipe text not null,
  siswa_id uuid references public.jl2_siswa(id) on delete set null,
  guru_id uuid references public.jl2_guru(id) on delete set null,
  tujuan text,
  pesan text,
  status text not null default 'antri' check (status in ('antri','terkirim','gagal','tidak_jelas')),
  respon text,
  req_id bigint,
  created_at timestamptz not null default now()
);
create index jl2_notif_log_waktu_idx on public.jl2_notif_log (created_at desc);

-- ---------- aturan bentrok jadwal mingguan ----------
create or replace function public.jl2_trg_jadwal() returns trigger
language plpgsql set search_path = public as $$
declare g boolean; x record; a int; b int;
begin
  if not new.aktif then return new; end if;
  a := public.jl2_menit(new.jam); b := a + new.durasi;
  if b > 1440 then raise exception 'Jam + durasi melewati tengah malam'; end if;
  select bentrok_global into g from public.jl2_pengaturan where id = 1;
  g := coalesce(g, true);
  select j.jam as jam, j.durasi as durasi, si.nama as sn, gu.nama as gn into x
    from public.jl2_jadwal j
    join public.jl2_siswa si on si.id = j.siswa_id
    join public.jl2_guru gu on gu.id = j.guru_id
   where j.aktif and j.id <> new.id and j.hari = new.hari
     and public.jl2_menit(j.jam) < b and a < public.jl2_menit(j.jam) + j.durasi
     and (g or j.siswa_id = new.siswa_id or j.guru_id = new.guru_id)
   limit 1;
  if found then
    raise exception 'BENTROK: % (guru %) sudah les pukul %-% pada hari yang sama',
      x.sn, x.gn, to_char(x.jam, 'HH24:MI'), to_char(x.jam + make_interval(mins => x.durasi), 'HH24:MI');
  end if;
  return new;
end $$;
create trigger jl2_jadwal_bentrok before insert or update on public.jl2_jadwal
  for each row execute function public.jl2_trg_jadwal();

-- ---------- aturan bentrok sesi (pengganti / penambahan durasi) ----------
create or replace function public.jl2_trg_sesi() returns trigger
language plpgsql set search_path = public as $$
declare g boolean; x record; a int; b int; occ text[] := array['terjadwal','hadir','alpa'];
begin
  if not (new.status = any(occ)) then return new; end if;
  if tg_op = 'INSERT' and new.jenis = 'reguler' then return new; end if;
  if tg_op = 'UPDATE' and old.status = any(occ) and new.tanggal = old.tanggal
     and new.jam = old.jam and new.durasi = old.durasi and new.guru_id = old.guru_id then
    return new;
  end if;
  a := public.jl2_menit(new.jam); b := a + new.durasi;
  if b > 1440 then raise exception 'Jam + durasi melewati tengah malam'; end if;
  select bentrok_global into g from public.jl2_pengaturan where id = 1;
  g := coalesce(g, true);
  select s.jam as jam, s.durasi as durasi, si.nama as sn, gu.nama as gn into x
    from public.jl2_sesi s
    join public.jl2_siswa si on si.id = s.siswa_id
    join public.jl2_guru gu on gu.id = s.guru_id
   where s.id <> new.id and s.tanggal = new.tanggal and s.status = any(occ)
     and public.jl2_menit(s.jam) < b and a < public.jl2_menit(s.jam) + s.durasi
     and (g or s.siswa_id = new.siswa_id or s.guru_id = new.guru_id)
   limit 1;
  if found then
    raise exception 'BENTROK: % (guru %) sudah les pukul %-% pada %',
      x.sn, x.gn, to_char(x.jam, 'HH24:MI'), to_char(x.jam + make_interval(mins => x.durasi), 'HH24:MI'), new.tanggal;
  end if;
  return new;
end $$;
create trigger jl2_sesi_bentrok before insert or update on public.jl2_sesi
  for each row execute function public.jl2_trg_sesi();

-- siswa dinonaktifkan: sesi terjadwal setelah hari ini dihapus
create or replace function public.jl2_trg_siswa_nonaktif() returns trigger
language plpgsql set search_path = public as $$
begin
  if old.aktif and not new.aktif then
    delete from public.jl2_sesi
     where siswa_id = new.id and status = 'terjadwal' and tanggal > public.jl2_hari_ini();
  end if;
  return new;
end $$;
create trigger jl2_siswa_nonaktif after update of aktif on public.jl2_siswa
  for each row execute function public.jl2_trg_siswa_nonaktif();

-- ---------- keamanan: hanya pengguna yang sudah login ----------
do $$
declare t text;
begin
  foreach t in array array['jl2_pengaturan','jl2_siswa','jl2_guru','jl2_jadwal','jl2_sesi','jl2_penggantian','jl2_reminder'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy "akses_les2" on public.%I for all to authenticated using (public.jl2_ok()) with check (public.jl2_ok())', t);
  end loop;
end $$;

alter table public.jl2_notif_log enable row level security;
create policy "baca_les2" on public.jl2_notif_log for select to authenticated using (public.jl2_ok());

alter table public.jl2_rahasia enable row level security;   -- sengaja tanpa policy
revoke all on public.jl2_rahasia from anon, authenticated;
revoke all on public.jl2_notif_log from anon;

-- =====================================================================
-- JADWAL LES - bagian 2: fungsi (dipanggil aplikasi lewat RPC)
-- =====================================================================

-- ---------- format teks ----------
create or replace function public.jl2_fmt_durasi(m int) returns text
language sql immutable set search_path = '' as $$
  select case when m < 60 then m || ' menit'
              when m % 60 = 0 then (m / 60) || ' jam'
              else (m / 60) || ' jam ' || (m % 60) || ' menit' end $$;

create or replace function public.jl2_fmt_tanggal(d date) returns text
language sql immutable set search_path = '' as $$
  select extract(day from d)::int || ' ' ||
         (array['Januari','Februari','Maret','April','Mei','Juni','Juli','Agustus','September','Oktober','November','Desember'])[extract(month from d)::int]
         || ' ' || extract(year from d)::int $$;

create or replace function public.jl2_nama_hari(d date) returns text
language sql immutable set search_path = '' as $$
  select (array['Senin','Selasa','Rabu','Kamis','Jumat','Sabtu','Minggu'])[extract(isodow from d)::int] $$;

create or replace function public.jl2_isi(tpl text, kv jsonb) returns text
language plpgsql immutable set search_path = '' as $$
declare k text; v text; h text := coalesce(tpl, '');
begin
  for k, v in select key, value from pg_catalog.jsonb_each_text(kv) loop
    h := replace(h, '{' || k || '}', coalesce(v, ''));
  end loop;
  return h;
end $$;

-- nomor WA -> 62xxxxxxxxxx (null jika tidak valid)
create or replace function public.jl2_no_wa(p text) returns text
language sql immutable set search_path = '' as $$
  select case when length(n) between 10 and 15 then n else null end
  from (
    select case when d = '' then ''
                when left(d, 1) = '0' then '62' || substr(d, 2)
                when left(d, 2) = '62' then d
                when left(d, 1) = '8' then '62' || d
                else d end as n
    from (select regexp_replace(coalesce(p, ''), '\D', '', 'g') as d) x
  ) y $$;

-- ---------- membuat sesi dari jadwal mingguan ----------
create or replace function public.jl2_generate_sesi(p_dari date, p_sampai date) returns int
language plpgsql set search_path = public as $$
declare n int;
begin
  if p_sampai < p_dari then return 0; end if;
  if p_sampai - p_dari > 400 then raise exception 'Rentang tanggal terlalu panjang (maksimal 400 hari)'; end if;
  insert into public.jl2_sesi (jadwal_id, siswa_id, guru_id, tanggal, jam, durasi, durasi_dasar, jenis, status)
  select j.id, j.siswa_id, j.guru_id, d::date, j.jam, j.durasi, j.durasi, 'reguler', 'terjadwal'
    from public.jl2_jadwal j
    join public.jl2_siswa s on s.id = j.siswa_id and s.aktif
   cross join lateral generate_series(p_dari::timestamp, p_sampai::timestamp, interval '1 day') d
   where j.aktif and extract(isodow from d)::int = j.hari and d::date >= j.mulai
  on conflict (jadwal_id, tanggal) where jenis = 'reguler' and jadwal_id is not null do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

-- ---------- mengakhiri jadwal (berlaku mulai p_mulai) ----------
create or replace function public.jl2_akhiri_jadwal(p_id uuid, p_mulai date) returns int
language plpgsql set search_path = public as $$
declare n int;
begin
  update public.jl2_jadwal set aktif = false where id = p_id;
  delete from public.jl2_sesi
   where jadwal_id = p_id and jenis = 'reguler' and status = 'terjadwal' and tanggal >= p_mulai;
  get diagnostics n = row_count;
  return n;
end $$;

-- ---------- ganti jadwal ----------
-- p_bagian: [{"tanggal":"2026-12-02","menit":30,"jam":"15:00"}, ...]
-- Jika siswa sudah punya sesi di tanggal itu, durasi sesi tsb ditambah (2x sesi dst).
-- Jika belum, dibuat sesi pengganti baru. Jumlah menit harus sama dengan durasi sesi asal.
create or replace function public.jl2_ganti_jadwal(p_asal uuid, p_bagian jsonb, p_catatan text default null)
returns jsonb language plpgsql set search_path = public as $$
declare
  a public.jl2_sesi%rowtype;
  t public.jl2_sesi%rowtype;
  b jsonb; tgl date; mnt int; jm time; total int := 0; posisi text; baru uuid;
  hasil jsonb := '[]'::jsonb;
begin
  select * into a from public.jl2_sesi where id = p_asal for update;
  if not found then raise exception 'Sesi tidak ditemukan'; end if;
  if a.status not in ('terjadwal','izin','sakit','alpa') then
    raise exception 'Sesi berstatus % tidak bisa diganti', a.status;
  end if;
  if p_bagian is null or jsonb_typeof(p_bagian) <> 'array' or jsonb_array_length(p_bagian) = 0 then
    raise exception 'Isi minimal satu bagian pengganti';
  end if;
  for b in select value from jsonb_array_elements(p_bagian) loop
    total := total + coalesce((b->>'menit')::int, 0);
  end loop;
  if total <> a.durasi then
    raise exception 'Total pengganti % menit, harus sama dengan durasi sesi % menit', total, a.durasi;
  end if;

  update public.jl2_sesi set status = 'diganti', catatan = coalesce(nullif(p_catatan, ''), catatan) where id = a.id;

  for b in select value from jsonb_array_elements(p_bagian) loop
    tgl := (b->>'tanggal')::date;
    mnt := (b->>'menit')::int;
    jm := coalesce(nullif(b->>'jam', '')::time, a.jam);
    if mnt < 5 then raise exception 'Durasi tiap bagian minimal 5 menit'; end if;
    if tgl = a.tanggal then
      raise exception 'Tanggal pengganti tidak boleh sama dengan tanggal sesi asal (%)', a.tanggal;
    end if;
    perform public.jl2_generate_sesi(tgl, tgl);

    select * into t from public.jl2_sesi
     where siswa_id = a.siswa_id and tanggal = tgl and status = 'terjadwal'
     order by jam limit 1;
    if found then
      begin
        update public.jl2_sesi set durasi = durasi + mnt where id = t.id;
        posisi := 'akhir';
      exception when raise_exception then
        if public.jl2_menit(t.jam) < mnt then
          raise exception 'Tidak bisa menambah % menit pada %: bentrok setelah sesi dan tidak muat sebelum sesi', mnt, tgl;
        end if;
        begin
          update public.jl2_sesi set jam = t.jam - make_interval(mins => mnt), durasi = durasi + mnt where id = t.id;
          posisi := 'awal';
        exception when raise_exception then
          raise exception 'Tidak bisa menambah % menit pada %: bentrok di awal maupun akhir sesi', mnt, tgl;
        end;
      end;
      insert into public.jl2_penggantian (asal_sesi_id, ke_sesi_id, mode, posisi, menit)
      values (a.id, t.id, 'tambah', posisi, mnt);
      hasil := hasil || jsonb_build_object('tanggal', tgl, 'menit', mnt, 'mode', 'tambah', 'posisi', posisi, 'sesi_id', t.id);
    else
      insert into public.jl2_sesi (jadwal_id, siswa_id, guru_id, tanggal, jam, durasi, durasi_dasar, jenis, status, asal_sesi_id)
      values (null, a.siswa_id, a.guru_id, tgl, jm, mnt, a.durasi_dasar, 'pengganti', 'terjadwal', a.id)
      returning id into baru;
      insert into public.jl2_penggantian (asal_sesi_id, ke_sesi_id, mode, posisi, menit)
      values (a.id, baru, 'baru', null, mnt);
      hasil := hasil || jsonb_build_object('tanggal', tgl, 'menit', mnt, 'mode', 'baru', 'jam', to_char(jm, 'HH24:MI'), 'sesi_id', baru);
    end if;
  end loop;
  return jsonb_build_object('ok', true, 'bagian', hasil);
end $$;

-- ---------- batalkan penggantian ----------
create or replace function public.jl2_batal_ganti(p_asal uuid) returns jsonb
language plpgsql set search_path = public as $$
declare a public.jl2_sesi%rowtype; k public.jl2_sesi%rowtype; l record;
begin
  select * into a from public.jl2_sesi where id = p_asal for update;
  if not found or a.status <> 'diganti' then
    raise exception 'Sesi ini bukan sesi yang sudah diganti';
  end if;
  for l in select * from public.jl2_penggantian where asal_sesi_id = p_asal order by created_at loop
    select * into k from public.jl2_sesi where id = l.ke_sesi_id for update;
    if not found then continue; end if;
    if k.status <> 'terjadwal' then
      raise exception 'Sesi pengganti tanggal % sudah berstatus %, tidak bisa dibatalkan', k.tanggal, k.status;
    end if;
    if l.mode = 'baru' and k.durasi <= l.menit then
      delete from public.jl2_sesi where id = k.id;
    else
      update public.jl2_sesi
         set durasi = durasi - l.menit,
             jam = case when l.mode = 'tambah' and l.posisi = 'awal' then jam + make_interval(mins => l.menit) else jam end
       where id = k.id;
    end if;
  end loop;
  delete from public.jl2_penggantian where asal_sesi_id = p_asal;
  update public.jl2_sesi set status = 'terjadwal' where id = p_asal;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- token WA (disimpan di tabel rahasia, tidak bisa dibaca aplikasi) ----------
create or replace function public.jl2_set_wa_token(p_token text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.jl2_ok() then raise exception 'Akses ditolak'; end if;
  if coalesce(btrim(p_token), '') = '' then
    delete from public.jl2_rahasia where kunci = 'wa_token';
  else
    insert into public.jl2_rahasia (kunci, nilai) values ('wa_token', btrim(p_token))
    on conflict (kunci) do update set nilai = excluded.nilai;
  end if;
end $$;

create or replace function public.jl2_wa_token_ada() returns boolean
language sql security definer stable set search_path = public as $$
  select public.jl2_ok() and exists (select 1 from public.jl2_rahasia where kunci = 'wa_token' and nilai <> '') $$;

-- ---------- kirim WA lewat gateway (Fonnte) ----------
create or replace function public.jl2_wa_internal(
  p_tujuan text, p_pesan text, p_tipe text, p_siswa uuid, p_guru uuid, p_kunci text
) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare tok text; no text; lid uuid; rid bigint;
begin
  select nilai into tok from public.jl2_rahasia where kunci = 'wa_token';
  if coalesce(tok, '') = '' then
    return jsonb_build_object('ok', false, 'error', 'Token WhatsApp belum diisi di Pengaturan');
  end if;
  no := public.jl2_no_wa(p_tujuan);
  if no is null then
    return jsonb_build_object('ok', false, 'error', 'Nomor WhatsApp tidak valid');
  end if;
  if coalesce(btrim(p_pesan), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'Pesan kosong');
  end if;
  insert into public.jl2_notif_log (kunci, tipe, siswa_id, guru_id, tujuan, pesan, status)
  values (p_kunci, p_tipe, p_siswa, p_guru, no, p_pesan, 'antri')
  on conflict (kunci) do nothing
  returning id into lid;
  if lid is null then
    return jsonb_build_object('ok', true, 'duplikat', true);
  end if;
  rid := net.http_post(
    url := 'https://api.fonnte.com/send',
    body := jsonb_build_object('target', no, 'message', p_pesan, 'countryCode', '62'),
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', tok),
    timeout_milliseconds := 15000
  );
  update public.jl2_notif_log set req_id = rid where id = lid;
  return jsonb_build_object('ok', true, 'id', lid);
end $$;

create or replace function public.jl2_kirim_wa(
  p_tujuan text, p_pesan text, p_tipe text default 'manual', p_siswa uuid default null, p_guru uuid default null
) returns jsonb language sql security definer set search_path = public as $$
  select case when public.jl2_ok() then public.jl2_wa_internal(p_tujuan, p_pesan, coalesce(p_tipe, 'manual'), p_siswa, p_guru, null) else jsonb_build_object('ok', false, 'error', 'Akses ditolak') end $$;

-- ---------- sinkron status kirim (membaca balasan gateway) ----------
create or replace function public.jl2_sinkron_log() returns void
language plpgsql security definer set search_path = public as $$
declare r record; j jsonb; st text;
begin
  for r in
    select l.id, h.content, h.error_msg, h.timed_out
      from public.jl2_notif_log l
      join net._http_response h on h.id = l.req_id
     where l.status = 'antri'
  loop
    begin
      j := r.content::jsonb;
    exception when others then
      j := null;
    end;
    if r.timed_out or r.error_msg is not null then st := 'gagal';
    elsif j is not null and (j->>'status') = 'true' then st := 'terkirim';
    else st := 'gagal';
    end if;
    update public.jl2_notif_log
       set status = st,
           respon = left(coalesce(j->>'reason', j->>'detail', r.error_msg, r.content, ''), 300)
     where id = r.id;
  end loop;
  update public.jl2_notif_log set status = 'tidak_jelas'
   where status = 'antri' and created_at < now() - interval '3 hours';
end $$;

-- ---------- hak akses fungsi ----------
revoke all on function public.jl2_generate_sesi(date, date) from public, anon;
revoke all on function public.jl2_akhiri_jadwal(uuid, date) from public, anon;
revoke all on function public.jl2_ganti_jadwal(uuid, jsonb, text) from public, anon;
revoke all on function public.jl2_batal_ganti(uuid) from public, anon;
revoke all on function public.jl2_set_wa_token(text) from public, anon;
revoke all on function public.jl2_wa_token_ada() from public, anon;
revoke all on function public.jl2_kirim_wa(text, text, text, uuid, uuid) from public, anon;
revoke all on function public.jl2_wa_internal(text, text, text, uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.jl2_sinkron_log() from public, anon, authenticated;
grant execute on function public.jl2_generate_sesi(date, date) to authenticated;
grant execute on function public.jl2_akhiri_jadwal(uuid, date) to authenticated;
grant execute on function public.jl2_ganti_jadwal(uuid, jsonb, text) to authenticated;
grant execute on function public.jl2_batal_ganti(uuid) to authenticated;
grant execute on function public.jl2_set_wa_token(text) to authenticated;
grant execute on function public.jl2_wa_token_ada() to authenticated;
grant execute on function public.jl2_kirim_wa(text, text, text, uuid, uuid) to authenticated;

-- =====================================================================
-- JADWAL LES - bagian 3: pengingat WA otomatis (dijalankan pg_cron tiap menit)
-- Hanya bekerja bila: Pengaturan > "WA otomatis" aktif DAN token Fonnte sudah diisi.
-- =====================================================================
create or replace function public.jl2_kirim_pengingat() returns void
language plpgsql security definer set search_path = public, extensions as $$
declare
  c public.jl2_pengaturan%rowtype;
  sekarang timestamp := (now() at time zone 'Asia/Jakarta');
  r record; kv jsonb;
begin
  perform public.jl2_sinkron_log();
  select * into c from public.jl2_pengaturan where id = 1;
  if not found or not c.wa_otomatis then return; end if;
  if not exists (select 1 from public.jl2_rahasia where kunci = 'wa_token' and nilai <> '') then return; end if;

  perform public.jl2_generate_sesi(sekarang::date, sekarang::date + 1);

  -- A) pengingat les: N menit sebelum jam mulai, ke WA siswa dan WA guru pengajar
  for r in
    select s.id, s.tanggal, s.jam, s.durasi, s.siswa_id, s.guru_id, s.rem_siswa_at, s.rem_guru_at,
           si.nama as sn, si.wa_siswa, g.nama as gn, g.wa as wa_guru
      from public.jl2_sesi s
      join public.jl2_siswa si on si.id = s.siswa_id
      join public.jl2_guru g on g.id = s.guru_id
     where s.status = 'terjadwal' and si.aktif
       and s.tanggal between sekarang::date and sekarang::date + 1
       and (s.tanggal + s.jam) > sekarang
       and (s.tanggal + s.jam) <= sekarang + make_interval(mins => c.pengingat_menit)
       and (s.rem_siswa_at is null or s.rem_guru_at is null)
  loop
    kv := jsonb_build_object(
      'siswa', r.sn, 'guru', r.gn, 'hari', public.jl2_nama_hari(r.tanggal),
      'tanggal', public.jl2_fmt_tanggal(r.tanggal), 'jam', to_char(r.jam, 'HH24:MI'),
      'durasi', public.jl2_fmt_durasi(r.durasi), 'lembaga', c.nama_lembaga);
    if r.rem_siswa_at is null then
      update public.jl2_sesi set rem_siswa_at = now() where id = r.id;
      if public.jl2_no_wa(r.wa_siswa) is not null then
        perform public.jl2_wa_internal(r.wa_siswa, public.jl2_isi(c.tpl_les_siswa, kv),
                                      'les_siswa', r.siswa_id, r.guru_id, 'les:' || r.id || ':siswa');
      end if;
    end if;
    if r.rem_guru_at is null then
      update public.jl2_sesi set rem_guru_at = now() where id = r.id;
      if public.jl2_no_wa(r.wa_guru) is not null then
        perform public.jl2_wa_internal(r.wa_guru, public.jl2_isi(c.tpl_les_guru, kv),
                                      'les_guru', r.siswa_id, r.guru_id, 'les:' || r.id || ':guru');
      end if;
    end if;
  end loop;

  -- B) reminder ulangan / PR / tugas: H-n pada jam yang ditentukan
  for r in
    select rm.id, rm.siswa_id, rm.jenis, rm.tanggal, rm.keterangan,
           si.nama as sn, si.wa_siswa, si.wa_ortu
      from public.jl2_reminder rm
      join public.jl2_siswa si on si.id = rm.siswa_id
     where not rm.selesai and rm.notif_at is null and si.aktif
       and rm.tanggal >= sekarang::date
       and (rm.tanggal - sekarang::date) <= c.reminder_hari_sebelum
       and ((rm.tanggal - sekarang::date) < c.reminder_hari_sebelum
            or extract(hour from sekarang) >= c.reminder_jam)
  loop
    kv := jsonb_build_object(
      'siswa', r.sn, 'jenis', r.jenis, 'hari', public.jl2_nama_hari(r.tanggal),
      'tanggal', public.jl2_fmt_tanggal(r.tanggal), 'ket', coalesce(nullif(r.keterangan, ''), '-'),
      'lembaga', c.nama_lembaga);
    update public.jl2_reminder set notif_at = now() where id = r.id;
    if public.jl2_no_wa(r.wa_siswa) is not null then
      perform public.jl2_wa_internal(r.wa_siswa, public.jl2_isi(c.tpl_reminder, kv),
                                    'reminder', r.siswa_id, null, 'rem:' || r.id || ':siswa');
    end if;
    if c.reminder_ke_ortu and public.jl2_no_wa(r.wa_ortu) is not null then
      perform public.jl2_wa_internal(r.wa_ortu,
                                    'Info untuk orang tua/wali. ' || public.jl2_isi(c.tpl_reminder, kv),
                                    'reminder', r.siswa_id, null, 'rem:' || r.id || ':ortu');
    end if;
  end loop;
end $$;

revoke all on function public.jl2_kirim_pengingat() from public, anon, authenticated;

-- jadwalkan tiap menit (aman dijalankan ulang)
select cron.unschedule(jobid) from cron.job where jobname = 'jl2-pengingat';
select cron.schedule('jl2-pengingat', '* * * * *', 'select public.jl2_kirim_pengingat()');

-- =====================================================================
-- JADWAL LES - bagian 4: ubah jadwal (atomik) dan penjaga riwayat sesi
-- =====================================================================

-- sesi dibuat dari jadwal aktif. Jangan membuat sesi ganda untuk tanggal yang sudah
-- punya catatan (izin, diganti, batal) dari jadwal lama di hari yang sama.
create or replace function public.jl2_generate_sesi(p_dari date, p_sampai date) returns int
language plpgsql set search_path = public as $$
declare n int;
begin
  if p_sampai < p_dari then return 0; end if;
  if p_sampai - p_dari > 400 then raise exception 'Rentang tanggal terlalu panjang (maksimal 400 hari)'; end if;
  insert into public.jl2_sesi (jadwal_id, siswa_id, guru_id, tanggal, jam, durasi, durasi_dasar, jenis, status)
  select j.id, j.siswa_id, j.guru_id, d::date, j.jam, j.durasi, j.durasi, 'reguler', 'terjadwal'
    from public.jl2_jadwal j
    join public.jl2_siswa s on s.id = j.siswa_id and s.aktif
   cross join lateral generate_series(p_dari::timestamp, p_sampai::timestamp, interval '1 day') d
   where j.aktif and extract(isodow from d)::int = j.hari and d::date >= j.mulai
     and not exists (
       select 1 from public.jl2_sesi o
         join public.jl2_jadwal oj on oj.id = o.jadwal_id
        where o.siswa_id = j.siswa_id and o.tanggal = d::date and o.jenis = 'reguler'
          and not oj.aktif and oj.hari = j.hari and o.status <> 'terjadwal')
  on conflict (jadwal_id, tanggal) where jenis = 'reguler' and jadwal_id is not null do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

-- mengakhiri jadwal mulai p_mulai. Sesi yang sudah lewat dicatat dulu agar riwayat dan laporan tidak hilang.
create or replace function public.jl2_akhiri_jadwal(p_id uuid, p_mulai date) returns int
language plpgsql set search_path = public as $$
declare n int; j public.jl2_jadwal%rowtype; dari date;
begin
  select * into j from public.jl2_jadwal where id = p_id;
  if not found then return 0; end if;
  dari := greatest(j.mulai, public.jl2_hari_ini() - 92);
  if j.aktif and p_mulai - 1 >= dari then
    perform public.jl2_generate_sesi(dari, p_mulai - 1);
  end if;
  update public.jl2_jadwal set aktif = false where id = p_id;
  delete from public.jl2_sesi
   where jadwal_id = p_id and jenis = 'reguler' and status = 'terjadwal' and tanggal >= p_mulai;
  get diagnostics n = row_count;
  return n;
end $$;

-- ubah satu jadwal mingguan: yang lama berakhir, yang baru berlaku mulai p_mulai (minimal besok)
create or replace function public.jl2_ubah_jadwal(
  p_id uuid, p_guru uuid, p_hari int, p_jam time, p_durasi int, p_mulai date
) returns uuid language plpgsql set search_path = public as $$
declare o public.jl2_jadwal%rowtype; nid uuid; mulai date := greatest(p_mulai, public.jl2_hari_ini() + 1);
begin
  select * into o from public.jl2_jadwal where id = p_id and aktif for update;
  if not found then raise exception 'Jadwal tidak ditemukan atau sudah tidak aktif'; end if;
  perform public.jl2_akhiri_jadwal(p_id, mulai);
  insert into public.jl2_jadwal (siswa_id, guru_id, hari, jam, durasi, mulai)
  values (o.siswa_id, p_guru, p_hari, p_jam, p_durasi, mulai)
  returning id into nid;
  return nid;
end $$;

-- siswa dinonaktifkan: catat dulu sesi yang sudah lewat, lalu hapus sesi terjadwal setelah hari ini
create or replace function public.jl2_trg_siswa_nonaktif() returns trigger
language plpgsql set search_path = public as $$
begin
  if old.aktif and not new.aktif then
    perform public.jl2_generate_sesi(public.jl2_hari_ini() - 92, public.jl2_hari_ini());
    delete from public.jl2_sesi
     where siswa_id = new.id and status = 'terjadwal' and tanggal > public.jl2_hari_ini();
  end if;
  return new;
end $$;
drop trigger if exists jl2_siswa_nonaktif on public.jl2_siswa;
create trigger jl2_siswa_nonaktif before update of aktif on public.jl2_siswa
  for each row execute function public.jl2_trg_siswa_nonaktif();

revoke all on function public.jl2_ubah_jadwal(uuid, uuid, int, time, int, date) from public, anon;
grant execute on function public.jl2_ubah_jadwal(uuid, uuid, int, time, int, date) to authenticated;


-- hak akses tabel untuk akun login (dibatasi lagi oleh RLS jl2_ok)
grant usage on schema public to authenticated;
grant select, insert, update, delete on public.jl2_siswa, public.jl2_guru, public.jl2_jadwal, public.jl2_sesi, public.jl2_penggantian, public.jl2_reminder, public.jl2_pengaturan to authenticated;
grant select on public.jl2_notif_log to authenticated;
revoke all on public.jl2_rahasia from anon, authenticated;
revoke all on public.jl2_siswa, public.jl2_guru, public.jl2_jadwal, public.jl2_sesi, public.jl2_penggantian, public.jl2_reminder, public.jl2_pengaturan, public.jl2_notif_log from anon;
