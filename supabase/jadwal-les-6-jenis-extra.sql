-- Jenis sesi baru: extra (jam les di luar jadwal mingguan). Berlaku untuk jl_ dan jl2_.
alter table public.jl_sesi drop constraint jl_sesi_jenis_check;
alter table public.jl_sesi add constraint jl_sesi_jenis_check check (jenis in ('reguler','pengganti','extra'));
alter table public.jl2_sesi drop constraint jl2_sesi_jenis_check;
alter table public.jl2_sesi add constraint jl2_sesi_jenis_check check (jenis in ('reguler','pengganti','extra'));
