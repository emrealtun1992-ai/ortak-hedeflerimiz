-- Bildirim düzeltmeleri (2026-12-13). notif_weekly.sql'den sonra. Hiçbir tablo/veri silinmez.
-- 1) Gruptan ayrılan kişinin o gruptaki bildirim aboneliği de silinir (yoksa abonelik eski grupta kalır).
create or replace function public.leave_group(p_group uuid) returns void
language sql security definer set search_path = public as $$
  delete from public.push_subs where group_id = p_group and user_id = auth.uid();
  delete from public.members where group_id = p_group and user_id = auth.uid();
$$;
-- 2) Kişi kendi aboneliğini her zaman görebilir, yeni grubuna taşıyabilir ve silebilir.
create policy "kendi aboneligini okur" on public.push_subs for select using (user_id = auth.uid());
create policy "kendi aboneligini tasir" on public.push_subs for update using (user_id = auth.uid()) with check (public.is_member(group_id));
create policy "kendi aboneligini siler" on public.push_subs for delete using (user_id = auth.uid());
-- 3) Zamanlanmış çağrı 5 sn yerine 30 sn bekler (Edge Function soğuk başlangıcı).
select cron.alter_job((select jobid from cron.job where jobname = 'send-reports'), command := $cmd$
  select net.http_post(
    url := 'PROJE_URL/functions/v1/send-reports',
    headers := jsonb_build_object('Content-Type', 'application/json',
      'x-cron-secret', (select value from public.app_secrets where name = 'cron')),
    body := '{}'::jsonb,
    timeout_milliseconds := 30000
  );
$cmd$);
-- 4) Görev her dakika çalışır: bildirim seçilen dakikada gelir (ayda ~43 bin çağrı, ücretsiz sınırın içinde).
select cron.alter_job((select jobid from cron.job where jobname = 'send-reports'), schedule := '* * * * *');
