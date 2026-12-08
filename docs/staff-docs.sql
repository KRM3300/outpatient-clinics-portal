-- مستندات الموظفين + أرقام المتدربين — 8 ديسمبر 2026
-- الملفات نفسها في درايف العيادات (مجلد «مستندات الموظفين – العيادات الخارجية»)، والمنصة تحفظ بيانات الرفع فقط
-- (نوع المستند، العنوان، تاريخ الانتهاء، معرّف الملف في الدرايف). الرفع والحذف عبر الدالة الوسيطة staffdocs ← سكربت قوقل.

-- ===== أرقام المتدربين: 2026001، 2026002… (يرجع التسلسل كل سنة) =====
create or replace function public.opd_trainee_number_trg()
returns trigger language plpgsql security definer set search_path = public as $$
declare y text := to_char(now() at time zone 'Asia/Riyadh', 'YYYY'); n int;
begin
  if new.job_title = 'trainee' and coalesce(btrim(new.employee_no), '') = '' then
    perform pg_advisory_xact_lock(hashtext('opd_trainee_number'));
    select coalesce(max(substr(employee_no, 5)::int), 0) + 1 into n
    from public.opd_appt_members where employee_no ~ ('^' || y || '\d{3}$');
    new.employee_no := y || lpad(n::text, 3, '0');
  end if;
  return new;
end $$;
drop trigger if exists opd_trainee_number on public.opd_appt_members;
create trigger opd_trainee_number before insert or update of job_title, employee_no on public.opd_appt_members
  for each row execute function public.opd_trainee_number_trg();
-- المتدربين الحاليين بدون رقم
update public.opd_appt_members set employee_no = null where job_title = 'trainee' and coalesce(btrim(employee_no), '') = '';

-- ===== أنواع المستندات =====
create table if not exists public.opd_doc_types (
  id serial primary key,
  name text not null unique check (char_length(name) between 2 and 80),
  has_expiry boolean not null default false,
  multi boolean not null default false,
  scope text not null default 'all' check (scope in ('all', 'health', 'assigned', 'optional')),
  yearly boolean not null default false,
  active boolean not null default false,
  sort int not null default 0
);

-- طبيعة العمل (للمستندات الخاصة بالممارس الصحي)
create table if not exists public.opd_member_nature (
  user_id uuid primary key references auth.users(id) on delete cascade,
  nature text not null check (nature in ('health', 'admin')),
  updated_at timestamptz not null default now()
);

create table if not exists public.opd_staff_docs (
  id bigserial primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  type_id int not null references public.opd_doc_types(id),
  title text check (title is null or char_length(title) <= 120),
  expiry date,
  doc_year int,
  drive_id text not null,
  file_name text not null,
  size_kb int,
  uploaded_at timestamptz not null default now(),
  keep_until date,
  deleted_at timestamptz
);
create index if not exists opd_staff_docs_user on public.opd_staff_docs(user_id, type_id) where deleted_at is null;

alter table public.opd_doc_types enable row level security;
alter table public.opd_member_nature enable row level security;
alter table public.opd_staff_docs enable row level security;
revoke all on public.opd_doc_types, public.opd_member_nature, public.opd_staff_docs from anon;
grant select on public.opd_doc_types, public.opd_staff_docs, public.opd_member_nature to authenticated;
grant select, insert, update on public.opd_doc_types, public.opd_staff_docs, public.opd_member_nature to service_role;
grant usage on sequence public.opd_staff_docs_id_seq to service_role;

drop policy if exists doc_types_read on public.opd_doc_types;
create policy doc_types_read on public.opd_doc_types for select to authenticated using (true);
drop policy if exists staff_docs_read on public.opd_staff_docs;
create policy staff_docs_read on public.opd_staff_docs for select to authenticated
  using (user_id = auth.uid() or public.opd_kpi_is_admin());
drop policy if exists member_nature_read on public.opd_member_nature;
create policy member_nature_read on public.opd_member_nature for select to authenticated
  using (user_id = auth.uid() or public.opd_kpi_is_admin());

