-- [2026-12-28] بلاغات تجربة المريض لقسم العلاج الطبيعي (قرار المدير):
-- فريق تجربة المريض يرفع البلاغ من /patient-experience/ بالقسم «العلاج الطبيعي»، فيروح لرئيس القسم في /physio/
-- ولا يدخل قائمة العيادات ولا التوزيع بالدور ولا متابعة الفترات. يشوفه رافعه (للمتابعة) ورئيس القسم والمدير فقط.

-- 1) اسم القسم الموحد + توحيد ما يُكتب يدوياً
create or replace function public.opd_pe_pt_dept() returns text language sql immutable as $$ select 'العلاج الطبيعي'::text $$;
create or replace function public.opd_pe_is_pt_(d text) returns boolean language sql immutable set search_path = '' as $$
  select coalesce(d, '') ~* '(علاج\s*(ال)?طبيعي|العلاج\s*الطبيعي|physio|physical\s*therapy)'
$$;
create or replace function public.opd_pe_pt_norm() returns trigger language plpgsql set search_path = '' as $$
begin
  if public.opd_pe_is_pt_(new.department) then new.department := public.opd_pe_pt_dept(); end if;
  return new;
end $$;
create or replace trigger trg_pe_pt_norm before insert or update of department on public.opd_pe_cases
  for each row execute function public.opd_pe_pt_norm();

-- 2) السياسات: بلاغ العلاج الطبيعي لرافعه ورئيس القسم والمدير فقط
alter policy "pe cases read" on public.opd_pe_cases using (
  case when public.opd_pe_is_pt_(department)
       then created_by = auth.uid() or public.opd_kpi_is_admin() or public.opd_has_perm('pt_head')
       else public.opd_has_perm('pe_submit') or public.opd_has_perm('pe_handle') or public.opd_has_perm('pe_supervisor') end);
alter policy "pe cases update" on public.opd_pe_cases
  using (case when public.opd_pe_is_pt_(department) then public.opd_kpi_is_admin() or public.opd_has_perm('pt_head')
              else public.opd_has_perm('pe_handle') or public.opd_has_perm('pe_supervisor') end)
  with check (case when public.opd_pe_is_pt_(department) then public.opd_kpi_is_admin() or public.opd_has_perm('pt_head')
              else public.opd_has_perm('pe_handle') or public.opd_has_perm('pe_supervisor') end);

-- 3) الإرجاع لاستكمال البيانات: بلاغ العلاج الطبيعي يرجعه رئيس القسم أو المدير فقط
create or replace function public.opd_pe_return(p_id uuid, p_note text)
 returns void language plpgsql security definer set search_path to ''
as $function$
declare v_status text; v_dept text;
begin
  select status, department into v_status, v_dept from public.opd_pe_cases where id = p_id for update;
  if public.opd_pe_is_pt_(v_dept) then
    if not (public.opd_has_perm('pt_head') or public.opd_kpi_is_admin()) then raise exception 'Not authorized'; end if;
  elsif not (public.opd_has_perm('pe_handle') or public.opd_has_perm('pe_supervisor') or public.opd_kpi_is_admin()) then
    raise exception 'Not authorized';
  end if;
  if char_length(btrim(coalesce(p_note, ''))) < 3 then raise exception 'اكتب البيانات المطلوب استكمالها'; end if;
  if v_status is null then raise exception 'البلاغ غير موجود'; end if;
  if v_status = 'closed' then raise exception 'البلاغ مغلق'; end if;
  update public.opd_pe_cases set status = 'returned', return_note = left(btrim(p_note), 500), updated_at = now() where id = p_id;
  insert into public.opd_audit_log (action, target, detail) values ('pe_return', p_id, jsonb_build_object('from', v_status));
end $function$;

