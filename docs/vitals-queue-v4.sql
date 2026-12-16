-- التفويج والانتظار v4 (16-12-2026): أكثر من قسم (خدمة) — العلامات الحيوية + عيادة الخلوع الولادية + أي عيادة لاحقاً.
-- كل قسم: اسم، كلمة الوحدة (شباك/عيادة)، حرف قبل الرقم، عدد الشبابيك/الغرف، تشغيل/إيقاف. الترقيم مستقل لكل قسم في اليوم.
-- كل الدوال صار لها p_service (افتراضي 'vitals') فالصفحات القديمة تكمل تشتغل كما هي.

alter table public.opd_vq_services add column if not exists unit_word text not null default 'شباك';
alter table public.opd_vq_services add column if not exists prefix text not null default '';
alter table public.opd_vq_services add column if not exists sort smallint not null default 0;
update public.opd_vq_services set unit_word = 'شباك', prefix = '', sort = 1 where code = 'vitals';

alter table public.opd_vq_tickets drop constraint if exists opd_vq_tickets_day_num_key;
drop index if exists public.opd_vq_tickets_day_num_key;
create unique index if not exists opd_vq_tickets_day_svc_num_key on public.opd_vq_tickets (day, service, num);
create index if not exists opd_vq_tickets_svc_day_status on public.opd_vq_tickets (service, day, status, num);

-- قسم الخلوع الولادية (موقوف حتى يشغّله المدير)
insert into public.opd_vq_services (code, name, windows, stuck_minutes, active, unit_word, prefix, sort)
values ('ddh', 'عيادة الخلوع الولادية', 5, 15, false, 'عيادة', 'خ', 2)
on conflict (code) do nothing;
insert into public.opd_vq_windows (service, window_no) select 'ddh', g from generate_series(1, 5) g on conflict do nothing;

drop function if exists public.opd_vq_board();
drop function if exists public.opd_vq_display();
drop function if exists public.opd_vq_estimate(integer);
drop function if exists public.opd_vq_issue();
drop function if exists public.opd_vq_my_issued();
drop function if exists public.opd_vq_next(integer);
drop function if exists public.opd_vq_overview();
drop function if exists public.opd_vq_stats(date, date);
drop function if exists public.opd_vq_take(text);
drop function if exists public.opd_vq_window_close(integer);
drop function if exists public.opd_vq_window_open(integer);

create or replace function public.opd_vq_svc(p_service text)
returns public.opd_vq_services language plpgsql stable security definer set search_path to '' as $$
declare s public.opd_vq_services;
begin
  select * into s from public.opd_vq_services where code = coalesce(p_service, 'vitals');
  if not found then raise exception 'القسم غير موجود'; end if;
  return s;
end $$;
revoke all on function public.opd_vq_svc(text) from public, anon, authenticated;

-- قائمة الأقسام (عامة: للمراجع والاستقبال والشاشات) مع عدد المنتظرين
create or replace function public.opd_vq_services_list()
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'unit', s.unit_word, 'prefix', s.prefix,
      'windows', s.windows, 'active', s.active, 'stuck_minutes', s.stuck_minutes,
      'waiting', (select count(*) from public.opd_vq_tickets t where t.day = public.opd_vq_today() and t.service = s.code and t.status = 'waiting'),
      'open', (select count(*) from public.opd_vq_windows w where w.service = s.code and w.is_open))
    order by s.sort, s.code), '[]'::jsonb)
  from public.opd_vq_services s
  where s.active or public.opd_kpi_is_admin();
$$;

