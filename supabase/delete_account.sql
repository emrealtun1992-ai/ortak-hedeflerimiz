-- "Hesabımı sil": kişi kendi hesabını ve kişisel verilerini sunucudan kalıcı olarak siler.
-- Kişisel rutin/hedef/kitaplar silinir; bildirim aboneliği silinir; gruptan çıkar; hesap silinir.
-- Ortak hedefler grupta kalır (diğer üyeler için), kişinin adı ve kişisel katkı dökümü kaldırılır.
-- Grupta başka kimse kalmazsa grup tamamen silinir. Sahip ayrılırsa sahiplik en eski üyeye geçer.
-- İç fonksiyon: kimse doğrudan çağıramaz; delete_my_account ve admin_delete_user kullanır.
create or replace function public.delete_user_account(me uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
declare r record; heir uuid;
begin
  if me is null then raise exception 'kullanici yok'; end if;
  perform set_config('rutin.sistem', '1', true); -- profil korumaları bu işlem boyunca atlanır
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
revoke all on function public.delete_user_account(uuid) from public, anon, authenticated;

create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'oturum yok'; end if;
  perform public.delete_user_account(auth.uid());
end $$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

-- Yönetici bir hesabı siler (kendi hesabını silemez).
create or replace function public.admin_delete_user(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists(select 1 from public.app_admins where user_id = auth.uid()) then raise exception 'yetki yok'; end if;
  if p_user = auth.uid() then raise exception 'kendi hesabinizi buradan silemezsiniz'; end if;
  if exists(select 1 from public.app_admins where user_id = p_user) then raise exception 'yonetici silinemez'; end if;
  perform public.delete_user_account(p_user);
end $$;
revoke all on function public.admin_delete_user(uuid) from public, anon;
grant execute on function public.admin_delete_user(uuid) to authenticated;


-- Profil korumaları: hesap silme (sistem işlemi) sırasında atlanır.
create or replace function public.settings_people_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare s text; r text; k text;
begin
  if coalesce(current_setting('rutin.sistem', true), '') = '1' then return new; end if;
  if tg_op <> 'UPDATE' or new.col <> 'settings' or new.id <> 'people' or auth.uid() is null then return new; end if;
  select m.slot, m.role into s, r from public.members m where m.group_id = new.group_id and m.user_id = auth.uid();
  if r = 'owner' then return new; end if;
  if s is null then raise exception 'yetki yok'; end if;
  for k in select distinct key from (select jsonb_object_keys(coalesce(new.data,'{}'::jsonb)) as key
                                     union select jsonb_object_keys(coalesce(old.data,'{}'::jsonb))) x loop
    if old.data->k is distinct from new.data->k and k not in (s, 'e' || s, 'c' || s) then
      raise exception 'Yalnızca kendi profilinizi değiştirebilirsiniz';
    end if;
  end loop;
  return new;
end $$;
create or replace function public.settings_people_del_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('rutin.sistem', true), '') = '1' then return old; end if;
  if old.col = 'settings' and old.id = 'people' and auth.uid() is not null
     and not exists(select 1 from public.members m where m.group_id = old.group_id and m.user_id = auth.uid() and m.role = 'owner') then
    raise exception 'yetki yok';
  end if;
  return old;
end $$;
