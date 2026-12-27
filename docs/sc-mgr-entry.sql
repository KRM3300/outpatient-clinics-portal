-- [2026-12-27] إدخال يدوي لطلبات الجداول من المنصة: المدير أو صاحب cor_manage (opd_cor_mgr_) بدون رمز رابط الأطباء.
-- نفس فحوص opd_sc_eval_ ونفس جدول الطلبات، والطلب يبدأ «new» وينتظر الاعتماد مثل أي طلب. السجل يكتب من أدخله.
create or replace function public.opd_sc_mgr_emp_(p_emp text) returns text language plpgsql stable security definer set search_path to '' as $$
declare e text := regexp_replace(coalesce(p_emp, ''), '\D', '', 'g');
begin
  if not public.opd_cor_mgr_() then raise exception 'not_authorized'; end if;
  if e !~ '^[0-9]{3,12}$' then raise exception 'EMP'; end if;
  return e;
end $$;

create or replace function public.opd_sc_mgr_open(p_emp text) returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare e text := public.opd_sc_mgr_emp_(p_emp); dr public.opd_sc_doctors;
begin
  select * into dr from public.opd_sc_doctors where emp = e;
  return jsonb_build_object('linked', dr.emp is not null, 'doctor', dr.name_ar,
    'week', case when dr.emp is null then '[]'::jsonb else public.opd_sc_week_(dr.full_name) end,
    'clinics', (select coalesce(jsonb_agg(distinct public.opd_sc_base_(q->>'clinic')), '[]') from public.opd_clinic_schedule s, jsonb_array_elements(s.data->'SCH_DATA') q where s.id = 1),
    'requests', (select coalesce(jsonb_agg(z.j order by z.id desc), '[]') from (select r.id, jsonb_build_object('id', r.id, 'start_on', r.start_on, 'items', r.items, 'state', r.state, 'ctype', r.clinic_type, 'end_on', r.end_on) j
       from public.opd_sc_requests r where r.emp = e order by r.id desc limit 20) z));
end $$;

create or replace function public.opd_sc_mgr_check(p_emp text, p jsonb) returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v jsonb := public.opd_sc_eval_(public.opd_sc_mgr_emp_(p_emp), p);
begin return jsonb_build_object('items', v->'items', 'next', v->'next', 'warns', v->'warns', 'ctype', v->'ctype', 'end_on', v->'end_on'); end $$;

create or replace function public.opd_sc_mgr_submit(p_emp text, p jsonb) returns jsonb language plpgsql security definer set search_path to '' as $$
declare e text := public.opd_sc_mgr_emp_(p_emp); v jsonb; n bigint;
  who text := coalesce((select nullif(btrim(full_name), '') from public.opd_appt_members where user_id = auth.uid()), 'الإدارة');
begin
  perform pg_advisory_xact_lock(hashtext('opd_sc_' || e));
  v := public.opd_sc_eval_(e, p);
  if v->>'doctor' is null and length(btrim(coalesce(p->>'name', ''))) < 3 then raise exception 'NAME'; end if;
  if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'REASON'; end if;
  insert into public.opd_sc_requests (emp, full_name, doctor, specialty, start_on, reason, items, current_week, warns, clinic_type, end_on)
  values (e, v->>'full', left(coalesce(v->>'doctor', nullif(btrim(p->>'name'), ''), 'الرقم الوظيفي ' || e), 120), left(p->>'spec', 120), (v->>'start_on')::date,
    left(btrim(p->>'reason'), 500), v->'items', v->'week', v->'warns', v->>'ctype', (v->>'end_on')::date) returning id into n;
  insert into public.opd_sc_events (req_id, actor, action) values (n, auth.uid(), 'أدخله يدوياً: ' || who || ' (الإدارة)');
  insert into public.opd_audit_log (action, detail) values ('sc_mgr_submit', jsonb_build_object('request', n));
  return jsonb_build_object('id', n);
end $$;

revoke all on function public.opd_sc_mgr_emp_(text) from public, anon;
revoke all on function public.opd_sc_mgr_open(text), public.opd_sc_mgr_check(text, jsonb), public.opd_sc_mgr_submit(text, jsonb) from public, anon;
grant execute on function public.opd_sc_mgr_open(text), public.opd_sc_mgr_check(text, jsonb), public.opd_sc_mgr_submit(text, jsonb) to authenticated;
