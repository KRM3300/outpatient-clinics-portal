alter table public.opd_sc_requests add column if not exists clinic_type text check (clinic_type in ('permanent','temporary')),
  add column if not exists end_on date, add column if not exists expired_req bigint, add column if not exists auto_of bigint;

create or replace function public.opd_sc_base_(c text) returns text language sql immutable set search_path to '' as $$
  select btrim(regexp_replace(coalesce(c, ''), '\s*Screening\s*$', '', 'i'));
$$;

/* العيادة المؤقتة: بعد تاريخ نهايتها يُنشأ طلب «إلغاء» معتمد لفتراتها (بدون جدولة: يُستدعى من قائمة الطلبات وتنبيهات المدير) */
create or replace function public.opd_sc_expire_() returns void language plpgsql security definer set search_path to '' as $$
declare r public.opd_sc_requests; its jsonb; n bigint; today date := (now() at time zone 'Asia/Riyadh')::date;
begin
  for r in select * from public.opd_sc_requests where clinic_type = 'temporary' and end_on < today and state = 'done' and expired_req is null for update skip locked loop
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('op', 'remove', 'd', (i->>'d2')::int, 'p', (i->>'p2')::int, 'clinic', i->>'clinic2', 'kind', i->>'kind'))), '[]')
      into its from jsonb_array_elements(r.items) i where i->>'op' in ('add','move');
    if jsonb_array_length(its) = 0 then update public.opd_sc_requests set expired_req = 0 where id = r.id; continue; end if;
    insert into public.opd_sc_requests (emp, full_name, doctor, specialty, start_on, reason, items, warns, state, auto_of, decided_at)
    values (r.emp, r.full_name, r.doctor, r.specialty, r.end_on + 1, 'إلغاء تلقائي: انتهت العيادة المؤقتة (SC-' || r.id || ') في ' || to_char(r.end_on, 'YYYY/MM/DD'), its, '[]', 'approved', r.id, now())
    returning id into n;
    update public.opd_sc_requests set expired_req = n where id = r.id;
    insert into public.opd_sc_events (req_id, action) values (n, 'أُنشئ تلقائياً بعد نهاية العيادة المؤقتة SC-' || r.id || '، ومعتمد للتنفيذ في Vida');
    insert into public.opd_sc_events (req_id, action) values (r.id, 'انتهت العيادة المؤقتة، وطلب الإلغاء SC-' || n);
  end loop;
end $$;
revoke all on function public.opd_sc_expire_() from public, anon, authenticated;
revoke all on function public.opd_sc_base_(text) from public, anon;

create or replace function public.opd_sc_alerts() returns integer language plpgsql volatile security definer set search_path to '' as $$
begin
  if not public.opd_kpi_is_admin() then return 0; end if;
  perform public.opd_sc_expire_();
  return (select count(*)::int from public.opd_sc_requests where state in ('new','failed') or (auto_of is not null and state = 'approved'));
end $$;

