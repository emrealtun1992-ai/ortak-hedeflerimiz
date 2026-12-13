-- Bildirimler (günlük ve haftalık rapor). schema.sql'den sonra çalıştırın.
-- Gerekenler: pg_cron ve pg_net eklentileri, "send-reports" Edge Function'ı.

create extension if not exists pg_cron;
create extension if not exists pg_net;

-- Sunucu sırları: yalnızca service role okur (RLS açık, politika yok).
create table if not exists public.app_secrets (
  name text primary key,
  value text not null
);
alter table public.app_secrets enable row level security;
insert into public.app_secrets(name, value) values ('cron', encode(gen_random_bytes(24), 'hex'))
  on conflict (name) do nothing;

-- Telefonların bildirim abonelikleri.
create table if not exists public.push_subs (
  endpoint text primary key,
  group_id uuid not null references public.groups(id) on delete cascade,
  sub jsonb not null,
  person text not null default '',
  hour int not null default 21 check (hour between 0 and 23),
  daily boolean not null default true,
  weekly boolean not null default true,
  tz text not null default 'Europe/Istanbul',
  last_sent date,
  created_at timestamptz not null default now()
);
alter table public.push_subs enable row level security;
drop policy if exists "uye abonelik okur" on public.push_subs;
create policy "uye abonelik okur" on public.push_subs for select using (public.is_member(group_id));
drop policy if exists "uye abonelik ekler" on public.push_subs;
create policy "uye abonelik ekler" on public.push_subs for insert with check (public.is_member(group_id));
drop policy if exists "uye abonelik gunceller" on public.push_subs;
create policy "uye abonelik gunceller" on public.push_subs for update using (public.is_member(group_id)) with check (public.is_member(group_id));
drop policy if exists "uye abonelik siler" on public.push_subs;
create policy "uye abonelik siler" on public.push_subs for delete using (public.is_member(group_id));

-- Uygulamanın bildirim için ihtiyaç duyduğu herkese açık anahtar.
create or replace function public.vapid_public_key() returns text
language sql stable security definer set search_path = public as $$
  select value from public.app_secrets where name = 'vapid_public';
$$;
grant execute on function public.vapid_public_key() to anon, authenticated;

-- Her saat başı raporu gönderen görev (Edge Function'ı çağırır).
-- PROJE_URL kısmını kendi proje adresinizle değiştirin.
select cron.unschedule('send-reports') where exists (select 1 from cron.job where jobname = 'send-reports');
select cron.schedule('send-reports', '*/5 * * * *', $$
  select net.http_post(
    url := 'PROJE_URL/functions/v1/send-reports',
    headers := jsonb_build_object('Content-Type', 'application/json',
      'x-cron-secret', (select value from public.app_secrets where name = 'cron')),
    body := '{}'::jsonb,
    timeout_milliseconds := 30000
  );
$$);
