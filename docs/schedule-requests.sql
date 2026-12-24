-- طلبات فتح وتعديل جدول العيادة (القرار للمدير فقط) — 20 ديسمبر 2026
-- المصدر: نفس رابط «طلبات تشغيل العيادات» (Apps Script). السكربت يتحقق من كود رئيس القسم ويوقّع رمز دخول
-- مؤقتاً (HMAC بمفتاح opd_doctor_leave_link)، والصفحة ترسل الطلب لهذه الدوال مباشرة.
-- لا يوجد أي اتصال مع جداول الإجازات ولا مع تبويب إقفال العيادات.
-- ربط الرقم الوظيفي بالاسم في الجدول (opd_sc_doctors) يُعبّأ مباشرة في القاعدة ولا يُكتب هنا.

create table public.opd_sc_doctors (
  emp text primary key check (emp ~ '^[0-9]{3,12}$'),
  full_name text not null unique,   -- fullName كما في opd_clinic_schedule
  name_ar text
);
create table public.opd_sc_settings (
  id int primary key default 1 check (id = 1),
  live boolean not null default false,
  near_days int not null default 28,
  closed_days jsonb not null default '[]'   -- [{name, from, to}]
);
insert into public.opd_sc_settings (closed_days) values ('[
  {"name":"يوم التأسيس","from":"2027-02-22","to":"2027-02-22"},
  {"name":"إجازة الفطر (متوقعة)","from":"2027-03-07","to":"2027-03-11"},
  {"name":"اليوم الوطني","from":"2027-09-23","to":"2027-09-23"}]');
create table public.opd_sc_requests (
  id bigint generated always as identity primary key,
  emp text not null,
  full_name text, doctor text not null, specialty text,
  start_on date not null,
  reason text not null,
  items jsonb not null,
  current_week jsonb not null default '[]',
  warns jsonb not null default '[]',
  state text not null default 'new' check (state in ('new','approved','failed','done','rejected','returned','withdrawn')),
  note text,
  vida_at timestamptz, sched_at timestamptz,
  created_at timestamptz not null default now(), decided_at timestamptz, decided_by uuid, closed_at timestamptz
);
create index on public.opd_sc_requests (emp, created_at desc);
create table public.opd_sc_events (
  id bigint generated always as identity primary key,
  req_id bigint not null references public.opd_sc_requests(id) on delete cascade,
  at timestamptz not null default now(), actor uuid default auth.uid(), action text not null, note text
);
create index on public.opd_sc_events (req_id);
alter table public.opd_sc_doctors enable row level security;
alter table public.opd_sc_settings enable row level security;
alter table public.opd_sc_requests enable row level security;
alter table public.opd_sc_events enable row level security;
revoke all on public.opd_sc_doctors, public.opd_sc_settings, public.opd_sc_requests, public.opd_sc_events from public, anon, authenticated;

-- رمز الدخول: emp.exp.hmac  ويرجع الرقم الوظيفي أو يرفض
create function public.opd_sc_emp_(p_tok text) returns text language plpgsql stable security definer set search_path = '' as $$
declare a text[] := string_to_array(coalesce(p_tok, ''), '.'); k text;
begin
  if array_length(a, 1) is distinct from 3 or a[1] !~ '^[0-9]{3,12}$' or a[2] !~ '^[0-9]{10}$' or a[3] !~ '^[0-9a-f]{64}$' then raise exception 'SESSION'; end if;
  select secret into k from public.opd_doctor_leave_link where id = 1;
  if coalesce(length(k), 0) < 20 or a[2]::bigint < extract(epoch from now())
     or a[3] <> encode(extensions.hmac('sched|' || a[1] || '|' || a[2], k, 'sha256'), 'hex') then raise exception 'SESSION'; end if;
  return a[1];
end $$;

-- فترات الطبيب الحالية من جدول المنصة
create function public.opd_sc_week_(p_full text) returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('d', (x->>'day')::int, 'p', (x->>'period')::int, 'clinic', x->>'clinic', 'triage', x->>'triage', 'room', x->>'room')
    order by (x->>'day')::int, (x->>'period')::int, x->>'clinic'), '[]'::jsonb)
  from public.opd_clinic_schedule s, jsonb_array_elements(s.data->'SCH_DATA') x where s.id = 1 and x->>'fullName' = p_full;
$$;

create function public.opd_sc_slot_(d int, p int) returns text language sql immutable set search_path = '' as $$
  select (array['الأحد','الاثنين','الثلاثاء','الأربعاء','الخميس'])[d + 1] || ' ' || (array['الفترة الأولى','الفترة الثانية','الفترة الثالثة'])[p + 1];
$$;

