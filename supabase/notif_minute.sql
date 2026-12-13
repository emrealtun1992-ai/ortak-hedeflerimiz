-- Bildirim saatine dakika eklenir ve görev 5 dakikada bir çalışır. notifications.sql'den sonra.
alter table public.push_subs add column if not exists minute int not null default 0 check (minute between 0 and 59);
select cron.alter_job((select jobid from cron.job where jobname = 'send-reports'), schedule := '*/5 * * * *');
