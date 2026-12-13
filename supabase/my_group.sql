-- E-postayla giriş yapan cihazın grubunu bulması için. Yalnızca ekleme; hiçbir şey silinmez.
create or replace function public.my_group() returns table (id uuid, code text, slot text, role text)
language sql stable security definer set search_path = public as $$
  select g.id, g.code, m.slot, m.role
    from public.members m join public.groups g on g.id = m.group_id
   where m.user_id = auth.uid()
   order by m.joined_at desc
   limit 1;
$$;
revoke all on function public.my_group() from public, anon;
grant execute on function public.my_group() to authenticated;
