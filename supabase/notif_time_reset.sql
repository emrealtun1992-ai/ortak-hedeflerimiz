-- Bildirim saati değiştirilince "bugün gönderildi" işareti sıfırlanır; yeni saat aynı gün de çalışır.
create or replace function public.push_subs_time_reset() returns trigger
language plpgsql as $$
begin
  if new.hour is distinct from old.hour or new.minute is distinct from old.minute or new.daily is distinct from old.daily then
    new.last_sent := null;
  end if;
  if new.week_day is distinct from old.week_day or new.week_hour is distinct from old.week_hour
     or new.week_minute is distinct from old.week_minute or new.weekly is distinct from old.weekly then
    new.last_week_sent := null;
  end if;
  return new;
end $$;
create or replace trigger push_subs_time_reset before update on public.push_subs
  for each row execute function public.push_subs_time_reset();