-- حفظ قسم (المدير): ينشئ الشبابيك/الغرف الناقصة، ويحذف الزائدة لو كانت مقفلة
create or replace function public.opd_vq_service_save(p_code text, p_name text, p_unit text, p_prefix text, p_windows integer, p_active boolean, p_stuck integer default 15)
returns void language plpgsql security definer set search_path to '' as $$
declare v_code text := lower(btrim(coalesce(p_code, '')));
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if v_code !~ '^[a-z][a-z0-9_]{1,19}$' then raise exception 'رمز القسم بالإنجليزي (حروف وأرقام)'; end if;
  if length(btrim(coalesce(p_name, ''))) < 2 then raise exception 'اكتب اسم القسم'; end if;
  if p_windows is null or p_windows < 1 or p_windows > 20 then raise exception 'العدد من 1 إلى 20'; end if;
  if length(coalesce(p_prefix, '')) > 2 then raise exception 'الحرف قبل الرقم: حرف أو حرفين'; end if;
  if exists (select 1 from public.opd_vq_windows where service = v_code and window_no > p_windows and is_open) then
    raise exception 'فيه % مفتوح رقمه أكبر من العدد الجديد، يقفل أولاً', coalesce(nullif(btrim(p_unit), ''), 'شباك');
  end if;
  insert into public.opd_vq_services (code, name, windows, stuck_minutes, active, unit_word, prefix, sort)
  values (v_code, btrim(p_name), p_windows, greatest(coalesce(p_stuck, 15), 5), coalesce(p_active, true),
          coalesce(nullif(btrim(p_unit), ''), 'شباك'), btrim(coalesce(p_prefix, '')),
          coalesce((select max(sort) + 1 from public.opd_vq_services), 1))
  on conflict (code) do update set name = excluded.name, windows = excluded.windows, stuck_minutes = excluded.stuck_minutes,
     active = excluded.active, unit_word = excluded.unit_word, prefix = excluded.prefix;
  insert into public.opd_vq_windows (service, window_no) select v_code, g from generate_series(1, p_windows) g on conflict do nothing;
  delete from public.opd_vq_windows where service = v_code and window_no > p_windows and not is_open;
end $$;

create or replace function public.opd_vq_board(p_service text default 'vitals')
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v_day date := public.opd_vq_today(); s public.opd_vq_services := public.opd_vq_svc(p_service);
begin
  if not public.opd_has_perm('vq_nurse') then raise exception 'Not authorized'; end if;
  return jsonb_build_object(
    'service', s.code, 'name', s.name, 'unit', s.unit_word, 'prefix', s.prefix,
    'waiting', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'num', num, 'at', created_at, 'src', source) order by num)
                 from public.opd_vq_tickets where day = v_day and service = s.code and status = 'waiting'), '[]'::jsonb),
    'called', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'num', num, 'window', window_no, 'nurse', nurse_name, 'at', called_at, 'recalls', recalls,
                 'src', source, 'mine', nurse_id = auth.uid()) order by window_no)
                 from public.opd_vq_tickets where day = v_day and service = s.code and status = 'called'), '[]'::jsonb),
    'done', (select count(*) from public.opd_vq_tickets where day = v_day and service = s.code and status = 'done'),
    'noshow', (select count(*) from public.opd_vq_tickets where day = v_day and service = s.code and status = 'noshow'),
    'avg_wait', (select round(avg(extract(epoch from called_at - created_at)) / 60.0, 1) from public.opd_vq_tickets where day = v_day and service = s.code and called_at is not null),
    'me', public.opd_my_full_name());
end $$;

create or replace function public.opd_vq_display(p_service text default 'vitals')
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v_day date := public.opd_vq_today(); s public.opd_vq_services := public.opd_vq_svc(p_service);
begin
  return jsonb_build_object(
    'service', s.code, 'name', s.name, 'unit', s.unit_word, 'prefix', s.prefix,
    'windows', coalesce((select jsonb_agg(jsonb_build_object('window', w.window_no, 'open', w.is_open,
        'num', (select num from public.opd_vq_tickets t where t.day = v_day and t.service = s.code and t.status = 'called' and t.window_no = w.window_no order by called_at desc limit 1))
        order by w.window_no) from public.opd_vq_windows w where w.service = s.code), '[]'::jsonb),
    'last', (select jsonb_build_object('window', window_no, 'num', num, 'at', called_at, 'recalls', recalls)
             from public.opd_vq_tickets where day = v_day and service = s.code and status = 'called' order by called_at desc limit 1),
    'waiting', (select count(*) from public.opd_vq_tickets where day = v_day and service = s.code and status = 'waiting'));
end $$;

create or replace function public.opd_vq_estimate(p_ahead integer, p_service text default 'vitals')
returns integer language sql stable security definer set search_path to '' as $$
  select ceil((p_ahead + 1) *
    coalesce((select avg(extract(epoch from done_at - called_at)) / 60.0 from public.opd_vq_tickets
              where day = public.opd_vq_today() and service = p_service and status = 'done' and done_at > called_at), 3)
    / greatest((select count(*) from public.opd_vq_windows where service = p_service and is_open), 1))::int;
$$;

