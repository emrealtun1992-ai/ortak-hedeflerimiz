-- "Hesabımı sil": kişi kendi hesabını ve kişisel verilerini sunucudan kalıcı olarak siler.
-- Kişisel rutin/hedef/kitaplar silinir; bildirim aboneliği silinir; gruptan çıkar; hesap silinir.
-- Ortak hedefler grupta kalır (diğer üyeler için), kişinin adı ve kişisel katkı dökümü kaldırılır.
-- Grupta başka kimse kalmazsa grup tamamen silinir. Sahip ayrılırsa sahiplik en eski üyeye geçer.
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public, auth as $$
declare me uuid := auth.uid(); r record; heir uuid;
begin
  if me is null then raise exception 'oturum yok'; end if;
  for r in select group_id, slot, role from public.members where user_id = me loop
    delete from public.push_subs where group_id = r.group_id and (user_id = me or (user_id is null and person = r.slot));
    if not exists (select 1 from public.members where group_id = r.group_id and user_id <> me) then
      -- Grupta başka kimse yok: grubun tamamı (içindeki her şeyle) silinir.
      update public.members set role = 'owner' where group_id = r.group_id and user_id = me;
      delete from public.groups where id = r.group_id;
      continue;
    end if;
    if r.slot is not null then
      delete from public.items where group_id = r.group_id and owner_slot = r.slot;
      update public.items set data = data - r.slot - ('e' || r.slot) - ('c' || r.slot)
        where group_id = r.group_id and col = 'settings' and id = 'people';
      update public.items set data = jsonb_set(data, '{contrib}', (data->'contrib') - r.slot)
        where group_id = r.group_id and col = 'goals' and owner_slot is null and jsonb_typeof(data->'contrib') = 'object';
    end if;
    if r.role = 'owner' then
      select user_id into heir from public.members where group_id = r.group_id and user_id <> me order by joined_at limit 1;
      update public.members set role = 'owner' where group_id = r.group_id and user_id = heir;
    end if;
    delete from public.members where group_id = r.group_id and user_id = me;
  end loop;
  delete from public.push_subs where user_id = me;
  delete from auth.users where id = me;
end $$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