-- يتحقق من الطلب ويرجع {items, warns, week, full, doctor}. الخطأ المانع raise، والباقي تنبيه للمدير
create function public.opd_sc_eval_(p_emp text, p jsonb) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  dr public.opd_sc_doctors; st public.opd_sc_settings; wk jsonb; nxt jsonb; x jsonb; out jsonb := '[]'; w jsonb := '[]'; r record;
  v_op text; s_from date; today date := (now() at time zone 'Asia/Riyadh')::date; cur jsonb; c2 text; eye constant text := '(Optom|Ophthal)';
begin
  select * into st from public.opd_sc_settings where id = 1;
  select * into dr from public.opd_sc_doctors where emp = p_emp;
  wk := case when dr.emp is null then '[]'::jsonb else public.opd_sc_week_(dr.full_name) end;
  nxt := wk;
  if coalesce(p->>'start_on', '') !~ '^20[0-9]{2}-[0-9]{2}-[0-9]{2}$' then raise exception 'START'; end if;
  s_from := (p->>'start_on')::date;
  if s_from <= today then raise exception 'START_PAST'; end if;
  if s_from > today + 550 then raise exception 'START_FAR'; end if;
  if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'REASON'; end if;
  if jsonb_typeof(p->'items') is distinct from 'array' or jsonb_array_length(p->'items') not between 1 and 15 then raise exception 'ITEMS'; end if;

  -- الإلغاء ورفع الفترة القديمة أولاً، حتى يُسمح بتبديل فترتين
  for x in select value from jsonb_array_elements(p->'items') loop
    v_op := x->>'op';
    if v_op is null or v_op not in ('move','remove','add') then raise exception 'ITEMS'; end if;
    if v_op in ('move','remove') then
      if coalesce(x->>'d','') !~ '^[0-4]$' or coalesce(x->>'p','') !~ '^[0-2]$' then raise exception 'ITEMS'; end if;
      select e.value into cur from jsonb_array_elements(nxt) e where e.value->>'d' = x->>'d' and e.value->>'p' = x->>'p' and e.value->>'clinic' = x->>'clinic' limit 1;
      if cur is null then raise exception 'GONE'; end if;
      select coalesce(jsonb_agg(e.value), '[]') into nxt from (select value from jsonb_array_elements(nxt) with ordinality q(value, n)
        where n <> (select min(n2) from jsonb_array_elements(nxt) with ordinality z(v2, n2) where v2 = cur)) e;
      cur := null;
    end if;
  end loop;
  for x in select value from jsonb_array_elements(p->'items') loop
    v_op := x->>'op';
    if v_op = 'remove' then
      out := out || jsonb_build_object('op', v_op, 'd', (x->>'d')::int, 'p', (x->>'p')::int, 'clinic', x->>'clinic');
      continue;
    end if;
    if coalesce(x->>'d2','') !~ '^[0-4]$' or coalesce(x->>'p2','') !~ '^[0-2]$' then raise exception 'ITEMS'; end if;
    c2 := coalesce(nullif(btrim(x->>'clinic2'), ''), x->>'clinic');
    if c2 is null or not exists (select 1 from public.opd_clinic_schedule s, jsonb_array_elements(s.data->'SCH_DATA') q where s.id = 1 and q->>'clinic' = c2) then raise exception 'CLINIC'; end if;
    if v_op = 'move' and x->>'d' = x->>'d2' and x->>'p' = x->>'p2' and c2 = x->>'clinic' then raise exception 'SAME'; end if;
    if exists (select 1 from jsonb_array_elements(nxt) e where e.value->>'d' = x->>'d2' and e.value->>'p' = x->>'p2') then raise exception 'CLASH'; end if;
    cur := (select e.value from jsonb_array_elements(wk) e where v_op = 'move' and e.value->>'d' = x->>'d' and e.value->>'p' = x->>'p' and e.value->>'clinic' = x->>'clinic' limit 1);
    nxt := nxt || jsonb_build_object('d', (x->>'d2')::int, 'p', (x->>'p2')::int, 'clinic', c2);
    out := out || jsonb_strip_nulls(jsonb_build_object('op', v_op, 'd', (x->>'d')::int, 'p', (x->>'p')::int, 'clinic', x->>'clinic',
      'd2', (x->>'d2')::int, 'p2', (x->>'p2')::int, 'clinic2', c2, 'room', cur->>'room'));
    -- نفس الغرفة مشغولة في الفترة الجديدة (غرف مركز العيون مستقلة)
    for r in select q->>'name' nm from public.opd_clinic_schedule s, jsonb_array_elements(s.data->'SCH_DATA') q
      where s.id = 1 and coalesce(cur->>'room', '') <> '' and q->>'room' = cur->>'room' and q->>'day' = x->>'d2' and q->>'period' = x->>'p2'
        and q->>'fullName' is distinct from dr.full_name and ((q->>'clinic') ~ eye) = (c2 ~ eye) limit 2 loop
      w := w || to_jsonb('الغرفة ' || (cur->>'room') || ' مشغولة ' || public.opd_sc_slot_((x->>'d2')::int, (x->>'p2')::int) || ' (' || r.nm || ')، تحتاج غرفة ثانية');
    end loop;
  end loop;

  if dr.emp is null then w := w || to_jsonb('الطبيب غير مرتبط باسم في جدول العيادات، راجع الجدول يدوياً'::text); end if;
  for r in select (e.value->>'d')::int d, count(*) n from jsonb_array_elements(nxt) e group by 1 having count(*) > 1 order by 1 loop
    w := w || to_jsonb('يصير له ' || r.n || ' فترات يوم ' || split_part(public.opd_sc_slot_(r.d, 0), ' ', 1) || ' (مقبول إذا دوامه عيادات فقط)');
  end loop;
  if s_from < today + st.near_days then w := w || to_jsonb('البداية بعد ' || (s_from - today) || ' يوماً، فاحتمال وجود مواعيد مرضى أعلى'); end if;
  for x in select value from jsonb_array_elements(st.closed_days) loop
    if s_from between (x->>'from')::date and (x->>'to')::date then w := w || to_jsonb('تاريخ البداية داخل ' || (x->>'name')); end if;
  end loop;
  if jsonb_array_length(nxt) = 0 and jsonb_array_length(wk) > 0 then w := w || to_jsonb('ما يبقى للطبيب أي عيادة بعد التعديل'::text); end if;
  return jsonb_build_object('items', out, 'warns', w, 'week', wk, 'next', nxt, 'full', dr.full_name, 'doctor', dr.name_ar, 'start_on', s_from);
