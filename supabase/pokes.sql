-- 👋 Dürtme: aynı gruptaki bir üyeye kısa bir hatırlatma/tebrik gönderme.
-- Kayıt uygulamada görünür (açılınca kart), bildirimi açık olana ayrıca push gider (send-reports, body.poke).
-- Sınır: bir kişi aynı kişiyi günde en çok 3 kez dürtebilir (İstanbul günü).
create table if not exists public.pokes (
  id bigint generated always as identity primary key,
  group_id uuid not null references public.groups(id) on delete cascade,
  from_user uuid not null references auth.users(id) on delete cascade,
  to_user uuid not null references auth.users(id) on delete cascade,
  msg smallint not null default 0,
  created_at timestamptz not null default now(),
  seen_at timestamptz,
  pushed boolean not null default false
);
alter table public.pokes enable row level security; -- politika yok: yalnızca aşağıdaki fonksiyonlarla erişilir
revoke all on public.pokes from anon, authenticated;
create index if not exists pokes_to_unseen on public.pokes(to_user) where seen_at is null;
create index if not exists pokes_pair on public.pokes(from_user, to_user, created_at);

-- Grubun diğer üyeleri: bildirimi açık mı, bugün kaç dürtme hakkım kaldı
create or replace function public.poke_info(g uuid)
returns table (slot text, has_push boolean, left_today int)
language sql stable security definer set search_path = public as $$
  select m.slot,
         exists (select 1 from public.push_subs s where s.user_id = m.user_id),
         greatest(0, 3 - (select count(*) from public.pokes p
                           where p.from_user = auth.uid() and p.to_user = m.user_id
                             and (p.created_at at time zone 'Europe/Istanbul')::date = (now() at time zone 'Europe/Istanbul')::date))::int
    from public.members m
   where m.group_id = g and m.user_id <> auth.uid() and public.is_member(g);
$$;

create or replace function public.send_poke(g uuid, target text, m int default 0)
returns json language plpgsql security definer set search_path = public as $$
declare tu uuid; n int; pid bigint; hp boolean;
begin
  if auth.uid() is null or not public.is_member(g) then raise exception 'yetki yok'; end if;
  select user_id into tu from public.members where group_id = g and slot = target;
  if tu is null then raise exception 'uye yok'; end if;
  if tu = auth.uid() then raise exception 'kendini durtemezsin'; end if;
  select count(*) into n from public.pokes
   where from_user = auth.uid() and to_user = tu
     and (created_at at time zone 'Europe/Istanbul')::date = (now() at time zone 'Europe/Istanbul')::date;
  if n >= 3 then raise exception 'gunluk sinir'; end if;
  insert into public.pokes(group_id, from_user, to_user, msg)
  values (g, auth.uid(), tu, least(greatest(coalesce(m, 0), 0), 9)) returning id into pid;
  hp := exists (select 1 from public.push_subs where user_id = tu);
  return json_build_object('id', pid, 'has_push', hp, 'left', 2 - n);
end $$;

-- Bana gelen, henüz görmediğim dürtmeler (gönderenin adıyla)
create or replace function public.my_pokes()
returns table (id bigint, group_id uuid, from_name text, msg smallint, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select p.id, p.group_id,
         coalesce(nullif(i.data ->> fm.slot, ''), 'Bir arkadaşın'),
         p.msg, p.created_at
    from public.pokes p
    left join public.members fm on fm.group_id = p.group_id and fm.user_id = p.from_user
    left join public.items i on i.group_id = p.group_id and i.col = 'settings' and i.id = 'people'
   where p.to_user = auth.uid() and p.seen_at is null
     and p.created_at > now() - interval '7 days'
   order by p.created_at desc
   limit 20;
$$;

create or replace function public.pokes_seen(ids bigint[])
returns void language sql security definer set search_path = public as $$
  update public.pokes set seen_at = now() where to_user = auth.uid() and id = any(ids) and seen_at is null;
$$;

revoke all on function public.poke_info(uuid), public.send_poke(uuid, text, int), public.my_pokes(), public.pokes_seen(bigint[]) from public, anon;
grant execute on function public.poke_info(uuid), public.send_poke(uuid, text, int), public.my_pokes(), public.pokes_seen(bigint[]) to authenticated;
