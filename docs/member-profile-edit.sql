-- تحديث بيانات الموظف (5 ديسمبر 2026)
-- 1) الموظف المعتمد يعدّل اسمه وقسمه وجواله بنفسه (الرقم الوظيفي يعدّله المدير فقط).
-- 2) المدير يعدّل الاسم والرقم الوظيفي والقسم والجوال لأي موظف.
-- كل تعديل يُسجَّل في opd_audit_log بأسماء الحقول المتغيرة فقط (بدون القيم).

create or replace function public.opd_member_profile_check_(p_full_name text, p_department text, p_phone text)
returns void language plpgsql immutable set search_path = '' as $fn$
begin
  if length(btrim(coalesce(p_full_name, ''))) < 3 then raise exception 'اكتب الاسم الكامل'; end if;
  if length(btrim(coalesce(p_department, ''))) < 2 then raise exception 'اكتب القسم أو العيادة'; end if;
  if nullif(btrim(coalesce(p_phone, '')), '') is not null and btrim(p_phone) !~ '^\+?\d{9,15}$' then
    raise exception 'رقم الجوال غير صحيح';
  end if;
end $fn$;

create or replace function public.opd_member_update_self(p_full_name text, p_department text, p_phone text)
returns text language plpgsql security definer set search_path = '' as $fn$
declare o public.opd_appt_members; ch text[] := '{}';
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  perform public.opd_member_profile_check_(p_full_name, p_department, p_phone);
  select * into o from public.opd_appt_members where user_id = auth.uid() and status = 'approved';
  if not found then raise exception 'الحساب غير معتمد'; end if;
  if o.full_name is distinct from regexp_replace(btrim(p_full_name), '\s+', ' ', 'g') then ch := array_append(ch, 'full_name'); end if;
  if o.department is distinct from btrim(p_department) then ch := array_append(ch, 'department'); end if;
  if o.phone is distinct from nullif(btrim(coalesce(p_phone, '')), '') then ch := array_append(ch, 'phone'); end if;
  if cardinality(ch) = 0 then return 'ok'; end if;
  update public.opd_appt_members
     set full_name = regexp_replace(btrim(p_full_name), '\s+', ' ', 'g'),
         department = btrim(p_department),
         phone = nullif(btrim(coalesce(p_phone, '')), '')
   where user_id = auth.uid();
  insert into public.opd_audit_log (action, target, detail) values ('profile_self', auth.uid(), jsonb_build_object('fields', to_jsonb(ch)));
  return 'ok';
end $fn$;

create or replace function public.opd_member_admin_edit(p_user uuid, p_full_name text, p_employee_no text, p_department text, p_phone text)
returns text language plpgsql security definer set search_path = '' as $fn$
declare o public.opd_appt_members; ch text[] := '{}'; v_no text := btrim(coalesce(p_employee_no, ''));
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  perform public.opd_member_profile_check_(p_full_name, p_department, p_phone);
  if v_no !~ '^\d{4,12}$' then raise exception 'اكتب الرقم الوظيفي (أرقام فقط)'; end if;
  select * into o from public.opd_appt_members where user_id = p_user;
  if not found then raise exception 'المستخدم غير موجود'; end if;
  if exists (select 1 from public.opd_appt_members where user_id <> p_user and public.opd_team_norm(employee_no) = public.opd_team_norm(v_no))
     or exists (select 1 from public.opd_team where public.opd_team_norm(employee_no) = public.opd_team_norm(v_no) and user_id is not null and user_id <> p_user) then
    raise exception 'الرقم الوظيفي مسجل لموظف آخر';
  end if;
  if o.full_name is distinct from regexp_replace(btrim(p_full_name), '\s+', ' ', 'g') then ch := array_append(ch, 'full_name'); end if;
  if o.employee_no is distinct from v_no then ch := array_append(ch, 'employee_no'); end if;
  if o.department is distinct from btrim(p_department) then ch := array_append(ch, 'department'); end if;
  if o.phone is distinct from nullif(btrim(coalesce(p_phone, '')), '') then ch := array_append(ch, 'phone'); end if;
  if cardinality(ch) = 0 then return 'ok'; end if;
  update public.opd_appt_members
     set full_name = regexp_replace(btrim(p_full_name), '\s+', ' ', 'g'),
         employee_no = v_no,
         department = btrim(p_department),
         phone = nullif(btrim(coalesce(p_phone, '')), '')
   where user_id = p_user;
  insert into public.opd_audit_log (action, target, detail) values ('profile_admin', p_user, jsonb_build_object('fields', to_jsonb(ch)));
  return 'ok';
end $fn$;

revoke all on function public.opd_member_profile_check_(text, text, text) from public, anon, authenticated;
revoke all on function public.opd_member_update_self(text, text, text) from public, anon;
revoke all on function public.opd_member_admin_edit(uuid, text, text, text, text) from public, anon;
grant execute on function public.opd_member_update_self(text, text, text) to authenticated;
grant execute on function public.opd_member_admin_edit(uuid, text, text, text, text) to authenticated;