create or replace function public.opd_vq_issue(p_service text default 'vitals')
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_day date := public.opd_vq_today(); v_num int; v_tok uuid; v_at timestamptz; v_ahead int; s public.opd_vq_services := public.opd_vq_svc(p_service);
begin
  if not public.opd_has_perm('vq_issue') then raise exception 'Not authorized'; end if;
  if not s.active then raise exception 'القسم % غير مفعّل', s.name; end if;
  perform pg_advisory_xact_lock(hashtext('opd_vq_' || s.code || v_day::text));
  select coalesce(max(num), 0) + 1 into v_num from public.opd_vq_tickets where day = v_day and service = s.code;
  insert into public.opd_vq_tickets (day, num, source, issued_by, service)
  values (v_day, v_num, 'reception', coalesce(public.opd_my_full_name(), 'غير مسجل'), s.code)
  returning token, created_at into v_tok, v_at;
  select count(*) into v_ahead from public.opd_vq_tickets where day = v_day and service = s.code and status = 'waiting' and num < v_num;
  return jsonb_build_object('num', v_num, 'token', v_tok, 'day', v_day, 'at', v_at, 'ahead', v_ahead, 'est', public.opd_vq_estimate(v_ahead, s.code),
    'service', s.code, 'name', s.name, 'unit', s.unit_word, 'prefix', s.prefix);
end $$;

create or replace function public.opd_vq_my_issued()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  if not public.opd_has_perm('vq_issue') then raise exception 'Not authorized'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('num', x.num, 'token', x.token, 'at', x.created_at, 'status', x.status,
           'service', x.service, 'name', s.name, 'unit', s.unit_word, 'prefix', s.prefix) order by x.created_at desc)
    from (select * from public.opd_vq_tickets where day = public.opd_vq_today() and source = 'reception'
          and issued_by = public.opd_my_full_name() order by created_at desc limit 20) x
    join public.opd_vq_services s on s.code = x.service), '[]'::jsonb);
end $$;

create or replace function public.opd_vq_next(p_window integer, p_service text default 'vitals')
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_day date := public.opd_vq_today(); t public.opd_vq_tickets; w public.opd_vq_windows; s public.opd_vq_services := public.opd_vq_svc(p_service);
begin
  if not public.opd_has_perm('vq_nurse') then raise exception 'Not authorized'; end if;
  select * into w from public.opd_vq_windows where service = s.code and window_no = p_window;
  if not found or not w.is_open or w.nurse_id is distinct from auth.uid() then raise exception 'افتح % % باسمك أولاً', s.unit_word, p_window; end if;
  update public.opd_vq_tickets set status = 'done', done_at = now()
   where day = v_day and service = s.code and status = 'called' and window_no = p_window;
  update public.opd_vq_windows set last_action_at = now(), escalated_at = null where service = s.code and window_no = p_window;
  select * into t from public.opd_vq_tickets where day = v_day and service = s.code and status = 'waiting' order by num limit 1 for update skip locked;
  if not found then return null; end if;
  update public.opd_vq_tickets set status = 'called', called_at = now(), window_no = p_window, nurse_id = auth.uid(), nurse_name = w.nurse_name
   where id = t.id;
  return jsonb_build_object('id', t.id, 'num', t.num, 'window', p_window);
end $$;

create or replace function public.opd_vq_act(p_id bigint, p_action text)
returns void language plpgsql security definer set search_path to '' as $$
declare t public.opd_vq_tickets;
begin
  if not public.opd_has_perm('vq_nurse') then raise exception 'Not authorized'; end if;
  select * into t from public.opd_vq_tickets where id = p_id;
  if not found then return; end if;
  if p_action = 'done' then
    update public.opd_vq_tickets set status = 'done', done_at = now() where id = p_id and status = 'called';
  elsif p_action = 'noshow' then
    update public.opd_vq_tickets set status = 'noshow', done_at = now() where id = p_id and status = 'called';
  elsif p_action = 'recall' then
    update public.opd_vq_tickets set recalls = recalls + 1, called_at = now() where id = p_id and status = 'called';
  elsif p_action = 'requeue' then
    update public.opd_vq_tickets set status = 'waiting', called_at = null, window_no = null, nurse_id = null, nurse_name = null
     where id = p_id and status in ('called', 'noshow') and day = public.opd_vq_today();
  else
    raise exception 'إجراء غير معروف';
  end if;
  if t.window_no is not null then
    update public.opd_vq_windows set last_action_at = now(), escalated_at = null where service = t.service and window_no = t.window_no;
  end if;
end $$;

