-- الحوكمة — المرحلة الثانية (1 ديسمبر 2026). إضافة فقط.

-- 1) التحقق الثنائي للمدير: إذا فعّل المدير التحقق الثنائي، صلاحيات الإدارة لا تعمل إلا بجلسة مكتملة التحقق (aal2).
create or replace function public.opd_mfa_ok() returns boolean
language sql stable security definer set search_path = public, auth as $$
  select coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2'
      or not exists (select 1 from auth.mfa_factors f where f.user_id = auth.uid() and f.status = 'verified');
$$;
revoke all on function public.opd_mfa_ok() from public, anon;
grant execute on function public.opd_mfa_ok() to authenticated;

create or replace function public.opd_kpi_is_admin() returns boolean
language sql stable security definer set search_path to 'public' as $function$
  select exists (select 1 from public.opd_appt_members
    where user_id = auth.uid() and role = 'admin' and status = 'approved')
    and public.opd_mfa_ok();
$function$;

-- 2) سجل تدقيق موحّد: منح الصلاحيات وسحبها، والاعتماد والإيقاف وتغيير الدور والوظيفة
create table if not exists public.opd_audit_log (
  id bigserial primary key,
  at timestamptz not null default now(),
  actor uuid default auth.uid(),
  action text not null,
  target uuid,
  detail jsonb
);
alter table public.opd_audit_log enable row level security;
revoke all on public.opd_audit_log from anon, authenticated;
grant select on public.opd_audit_log to authenticated;
drop policy if exists audit_admin_read on public.opd_audit_log;
create policy audit_admin_read on public.opd_audit_log for select to authenticated using (public.opd_kpi_is_admin());

create or replace function public.opd_audit_perms_trg() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    insert into public.opd_audit_log (action, target, detail) values ('perm_grant', new.user_id, jsonb_build_object('perm', new.perm));
  elsif tg_op = 'DELETE' then
    insert into public.opd_audit_log (action, target, detail) values ('perm_revoke', old.user_id, jsonb_build_object('perm', old.perm));
  end if;
  return null;
end $$;
drop trigger if exists opd_audit_perms on public.opd_user_perms;
create trigger opd_audit_perms after insert or delete on public.opd_user_perms for each row execute function public.opd_audit_perms_trg();

create or replace function public.opd_audit_members_trg() returns trigger
language plpgsql security definer set search_path = public as $$
declare d jsonb := '{}'::jsonb;
begin
  if tg_op = 'INSERT' then
    insert into public.opd_audit_log (action, target, detail) values ('member_register', new.user_id, jsonb_build_object('status', new.status, 'job', new.job_title));
    return null;
  end if;
  if new.status is distinct from old.status then d := d || jsonb_build_object('status', jsonb_build_array(old.status, new.status)); end if;
  if new.role is distinct from old.role then d := d || jsonb_build_object('role', jsonb_build_array(old.role, new.role)); end if;
  if new.job_title is distinct from old.job_title then d := d || jsonb_build_object('job', jsonb_build_array(old.job_title, new.job_title)); end if;
  if new.outpatient_staff is distinct from old.outpatient_staff then d := d || jsonb_build_object('opd', jsonb_build_array(old.outpatient_staff, new.outpatient_staff)); end if;
  if d <> '{}'::jsonb then
    insert into public.opd_audit_log (action, target, detail) values ('member_change', new.user_id, d);
  end if;
  return null;
end $$;
drop trigger if exists opd_audit_members on public.opd_appt_members;
create trigger opd_audit_members after insert or update on public.opd_appt_members for each row execute function public.opd_audit_members_trg();

-- قائمة السجل بالأسماء (للمدير)
create or replace function public.opd_audit_list(p_limit int default 300) returns table (
  at timestamptz, action text, actor_name text, target_name text, detail jsonb)
language sql stable security definer set search_path = public as $$
  select l.at, l.action,
         coalesce(nullif(btrim(a.full_name), ''), (select email from auth.users where id = l.actor), 'النظام'),
         coalesce(nullif(btrim(t.full_name), ''), (select email from auth.users where id = l.target), ''),
         l.detail
  from public.opd_audit_log l
  left join public.opd_appt_members a on a.user_id = l.actor
  left join public.opd_appt_members t on t.user_id = l.target
  where public.opd_kpi_is_admin()
  order by l.at desc
  limit least(greatest(coalesce(p_limit, 300), 1), 2000);
$$;
revoke all on function public.opd_audit_list(int) from public, anon;
grant execute on function public.opd_audit_list(int) to authenticated;

-- 3) مراجعة الحسابات: آخر دخول لكل حساب معتمد وعدد صلاحياته (للمدير)
create or replace function public.opd_account_review() returns table (
  user_id uuid, full_name text, email text, job_title text, outpatient_staff boolean,
  last_sign_in timestamptz, perms int, mfa boolean)
language sql stable security definer set search_path = public, auth as $$
  select m.user_id, m.full_name, u.email, m.job_title, m.outpatient_staff, u.last_sign_in_at,
         (select count(*)::int from public.opd_user_perms p where p.user_id = m.user_id),
         exists (select 1 from auth.mfa_factors f where f.user_id = m.user_id and f.status = 'verified')
  from public.opd_appt_members m join auth.users u on u.id = m.user_id
  where m.status = 'approved' and public.opd_kpi_is_admin()
  order by u.last_sign_in_at nulls first;
$$;
revoke all on function public.opd_account_review() from public, anon;
grant execute on function public.opd_account_review() to authenticated;

-- 4) نسخة احتياطية يحمّلها المدير (كل جداول المنصة، بدون جداول المفاتيح السرية)
create or replace function public.opd_admin_backup() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record; out jsonb := '{}'::jsonb; rows jsonb;
begin
  if not public.opd_kpi_is_admin() then raise exception 'للمدير فقط'; end if;
  for r in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind = 'r'
             and not exists (select 1 from information_schema.columns k where k.table_schema = 'public' and k.table_name = c.relname
                             and (k.column_name ilike '%secret%' or k.column_name ilike '%token%' or k.column_name ilike '%key%'))
           order by c.relname loop
    execute format('select coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) from public.%I t', r.relname) into rows;
    out := out || jsonb_build_object(r.relname, rows);
  end loop;
  insert into public.opd_audit_log (action, detail) values ('backup_download', jsonb_build_object('tables', (select count(*) from jsonb_object_keys(out))));
  return jsonb_build_object('at', now(), 'tables', out);
end $$;
revoke all on function public.opd_admin_backup() from public, anon;
grant execute on function public.opd_admin_backup() to authenticated;
