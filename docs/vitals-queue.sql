-- أرقام الانتظار لمحطة العلامات الحيوية (14-12-2026)
-- المراجع يمسح الباركود ويأخذ رقماً بدون أي بيانات شخصية. الممرضة في الشباك (1–4) تنادي الرقم التالي.
-- السجل: رقم الدور، وقت الأخذ، وقت النداء، وقت الانتهاء، الشباك، اسم الممرض/ة. لا اسم مريض ولا هوية.
-- الصلاحية: vq_nurse (شباك النداء). الإحصائيات بالأسماء للمدير فقط.

-- ===== 1. الصلاحية =====
do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('vq_nurse' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check ' || replace(d, ']', ', ''vq_nurse''::text]');
  end if;
end $$;

-- ===== 2. الجدول =====
create table if not exists public.opd_vq_tickets (
  id bigserial primary key,
  day date not null default ((now() at time zone 'Asia/Riyadh')::date),
  num integer not null,
  token uuid not null default gen_random_uuid() unique,
  status text not null default 'waiting' check (status in ('waiting', 'called', 'done', 'noshow', 'cancelled')),
  created_at timestamptz not null default now(),
  called_at timestamptz,
  done_at timestamptz,
  window_no smallint check (window_no between 1 and 4),
  nurse_id uuid,
  nurse_name text,
  recalls smallint not null default 0,
  unique (day, num)
);
create index if not exists opd_vq_tickets_day_status on public.opd_vq_tickets (day, status, num);
alter table public.opd_vq_tickets enable row level security;
revoke all on table public.opd_vq_tickets from public, anon, authenticated;
revoke all on sequence public.opd_vq_tickets_id_seq from public, anon, authenticated;

create or replace function public.opd_vq_today() returns date
language sql stable set search_path = '' as $$ select (now() at time zone 'Asia/Riyadh')::date $$;

-- ===== 3. المراجع (بدون دخول) =====
-- أخذ رقم: من 7:00 ص إلى 8:00 م، وحد أعلى 40 رقم بالدقيقة لمنع العبث
create or replace function public.opd_vq_take() returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v_day date := public.opd_vq_today(); v_h int := extract(hour from now() at time zone 'Asia/Riyadh'); v_num int; v_tok uuid;
begin
  if v_h < 7 or v_h >= 20 then raise exception 'الخدمة متاحة من 7 صباحاً إلى 8 مساءً'; end if;
  if (select count(*) from public.opd_vq_tickets where created_at > now() - interval '1 minute') >= 40 then
    raise exception 'ضغط عالٍ على الخدمة، حاول بعد دقيقة';
  end if;
  perform pg_advisory_xact_lock(hashtext('opd_vq_' || v_day::text));
  select coalesce(max(num), 0) + 1 into v_num from public.opd_vq_tickets where day = v_day;
  insert into public.opd_vq_tickets (day, num) values (v_day, v_num) returning token into v_tok;
  return jsonb_build_object('num', v_num, 'token', v_tok, 'day', v_day);
end $fn$;

-- حالة رقمي: الحالة، الشباك، كم قبلي
create or replace function public.opd_vq_status(p_token uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare t public.opd_vq_tickets;
begin
  select * into t from public.opd_vq_tickets where token = p_token and day = public.opd_vq_today();
  if not found then return null; end if;
  return jsonb_build_object('num', t.num, 'status', t.status, 'window', t.window_no, 'recalls', t.recalls,
    'ahead', (select count(*) from public.opd_vq_tickets w where w.day = t.day and w.status = 'waiting' and w.num < t.num),
    'open', (select count(distinct window_no) from public.opd_vq_tickets c where c.day = t.day and c.called_at > now() - interval '30 minutes'));
end $fn$;

-- المراجع يلغي رقمه وهو بالانتظار
create or replace function public.opd_vq_cancel(p_token uuid) returns void
language sql security definer set search_path = '' as $$
  update public.opd_vq_tickets set status = 'cancelled', done_at = now()
  where token = p_token and day = public.opd_vq_today() and status = 'waiting';
$$;

-- شاشة الصالة: آخر نداء لكل شباك وعدد المنتظرين (أرقام فقط)
create or replace function public.opd_vq_display() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'windows', coalesce((select jsonb_agg(x order by x->>'window') from (
        select distinct on (window_no) jsonb_build_object('window', window_no, 'num', num, 'at', called_at, 'recalls', recalls) x
        from public.opd_vq_tickets where day = public.opd_vq_today() and status = 'called' and window_no is not null
        order by window_no, called_at desc) s), '[]'::jsonb),
    'last', (select jsonb_build_object('window', window_no, 'num', num, 'at', called_at, 'recalls', recalls)
             from public.opd_vq_tickets where day = public.opd_vq_today() and called_at is not null and status in ('called')
             order by called_at desc limit 1),
    'waiting', (select count(*) from public.opd_vq_tickets where day = public.opd_vq_today() and status = 'waiting'));
$$;

-- ===== 4. الشباك (صلاحية vq_nurse) =====
create or replace function public.opd_vq_board() returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare v_day date := public.opd_vq_today();
begin
  if not public.opd_has_perm('vq_nurse') then raise exception 'Not authorized'; end if;
  return jsonb_build_object(
    'waiting', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'num', num, 'at', created_at) order by num)
                 from public.opd_vq_tickets where day = v_day and status = 'waiting'), '[]'::jsonb),
    'called', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'num', num, 'window', window_no, 'nurse', nurse_name, 'at', called_at, 'recalls', recalls,
                 'mine', nurse_id = auth.uid()) order by window_no)
                 from public.opd_vq_tickets where day = v_day and status = 'called'), '[]'::jsonb),
    'done', (select count(*) from public.opd_vq_tickets where day = v_day and status = 'done'),
    'noshow', (select count(*) from public.opd_vq_tickets where day = v_day and status = 'noshow'),
    'avg_wait', (select round(avg(extract(epoch from called_at - created_at)) / 60.0, 1) from public.opd_vq_tickets where day = v_day and called_at is not null),
    'me', public.opd_my_full_name());
