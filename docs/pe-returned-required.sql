-- تجربة المريض: حقول إلزامية + حالة «معاد لاستكمال البيانات» — 4 ديسمبر 2026
-- 1) الحالة الجديدة returned + ملاحظة الإرجاع
alter table public.opd_pe_cases drop constraint if exists opd_pe_cases_status_check;
alter table public.opd_pe_cases add constraint opd_pe_cases_status_check
  check (status in ('open', 'in_progress', 'escalated', 'transferred', 'returned', 'closed'));
alter table public.opd_pe_cases add column if not exists return_note text;
alter table public.opd_pe_cases drop constraint if exists opd_pe_cases_return_note_check;
alter table public.opd_pe_cases add constraint opd_pe_cases_return_note_check check (char_length(return_note) <= 500);

-- 2) الإلزام عند الإضافة من المنصة: الشكوى والبلاغ وطلب الموعد (السجلات المنقولة من الشيت مستثناة)
create or replace function public.opd_pe_required()
returns trigger language plpgsql set search_path = '' as $fn$
begin
  if new.source is distinct from 'sheet' and new.case_type in ('complaint', 'incident', 'appointment') then
    if btrim(coalesce(new.patient_name, '')) = '' or btrim(coalesce(new.patient_file, '')) = '' or btrim(coalesce(new.description, '')) = '' then
      raise exception 'اسم المراجع ورقم الملف أو الهوية والوصف إلزامية';
    end if;
  end if;
  return new;
end $fn$;
drop trigger if exists trg_pe_required on public.opd_pe_cases;
create trigger trg_pe_required before insert on public.opd_pe_cases for each row execute function public.opd_pe_required();

-- 3) إرجاع البلاغ لرافعه (المعالج أو المشرف أو المدير)
create or replace function public.opd_pe_return(p_id uuid, p_note text)
returns void language plpgsql security definer set search_path = '' as $fn$
declare v_status text;
begin
  if not (public.opd_has_perm('pe_handle') or public.opd_has_perm('pe_supervisor') or public.opd_kpi_is_admin()) then
    raise exception 'Not authorized';
  end if;
  if char_length(btrim(coalesce(p_note, ''))) < 3 then raise exception 'اكتب البيانات المطلوب استكمالها'; end if;
  select status into v_status from public.opd_pe_cases where id = p_id for update;
  if v_status is null then raise exception 'البلاغ غير موجود'; end if;
  if v_status = 'closed' then raise exception 'البلاغ مغلق'; end if;
  update public.opd_pe_cases set status = 'returned', return_note = left(btrim(p_note), 500), updated_at = now() where id = p_id;
  insert into public.opd_audit_log (action, target, detail) values ('pe_return', p_id, jsonb_build_object('from', v_status));
end $fn$;

-- 4) إعادة الإرسال من رافع البلاغ بعد الاستكمال (بلاغه هو فقط، وهو «معاد»)
create or replace function public.opd_pe_resubmit(p_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = '' as $fn$
declare c public.opd_pe_cases%rowtype;
begin
  select * into c from public.opd_pe_cases where id = p_id for update;
  if c.id is null or c.created_by is distinct from auth.uid() then raise exception 'البلاغ غير موجود'; end if;
  if c.status <> 'returned' then raise exception 'البلاغ ليس معاداً لك'; end if;
  c.patient_name := left(btrim(coalesce(p->>'patient_name', c.patient_name, '')), 150);
  c.patient_file := left(btrim(coalesce(p->>'patient_file', c.patient_file, '')), 30);
  c.reason := left(btrim(coalesce(p->>'reason', c.reason, '')), 500);
  c.solution := left(btrim(coalesce(p->>'solution', c.solution, '')), 500);
  c.description := btrim(coalesce(p->>'description', c.description, ''));
  if c.case_type in ('complaint', 'incident', 'appointment')
     and (c.patient_name = '' or c.patient_file = '' or c.description = '') then
    raise exception 'اسم المراجع ورقم الملف أو الهوية والوصف إلزامية';
  end if;
  update public.opd_pe_cases set patient_name = c.patient_name, patient_file = c.patient_file, reason = c.reason,
    solution = c.solution, description = c.description, status = 'open', updated_at = now()
  where id = p_id;
  insert into public.opd_audit_log (action, target, detail) values ('pe_resubmit', p_id, '{}'::jsonb);
end $fn$;

revoke all on function public.opd_pe_return(uuid, text), public.opd_pe_resubmit(uuid, jsonb) from public, anon;
grant execute on function public.opd_pe_return(uuid, text), public.opd_pe_resubmit(uuid, jsonb) to authenticated;
