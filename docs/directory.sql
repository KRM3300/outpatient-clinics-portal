-- خدمة «دليل الأطباء والموظفين» (15 ديسمبر 2026). إضافة فقط.
-- الاطلاع لمن عنده صلاحية directory_view (والمدير)، والإضافة والتعديل والحذف للمدير فقط عبر الدوال، وكل تغيير في سجل التدقيق.
-- البيانات (الأسماء والأرقام الوظيفية) تُحمَّل مباشرة في قاعدة البيانات ولا تُحفظ في المستودع لأنه عام.

do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('''directory_view''' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check '
            || replace(d, ']', ', ''directory_view''::text]');
  end if;
end $$;

create table if not exists public.opd_directory_people (
  id uuid primary key default gen_random_uuid(),
  name_ar text not null check (length(btrim(name_ar)) between 2 and 120),
  name_en text check (name_en is null or length(name_en) <= 120),
  specialty_ar text not null check (length(btrim(specialty_ar)) between 2 and 80),
  specialty_en text check (specialty_en is null or length(specialty_en) <= 80),
  job_ar text check (job_ar is null or length(job_ar) <= 40),
  job_en text check (job_en is null or length(job_en) <= 40),
  employee_no text not null check (employee_no ~ '^[0-9]{3,10}$'),
  sort integer not null default 0,
  active boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (employee_no, specialty_ar)
);
alter table public.opd_directory_people enable row level security;
revoke all on public.opd_directory_people from anon, authenticated;
grant select on public.opd_directory_people to authenticated;
drop policy if exists directory_read on public.opd_directory_people;
create policy directory_read on public.opd_directory_people for select to authenticated
  using (active and public.opd_has_perm('directory_view'));

-- كل السجلات بما فيها المخفية (للمدير)
create or replace function public.opd_dir_admin_list()
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return coalesce((select jsonb_agg(to_jsonb(s) order by s.specialty_ar, s.sort, s.name_ar) from public.opd_directory_people s), '[]'::jsonb);
end $fn$;

-- إضافة أو تعديل: p = {id?, name_ar, name_en?, specialty_ar, specialty_en?, job_ar?, job_en?, employee_no, sort?, active?}
create or replace function public.opd_dir_save(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $fn$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_no text := regexp_replace(translate(coalesce(p->>'employee_no', ''), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789'), '[^0-9]', '', 'g');
  v_old jsonb;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if length(btrim(coalesce(p->>'name_ar', ''))) < 2 then raise exception 'اكتب الاسم بالعربي.'; end if;
  if length(btrim(coalesce(p->>'specialty_ar', ''))) < 2 then raise exception 'اكتب التخصص أو القسم.'; end if;
  if v_no !~ '^[0-9]{3,10}$' then raise exception 'الرقم الوظيفي أرقام فقط (من 3 إلى 10 خانات).'; end if;
  begin
    if v_id is null then
      insert into public.opd_directory_people (name_ar, name_en, specialty_ar, specialty_en, job_ar, job_en, employee_no, sort, active, updated_by)
      values (btrim(p->>'name_ar'), nullif(btrim(coalesce(p->>'name_en', '')), ''), btrim(p->>'specialty_ar'), nullif(btrim(coalesce(p->>'specialty_en', '')), ''),
              nullif(btrim(coalesce(p->>'job_ar', '')), ''), nullif(btrim(coalesce(p->>'job_en', '')), ''), v_no,
              coalesce((p->>'sort')::int, (select coalesce(max(sort), 0) + 1 from public.opd_directory_people)), coalesce((p->>'active')::boolean, true), auth.uid())
      returning id into v_id;
      insert into public.opd_audit_log (action, target, detail) values ('dir_add', v_id,
        jsonb_build_object('name', p->>'name_ar', 'specialty', p->>'specialty_ar', 'employee_no', v_no));
    else
      select to_jsonb(s) into v_old from public.opd_directory_people s where s.id = v_id;
      if v_old is null then raise exception 'السجل غير موجود.'; end if;
      update public.opd_directory_people set
        name_ar = btrim(p->>'name_ar'), name_en = nullif(btrim(coalesce(p->>'name_en', '')), ''),
        specialty_ar = btrim(p->>'specialty_ar'), specialty_en = nullif(btrim(coalesce(p->>'specialty_en', '')), ''),
        job_ar = nullif(btrim(coalesce(p->>'job_ar', '')), ''), job_en = nullif(btrim(coalesce(p->>'job_en', '')), ''),
        employee_no = v_no, sort = coalesce((p->>'sort')::int, sort), active = coalesce((p->>'active')::boolean, active),
        updated_at = now(), updated_by = auth.uid()
      where id = v_id;
      insert into public.opd_audit_log (action, target, detail) values ('dir_edit', v_id,
        jsonb_build_object('name', p->>'name_ar', 'specialty', p->>'specialty_ar', 'old_employee_no', v_old->>'employee_no', 'employee_no', v_no,
                           'active', coalesce((p->>'active')::boolean, (v_old->>'active')::boolean)));
    end if;
  exception when unique_violation then
    raise exception 'هذا الرقم الوظيفي مسجّل في نفس القسم.';
  end;
  return v_id;
end $fn$;

create or replace function public.opd_dir_delete(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $fn$
declare v_old jsonb;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  select to_jsonb(s) into v_old from public.opd_directory_people s where s.id = p_id;
  if v_old is null then raise exception 'السجل غير موجود.'; end if;
  delete from public.opd_directory_people where id = p_id;
  insert into public.opd_audit_log (action, target, detail) values ('dir_delete', p_id,
    jsonb_build_object('name', v_old->>'name_ar', 'specialty', v_old->>'specialty_ar', 'employee_no', v_old->>'employee_no'));
end $fn$;

revoke all on function public.opd_dir_admin_list(), public.opd_dir_save(jsonb), public.opd_dir_delete(uuid) from public;
grant execute on function public.opd_dir_admin_list(), public.opd_dir_save(jsonb), public.opd_dir_delete(uuid) to authenticated;