end $fn$;

-- نداء التالي: يُنهي رقم الشباك الحالي (تم) ثم ينادي أصغر رقم منتظر
create or replace function public.opd_vq_next(p_window integer) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v_day date := public.opd_vq_today(); t public.opd_vq_tickets;
begin
  if not public.opd_has_perm('vq_nurse') then raise exception 'Not authorized'; end if;
  if p_window is null or p_window not between 1 and 4 then raise exception 'رقم الشباك غير صحيح'; end if;
  update public.opd_vq_tickets set status = 'done', done_at = now()
   where day = v_day and status = 'called' and window_no = p_window;
  select * into t from public.opd_vq_tickets where day = v_day and status = 'waiting' order by num limit 1 for update skip locked;
  if not found then return null; end if;
  update public.opd_vq_tickets set status = 'called', called_at = now(), window_no = p_window,
         nurse_id = auth.uid(), nurse_name = coalesce(public.opd_my_full_name(), 'غير مسجل')
   where id = t.id;
  return jsonb_build_object('id', t.id, 'num', t.num, 'window', p_window);
end $fn$;

-- إجراء على رقم منادى: تم / لم يحضر / إعادة نداء / إرجاع للانتظار
create or replace function public.opd_vq_act(p_id bigint, p_action text) returns void
language plpgsql security definer set search_path = '' as $fn$
begin
  if not public.opd_has_perm('vq_nurse') then raise exception 'Not authorized'; end if;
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
end $fn$;

-- ===== 5. الإحصائية (المدير فقط، فيها أسماء الممرضين) =====
create or replace function public.opd_vq_stats(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return jsonb_build_object(
    'total', (select count(*) from public.opd_vq_tickets where day between p_from and p_to),
    'done', (select count(*) from public.opd_vq_tickets where day between p_from and p_to and status = 'done'),
    'noshow', (select count(*) from public.opd_vq_tickets where day between p_from and p_to and status = 'noshow'),
    'cancelled', (select count(*) from public.opd_vq_tickets where day between p_from and p_to and status = 'cancelled'),
    'avg_wait', (select round(avg(extract(epoch from called_at - created_at)) / 60.0, 1) from public.opd_vq_tickets where day between p_from and p_to and called_at is not null),
    'max_wait', (select round(max(extract(epoch from called_at - created_at)) / 60.0, 1) from public.opd_vq_tickets where day between p_from and p_to and called_at is not null),
    'avg_service', (select round(avg(extract(epoch from done_at - called_at)) / 60.0, 1) from public.opd_vq_tickets where day between p_from and p_to and status = 'done'),
    'by_nurse', coalesce((select jsonb_agg(x order by (x->>'served')::int desc) from (
        select jsonb_build_object('nurse', nurse_name, 'served', count(*) filter (where status = 'done'), 'noshow', count(*) filter (where status = 'noshow'),
               'avg_service', round(avg(extract(epoch from done_at - called_at)) filter (where status = 'done') / 60.0, 1)) x
        from public.opd_vq_tickets where day between p_from and p_to and nurse_name is not null group by nurse_name) s), '[]'::jsonb),
    'by_window', coalesce((select jsonb_agg(x order by (x->>'window')::int) from (
        select jsonb_build_object('window', window_no, 'served', count(*) filter (where status = 'done')) x
        from public.opd_vq_tickets where day between p_from and p_to and window_no is not null group by window_no) s), '[]'::jsonb),
    'by_hour', coalesce((select jsonb_agg(x order by (x->>'hour')::int) from (
        select jsonb_build_object('hour', extract(hour from created_at at time zone 'Asia/Riyadh')::int, 'taken', count(*),
               'avg_wait', round(avg(extract(epoch from called_at - created_at)) filter (where called_at is not null) / 60.0, 1)) x
        from public.opd_vq_tickets where day between p_from and p_to group by extract(hour from created_at at time zone 'Asia/Riyadh')) s), '[]'::jsonb),
    'by_day', coalesce((select jsonb_agg(x order by x->>'day') from (
        select jsonb_build_object('day', day, 'taken', count(*), 'done', count(*) filter (where status = 'done'),
               'avg_wait', round(avg(extract(epoch from called_at - created_at)) filter (where called_at is not null) / 60.0, 1)) x
        from public.opd_vq_tickets where day between p_from and p_to group by day) s), '[]'::jsonb));
end $fn$;

-- ===== 6. منح التنفيذ =====
do $$
declare f text;
begin
  foreach f in array array['opd_vq_take()', 'opd_vq_status(uuid)', 'opd_vq_cancel(uuid)', 'opd_vq_display()'] loop
    execute 'revoke all on function public.' || f || ' from public';
    execute 'grant execute on function public.' || f || ' to anon, authenticated';
  end loop;
  foreach f in array array['opd_vq_board()', 'opd_vq_next(integer)', 'opd_vq_act(bigint,text)', 'opd_vq_stats(date,date)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
  execute 'revoke all on function public.opd_vq_today() from public';
  execute 'grant execute on function public.opd_vq_today() to anon, authenticated';
end $$;