-- مسميات وظيفية جديدة (5 ديسمبر 2026): الخدمة الشاملة، التنسيق الطبي، اللياقة الطبية، مركز السكر والغدد الصماء، مركز الأسنان.
-- بدون صلاحيات افتراضية: المدير يعطي الصلاحيات حسب العمل.
-- تُضاف لقائمة الوظائف المسموحة في opd_member_update_job و opd_member_admin_profile و opd_member_resubmit.
do $$ declare f text; d text;
begin
  foreach f in array array['opd_member_update_job','opd_member_admin_profile','opd_member_resubmit'] loop
    select pg_get_functiondef(p.oid) into d from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = f;
    if position('''comprehensive''' in d) > 0 then continue; end if;
    if position('''supervisor'',''other''' in d) = 0 then raise exception 'pattern missing in %', f; end if;
    execute replace(d, '''supervisor'',''other''', '''supervisor'',''comprehensive'',''med_coord'',''fitness'',''diabetes'',''dental'',''other''');
  end loop;
end $$;

-- 7 ديسمبر 2026:
-- (أ) «مهامي المفتوحة» في opd_my_summary تحسب المستحق لين اليوم فقط: (due is null or due <= today)، فنسخ المهام المتكررة للأيام الجاية ما تُحسب.
-- (ب) وظيفة «مدير العيادات الخارجية» (opd_director) في قائمة الوظائف المسموحة (نفس طريقة التعديل أعلاه بعد 'dental').
-- (ج) opd_member_update_self صار يقبل p_employee_no (اختياري): الموظف يدخل رقمه مرة إذا كان فاضي، والمدير يعدّل رقمه في أي وقت، مع رفض الرقم المكرر.
-- (د) opd_member_email_log(p_user, p_log): تحقق المدير من أن الحساب مسجل في المنصة + سجل التدقيق لتغيير الإيميل (تستخدمه دالة memberadmin).
create or replace function public.opd_member_update_self(p_full_name text, p_department text, p_phone text, p_employee_no text default null)
returns text language plpgsql security definer set search_path = '' as $fn$
declare o public.opd_appt_members; ch text[] := '{}'; v_no text := nullif(btrim(coalesce(p_employee_no, '')), '');
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  perform public.opd_member_profile_check_(p_full_name, p_department, p_phone);
  select * into o from public.opd_appt_members where user_id = auth.uid() and status = 'approved';
  if not found then raise exception 'الحساب غير معتمد'; end if;
  if v_no is not null and v_no is distinct from o.employee_no then
    if o.employee_no is not null and not public.opd_kpi_is_admin() then raise exception 'الرقم الوظيفي يعدّله مدير النظام'; end if;
    if v_no !~ '^\d{4,12}$' then raise exception 'اكتب الرقم الوظيفي (أرقام فقط)'; end if;
    if exists (select 1 from public.opd_appt_members where user_id <> auth.uid() and public.opd_team_norm(employee_no) = public.opd_team_norm(v_no)) then
      raise exception 'الرقم الوظيفي مسجل لموظف آخر';
    end if;
    ch := array_append(ch, 'employee_no');
  else
    v_no := o.employee_no;
  end if;
  if o.full_name is distinct from regexp_replace(btrim(p_full_name), '\s+', ' ', 'g') then ch := array_append(ch, 'full_name'); end if;
  if o.department is distinct from btrim(p_department) then ch := array_append(ch, 'department'); end if;
  if o.phone is distinct from nullif(btrim(coalesce(p_phone, '')), '') then ch := array_append(ch, 'phone'); end if;
  if cardinality(ch) = 0 then return 'ok'; end if;
  update public.opd_appt_members
     set full_name = regexp_replace(btrim(p_full_name), '\s+', ' ', 'g'), department = btrim(p_department),
         phone = nullif(btrim(coalesce(p_phone, '')), ''), employee_no = v_no
   where user_id = auth.uid();
  insert into public.opd_audit_log (action, target, detail) values ('profile_self', auth.uid(), jsonb_build_object('fields', to_jsonb(ch)));
  return 'ok';
end $fn$;

create or replace function public.opd_member_email_log(p_user uuid, p_log boolean)
returns boolean language plpgsql security definer set search_path = '' as $fn$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if not exists (select 1 from public.opd_appt_members where user_id = p_user) then return false; end if;
  if p_log then
    insert into public.opd_audit_log (action, target, detail) values ('member_email', p_user, jsonb_build_object('fields', jsonb_build_array('email')));
  end if;
  return true;
end $fn$;

-- 8 ديسمبر 2026: وظيفة «متدرب» (trainee) في قائمة الوظائف المسموحة، بدون صلاحيات افتراضية.
do $$ declare f text; d text;
begin
  foreach f in array array['opd_member_update_job','opd_member_admin_profile','opd_member_resubmit'] loop
    select pg_get_functiondef(p.oid) into d from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = f;
    if position('''trainee''' in d) > 0 then continue; end if;
    if position('''supervisor'',''comprehensive''' in d) = 0 then raise exception 'pattern missing in %', f; end if;
    execute replace(d, '''supervisor'',''comprehensive''', '''supervisor'',''trainee'',''comprehensive''');
  end loop;
end $$;
