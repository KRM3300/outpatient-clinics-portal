-- العلامات الحيوية: فتح وقفل الشبابيك، لوحة المتابعة، التصعيد للمشرف، التحويل بين الشبابيك (14-12-2026)
-- التصميم «خدمة انتظار»: العلامات الحيوية أول خدمة (vitals)، وتنضاف عيادة أو قسم لاحقاً كصف في opd_vq_services.

-- ===== 1. الصلاحية vq_supervise (مشرف الشبابيك: يشوف اللوحة والتصعيد ويقفل الشباك المتوقف) =====
do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('vq_supervise' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check ' || replace(d, ']', ', ''vq_supervise''::text]');
  end if;
end $$;

-- ===== 2. الخدمات والشبابيك =====
create table if not exists public.opd_vq_services (
  code text primary key,
  name text not null,
  windows smallint not null check (windows between 1 and 20),
  stuck_minutes smallint not null default 15,
  active boolean not null default true
);
insert into public.opd_vq_services (code, name, windows) values ('vitals', 'العلامات الحيوية', 4) on conflict (code) do nothing;

alter table public.opd_vq_tickets add column if not exists service text not null default 'vitals';
alter table public.opd_vq_tickets add column if not exists transferred_from smallint;

create table if not exists public.opd_vq_windows (
  service text not null references public.opd_vq_services(code),
  window_no smallint not null,
  is_open boolean not null default false,
  nurse_id uuid,
  nurse_name text,
  opened_at timestamptz,
  last_action_at timestamptz,
  escalated_at timestamptz,
  primary key (service, window_no)
);
insert into public.opd_vq_windows (service, window_no)
  select 'vitals', g from generate_series(1, 4) g on conflict do nothing;

-- سجل الشبابيك (فتح / قفل / تصعيد / تحويل) للإحصائية والمراجعة
create table if not exists public.opd_vq_window_log (
  id bigserial primary key,
  service text not null default 'vitals',
  window_no smallint not null,
  event text not null check (event in ('open', 'close', 'auto_close', 'escalate', 'transfer_in')),
  nurse_name text,
  by_name text,
  at timestamptz not null default now()
);
alter table public.opd_vq_services enable row level security;
alter table public.opd_vq_windows enable row level security;
alter table public.opd_vq_window_log enable row level security;
revoke all on table public.opd_vq_services, public.opd_vq_windows, public.opd_vq_window_log from public, anon, authenticated;
revoke all on sequence public.opd_vq_window_log_id_seq from public, anon, authenticated;

create or replace function public.opd_vq_can_see() returns boolean
language sql stable security definer set search_path = '' as $$
  select public.opd_has_perm('vq_nurse') or public.opd_has_perm('vq_supervise') or public.opd_has_perm('vq_issue');
$$;

-- ===== 3. فتح وقفل الشباك =====
create or replace function public.opd_vq_window_open(p_window integer) returns void
language plpgsql security definer set search_path = '' as $fn$
declare w public.opd_vq_windows; v_name text := coalesce(public.opd_my_full_name(), 'غير مسجل');
begin
  if not public.opd_has_perm('vq_nurse') then raise exception 'Not authorized'; end if;
  select * into w from public.opd_vq_windows where service = 'vitals' and window_no = p_window for update;
  if not found then raise exception 'رقم الشباك غير صحيح'; end if;
  if w.is_open and w.nurse_id is distinct from auth.uid() then
    raise exception 'الشباك % مفتوح باسم %. اطلب منه يقفله أو من المشرف', p_window, w.nurse_name;
  end if;
  -- الممرض/ة يمسك شباك واحد فقط: يقفل أي شباك ثاني باسمه
  update public.opd_vq_tickets set status = 'waiting', called_at = null, window_no = null, nurse_id = null, nurse_name = null
   where day = public.opd_vq_today() and status = 'called' and nurse_id = auth.uid() and window_no <> p_window;
  update public.opd_vq_windows set is_open = false, nurse_id = null, nurse_name = null, escalated_at = null
   where service = 'vitals' and nurse_id = auth.uid() and window_no <> p_window;
  update public.opd_vq_windows set is_open = true, nurse_id = auth.uid(), nurse_name = v_name,
         opened_at = case when w.is_open then w.opened_at else now() end, last_action_at = now(), escalated_at = null
   where service = 'vitals' and window_no = p_window;
  if not w.is_open then insert into public.opd_vq_window_log (window_no, event, nurse_name, by_name) values (p_window, 'open', v_name, v_name); end if;
end $fn$;

