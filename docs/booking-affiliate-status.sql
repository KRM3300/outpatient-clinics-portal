-- حالة ربط نموذج المستشفيات التابعة: وقت آخر فحص تلقائي + آخر طلب وصل — 2 ديسمبر 2026
create table if not exists public.opd_sync_status (
  name text primary key,
  last_run_at timestamptz,
  last_added integer not null default 0,
  updated_at timestamptz not null default now()
);
alter table public.opd_sync_status enable row level security;
revoke all on public.opd_sync_status from anon, authenticated;

-- كل استدعاء صحيح لـ opd_booking_ingest (حتى بدون طلبات جديدة) يسجّل وقت التشغيل
do $do$
declare d text;
begin
  d := pg_get_functiondef('public.opd_booking_ingest(text,jsonb)'::regprocedure);
  if position('opd_sync_status' in d) = 0 then
    d := replace(d,
      $r$return jsonb_build_object('ok', true, 'added', v_added, 'skipped', v_skipped);$r$,
      $r$insert into public.opd_sync_status (name, last_run_at, last_added, updated_at)
  values ('affiliate', now(), v_added, now())
  on conflict (name) do update set last_run_at = excluded.last_run_at, last_added = excluded.last_added, updated_at = now();
  return jsonb_build_object('ok', true, 'added', v_added, 'skipped', v_skipped);$r$);
    if position('opd_sync_status' in d) = 0 then raise exception 'patch failed: return line not found'; end if;
    execute d;
  end if;
end
$do$;

create or replace function public.opd_booking_sync_status()
returns jsonb language sql stable security definer set search_path = '' as $fn$
  select case when public.opd_is_approved() then jsonb_build_object(
    'last_run', (select last_run_at from public.opd_sync_status where name = 'affiliate'),
    'last_request', (select max(created_at) from public.opd_appt_requests where external_source = 'affiliate_google_form'))
  end;
$fn$;
revoke all on function public.opd_booking_sync_status() from public;
grant execute on function public.opd_booking_sync_status() to authenticated;
