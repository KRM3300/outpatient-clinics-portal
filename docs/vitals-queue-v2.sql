-- العلامات الحيوية: جهاز الاستقبال + إنتاجية الممرضين (14-12-2026)
-- مصدر الرقم: phone (جوال المراجع) أو kiosk (جهاز الاستقبال: تابلت أو جوال الأمن). لا بيانات مريض.

alter table public.opd_vq_tickets add column if not exists source text not null default 'phone';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'opd_vq_tickets_source_check') then
    alter table public.opd_vq_tickets add constraint opd_vq_tickets_source_check check (source in ('phone', 'kiosk'));
  end if;
end $$;

drop function if exists public.opd_vq_take();
create or replace function public.opd_vq_take(p_source text default 'phone') returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v_day date := public.opd_vq_today(); v_h int := extract(hour from now() at time zone 'Asia/Riyadh'); v_num int; v_tok uuid;
  v_src text := case when p_source = 'kiosk' then 'kiosk' else 'phone' end;
begin
  if v_h < 7 or v_h >= 20 then raise exception 'الخدمة متاحة من 7 صباحاً إلى 8 مساءً'; end if;
  if (select count(*) from public.opd_vq_tickets where created_at > now() - interval '1 minute') >= 40 then
    raise exception 'ضغط عالٍ على الخدمة، حاول بعد دقيقة';
  end if;
  perform pg_advisory_xact_lock(hashtext('opd_vq_' || v_day::text));
  select coalesce(max(num), 0) + 1 into v_num from public.opd_vq_tickets where day = v_day;
  insert into public.opd_vq_tickets (day, num, source) values (v_day, v_num, v_src) returning token into v_tok;
  return jsonb_build_object('num', v_num, 'token', v_tok, 'day', v_day);
end $fn$;
revoke all on function public.opd_vq_take(text) from public;
grant execute on function public.opd_vq_take(text) to anon, authenticated;

create or replace function public.opd_vq_board() returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare v_day date := public.opd_vq_today();
begin
  if not public.opd_has_perm('vq_nurse') then raise exception 'Not authorized'; end if;
  return jsonb_build_object(
    'waiting', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'num', num, 'at', created_at, 'src', source) order by num)
                 from public.opd_vq_tickets where day = v_day and status = 'waiting'), '[]'::jsonb),
    'called', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'num', num, 'window', window_no, 'nurse', nurse_name, 'at', called_at, 'recalls', recalls,
                 'src', source, 'mine', nurse_id = auth.uid()) order by window_no)
                 from public.opd_vq_tickets where day = v_day and status = 'called'), '[]'::jsonb),
    'done', (select count(*) from public.opd_vq_tickets where day = v_day and status = 'done'),
    'noshow', (select count(*) from public.opd_vq_tickets where day = v_day and status = 'noshow'),
    'avg_wait', (select round(avg(extract(epoch from called_at - created_at)) / 60.0, 1) from public.opd_vq_tickets where day = v_day and called_at is not null),
    'me', public.opd_my_full_name());
end $fn$;

