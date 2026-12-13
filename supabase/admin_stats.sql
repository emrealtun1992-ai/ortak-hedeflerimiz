-- Yönetici paneli istatistikleri. Yalnızca app_admins'teki kullanıcı çağırabilir.
-- İçerik (rutin/hedef adları) dönmez; yalnızca sayılar ve maskeli e-postalar.
create or replace function public.admin_stats() returns jsonb
language plpgsql stable security definer set search_path = public, auth as $$
declare res jsonb;
begin
  if not exists(select 1 from public.app_admins where user_id = auth.uid()) then raise exception 'yetki yok'; end if;
  with u as (
    select u.id, u.email, coalesce(u.is_anonymous,false) anon, u.created_at, m.group_id, m.slot,
      greatest(u.last_sign_in_at,
        (select max(greatest(s.updated_at, s.refreshed_at::timestamptz)) from auth.sessions s where s.user_id=u.id),
        (select max(i.updated_at) from public.items i where i.group_id=m.group_id and (i.owner_slot=m.slot))) last_active
    from auth.users u left join public.members m on m.user_id=u.id
  ), t as (
    select i.group_id, i.owner_slot, i.data from public.items i where i.col='tasks'
  ), ticks as (
    select coalesce(sum(case when jsonb_typeof(w.value)='object' then (select count(*) from jsonb_each(w.value) x where x.value='true'::jsonb) when w.value='true'::jsonb then 1 else 0 end),0) n
    from t, jsonb_each(case when jsonb_typeof(t.data->'done')='object' then t.data->'done' else '{}'::jsonb end) w
  ), days as (
    select d::date dd from generate_series((now() at time zone 'Europe/Istanbul')::date - 29, (now() at time zone 'Europe/Istanbul')::date, '1 day') d
  )
  select jsonb_build_object(
    'users', (select count(*) from u),
    'with_email', (select count(*) from u where email is not null and email<>''),
    'no_group', (select count(*) from u where group_id is null),
    'active_1', (select count(*) from u where last_active > now()-interval '1 day'),
    'active_7', (select count(*) from u where last_active > now()-interval '7 days'),
    'active_30', (select count(*) from u where last_active > now()-interval '30 days'),
    'groups', (select count(*) from public.groups),
    'group_sizes', (select coalesce(jsonb_object_agg(sz, n),'{}'::jsonb) from (select case when c>=3 then '3+' else c::text end sz, count(*) n from (select count(*) c from public.members group by group_id) q group by 1) r),
    'tasks', (select count(*) from t),
    'week_minutes', (select coalesce(sum((data->>'mins')::numeric),0) from t where (data->>'mins') ~ '^[0-9.]+$'),
    'goals', (select count(*) from public.items where col='goals'),
    'shared_goals', (select count(*) from public.items where col='goals' and owner_slot is null),
    'routines', (select count(*) from public.items where col='weekly'),
    'ticks', (select n from ticks),
    'push_users', (select count(distinct coalesce(user_id::text, endpoint)) from public.push_subs),
    'new_by_day', (select jsonb_agg(jsonb_build_object('d', dd, 'n', (select count(*) from u where (u.created_at at time zone 'Europe/Istanbul')::date = days.dd)) order by dd) from days),
    'active_by_day', (select jsonb_agg(jsonb_build_object('d', dd, 'n', (select count(*) from u where (u.last_active at time zone 'Europe/Istanbul')::date = days.dd)) order by dd) from days),
    'list', (select coalesce(jsonb_agg(x order by x.la desc nulls last),'[]'::jsonb) from (
      select u.id, u.anon, (u.id = auth.uid()) me, exists(select 1 from public.app_admins z where z.user_id=u.id) adm, coalesce(nullif((select s.data->>u.slot from public.items s where s.group_id=u.group_id and s.col='settings' and s.id='people' limit 1),''),'İsimsiz') name,
        case when u.email is null or u.email='' then null else regexp_replace(u.email,'^(.{2}).*(@.*)$','\1***\2') end email,
        u.created_at ca, u.last_active la,
        (select count(*) from public.members x where x.group_id=u.group_id) gs,
        (select count(*) from t where t.group_id=u.group_id and (t.owner_slot is null or t.owner_slot=u.slot)) tasks,
        (select count(*) from public.items i where i.group_id=u.group_id and i.col='goals' and (i.owner_slot is null or i.owner_slot=u.slot)) goals,
        exists(select 1 from public.push_subs p where p.user_id=u.id) push
      from u) x)
  ) into res;
  return res;
end $$;
revoke all on function public.admin_stats() from public, anon;
grant execute on function public.admin_stats() to authenticated;
