-- Yönetici ekranı: kimin yönetici olduğu e-postayla değil, app_admins tablosundaki kullanıcı kimliğiyle belirlenir.
-- Tabloya yalnızca Supabase panelinden/SQL ile eklenir; uygulama bu tabloyu okuyamaz.
create table if not exists public.app_admins(user_id uuid primary key references auth.users(id) on delete cascade);
alter table public.app_admins enable row level security;
revoke all on public.app_admins from anon, authenticated;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from public.app_admins where user_id = auth.uid());
$$;

-- E-postalar maskeli döner (em***@...). Rutin/hedef içerikleri dönmez, yalnızca sayıları.
create or replace function public.admin_users()
returns table(name text, email text, anonymous boolean, created_at timestamptz, last_seen timestamptz, group_code text, group_size int, routines int, goals int)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not exists(select 1 from public.app_admins where user_id = auth.uid()) then raise exception 'yetki yok'; end if;
  return query
  select coalesce(nullif((select s.data->>m.slot from public.items s where s.group_id=m.group_id and s.col='settings' and s.id='people' limit 1),''),'İsimsiz')::text,
         case when u.email is null or u.email='' then null else regexp_replace(u.email,'^(.{2}).*(@.*)$','\1***\2') end::text,
         coalesce(u.is_anonymous,false), u.created_at, u.last_sign_in_at,
         g.code::text, (select count(*)::int from public.members x where x.group_id=m.group_id),
         (select count(*)::int from public.items i where i.group_id=m.group_id and i.col='tasks' and (i.owner_slot is null or i.owner_slot=m.slot)),
         (select count(*)::int from public.items i where i.group_id=m.group_id and i.col='goals' and (i.owner_slot is null or i.owner_slot=m.slot))
  from auth.users u left join public.members m on m.user_id=u.id left join public.groups g on g.id=m.group_id
  order by u.last_sign_in_at desc nulls last;
end $$;
revoke all on function public.admin_users() from public, anon;
grant execute on function public.admin_users() to authenticated;
grant execute on function public.is_admin() to authenticated;
-- Yönetici ekleme (bir kez, SQL editöründe): insert into public.app_admins(user_id) values ('<kullanıcı id>');
