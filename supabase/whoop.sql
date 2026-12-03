-- WHOOP ↔ Congruence. Los tokens viven en esta tabla, que nadie lee salvo la función whoop-callback
-- (RLS encendido y sin políticas: solo la clave de servicio entra).
create table if not exists public.whoop_link (
  id uuid primary key,                 -- la fila de user_data del dueño
  access_token text,
  refresh_token text,
  expires_at timestamptz,
  sync_key text not null default encode(extensions.gen_random_bytes(24), 'hex'),  -- la usa el cron para pedir una lectura
  state text,                          -- enlace de un solo uso para autorizar
  state_expires timestamptz,
  last_sync timestamptz,
  last_error text
);
alter table public.whoop_link enable row level security;
revoke all on public.whoop_link from anon, authenticated;

-- Cada hora: traer recuperación, sueño y esfuerzo.
create or replace function public.whoop_sync_ping() returns void
language plpgsql security definer set search_path = public as $$
declare k text;
begin
  select sync_key into k from public.whoop_link where refresh_token is not null limit 1;
  if k is null then return; end if;
  perform net.http_post(
    url := 'https://vbtshztpqlliytgbdjzm.supabase.co/functions/v1/whoop-callback?sync=' || k,
    headers := '{"Content-Type":"application/json"}'::jsonb, body := '{}'::jsonb);
end $$;
revoke all on function public.whoop_sync_ping() from public, anon, authenticated;
select cron.unschedule('whoop-sync') where exists (select 1 from cron.job where jobname = 'whoop-sync');
select cron.schedule('whoop-sync', '7 * * * *', 'select public.whoop_sync_ping()');
