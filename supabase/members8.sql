-- Grup sınırı 2'den 8 kişiye. privacy.sql'den sonra çalıştırın. Hiçbir şey silinmez (yalnızca create or replace).
-- Kişi slotları: a (kurucu), b, c, d, e, f, h, k  (uygulamadaki CSS sınıflarıyla çakışmasın diye g yok).

create or replace function public.slot_ok(s text) returns boolean
language sql immutable as $$ select coalesce(s = any (array['a','b','c','d','e','f','h','k']), false) $$;

create or replace function public.items_set_owner() returns trigger
language plpgsql as $$
begin
  new.owner_slot := case when new.col in ('tasks','weekly','goals','books') and public.slot_ok(new.data->>'who')
                         then new.data->>'who' else null end;
  return new;
end $$;
update public.items set owner_slot = case when col in ('tasks','weekly','goals','books') and public.slot_ok(data->>'who')
                                          then data->>'who' else null end
 where owner_slot is distinct from (case when col in ('tasks','weekly','goals','books') and public.slot_ok(data->>'who')
                                         then data->>'who' else null end);

create or replace function public.join_group(p_code text) returns uuid
language plpgsql security definer set search_path = public as $$
declare g uuid; s text;
begin
  if auth.uid() is null then raise exception 'giris gerekli'; end if;
  select groups.id into g from public.groups where groups.code = upper(regexp_replace(p_code, '[^A-Za-z0-9]', '', 'g'));
  if g is null then raise exception 'kod bulunamadi'; end if;
  if exists (select 1 from public.members where group_id = g and user_id = auth.uid()) then return g; end if;
  select x into s from unnest(array['a','b','c','d','e','f','h','k']) with ordinality as u(x, n)
   where not exists (select 1 from public.members m where m.group_id = g and m.slot = u.x) order by u.n limit 1;
  if s is null then raise exception 'grup dolu'; end if;
  insert into public.members(group_id, user_id, slot, role)
  values (g, auth.uid(), s, case when s = 'a' and not exists (select 1 from public.members where group_id = g and role = 'owner') then 'owner' else 'member' end);
  return g;
end $$;

create or replace function public.group_week_stats(g uuid, wk text)
returns table (slot text, day int, total int, done int, mins int, total_mins int)
language sql stable security definer set search_path = public as $$
  with ok as (select public.is_member(g) as allowed),
  ppl as (select data from public.items where group_id = g and col = 'settings' and id = 'people'),
  sl as (select s from unnest(array['a','b','c','d','e','f','h','k']) s where coalesce((select data->>s from ppl), '') <> ''),
  occ as (
    select sl.s as slot, round((t.data->>'day')::numeric)::int as day, coalesce(round((t.data->>'mins')::numeric)::int, 0) as m,
           (t.data->'done'->wk = 'true'::jsonb or t.data->'done'->wk->>sl.s = 'true') as d
      from public.items t cross join sl
     where t.group_id = g and t.col = 'tasks'
       and (not public.slot_ok(t.data->>'who') or t.data->>'who' = sl.s)
  )
  select occ.slot, occ.day, count(*)::int, count(*) filter (where occ.d)::int,
         coalesce(sum(occ.m) filter (where occ.d), 0)::int, coalesce(sum(occ.m), 0)::int
    from occ, ok where ok.allowed
   group by occ.slot, occ.day;
$$;

create or replace function public.push_subs_set_person() returns trigger
language plpgsql security definer set search_path = public as $$
declare s text;
begin
  if auth.uid() is not null then
    new.user_id := auth.uid();
    select slot into s from public.members where group_id = new.group_id and user_id = auth.uid();
    if public.slot_ok(s) then new.person := s; end if;
  end if;
  return new;
end $$;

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
  if p_delete_data and public.slot_ok(s) then
    delete from public.items where group_id = g and owner_slot = s;
  end if;
end $$;
