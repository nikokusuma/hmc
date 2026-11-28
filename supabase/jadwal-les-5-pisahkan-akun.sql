-- Pisahkan akun: akun Jadwal Les 2 (app_metadata.app = 'les2') tidak boleh menyentuh data lama.
-- Policy RESTRICTIVE hanya menambah syarat; policy lama tidak diubah.
do $$ declare t text; begin
  foreach t in array array['jl_pengaturan','jl_siswa','jl_guru','jl_jadwal','jl_sesi','jl_penggantian','jl_reminder','jl_notif_log','les_data','kv'] loop
    execute format('create policy "bukan_les2" on public.%I as restrictive for all to authenticated using (not public.jl2_ok()) with check (not public.jl2_ok())', t);
  end loop;
end $$;

create or replace function public.jl_set_wa_token(p_token text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.jl2_ok() then raise exception 'Akses ditolak'; end if;
  if coalesce(btrim(p_token), '') = '' then
    delete from public.jl_rahasia where kunci = 'wa_token';
  else
    insert into public.jl_rahasia (kunci, nilai) values ('wa_token', btrim(p_token))
    on conflict (kunci) do update set nilai = excluded.nilai;
  end if;
end $$;

create or replace function public.jl_wa_token_ada() returns boolean
language sql security definer stable set search_path = public as $$
  select not public.jl2_ok() and exists (select 1 from public.jl_rahasia where kunci = 'wa_token' and nilai <> '') $$;

create or replace function public.jl_kirim_wa(
  p_tujuan text, p_pesan text, p_tipe text default 'manual', p_siswa uuid default null, p_guru uuid default null
) returns jsonb language sql security definer set search_path = public as $$
  select case when not public.jl2_ok() then public.jl_wa_internal(p_tujuan, p_pesan, coalesce(p_tipe, 'manual'), p_siswa, p_guru, null) else jsonb_build_object('ok', false, 'error', 'Akses ditolak') end $$;
