-- خدمة «أرقام تواصل الأطباء» (30 نوفمبر 2026). إضافة فقط.
-- المصدر: «أرقام التواصل مع أطباء المستشفى» — مكتب إدارة الخدمات الطبية، مايو 2026.
-- الاطلاع لمن عنده صلاحية doctor_contacts (والمدير)، والتعديل للمدير فقط.

do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('''doctor_contacts''' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check '
            || replace(d, ']', ', ''doctor_contacts''::text]');
  end if;
end $$;

create table if not exists public.opd_doctor_contacts (
  id uuid primary key default gen_random_uuid(),
  section_en text not null,
  section_ar text not null,
  section_sort int not null default 0,
  sort int not null default 0,
  name text not null,
  dept text,
  grade text,
  mobile text,
  active boolean not null default true,
  source text not null default 'pdf-2026-05',
  updated_at timestamptz not null default now()
);
alter table public.opd_doctor_contacts enable row level security;
revoke all on public.opd_doctor_contacts from anon;
grant select, insert, update, delete on public.opd_doctor_contacts to authenticated;
drop policy if exists doctor_contacts_read on public.opd_doctor_contacts;
create policy doctor_contacts_read on public.opd_doctor_contacts for select to authenticated
  using (active and public.opd_has_perm('doctor_contacts'));
drop policy if exists doctor_contacts_admin on public.opd_doctor_contacts;
create policy doctor_contacts_admin on public.opd_doctor_contacts for all to authenticated
  using (public.opd_kpi_is_admin()) with check (public.opd_kpi_is_admin());

-- البيانات (أسماء وجوالات الأطباء) تُحمَّل مباشرة في قاعدة البيانات ولا تُحفظ في المستودع لأنه عام.