-- هل النوع مطلوب من هذا الموظف
create or replace function public.opd_doc_applies_(p_type public.opd_doc_types, p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select p_type.active and case p_type.scope
    when 'all' then true
    when 'health' then exists (select 1 from public.opd_member_nature n where n.user_id = p_user and n.nature = 'health')
    else false end   -- assigned و optional: اختياري للموظف (يرفع إذا عنده)
$$;

-- صفحة «مستنداتي»
create or replace function public.opd_docs_my()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'nature', (select nature from public.opd_member_nature where user_id = auth.uid()),
    'types', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'has_expiry', t.has_expiry, 'multi', t.multi,
        'scope', t.scope, 'yearly', t.yearly, 'required', public.opd_doc_applies_(t, auth.uid())) order by t.sort, t.id)
      from public.opd_doc_types t where t.active), '[]'::jsonb),
    'docs', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'type_id', d.type_id, 'title', d.title, 'expiry', d.expiry,
        'doc_year', d.doc_year, 'file_name', d.file_name, 'uploaded_at', d.uploaded_at) order by d.uploaded_at desc)
      from public.opd_staff_docs d where d.user_id = auth.uid() and d.deleted_at is null), '[]'::jsonb))
$$;
grant execute on function public.opd_docs_my() to authenticated;

create or replace function public.opd_docs_set_nature(p_nature text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_nature not in ('health', 'admin') then raise exception 'اختر طبيعة العمل'; end if;
  if not exists (select 1 from public.opd_appt_members where user_id = auth.uid() and status = 'approved') then raise exception 'الحساب غير معتمد'; end if;
  insert into public.opd_member_nature (user_id, nature) values (auth.uid(), p_nature)
  on conflict (user_id) do update set nature = excluded.nature, updated_at = now();
end $$;
grant execute on function public.opd_docs_set_nature(text) to authenticated;

-- أعداد «صفحتي»: الناقص والقريب من الانتهاء للموظف، وللمدير: القريب من الانتهاء عند الكل والملفات اللي عمرها فوق سنة
create or replace function public.opd_docs_counts()
returns jsonb language sql stable security definer set search_path = public as $$
  with today as (select (now() at time zone 'Asia/Riyadh')::date d),
  mine as (
    select t.*, (select max(x.expiry) from public.opd_staff_docs x where x.user_id = auth.uid() and x.type_id = t.id and x.deleted_at is null) as exp,
           exists (select 1 from public.opd_staff_docs x where x.user_id = auth.uid() and x.type_id = t.id and x.deleted_at is null) as has
    from public.opd_doc_types t where public.opd_doc_applies_(t, auth.uid()))
  select jsonb_build_object(
    'missing', (select count(*) from mine where not has),
    'expiring', (select count(*) from mine, today where has and has_expiry and exp is not null and exp <= today.d + 30),
    'admin_expiring', case when public.opd_kpi_is_admin() then (select count(*) from public.opd_staff_docs d join public.opd_doc_types t on t.id = d.type_id, today
        where d.deleted_at is null and t.has_expiry and d.expiry is not null and d.expiry <= today.d + 30
          and not exists (select 1 from public.opd_staff_docs n where n.user_id = d.user_id and n.type_id = d.type_id and n.deleted_at is null and n.expiry > d.expiry)) end,
    'admin_old', case when public.opd_kpi_is_admin() then (select count(*) from public.opd_staff_docs d, today
        where d.deleted_at is null and d.uploaded_at < now() - interval '1 year' and (d.keep_until is null or d.keep_until < today.d)) end)
$$;
grant execute on function public.opd_docs_counts() to authenticated;

-- لوحة المدير: كل الموظفين المعتمدين وحالة كل نوع مفعّل
create or replace function public.opd_docs_admin()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  return jsonb_build_object(
    'types', coalesce((select jsonb_agg(to_jsonb(t) order by t.sort, t.id) from public.opd_doc_types t), '[]'::jsonb),
    'members', coalesce((select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'name', m.full_name, 'employee_no', m.employee_no,
        'job', m.job_title, 'role', m.role, 'nature', (select nature from public.opd_member_nature n where n.user_id = m.user_id)) order by m.full_name)
      from public.opd_appt_members m where m.status = 'approved'), '[]'::jsonb),
    'docs', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'user_id', d.user_id, 'type_id', d.type_id, 'title', d.title,
        'expiry', d.expiry, 'doc_year', d.doc_year, 'file_name', d.file_name, 'drive_id', d.drive_id, 'uploaded_at', d.uploaded_at,
        'keep_until', d.keep_until) order by d.uploaded_at desc)
      from public.opd_staff_docs d where d.deleted_at is null), '[]'::jsonb));
