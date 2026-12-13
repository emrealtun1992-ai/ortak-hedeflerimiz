-- Haftalık rapor günü ve saati kişiye özel. notif_minute.sql'den sonra. Hiçbir şey silinmez.
alter table public.push_subs add column if not exists week_day int not null default 6 check (week_day between 0 and 6);
alter table public.push_subs add column if not exists week_hour int check (week_hour between 0 and 23);
alter table public.push_subs add column if not exists week_minute int check (week_minute between 0 and 59);
alter table public.push_subs add column if not exists last_week_sent date;