-- القفل: صاحب الشباك أو المشرف. الرقم المنادى عند الشباك يرجع أول الدور.
create or replace function public.opd_vq_window_close(p_window integer) returns void
language plpgsql security definer set search_path = '' as $fn$
declare w public.opd_vq_windows; v_by text := coalesce(public.opd_my_full_name(), 'غير مسجل');
begin
  select * into w from public.opd_vq_windows where service = 'vitals' and window_no = p_window for update;
  if not found then raise exception 'رقم الشباك غير صحيح'; end if;
  if not (w.nurse_id = auth.uid() and public.opd_has_perm('vq_nurse')) and not public.opd_has_perm('vq_supervise') then
    raise exception 'Not authorized';
  end if;
  if not w.is_open then return; end if;
  update public.opd_vq_tickets set status = 'waiting', called_at = null, window_no = null, nurse_id = null, nurse_name = null
   where day = public.opd_vq_today() and status = 'called' and window_no = p_window;
  update public.opd_vq_windows set is_open = false, nurse_id = null, nurse_name = null, escalated_at = null where service = 'vitals' and window_no = p_window;
  insert into public.opd_vq_window_log (window_no, event, nurse_name, by_name) values (p_window, 'close', w.nurse_name, v_by);
end $fn$;

-- ===== 4. النداء والإجراءات: لازم الشباك مفتوح باسمك =====
create or replace function public.opd_vq_next(p_window integer) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v_day date := public.opd_vq_today(); t public.opd_vq_tickets; w public.opd_vq_windows;
begin
  if not public.opd_has_perm('vq_nurse') then raise exception 'Not authorized'; end if;
  select * into w from public.opd_vq_windows where service = 'vitals' and window_no = p_window;
  if not found or not w.is_open or w.nurse_id is distinct from auth.uid() then raise exception 'افتح الشباك % باسمك أولاً', p_window; end if;
  update public.opd_vq_tickets set status = 'done', done_at = now()
   where day = v_day and status = 'called' and window_no = p_window;
  update public.opd_vq_windows set last_action_at = now(), escalated_at = null where service = 'vitals' and window_no = p_window;
  select * into t from public.opd_vq_tickets where day = v_day and status = 'waiting' order by num limit 1 for update skip locked;
  if not found then return null; end if;
  update public.opd_vq_tickets set status = 'called', called_at = now(), window_no = p_window,
         nurse_id = auth.uid(), nurse_name = w.nurse_name
   where id = t.id;
  return jsonb_build_object('id', t.id, 'num', t.num, 'window', p_window);
end $fn$;

create or replace function public.opd_vq_act(p_id bigint, p_action text) returns void
language plpgsql security definer set search_path = '' as $fn$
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
    update public.opd_vq_windows set last_action_at = now(), escalated_at = null where service = 'vitals' and window_no = t.window_no;
  end if;
end $fn$;

-- تحويل رقم منادى من شباك متوقف إلى شباكي (شباكي مفتوح وما عندي أحد)
create or replace function public.opd_vq_transfer(p_id bigint, p_to integer) returns void
language plpgsql security definer set search_path = '' as $fn$
declare t public.opd_vq_tickets; w public.opd_vq_windows;
begin
  if not public.opd_has_perm('vq_nurse') then raise exception 'Not authorized'; end if;
  select * into w from public.opd_vq_windows where service = 'vitals' and window_no = p_to;
  if not found or not w.is_open or w.nurse_id is distinct from auth.uid() then raise exception 'افتح شباكك باسمك أولاً'; end if;
  if exists (select 1 from public.opd_vq_tickets where day = public.opd_vq_today() and status = 'called' and window_no = p_to) then
    raise exception 'أنهِ الرقم اللي عندك أولاً';
  end if;
  select * into t from public.opd_vq_tickets where id = p_id and status = 'called' and day = public.opd_vq_today() for update;
  if not found or t.window_no = p_to then return; end if;
  update public.opd_vq_tickets set window_no = p_to, nurse_id = auth.uid(), nurse_name = w.nurse_name, called_at = now(),
         recalls = recalls + 1, transferred_from = t.window_no where id = p_id;
  update public.opd_vq_windows set last_action_at = now() where service = 'vitals' and window_no = p_to;
  insert into public.opd_vq_window_log (window_no, event, nurse_name, by_name) values (p_to, 'transfer_in', w.nurse_name, w.nurse_name);
end $fn$;

