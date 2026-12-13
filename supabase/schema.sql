-- Ortak hedeflerimiz: Supabase veritabanı kurulumu.
-- Supabase panelinde SQL Editor > New query içine yapıştırıp "Run" deyin.
-- Ayrıca: Authentication > Sign In / Providers > "Allow anonymous sign-ins" açık olmalı.

create extension if not exists pgcrypto;

create table if not exists public.groups (
  id uuid primary key default gen_random_uuid(),
  code text unique not null,
  created_at timestamptz not null default now()
);

create table if not exists public.members (
  group_id uuid not null references public.groups(id) on delete cascade,
  user_id uuid not null default auth.uid(),
  joined_at timestamptz not null default now(),
  primary key (group_id, user_id)
);

create table if not exists public.items (
  group_id uuid not null references public.groups(id) on delete cascade,
  col text not null check (char_length(col) <= 40),
  id text not null check (char_length(id) <= 80),
  data jsonb not null check (pg_column_size(data) < 65536),
  updated_at timestamptz not null default now(),
  primary key (group_id, col, id)
);

alter table public.groups  enable row level security;
alter table public.members enable row level security;
alter table public.items   enable row level security;

create or replace function public.is_member(g uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members where group_id = g and user_id = auth.uid());
$$;

drop policy if exists "uye gruplari gorur" on public.groups;
create policy "uye gruplari gorur" on public.groups for select using (public.is_member(id));

drop policy if exists "uye uyeleri gorur" on public.members;
create policy "uye uyeleri gorur" on public.members for select using (public.is_member(group_id));

drop policy if exists "uye verileri okur" on public.items;
create policy "uye verileri okur" on public.items for select using (public.is_member(group_id));
drop policy if exists "uye veri ekler" on public.items;
create policy "uye veri ekler" on public.items for insert with check (public.is_member(group_id));
drop policy if exists "uye veri gunceller" on public.items;
create policy "uye veri gunceller" on public.items for update using (public.is_member(group_id)) with check (public.is_member(group_id));
drop policy if exists "uye veri siler" on public.items;
create policy "uye veri siler" on public.items for delete using (public.is_member(group_id));

-- Yeni grup: 8 haneli aile kodu üretir, kuran kişiyi üye yapar.
create or replace function public.create_group() returns table (id uuid, code text)
language plpgsql security definer set search_path = public, extensions as $$
declare
  alphabet text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  c text; g uuid; i int;
begin
  if auth.uid() is null then raise exception 'giris gerekli'; end if;
  loop
    c := '';
    for i in 1..8 loop
      c := c || substr(alphabet, 1 + (get_byte(gen_random_bytes(1), 0) % 32), 1);
    end loop;
    begin
      insert into public.groups(code) values (c) returning groups.id into g;
      exit;
    exception when unique_violation then
    end;
  end loop;
  insert into public.members(group_id, user_id) values (g, auth.uid());
  return query select g, c;
end $$;

-- Aile koduyla katılma.
create or replace function public.join_group(p_code text) returns uuid
language plpgsql security definer set search_path = public as $$
declare g uuid;
begin
  if auth.uid() is null then raise exception 'giris gerekli'; end if;
  select groups.id into g from public.groups where groups.code = upper(regexp_replace(p_code, '[^A-Za-z0-9]', '', 'g'));
  if g is null then raise exception 'kod bulunamadi'; end if;
  insert into public.members(group_id, user_id) values (g, auth.uid()) on conflict do nothing;
  return g;
end $$;

create or replace function public.leave_group(p_group uuid) returns void
language sql security definer set search_path = public as $$
  delete from public.members where group_id = p_group and user_id = auth.uid();
$$;

revoke all on function public.create_group() from public, anon;
revoke all on function public.join_group(text) from public, anon;
revoke all on function public.leave_group(uuid) from public, anon;
grant execute on function public.create_group() to authenticated;
grant execute on function public.join_group(text) to authenticated;
grant execute on function public.leave_group(uuid) to authenticated;

-- Anlık güncelleme (eşinizin işaretledikleri hemen görünsün).
alter table public.items replica identity full;
do $$ begin
  alter publication supabase_realtime add table public.items;
exception when duplicate_object then null; end $$;