CREATE OR REPLACE FUNCTION public.opd_sc_eval_(p_emp text, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  dr public.opd_sc_doctors; st public.opd_sc_settings; wk jsonb; nxt jsonb; x jsonb; out jsonb := '[]'; w jsonb := '[]'; r record;
  v_op text; s_from date; today date := (now() at time zone 'Asia/Riyadh')::date; cur jsonb; c2 text; eye constant text := '(Optom|Ophthal)'; v_ct text; v_end date; v_k text; strict_ boolean := p ? 'ctype';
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
  v_ct := nullif(btrim(coalesce(p->>'ctype', '')), '');
  if v_ct is not null and v_ct not in ('permanent','temporary') then raise exception 'CTYPE'; end if;
  if v_ct = 'temporary' then
    if coalesce(p->>'end_on', '') !~ '^20[0-9]{2}-[0-9]{2}-[0-9]{2}$' then raise exception 'END'; end if;
    v_end := (p->>'end_on')::date;
    if v_end <= s_from or v_end > s_from + 366 then raise exception 'END'; end if;
  end if;
  if jsonb_typeof(p->'items') is distinct from 'array' or jsonb_array_length(p->'items') not between 1 and 15 then raise exception 'ITEMS'; end if;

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
    v_k := nullif(btrim(coalesce(x->>'kind', '')), '');
    if v_k is not null and v_k not in ('spec','int','ext') then raise exception 'ITEMS'; end if;
    if strict_ and v_k is null then raise exception 'KIND'; end if;
    if strict_ and v_ct is null then raise exception 'CTYPE'; end if;
    c2 := coalesce(nullif(btrim(x->>'clinic2'), ''), x->>'clinic');
    if c2 is null or not exists (select 1 from public.opd_clinic_schedule s, jsonb_array_elements(s.data->'SCH_DATA') q where s.id = 1 and (q->>'clinic' = c2 or public.opd_sc_base_(q->>'clinic') = c2)) then raise exception 'CLINIC'; end if;
    if v_op = 'move' and x->>'d' = x->>'d2' and x->>'p' = x->>'p2' and c2 = x->>'clinic' then raise exception 'SAME'; end if;
    if exists (select 1 from jsonb_array_elements(nxt) e where e.value->>'d' = x->>'d2' and e.value->>'p' = x->>'p2') then raise exception 'CLASH'; end if;
    cur := (select e.value from jsonb_array_elements(wk) e where v_op = 'move' and e.value->>'d' = x->>'d' and e.value->>'p' = x->>'p' and e.value->>'clinic' = x->>'clinic' limit 1);
    nxt := nxt || jsonb_build_object('d', (x->>'d2')::int, 'p', (x->>'p2')::int, 'clinic', c2);
    out := out || jsonb_strip_nulls(jsonb_build_object('op', v_op, 'd', (x->>'d')::int, 'p', (x->>'p')::int, 'clinic', x->>'clinic',
      'd2', (x->>'d2')::int, 'p2', (x->>'p2')::int, 'clinic2', c2, 'room', cur->>'room', 'kind', v_k));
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
  return jsonb_build_object('items', out, 'warns', w, 'week', wk, 'next', nxt, 'full', dr.full_name, 'doctor', dr.name_ar, 'start_on', s_from, 'ctype', v_ct, 'end_on', v_end);
end $function$
;
CREATE OR REPLACE FUNCTION public.opd_sc_check(p_tok text, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v jsonb := public.opd_sc_eval_(public.opd_sc_emp_(p_tok), p);
begin return jsonb_build_object('items', v->'items', 'next', v->'next', 'warns', v->'warns', 'ctype', v->'ctype', 'end_on', v->'end_on'); end $function$
;
CREATE OR REPLACE FUNCTION public.opd_sc_submit(p_tok text, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e text := public.opd_sc_emp_(p_tok); v jsonb; n bigint;
begin
  perform pg_advisory_xact_lock(hashtext('opd_sc_' || e));
  if (select count(*) from public.opd_sc_requests where emp = e and created_at > now() - interval '1 day') >= 10
     or (select count(*) from public.opd_sc_requests where created_at > now() - interval '1 hour') >= 60 then raise exception 'RATE'; end if;
  if exists (select 1 from public.opd_sc_requests where emp = e and state in ('new','approved','failed')) then raise exception 'OPEN'; end if;
  v := public.opd_sc_eval_(e, p);
  if v->>'doctor' is null and length(btrim(coalesce(p->>'name', ''))) < 3 then raise exception 'NAME'; end if;
  insert into public.opd_sc_requests (emp, full_name, doctor, specialty, start_on, reason, items, current_week, warns, clinic_type, end_on)
  values (e, v->>'full', left(coalesce(v->>'doctor', nullif(btrim(p->>'name'), ''), 'الرقم الوظيفي ' || e), 120), left(p->>'spec', 120), (v->>'start_on')::date,
    left(btrim(p->>'reason'), 500), v->'items', v->'week', v->'warns', v->>'ctype', (v->>'end_on')::date) returning id into n;
  insert into public.opd_sc_events (req_id, action) values (n, 'وصل الطلب من رابط الأطباء');
  insert into public.opd_audit_log (action, detail) values ('sc_submit', jsonb_build_object('request', n));
  return jsonb_build_object('id', n);
end $function$
;
CREATE OR REPLACE FUNCTION public.opd_sc_open(p_tok text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e text := public.opd_sc_emp_(p_tok); dr public.opd_sc_doctors;
begin
  select * into dr from public.opd_sc_doctors where emp = e;
  return jsonb_build_object('linked', dr.emp is not null, 'doctor', dr.name_ar,
    'week', case when dr.emp is null then '[]'::jsonb else public.opd_sc_week_(dr.full_name) end,
    'clinics', (select coalesce(jsonb_agg(distinct public.opd_sc_base_(q->>'clinic')), '[]') from public.opd_clinic_schedule s, jsonb_array_elements(s.data->'SCH_DATA') q where s.id = 1),
    'requests', (select coalesce(jsonb_agg(z.j order by z.id desc), '[]') from (select r.id, jsonb_build_object('id', r.id, 'start_on', r.start_on, 'items', r.items, 'state', r.state, 'ctype', r.clinic_type, 'end_on', r.end_on,
       'note', case when r.state in ('rejected','returned','failed') then r.note end, 'at', (r.created_at at time zone 'Asia/Riyadh')::date) j
       from public.opd_sc_requests r where r.emp = e order by r.id desc limit 20) z));
end $function$
;
CREATE OR REPLACE FUNCTION public.opd_sc_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 VOLATILE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  perform public.opd_sc_expire_();
  return jsonb_build_object('settings', (select to_jsonb(s) from public.opd_sc_settings s where id = 1),
    'requests', (select coalesce(jsonb_agg(to_jsonb(r) - 'decided_by' || jsonb_build_object(
       'events', (select coalesce(jsonb_agg(jsonb_build_object('at', v.at, 'action', v.action, 'note', v.note, 'by', m.full_name) order by v.id), '[]')
                  from public.opd_sc_events v left join public.opd_appt_members m on m.user_id = v.actor where v.req_id = r.id)) order by r.id desc), '[]')
     from public.opd_sc_requests r where r.state in ('new','approved','failed') or r.created_at > now() - interval '180 days'));
end $function$
;