-- ===== 5. لوحة المتابعة (الممرضين والمشرف والاستقبال) + التصعيد =====
-- الشباك «متوقف»: مفتوح، والدور فيه منتظرين، وما صار عليه أي إجراء من 15 دقيقة. يُسجَّل التصعيد مرة واحدة.
create or replace function public.opd_vq_overview() returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v_day date := public.opd_vq_today(); v_wait int; v_stuck int;
begin
  if not public.opd_vq_can_see() then raise exception 'Not authorized'; end if;
  select stuck_minutes into v_stuck from public.opd_vq_services where code = 'vitals';
  select count(*) into v_wait from public.opd_vq_tickets where day = v_day and service = 'vitals' and status = 'waiting';
  with s as (
    update public.opd_vq_windows set escalated_at = now()
     where service = 'vitals' and is_open and escalated_at is null and v_wait > 0
       and last_action_at < now() - make_interval(mins => v_stuck)
    returning window_no, nurse_name)
  insert into public.opd_vq_window_log (window_no, event, nurse_name) select window_no, 'escalate', nurse_name from s;
  return jsonb_build_object(
    'service', 'العلامات الحيوية', 'stuck_minutes', v_stuck,
    'waiting', v_wait,
    'served', (select count(*) from public.opd_vq_tickets where day = v_day and service = 'vitals' and status = 'done'),
    'noshow', (select count(*) from public.opd_vq_tickets where day = v_day and service = 'vitals' and status = 'noshow'),
    'avg_wait', (select round(avg(extract(epoch from called_at - created_at)) / 60.0, 1) from public.opd_vq_tickets where day = v_day and service = 'vitals' and called_at is not null),
    'oldest_wait', (select round(extract(epoch from now() - min(created_at)) / 60.0) from public.opd_vq_tickets where day = v_day and service = 'vitals' and status = 'waiting'),
    'supervisor', public.opd_has_perm('vq_supervise'),
    'windows', (select jsonb_agg(jsonb_build_object(
        'window', w.window_no, 'open', w.is_open, 'nurse', w.nurse_name, 'mine', w.nurse_id = auth.uid(),
        'opened_at', w.opened_at, 'idle_min', case when w.is_open then round(extract(epoch from now() - w.last_action_at) / 60.0) end,
        'stuck', w.is_open and v_wait > 0 and w.last_action_at < now() - make_interval(mins => v_stuck),
        'current', (select jsonb_build_object('id', id, 'num', num, 'at', called_at, 'src', source) from public.opd_vq_tickets
                    where day = v_day and status = 'called' and window_no = w.window_no order by called_at desc limit 1),
        'served', (select count(*) from public.opd_vq_tickets where day = v_day and status = 'done' and window_no = w.window_no))
        order by w.window_no) from public.opd_vq_windows w where w.service = 'vitals'));
end $fn$;

-- عدد المنتظرين لبطاقة الرئيسية
create or replace function public.opd_vq_waiting_count() returns integer
language sql stable security definer set search_path = '' as $$
  select case when public.opd_vq_can_see() then
    (select count(*)::int from public.opd_vq_tickets where day = public.opd_vq_today() and status = 'waiting') end;
$$;

-- شاشة الصالة: الشبابيك المفتوحة والمقفلة
create or replace function public.opd_vq_display() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'windows', coalesce((select jsonb_agg(jsonb_build_object('window', w.window_no, 'open', w.is_open,
        'num', (select num from public.opd_vq_tickets t where t.day = public.opd_vq_today() and t.status = 'called' and t.window_no = w.window_no order by called_at desc limit 1))
        order by w.window_no) from public.opd_vq_windows w where w.service = 'vitals'), '[]'::jsonb),
    'last', (select jsonb_build_object('window', window_no, 'num', num, 'at', called_at, 'recalls', recalls)
             from public.opd_vq_tickets where day = public.opd_vq_today() and status = 'called'
             order by called_at desc limit 1),
    'waiting', (select count(*) from public.opd_vq_tickets where day = public.opd_vq_today() and status = 'waiting'));
$$;

-- حالة المراجع: «open» = الشبابيك المفتوحة الآن
create or replace function public.opd_vq_status(p_token uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare t public.opd_vq_tickets;
begin
  select * into t from public.opd_vq_tickets where token = p_token and day = public.opd_vq_today();
  if not found then return null; end if;
  return jsonb_build_object('num', t.num, 'status', t.status, 'window', t.window_no, 'recalls', t.recalls,
    'ahead', (select count(*) from public.opd_vq_tickets w where w.day = t.day and w.status = 'waiting' and w.num < t.num),
    'open', (select count(*) from public.opd_vq_windows where service = 'vitals' and is_open));
end $fn$;

do $$
declare f text;
begin
  foreach f in array array['opd_vq_can_see()', 'opd_vq_window_open(integer)', 'opd_vq_window_close(integer)', 'opd_vq_transfer(bigint,integer)',
                           'opd_vq_overview()', 'opd_vq_waiting_count()'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;

-- ===== القسيمة (التصميم 5) =====
-- opd_vq_estimate(ahead) = (ahead + 1) × متوسط مدة الخدمة اليوم (3 د افتراضياً) ÷ الشبابيك المفتوحة؛ opd_vq_issue يرجع est (داخلي، لا يُطبع حتى يقرر المدير).
