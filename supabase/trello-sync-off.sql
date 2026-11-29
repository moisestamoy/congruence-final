-- Trello ↔ Congruence, apagado el 29-11-2026. Para volver a encenderlo: correr supabase/trello-sync.sql.
select cron.unschedule('trello-sync') where exists (select 1 from cron.job where jobname = 'trello-sync');
drop trigger if exists trello_sync_tasks on public.user_data;
-- El webhook de Trello puede seguir llamando a la función: sin candado, no hace nada.
create or replace function public.trello_sync_lock() returns boolean
  language sql security definer set search_path to 'public' as $f$ select false $f$;