end $$;

-- فتح الطلب: الجدول الحالي والعيادات المتاحة وطلباته السابقة
create function public.opd_sc_open(p_tok text) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare e text := public.opd_sc_emp_(p_tok); dr public.opd_sc_doctors;
begin
  select * into dr from public.opd_sc_doctors where emp = e;
  return jsonb_build_object('linked', dr.emp is not null, 'doctor', dr.name_ar,
    'week', case when dr.emp is null then '[]'::jsonb else public.opd_sc_week_(dr.full_name) end,
    'clinics', (select coalesce(jsonb_agg(distinct q->>'clinic'), '[]') from public.opd_clinic_schedule s, jsonb_array_elements(s.data->'SCH_DATA') q where s.id = 1),
    'requests', (select coalesce(jsonb_agg(z.j order by z.id desc), '[]') from (select r.id, jsonb_build_object('id', r.id, 'start_on', r.start_on, 'items', r.items, 'state', r.state,
       'note', case when r.state in ('rejected','returned','failed') then r.note end, 'at', (r.created_at at time zone 'Asia/Riyadh')::date) j
       from public.opd_sc_requests r where r.emp = e order by r.id desc limit 20) z));
end $$;

create function public.opd_sc_check(p_tok text, p jsonb) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb := public.opd_sc_eval_(public.opd_sc_emp_(p_tok), p);
begin return jsonb_build_object('items', v->'items', 'next', v->'next', 'warns', v->'warns'); end $$;

