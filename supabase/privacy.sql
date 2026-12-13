-- Gizlilik ve üye yönetimi. schema.sql ve notifications.sql'den sonra çalıştırın.
-- * Her üyenin bir "slot"u vardır: grubu kuran 'a' (sahip), katılan 'b'. Grup en çok 2 kişiliktir (members8.sql ile 8'e çıkar).
-- * Kişisel kayıtlar (data.who = 'a' ya da 'b') yalnızca o kişiye görünür. Ortak kayıtlar herkese.
-- * Diğer kişinin yalnızca başarı oranları group_week_stats() ile görülür (görev adları değil).
-- * Sahip üye çıkarabilir ve aile kodunu yenileyebilir.

alter table public.members add column if not exists slot text;
alter table public.members add column if not exists role text not null default 'member';

-- Mevcut üyelere katılma sırasına göre slot ver.
with r as (
  select group_id, user_id, row_number() over (partition by group_id order by joined_at, user_id) as n
  from public.members
)
update public.members m
   set slot = case when r.n = 1 then 'a' when r.n = 2 then 'b' else 'x' || r.n end,
       role = case when r.n = 1 then 'owner' else 'member' end
  from r
 where m.group_id = r.group_id and m.user_id = r.user_id and m.slot is null;

create or replace function public.my_slot(g uuid) returns text
language sql stable security definer set search_path = public as $$
  select slot from public.members where group_id = g and user_id = auth.uid();
$$;
grant execute on function public.my_slot(uuid) to authenticated;

-- Kişisel kayıt sahibi: data.who 'a' ya da 'b' ise o kişi.
alter table public.items add column if not exists owner_slot text;
create or replace function public.items_set_owner() returns trigger
language plpgsql as $$
begin
  new.owner_slot := case when new.col in ('tasks','weekly','goals','books') and new.data->>'who' in ('a','b')
                         then new.data->>'who' else null end;
  return new;
end $$;
drop trigger if exists items_owner on public.items;
create trigger items_owner before insert or update on public.items
  for each row execute function public.items_set_owner();
update public.items set owner_slot = case when col in ('tasks','weekly','goals','books') and data->>'who' in ('a','b')
                                          then data->>'who' else null end;

create or replace function public.can_see(g uuid, owner text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members m where m.group_id = g and m.user_id = auth.uid()
                 and (owner is null or m.slot = owner));
$$;

drop policy if exists "uye verileri okur" on public.items;
create policy "uye verileri okur" on public.items for select using (public.can_see(group_id, owner_slot));
drop policy if exists "uye veri ekler" on public.items;
create policy "uye veri ekler" on public.items for insert with check (public.can_see(group_id, owner_slot));
drop policy if exists "uye veri gunceller" on public.items;
create policy "uye veri gunceller" on public.items for update using (public.can_see(group_id, owner_slot)) with check (public.can_see(group_id, owner_slot));
drop policy if exists "uye veri siler" on public.items;
create policy "uye veri siler" on public.items for delete using (public.can_see(group_id, owner_slot));

-- Grup kurma / katılma: slot ve rol ile. Grup en çok 2 kişi.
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
  insert into public.members(group_id, user_id, slot, role) values (g, auth.uid(), 'a', 'owner');
  return query select g, c;
end $$;

create or replace function public.join_group(p_code text) returns uuid
language plpgsql security definer set search_path = public as $$
declare g uuid; s text;
begin
  if auth.uid() is null then raise exception 'giris gerekli'; end if;
  select groups.id into g from public.groups where groups.code = upper(regexp_replace(p_code, '[^A-Za-z0-9]', '', 'g'));
  if g is null then raise exception 'kod bulunamadi'; end if;
  if exists (select 1 from public.members where group_id = g and user_id = auth.uid()) then return g; end if;
  select x into s from unnest(array['a','b']) x
   where not exists (select 1 from public.members m where m.group_id = g and m.slot = x) limit 1;
  if s is null then raise exception 'grup dolu'; end if;
  insert into public.members(group_id, user_id, slot, role)
  values (g, auth.uid(), s, case when s = 'a' and not exists (select 1 from public.members where group_id = g and role = 'owner') then 'owner' else 'member' end);
  return g;
end $$;

-- Üyeleri listeleme (herkes görür), çıkarma ve kod yenileme (yalnızca sahip).
create or replace function public.list_members(g uuid) returns table (user_id uuid, slot text, role text, joined_at timestamptz, me boolean)
language sql stable security definer set search_path = public as $$
  select m.user_id, m.slot, m.role, m.joined_at, m.user_id = auth.uid()
    from public.members m
   where m.group_id = g and public.is_member(g)
   order by m.joined_at;
$$;

-- remove_member: dosyanın sonunda tanımlı.

create or replace function public.new_group_code(g uuid) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare alphabet text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; c text; i int;
begin
  if not exists (select 1 from public.members where group_id = g and user_id = auth.uid() and role = 'owner') then
    raise exception 'yalnizca grup sahibi';
  end if;
  loop
    c := '';
    for i in 1..8 loop c := c || substr(alphabet, 1 + (get_byte(gen_random_bytes(1), 0) % 32), 1); end loop;
    begin
      update public.groups set code = c where id = g;
      exit;
    exception when unique_violation then
    end;
  end loop;
  return c;
end $$;

-- Başarı oranları: kişi ve gün bazında yapılan / toplam görev ve dakika. Görev adları dönmez.
create or replace function public.group_week_stats(g uuid, wk text)
returns table (slot text, day int, total int, done int, mins int, total_mins int)
language sql stable security definer set search_path = public as $$
  with ok as (select public.is_member(g) as allowed),
  ppl as (select data from public.items where group_id = g and col = 'settings' and id = 'people'),
  sl as (select s from unnest(array['a','b']) s where coalesce((select data->>s from ppl), '') <> ''),
  occ as (
    select sl.s as slot, round((t.data->>'day')::numeric)::int as day, coalesce(round((t.data->>'mins')::numeric)::int, 0) as m,
           (t.data->'done'->wk = 'true'::jsonb or t.data->'done'->wk->>sl.s = 'true') as d
      from public.items t cross join sl
     where t.group_id = g and t.col = 'tasks'
       and (coalesce(t.data->>'who','') not in ('a','b') or t.data->>'who' = sl.s)
  )
  select occ.slot, occ.day, count(*)::int, count(*) filter (where occ.d)::int,
         coalesce(sum(occ.m) filter (where occ.d), 0)::int, coalesce(sum(occ.m), 0)::int
    from occ, ok where ok.allowed
   group by occ.slot, occ.day;
$$;

revoke all on function public.list_members(uuid) from public, anon;
revoke all on function public.new_group_code(uuid) from public, anon;
revoke all on function public.group_week_stats(uuid, text) from public, anon;
grant execute on function public.list_members(uuid) to authenticated;
grant execute on function public.new_group_code(uuid) to authenticated;
grant execute on function public.group_week_stats(uuid, text) to authenticated;

-- Bildirim abonelikleri: kişi her zaman abonenin kendi slotu olur (başkasının kişisel görev adları sızmasın).
alter table public.push_subs add column if not exists user_id uuid default auth.uid();
create or replace function public.push_subs_set_person() returns trigger
language plpgsql security definer set search_path = public as $$
declare s text;
begin
  if auth.uid() is not null then
    new.user_id := auth.uid();
    select slot into s from public.members where group_id = new.group_id and user_id = auth.uid();
    if s in ('a','b') then new.person := s; end if;
  end if;
  return new;
end $$;
drop trigger if exists push_subs_person on public.push_subs;
create trigger push_subs_person before insert or update on public.push_subs
  for each row execute function public.push_subs_set_person();

create or replace function public.remove_member(g uuid, p_user uuid, p_delete_data boolean default true) returns void
language plpgsql security definer set search_path = public as $$
declare s text;
begin
  if not exists (select 1 from public.members where group_id = g and user_id = auth.uid() and role = 'owner') then
    raise exception 'yalnizca grup sahibi';
  end if;
  if p_user = auth.uid() then raise exception 'kendinizi cikaramazsiniz'; end if;
  select slot into s from public.members where group_id = g and user_id = p_user;
  delete from public.members where group_id = g and user_id = p_user;
  delete from public.push_subs where group_id = g and (user_id = p_user or (user_id is null and person = s));
  if p_delete_data and s in ('a','b') then
    delete from public.items where group_id = g and owner_slot = s;
  end if;
end $$;
revoke all on function public.remove_member(uuid, uuid, boolean) from public, anon;
grant execute on function public.remove_member(uuid, uuid, boolean) to authenticated;