-- إنتاجية الممرضين: لصفحة «إنتاجية الموظفين» (صلاحية prod_view أو المدير)
-- ساعات الشباك = من أول نداء إلى آخر إنهاء في كل يوم. الفراغ = الوقت بين إنهاء مراجع ونداء التالي والدور فيه منتظرين.
create or replace function public.opd_vq_productivity(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if not public.opd_has_perm('prod_view') then raise exception 'Not authorized'; end if;
  return (
    with t as (
      select nurse_name, day, called_at, coalesce(done_at, called_at) as end_at, status, done_at,
             lag(coalesce(done_at, called_at)) over (partition by nurse_name, day order by called_at) as prev_end
      from public.opd_vq_tickets
      where day between p_from and p_to and nurse_name is not null and called_at is not null and status in ('called', 'done', 'noshow')
    ), g as (
      select t.*, case when prev_end is not null and called_at > prev_end and exists (
                  select 1 from public.opd_vq_tickets w where w.day = t.day and w.created_at <= t.prev_end
                    and coalesce(w.called_at, w.done_at, 'infinity'::timestamptz) > t.prev_end)
               then extract(epoch from called_at - prev_end) else 0 end as idle_s
      from t
    ), d as (
      select nurse_name, day, extract(epoch from max(end_at) - min(called_at)) as span_s from t group by nurse_name, day
    ), n as (
      select g.nurse_name,
             count(*) filter (where status = 'done') as served,
             count(*) filter (where status = 'noshow') as noshow,
             round(avg(extract(epoch from done_at - called_at)) filter (where status = 'done') / 60.0, 1) as avg_service,
             round(sum(idle_s) / 60.0) as idle_min,
             (select sum(span_s) from d where d.nurse_name = g.nurse_name) as span_s
      from g group by g.nurse_name
    )
    select jsonb_build_object(
      'total', (select count(*) from public.opd_vq_tickets where day between p_from and p_to),
      'served', (select count(*) from public.opd_vq_tickets where day between p_from and p_to and status = 'done'),
      'kiosk', (select count(*) from public.opd_vq_tickets where day between p_from and p_to and source = 'kiosk'),
      'avg_wait', (select round(avg(extract(epoch from called_at - created_at)) / 60.0, 1) from public.opd_vq_tickets where day between p_from and p_to and called_at is not null),
      'nurses', coalesce((select jsonb_agg(jsonb_build_object(
          'name', nurse_name, 'served', served, 'noshow', noshow, 'avg_service', avg_service, 'idle_min', idle_min,
          'hours', round(span_s / 3600.0, 1),
          'per_hour', case when span_s >= 600 then round(served / (span_s / 3600.0), 1) end) order by served desc) from n), '[]'::jsonb)));
end $fn$;
revoke all on function public.opd_vq_productivity(date, date) from public, anon;
grant execute on function public.opd_vq_productivity(date, date) to authenticated;

-- الإحصائية للمدير: نفسها + المصدر (جوال / جهاز الاستقبال)
create or replace function public.opd_vq_stats(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return jsonb_build_object(
    'total', (select count(*) from public.opd_vq_tickets where day between p_from and p_to),
    'kiosk', (select count(*) from public.opd_vq_tickets where day between p_from and p_to and source = 'kiosk'),
    'done', (select count(*) from public.opd_vq_tickets where day between p_from and p_to and status = 'done'),
    'noshow', (select count(*) from public.opd_vq_tickets where day between p_from and p_to and status = 'noshow'),
    'cancelled', (select count(*) from public.opd_vq_tickets where day between p_from and p_to and status = 'cancelled'),
    'avg_wait', (select round(avg(extract(epoch from called_at - created_at)) / 60.0, 1) from public.opd_vq_tickets where day between p_from and p_to and called_at is not null),
    'max_wait', (select round(max(extract(epoch from called_at - created_at)) / 60.0, 1) from public.opd_vq_tickets where day between p_from and p_to and called_at is not null),
    'avg_service', (select round(avg(extract(epoch from done_at - called_at)) / 60.0, 1) from public.opd_vq_tickets where day between p_from and p_to and status = 'done'),
    'by_window', coalesce((select jsonb_agg(x order by (x->>'window')::int) from (
        select jsonb_build_object('window', window_no, 'served', count(*) filter (where status = 'done')) x
        from public.opd_vq_tickets where day between p_from and p_to and window_no is not null group by window_no) s), '[]'::jsonb),
    'by_hour', coalesce((select jsonb_agg(x order by (x->>'hour')::int) from (
        select jsonb_build_object('hour', extract(hour from created_at at time zone 'Asia/Riyadh')::int, 'taken', count(*),
               'avg_wait', round(avg(extract(epoch from called_at - created_at)) filter (where called_at is not null) / 60.0, 1)) x
        from public.opd_vq_tickets where day between p_from and p_to group by extract(hour from created_at at time zone 'Asia/Riyadh')) s), '[]'::jsonb),
    'by_day', coalesce((select jsonb_agg(x order by x->>'day') from (
        select jsonb_build_object('day', day, 'taken', count(*), 'done', count(*) filter (where status = 'done'), 'kiosk', count(*) filter (where source = 'kiosk'),
               'avg_wait', round(avg(extract(epoch from called_at - created_at)) filter (where called_at is not null) / 60.0, 1)) x
        from public.opd_vq_tickets where day between p_from and p_to group by day) s), '[]'::jsonb));
end $fn$;

-- ===== ساعات أخذ الرقم (14-12-2026): إعداد واحد يغيّره المدير بدون تعديل كود =====
-- الآن: بدون تقييد (للتجربة). عند التشغيل: update public.opd_vq_settings set enforce_hours = true; (من 7 ص إلى 7 م)
create table if not exists public.opd_vq_settings (
  id smallint primary key default 1 check (id = 1),
  enforce_hours boolean not null default false,
  open_hour smallint not null default 7,
  close_hour smallint not null default 19
);
insert into public.opd_vq_settings (id) values (1) on conflict (id) do nothing;
alter table public.opd_vq_settings enable row level security;
revoke all on table public.opd_vq_settings from public, anon, authenticated;

create or replace function public.opd_vq_take(p_source text default 'phone') returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v_day date := public.opd_vq_today(); v_h int := extract(hour from now() at time zone 'Asia/Riyadh'); v_num int; v_tok uuid;
  v_src text := case when p_source = 'kiosk' then 'kiosk' else 'phone' end; s public.opd_vq_settings;
begin
  select * into s from public.opd_vq_settings where id = 1;
  if s.enforce_hours and (v_h < s.open_hour or v_h >= s.close_hour) then
    raise exception 'الخدمة متاحة من % صباحاً إلى % مساءً', s.open_hour, s.close_hour - 12;
  end if;
  if (select count(*) from public.opd_vq_tickets where created_at > now() - interval '1 minute') >= 40 then
    raise exception 'ضغط عالٍ على الخدمة، حاول بعد دقيقة';
  end if;
  perform pg_advisory_xact_lock(hashtext('opd_vq_' || v_day::text));
  select coalesce(max(num), 0) + 1 into v_num from public.opd_vq_tickets where day = v_day;
  insert into public.opd_vq_tickets (day, num, source) values (v_day, v_num, v_src) returning token into v_tok;
  return jsonb_build_object('num', v_num, 'token', v_tok, 'day', v_day);
end $fn$;
-- العلامات الحيوية: إصدار رقم مطبوع من الاستقبال (14-12-2026)
do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('vq_issue' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check ' || replace(d, ']', ', ''vq_issue''::text]');
  end if;
end $$;

alter table public.opd_vq_tickets drop constraint if exists opd_vq_tickets_source_check;
alter table public.opd_vq_tickets add constraint opd_vq_tickets_source_check check (source in ('phone', 'kiosk', 'reception'));
alter table public.opd_vq_tickets add column if not exists issued_by text;

-- إصدار رقم من الاستقبال (صلاحية vq_issue): يرجع الرقم والرمز لطباعة القسيمة. لا يقيده وقت الخدمة.
create or replace function public.opd_vq_issue() returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v_day date := public.opd_vq_today(); v_num int; v_tok uuid; v_at timestamptz;
begin
  if not public.opd_has_perm('vq_issue') then raise exception 'Not authorized'; end if;
  perform pg_advisory_xact_lock(hashtext('opd_vq_' || v_day::text));
  select coalesce(max(num), 0) + 1 into v_num from public.opd_vq_tickets where day = v_day;
  insert into public.opd_vq_tickets (day, num, source, issued_by)
  values (v_day, v_num, 'reception', coalesce(public.opd_my_full_name(), 'غير مسجل'))
  returning token, created_at into v_tok, v_at;
  return jsonb_build_object('num', v_num, 'token', v_tok, 'day', v_day, 'at', v_at,
    'ahead', (select count(*) from public.opd_vq_tickets where day = v_day and status = 'waiting' and num < v_num));
end $fn$;
revoke all on function public.opd_vq_issue() from public, anon;
grant execute on function public.opd_vq_issue() to authenticated;

-- آخر الأرقام التي أصدرها الموظف اليوم (لإعادة الطباعة)
create or replace function public.opd_vq_my_issued() returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if not public.opd_has_perm('vq_issue') then raise exception 'Not authorized'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('num', num, 'token', token, 'at', created_at, 'status', status) order by num desc)
    from (select * from public.opd_vq_tickets where day = public.opd_vq_today() and source = 'reception'
          and issued_by = public.opd_my_full_name() order by num desc limit 15) s), '[]'::jsonb);
end $fn$;
revoke all on function public.opd_vq_my_issued() from public, anon;
grant execute on function public.opd_vq_my_issued() to authenticated;

-- الإحصائية والإنتاجية: «بدون جوال» = جهاز الاستقبال + قسيمة الاستقبال (source <> 'phone')
do $$
declare f text; d text;
begin
  foreach f in array array['public.opd_vq_stats(date,date)','public.opd_vq_productivity(date,date)'] loop
    d := pg_get_functiondef(f::regprocedure);
    d := replace(d, 'source = ''kiosk''', 'source <> ''phone''');
    execute d;
  end loop;
end $$;