create function public.opd_sc_submit(p_tok text, p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
declare e text := public.opd_sc_emp_(p_tok); v jsonb; n bigint;
begin
  perform pg_advisory_xact_lock(hashtext('opd_sc_' || e));
  if (select count(*) from public.opd_sc_requests where emp = e and created_at > now() - interval '1 day') >= 10
     or (select count(*) from public.opd_sc_requests where created_at > now() - interval '1 hour') >= 60 then raise exception 'RATE'; end if;
  if exists (select 1 from public.opd_sc_requests where emp = e and state in ('new','approved','failed')) then raise exception 'OPEN'; end if;
  v := public.opd_sc_eval_(e, p);
  if v->>'doctor' is null and length(btrim(coalesce(p->>'name', ''))) < 3 then raise exception 'NAME'; end if;
  insert into public.opd_sc_requests (emp, full_name, doctor, specialty, start_on, reason, items, current_week, warns)
  values (e, v->>'full', left(coalesce(v->>'doctor', nullif(btrim(p->>'name'), ''), 'الرقم الوظيفي ' || e), 120), left(p->>'spec', 120), (v->>'start_on')::date,
    left(btrim(p->>'reason'), 500), v->'items', v->'week', v->'warns') returning id into n;
  insert into public.opd_sc_events (req_id, action) values (n, 'وصل الطلب من رابط الأطباء');
  insert into public.opd_audit_log (action, detail) values ('sc_submit', jsonb_build_object('request', n));
  return jsonb_build_object('id', n);
end $$;

create function public.opd_sc_withdraw(p_tok text, p_id bigint) returns boolean language plpgsql security definer set search_path = '' as $$
declare e text := public.opd_sc_emp_(p_tok);
begin
  update public.opd_sc_requests set state = 'withdrawn', closed_at = now() where id = p_id and emp = e and state = 'new';
  if not found then raise exception 'NOT_PENDING'; end if;
  insert into public.opd_sc_events (req_id, action) values (p_id, 'سحبه مقدم الطلب');
  return true;
end $$;

-- عدد ما ينتظر القرار (للرئيسية)، صفر لغير المدير
create function public.opd_sc_alerts() returns int language sql stable security definer set search_path = '' as $$
  select case when public.opd_kpi_is_admin() then (select count(*)::int from public.opd_sc_requests where state in ('new','failed')) else 0 end;
$$;

-- للمدير
create function public.opd_sc_list() returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return jsonb_build_object('settings', (select to_jsonb(s) from public.opd_sc_settings s where id = 1),
    'requests', (select coalesce(jsonb_agg(to_jsonb(r) - 'decided_by' || jsonb_build_object(
       'events', (select coalesce(jsonb_agg(jsonb_build_object('at', v.at, 'action', v.action, 'note', v.note, 'by', m.full_name) order by v.id), '[]')
                  from public.opd_sc_events v left join public.opd_appt_members m on m.user_id = v.actor where v.req_id = r.id)) order by r.id desc), '[]')
     from public.opd_sc_requests r where r.state in ('new','approved','failed') or r.created_at > now() - interval '180 days'));
end $$;

create function public.opd_sc_act(p_id bigint, p_action text, p_note text default null) returns text language plpgsql security definer set search_path = '' as $$
declare r public.opd_sc_requests; n text := nullif(left(btrim(coalesce(p_note, '')), 500), ''); lbl text; st text;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  select * into r from public.opd_sc_requests where id = p_id for update;
  if r.id is null then raise exception 'الطلب غير موجود'; end if;
  st := r.state;
  if p_action = 'approve' and r.state in ('new','failed') then st := 'approved'; lbl := 'اعتُمد للتنفيذ';
  elsif p_action in ('reject','return') and r.state in ('new','failed','approved') and r.vida_at is null then
    if n is null then raise exception 'اكتب السبب'; end if;
    st := case p_action when 'reject' then 'rejected' else 'returned' end; lbl := case p_action when 'reject' then 'رُفض' else 'أُعيد لرئيس القسم' end;
  elsif p_action = 'vida_done' and r.state = 'approved' and r.vida_at is null then
    update public.opd_sc_requests set vida_at = now() where id = p_id returning * into r; lbl := 'تم في Vida وأُعيدت القراءة'; if r.sched_at is not null then st := 'done'; end if;
  elsif p_action = 'vida_failed' and r.state = 'approved' and r.vida_at is null then
    if n is null then raise exception 'اكتب السبب'; end if; st := 'failed'; lbl := 'تعذر في Vida';
  elsif p_action = 'sched_done' and r.state = 'approved' and r.vida_at is not null and r.sched_at is null then
    update public.opd_sc_requests set sched_at = now() where id = p_id; lbl := 'تحدّث جدول المنصة'; st := 'done';
  elsif p_action = 'note' then if n is null then raise exception 'اكتب الملاحظة'; end if; lbl := 'ملاحظة';
  else raise exception 'إجراء غير متاح'; end if;
  if p_action <> 'note' then
    update public.opd_sc_requests set state = st, note = case when p_action in ('reject','return','vida_failed') then n when p_action = 'approve' then null else note end,
      decided_at = case when p_action in ('approve','reject','return') then now() else decided_at end, decided_by = case when p_action in ('approve','reject','return') then auth.uid() else decided_by end,
      closed_at = case when st in ('done','rejected','returned') then now() end where id = p_id;
  end if;
  insert into public.opd_sc_events (req_id, action, note) values (p_id, lbl, n);
  insert into public.opd_audit_log (action, detail) values ('sc_' || p_action, jsonb_build_object('request', p_id));
  return st;
end $$;

revoke all on function public.opd_sc_emp_(text), public.opd_sc_week_(text), public.opd_sc_slot_(int,int), public.opd_sc_eval_(text,jsonb), public.opd_sc_open(text), public.opd_sc_check(text,jsonb),
  public.opd_sc_submit(text,jsonb), public.opd_sc_withdraw(text,bigint), public.opd_sc_alerts(), public.opd_sc_list(), public.opd_sc_act(bigint,text,text) from public, anon, authenticated;
grant execute on function public.opd_sc_open(text), public.opd_sc_check(text,jsonb), public.opd_sc_submit(text,jsonb), public.opd_sc_withdraw(text,bigint) to anon, authenticated;
grant execute on function public.opd_sc_alerts(), public.opd_sc_list(), public.opd_sc_act(bigint,text,text) to authenticated;