create or replace function public.opd_vq_overview(p_service text default 'vitals')
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_day date := public.opd_vq_today(); v_wait int; s public.opd_vq_services := public.opd_vq_svc(p_service);
begin
  if not public.opd_vq_can_see() then raise exception 'Not authorized'; end if;
  select count(*) into v_wait from public.opd_vq_tickets where day = v_day and service = s.code and status = 'waiting';
  with x as (
    update public.opd_vq_windows set escalated_at = now()
     where service = s.code and is_open and escalated_at is null and v_wait > 0
       and last_action_at < now() - make_interval(mins => s.stuck_minutes)
    returning window_no, nurse_name)
  insert into public.opd_vq_window_log (service, window_no, event, nurse_name) select s.code, window_no, 'escalate', nurse_name from x;
  return jsonb_build_object(
    'service', s.name, 'code', s.code, 'unit', s.unit_word, 'prefix', s.prefix, 'active', s.active, 'stuck_minutes', s.stuck_minutes,
    'waiting', v_wait,
    'served', (select count(*) from public.opd_vq_tickets where day = v_day and service = s.code and status = 'done'),
    'noshow', (select count(*) from public.opd_vq_tickets where day = v_day and service = s.code and status = 'noshow'),
    'avg_wait', (select round(avg(extract(epoch from called_at - created_at)) / 60.0, 1) from public.opd_vq_tickets where day = v_day and service = s.code and called_at is not null),
    'oldest_wait', (select round(extract(epoch from now() - min(created_at)) / 60.0) from public.opd_vq_tickets where day = v_day and service = s.code and status = 'waiting'),
    'supervisor', public.opd_has_perm('vq_supervise'),
    'windows', (select jsonb_agg(jsonb_build_object(
        'window', w.window_no, 'open', w.is_open, 'nurse', w.nurse_name, 'mine', w.nurse_id = auth.uid(),
        'opened_at', w.opened_at, 'idle_min', case when w.is_open then round(extract(epoch from now() - w.last_action_at) / 60.0) end,
        'stuck', w.is_open and v_wait > 0 and w.last_action_at < now() - make_interval(mins => s.stuck_minutes),
        'current', (select jsonb_build_object('id', id, 'num', num, 'at', called_at, 'src', source) from public.opd_vq_tickets
                    where day = v_day and service = s.code and status = 'called' and window_no = w.window_no order by called_at desc limit 1),
        'served', (select count(*) from public.opd_vq_tickets where day = v_day and service = s.code and status = 'done' and window_no = w.window_no))
        order by w.window_no) from public.opd_vq_windows w where w.service = s.code));
end $$;

create or replace function public.opd_vq_stats(p_from date, p_to date, p_service text default 'vitals')
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return (with t as (select * from public.opd_vq_tickets where day between p_from and p_to and service = p_service)
  select jsonb_build_object(
    'total', (select count(*) from t),
    'kiosk', (select count(*) from t where source <> 'phone'),
    'done', (select count(*) from t where status = 'done'),
    'noshow', (select count(*) from t where status = 'noshow'),
    'cancelled', (select count(*) from t where status = 'cancelled'),
    'avg_wait', (select round(avg(extract(epoch from called_at - created_at)) / 60.0, 1) from t where called_at is not null),
    'max_wait', (select round(max(extract(epoch from called_at - created_at)) / 60.0, 1) from t where called_at is not null),
    'avg_service', (select round(avg(extract(epoch from done_at - called_at)) / 60.0, 1) from t where status = 'done'),
    'by_window', coalesce((select jsonb_agg(x order by (x->>'window')::int) from (
        select jsonb_build_object('window', window_no, 'served', count(*) filter (where status = 'done')) x
        from t where window_no is not null group by window_no) q), '[]'::jsonb),
    'by_hour', coalesce((select jsonb_agg(x order by (x->>'hour')::int) from (
        select jsonb_build_object('hour', extract(hour from created_at at time zone 'Asia/Riyadh')::int, 'taken', count(*),
               'avg_wait', round(avg(extract(epoch from called_at - created_at)) filter (where called_at is not null) / 60.0, 1)) x
        from t group by extract(hour from created_at at time zone 'Asia/Riyadh')) q), '[]'::jsonb),
    'by_day', coalesce((select jsonb_agg(x order by x->>'day') from (
        select jsonb_build_object('day', day, 'taken', count(*), 'done', count(*) filter (where status = 'done'), 'kiosk', count(*) filter (where source <> 'phone'),
               'avg_wait', round(avg(extract(epoch from called_at - created_at)) filter (where called_at is not null) / 60.0, 1)) x
        from t group by day) q), '[]'::jsonb)));
end $$;

