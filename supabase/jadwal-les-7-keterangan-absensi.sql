-- Keterangan absensi per sesi (boleh kosong). Berlaku untuk jl_ dan jl2_.
alter table public.jl_sesi add column if not exists keterangan text check (char_length(keterangan) <= 200);
alter table public.jl2_sesi add column if not exists keterangan text check (char_length(keterangan) <= 200);
