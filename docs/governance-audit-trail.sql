-- [2026-12-29] فحص الحوكمة: سجل «من عدّل ومتى» للجداول التي تُعدَّل مباشرة من الصفحات بدون سجل.
-- لا يغير الصلاحيات ولا طريقة العمل: كل تعديل أو حذف (وإضافة في جداول الإعدادات) يُكتب في opd_audit_log
-- (actor = auth.uid() تلقائياً، والسجل يقرؤه المدير فقط). بلاغات تجربة المريض: تُسجَّل أسماء الحقول المتغيرة
-- وقيم الحالة والإسناد والأولوية فقط، بدون أي بيانات مريض.
create or replace function public.opd_audit_row_trg()
returns trigger language plpgsql security definer set search_path to ''
as $$
declare o jsonb; n jsonb; d jsonb := '{}'::jsonb; k text; safe text[] := array['status','priority','assigned_to','department','active','sort','sort_order','job_title','kind','start_date','end_date','label','name','perm','role','staff_id','day','period'];
  mode text := coalesce(tg_argv[0], 'full'); rid text;
begin
  o := case when tg_op <> 'INSERT' then to_jsonb(old) end;
  n := case when tg_op <> 'DELETE' then to_jsonb(new) end;
  rid := coalesce(n ->> 'id', o ->> 'id', n ->> 'user_id', o ->> 'user_id');
  if tg_op = 'UPDATE' then
    for k in select jsonb_object_keys(n) loop
      if k in ('updated_at', 'log') then continue; end if;
      if (o -> k) is distinct from (n -> k) then
        d := d || jsonb_build_object(k, case when mode = 'full' or k = any(safe) then jsonb_build_array(o -> k, n -> k) else '"changed"'::jsonb end);
      end if;
    end loop;
    if d = '{}'::jsonb then return null; end if;
  elsif mode = 'full' then
    d := coalesce(n, o);
  else
    for k in select jsonb_object_keys(coalesce(n, o)) loop
      if k = any(safe) then d := d || jsonb_build_object(k, coalesce(n, o) -> k); end if;
    end loop;
  end if;
  insert into public.opd_audit_log (action, detail)
  values ('row_' || lower(tg_op), jsonb_build_object('table', tg_table_name, 'id', rid, 'changes', d));
  return null;
exception when others then
  return null; -- السجل ما يوقف شغل الموظف أبداً
end $$;
revoke all on function public.opd_audit_row_trg() from public, anon, authenticated;

do $$
declare t text;
begin
  foreach t in array array['opd_checklist_templates','opd_events','opd_task_templates','opd_pt_notes','opd_eservice_clinics',
    'opd_kpi_access','opd_pe_access','opd_portal_services','opd_shift_excuses','opd_team','opd_team_cover',
    'opd_team_leaves','opd_team_roster','opd_team_slots','opd_task_delegates','opd_booking_route_settings'] loop
    if to_regclass('public.' || t) is not null and not exists (select 1 from pg_trigger where tgname = 'opd_audit_row' and tgrelid = ('public.' || t)::regclass) then
      execute format('create trigger opd_audit_row after insert or update or delete on public.%I for each row execute function public.opd_audit_row_trg(%L)', t, 'full');
    end if;
  end loop;
  -- أرقام الأطباء وملفات المؤشرات: أسماء الحقول فقط (بدون نسخ الأرقام أو محتوى الملف للسجل)
  foreach t in array array['opd_doctor_contacts','opd_kpi_reports'] loop
    if not exists (select 1 from pg_trigger where tgname = 'opd_audit_row' and tgrelid = ('public.' || t)::regclass) then
      execute format('create trigger opd_audit_row after insert or update or delete on public.%I for each row execute function public.opd_audit_row_trg(%L)', t, 'keys');
    end if;
  end loop;
  if not exists (select 1 from pg_trigger where tgname = 'opd_audit_row' and tgrelid = 'public.opd_pe_cases'::regclass) then
    create trigger opd_audit_row after update or delete on public.opd_pe_cases for each row execute function public.opd_audit_row_trg('keys');
  end if;
end $$;

-- opd_audit_members_trg: يُسجَّل أيضاً تغيير الرقم الوظيفي (empno) والاسم (name) ضمن member_change.

-- قائمة أطباء Vida (opd_vida_doctors): القراءة بقيت لأي حساب مسجل (قرار خالد 29-12-2026).
-- لا أحد يعدّلها من الصفحات؛ تتحدث فقط من مزامنة الدرايف (opd_drive_ingest) بحذف الكل وإعادة الإضافة،
-- فالسجل على مستوى العملية (سطر واحد لكل إضافة/حذف مع العدد ومن نفّذ) بدل سطر لكل طبيب.
create or replace function public.opd_audit_stmt_trg()
returns trigger language plpgsql security definer set search_path to ''
as $$
declare n int;
begin
  if tg_op = 'INSERT' then select count(*) into n from new_rows; else select count(*) into n from old_rows; end if;
  if n > 0 then
    insert into public.opd_audit_log (action, detail)
    values ('table_' || lower(tg_op), jsonb_build_object('table', tg_table_name, 'rows', n,
      'by', coalesce(auth.uid()::text, current_setting('request.jwt.claims', true)::jsonb ->> 'role', current_user)));
  end if;
  return null;
exception when others then
  return null;
end $$;
revoke all on function public.opd_audit_stmt_trg() from public, anon, authenticated;
create trigger opd_audit_ins after insert on public.opd_vida_doctors referencing new table as new_rows for each statement execute function public.opd_audit_stmt_trg();
create trigger opd_audit_del after delete on public.opd_vida_doctors referencing old table as old_rows for each statement execute function public.opd_audit_stmt_trg();
create trigger opd_audit_row after update on public.opd_vida_doctors for each row execute function public.opd_audit_row_trg('full');