create or replace function public.opd_vq_status(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare t public.opd_vq_tickets; s public.opd_vq_services;
begin
  select * into t from public.opd_vq_tickets where token = p_token and day = public.opd_vq_today();
  if not found then return null; end if;
  select * into s from public.opd_vq_services where code = t.service;
  return jsonb_build_object('num', t.num, 'status', t.status, 'window', t.window_no, 'recalls', t.recalls,
    'service', s.code, 'name', s.name, 'unit', s.unit_word, 'prefix', s.prefix,
    'ahead', (select count(*) from public.opd_vq_tickets w where w.day = t.day and w.service = t.service and w.status = 'waiting' and w.num < t.num),
    'open', (select count(*) from public.opd_vq_windows where service = t.service and is_open));
end $$;

create or replace function public.opd_vq_take(p_source text default 'phone', p_service text default 'vitals')
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_day date := public.opd_vq_today(); v_h int := extract(hour from now() at time zone 'Asia/Riyadh'); v_num int; v_tok uuid;
  v_src text := case when p_source = 'kiosk' then 'kiosk' else 'phone' end; st public.opd_vq_settings; s public.opd_vq_services := public.opd_vq_svc(p_service);
begin
  if not s.active then raise exception 'القسم % غير مفعّل حالياً', s.name; end if;
  select * into st from public.opd_vq_settings where id = 1;
  if st.enforce_hours and (v_h < st.open_hour or v_h >= st.close_hour) then
    raise exception 'الخدمة متاحة من % صباحاً إلى % مساءً', st.open_hour, st.close_hour - 12;
  end if;
  if (select count(*) from public.opd_vq_tickets where created_at > now() - interval '1 minute') >= 40 then
    raise exception 'ضغط عالٍ على الخدمة، حاول بعد دقيقة';
  end if;
  perform pg_advisory_xact_lock(hashtext('opd_vq_' || s.code || v_day::text));
  select coalesce(max(num), 0) + 1 into v_num from public.opd_vq_tickets where day = v_day and service = s.code;
  insert into public.opd_vq_tickets (day, num, source, service) values (v_day, v_num, v_src, s.code) returning token into v_tok;
  return jsonb_build_object('num', v_num, 'token', v_tok, 'day', v_day, 'service', s.code, 'name', s.name, 'unit', s.unit_word, 'prefix', s.prefix);
end $$;

create or replace function public.opd_vq_transfer(p_id bigint, p_to integer)
returns void language plpgsql security definer set search_path to '' as $$
declare t public.opd_vq_tickets; w public.opd_vq_windows;
begin
  if not public.opd_has_perm('vq_nurse') then raise exception 'Not authorized'; end if;
  select * into t from public.opd_vq_tickets where id = p_id and status = 'called' and day = public.opd_vq_today() for update;
  if not found then return; end if;
  select * into w from public.opd_vq_windows where service = t.service and window_no = p_to;
  if not found or not w.is_open or w.nurse_id is distinct from auth.uid() then raise exception 'افتح شباكك باسمك أولاً'; end if;
  if exists (select 1 from public.opd_vq_tickets where day = public.opd_vq_today() and service = t.service and status = 'called' and window_no = p_to) then
    raise exception 'أنهِ الرقم اللي عندك أولاً';
  end if;
  if t.window_no = p_to then return; end if;
  update public.opd_vq_tickets set window_no = p_to, nurse_id = auth.uid(), nurse_name = w.nurse_name, called_at = now(),
         recalls = recalls + 1, transferred_from = t.window_no where id = p_id;
  update public.opd_vq_windows set last_action_at = now() where service = t.service and window_no = p_to;
  insert into public.opd_vq_window_log (service, window_no, event, nurse_name, by_name) values (t.service, p_to, 'transfer_in', w.nurse_name, w.nurse_name);
end $$;

create or replace function public.opd_vq_waiting_count()
returns integer language sql stable security definer set search_path to '' as $$
  select case when public.opd_vq_can_see() then
    (select count(*)::int from public.opd_vq_tickets where day = public.opd_vq_today() and status = 'waiting') end;
$$;

create or replace function public.opd_vq_window_close(p_window integer, p_service text default 'vitals')
returns void language plpgsql security definer set search_path to '' as $$
declare w public.opd_vq_windows; v_by text := coalesce(public.opd_my_full_name(), 'غير مسجل'); s public.opd_vq_services := public.opd_vq_svc(p_service);
begin
  select * into w from public.opd_vq_windows where service = s.code and window_no = p_window for update;
  if not found then raise exception 'رقم % غير صحيح', s.unit_word; end if;
  if not (w.nurse_id = auth.uid() and public.opd_has_perm('vq_nurse')) and not public.opd_has_perm('vq_supervise') then
    raise exception 'Not authorized';
  end if;
  if not w.is_open then return; end if;
  update public.opd_vq_tickets set status = 'waiting', called_at = null, window_no = null, nurse_id = null, nurse_name = null
   where day = public.opd_vq_today() and service = s.code and status = 'called' and window_no = p_window;
  update public.opd_vq_windows set is_open = false, nurse_id = null, nurse_name = null, escalated_at = null where service = s.code and window_no = p_window;
  insert into public.opd_vq_window_log (service, window_no, event, nurse_name, by_name) values (s.code, p_window, 'close', w.nurse_name, v_by);
end $$;

-- فتح شباك/غرفة: الموظف له وحدة مفتوحة واحدة في كل الأقسام (يقفل غيرها تلقائياً)
create or replace function public.opd_vq_window_open(p_window integer, p_service text default 'vitals')
returns void language plpgsql security definer set search_path to '' as $$
declare w public.opd_vq_windows; v_name text := coalesce(public.opd_my_full_name(), 'غير مسجل'); s public.opd_vq_services := public.opd_vq_svc(p_service);
begin
  if not public.opd_has_perm('vq_nurse') then raise exception 'Not authorized'; end if;
  if not s.active then raise exception 'القسم % غير مفعّل', s.name; end if;
  select * into w from public.opd_vq_windows where service = s.code and window_no = p_window for update;
  if not found then raise exception 'رقم % غير صحيح', s.unit_word; end if;
  if w.is_open and w.nurse_id is distinct from auth.uid() then
    raise exception '% % مفتوح باسم %. اطلب منه يقفله أو من المشرف', s.unit_word, p_window, w.nurse_name;
  end if;
  update public.opd_vq_tickets set status = 'waiting', called_at = null, window_no = null, nurse_id = null, nurse_name = null
   where day = public.opd_vq_today() and status = 'called' and nurse_id = auth.uid() and not (service = s.code and window_no = p_window);
  update public.opd_vq_windows set is_open = false, nurse_id = null, nurse_name = null, escalated_at = null
   where nurse_id = auth.uid() and not (service = s.code and window_no = p_window);
  update public.opd_vq_windows set is_open = true, nurse_id = auth.uid(), nurse_name = v_name,
         opened_at = case when w.is_open then w.opened_at else now() end, last_action_at = now(), escalated_at = null
   where service = s.code and window_no = p_window;
  if not w.is_open then insert into public.opd_vq_window_log (service, window_no, event, nurse_name, by_name) values (s.code, p_window, 'open', v_name, v_name); end if;
end $$;

-- الصلاحيات
revoke all on function public.opd_vq_services_list() from public;
revoke all on function public.opd_vq_service_save(text, text, text, text, integer, boolean, integer) from public, anon;
revoke all on function public.opd_vq_board(text) from public, anon;
revoke all on function public.opd_vq_estimate(integer, text) from public, anon, authenticated;
revoke all on function public.opd_vq_issue(text) from public, anon;
revoke all on function public.opd_vq_my_issued() from public, anon;
revoke all on function public.opd_vq_next(integer, text) from public, anon;
revoke all on function public.opd_vq_overview(text) from public, anon;
revoke all on function public.opd_vq_stats(date, date, text) from public, anon;
revoke all on function public.opd_vq_window_close(integer, text) from public, anon;
revoke all on function public.opd_vq_window_open(integer, text) from public, anon;
revoke all on function public.opd_vq_display(text) from public;
revoke all on function public.opd_vq_take(text, text) from public;
grant execute on function public.opd_vq_services_list() to anon, authenticated;
grant execute on function public.opd_vq_display(text) to anon, authenticated;
grant execute on function public.opd_vq_take(text, text) to anon, authenticated;
grant execute on function public.opd_vq_service_save(text, text, text, text, integer, boolean, integer) to authenticated;
grant execute on function public.opd_vq_board(text) to authenticated;
grant execute on function public.opd_vq_issue(text) to authenticated;
grant execute on function public.opd_vq_my_issued() to authenticated;
grant execute on function public.opd_vq_next(integer, text) to authenticated;
grant execute on function public.opd_vq_overview(text) to authenticated;
grant execute on function public.opd_vq_stats(date, date, text) to authenticated;
grant execute on function public.opd_vq_window_close(integer, text) to authenticated;
grant execute on function public.opd_vq_window_open(integer, text) to authenticated;
