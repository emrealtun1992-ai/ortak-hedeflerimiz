-- Birden fazla grup: kişinin bütün grupları; ana grup = ilk girdiği grup.
create or replace function public.my_groups()
returns table(id uuid, code text, slot text, role text, members int, joined_at timestamptz)
language sql stable security definer set search_path = public as $$
  select g.id, g.code, m.slot, m.role, (select count(*)::int from public.members x where x.group_id = g.id), m.joined_at
    from public.members m join public.groups g on g.id = m.group_id
   where m.user_id = auth.uid()
   order by m.joined_at;
$$;
revoke all on function public.my_groups() from public, anon;
grant execute on function public.my_groups() to authenticated;
create or replace function public.my_group()
returns table(id uuid, code text, slot text, role text)
language sql stable security definer set search_path = public as $$
  select g.id, g.code, m.slot, m.role
    from public.members m join public.groups g on g.id = m.group_id
   where m.user_id = auth.uid()
   order by m.joined_at asc
   limit 1;
$$;