end $$;
grant execute on function public.opd_docs_admin() to authenticated;

create or replace function public.opd_docs_type_save(p_id int, p_name text, p_has_expiry boolean, p_multi boolean, p_scope text, p_yearly boolean, p_active boolean, p_sort int)
returns int language plpgsql security definer set search_path = public as $$
declare v int;
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  if p_id is null then
    insert into public.opd_doc_types (name, has_expiry, multi, scope, yearly, active, sort)
    values (btrim(p_name), p_has_expiry, p_multi, p_scope, p_yearly, p_active, coalesce(p_sort, 100)) returning id into v;
  else
    update public.opd_doc_types set name = btrim(p_name), has_expiry = p_has_expiry, multi = p_multi, scope = p_scope,
      yearly = p_yearly, active = p_active, sort = coalesce(p_sort, sort) where id = p_id returning id into v;
  end if;
  insert into public.opd_audit_log (action, target, detail) values ('doc_type', null, jsonb_build_object('id', v, 'name', p_name, 'active', p_active));
  return v;
end $$;
grant execute on function public.opd_docs_type_save(int, text, boolean, boolean, text, boolean, boolean, int) to authenticated;

-- «أبقِه سنة ثانية» للملفات القديمة
create or replace function public.opd_docs_keep(p_ids bigint[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  update public.opd_staff_docs set keep_until = ((now() at time zone 'Asia/Riyadh')::date + 365) where id = any(p_ids);
end $$;
grant execute on function public.opd_docs_keep(bigint[]) to authenticated;

-- ===== الأنواع (المفعّل الآن: BLS فقط) =====
insert into public.opd_doc_types (name, has_expiry, multi, scope, yearly, active, sort) values
  ('BLS', true, false, 'all', false, true, 1),
  ('مكافحة العدوى', true, false, 'all', false, false, 2),
  ('التصنيف المهني', true, false, 'health', false, false, 3),
  ('السيرة الذاتية', false, false, 'all', false, false, 4),
  ('الشهادة العلمية', false, true, 'all', false, false, 5),
  ('الدورات التدريبية', false, true, 'all', false, false, 6),
  ('قرارات التكليف', false, true, 'assigned', false, false, 7),
  ('الوصف الوظيفي موقّع', false, false, 'all', false, false, 8),
  ('إقرار سرية المعلومات', false, false, 'all', false, false, 9),
  ('نموذج حضور البرنامج التعريفي', false, false, 'all', false, false, 10),
  ('تقييم الأداء السنوي', false, true, 'all', true, false, 11),
  ('أخرى', false, true, 'optional', false, false, 12)
on conflict (name) do nothing;

-- رابط مشروع «مستندات الموظفين – المنصة» (Apps Script مستقل) والسر المشترك: للدالة الوسيطة فقط
create table if not exists public.opd_docs_link (
  id int primary key default 1 check (id = 1),
  script_url text,
  secret text not null default encode(gen_random_bytes(24), 'hex')
);
insert into public.opd_docs_link (id) values (1) on conflict do nothing;
alter table public.opd_docs_link enable row level security;
revoke all on public.opd_docs_link from anon, authenticated;
grant select on public.opd_docs_link to service_role;

-- دالة staffdocs تقرأ اسم الموظف ورقمه لتسمية الملف في الدرايف (8 ديسمبر 2026)
grant select (user_id, full_name, employee_no) on public.opd_appt_members to service_role;