-- 4) التوزيع بالدور ومتابعة الفترات: بلاغات العلاج الطبيعي خارجها (تعديل نصي في الدالتين القائمتين)
do $$
declare d text; n text;
begin
  d := pg_get_functiondef('public.opd_dist_sync(jsonb,jsonb)'::regprocedure);
  n := replace(d, $q$from public.opd_pe_cases c where c.status <> 'closed'$q$,
                  $q$from public.opd_pe_cases c where c.status <> 'closed' and not public.opd_pe_is_pt_(c.department)$q$);
  if n = d then raise exception 'dist_sync: النص المتوقع غير موجود'; end if;
  execute n;
  d := pg_get_functiondef('public.opd_shift_items_'::regproc);
  n := replace(d, $q$from public.opd_pe_cases c where c.status <> 'closed'$q$,
                  $q$from public.opd_pe_cases c where c.status <> 'closed' and not public.opd_pe_is_pt_(c.department)$q$);
  if n = d then raise exception 'shift_items: النص المتوقع غير موجود'; end if;
  execute n;
end $$;
-- إسناد قائم بالخطأ لبلاغ علاج طبيعي يُقفل
update public.opd_dist_assign a set closed_at = now()
 where a.closed_at is null and a.source = 'pe'
   and exists (select 1 from public.opd_pe_cases c where c.id::text = a.ref and public.opd_pe_is_pt_(c.department));

-- 5) صفحة القسم: القائمة والمعالجة (رئيس القسم والمدير)
create or replace function public.opd_pt_pe_list(p_days integer default 365)
 returns table(id uuid, created_at timestamptz, case_type text, request_type text, title text, description text, priority text,
               status text, resolution text, return_note text, patient_name text, patient_file text, reason text, solution text,
               doctor_name text, created_by_name text, opd_staff_name text, closed_at timestamptz,
               appt_current_date date, appt_requested_date date)
 language plpgsql stable security definer set search_path to ''
as $function$
begin
  if not (public.opd_has_perm('pt_head') or public.opd_kpi_is_admin()) then raise exception 'Not authorized'; end if;
  return query select c.id, c.created_at, c.case_type, c.request_type, c.title, c.description, c.priority, c.status, c.resolution,
    c.return_note, c.patient_name, c.patient_file, c.reason, c.solution, c.doctor_name, c.created_by_name, c.opd_staff_name,
    c.closed_at, c.appt_current_date, c.appt_requested_date
  from public.opd_pe_cases c
  where public.opd_pe_is_pt_(c.department) and (c.status <> 'closed' or c.created_at >= now() - make_interval(days => greatest(coalesce(p_days, 365), 1)))
  order by (c.status = 'closed'), c.created_at desc
  limit 2000;
end $function$;

create or replace function public.opd_pt_pe_act(p_id uuid, p_action text, p_note text default null)
 returns text language plpgsql security definer set search_path to ''
as $function$
declare c public.opd_pe_cases; n text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if not (public.opd_has_perm('pt_head') or public.opd_kpi_is_admin()) then raise exception 'Not authorized'; end if;
  select * into c from public.opd_pe_cases where id = p_id for update;
  if c.id is null or not public.opd_pe_is_pt_(c.department) then raise exception 'البلاغ غير موجود'; end if;
  if c.status = 'closed' and p_action <> 'reopen' then raise exception 'البلاغ مغلق'; end if;
  if p_action = 'start' then
    update public.opd_pe_cases set status = 'in_progress', assigned_to = auth.uid(), updated_at = now() where id = p_id;
  elsif p_action = 'close' then
    if n is null or char_length(n) < 3 then raise exception 'اكتب الإجراء اللي انعمل (3 أحرف على الأقل)'; end if;
    update public.opd_pe_cases set status = 'closed', resolution = left(n, 1000), assigned_to = auth.uid(), updated_at = now() where id = p_id;
  elsif p_action = 'return' then
    perform public.opd_pe_return(p_id, n);
  elsif p_action = 'reopen' then
    if c.status <> 'closed' then raise exception 'البلاغ مفتوح'; end if;
    update public.opd_pe_cases set status = 'in_progress', updated_at = now() where id = p_id;
  else raise exception 'إجراء غير معروف';
  end if;
  insert into public.opd_audit_log (action, target, detail) values ('pt_pe_' || p_action, p_id, jsonb_build_object('from', c.status));
  return p_action;
end $function$;
revoke all on function public.opd_pt_pe_list(integer) from public, anon;
revoke all on function public.opd_pt_pe_act(uuid, text, text) from public, anon;
grant execute on function public.opd_pt_pe_list(integer) to authenticated;
grant execute on function public.opd_pt_pe_act(uuid, text, text) to authenticated;
