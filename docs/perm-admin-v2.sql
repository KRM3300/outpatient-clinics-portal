-- [2026-12-31] قرار خالد: إدارة الصلاحيات الجديدة (/permissions/، للمدير): من الموظف، ومن الصلاحية لعدة موظفين، والأدوار، والمراجعة الربعية،
-- والصلاحية المؤقتة بتاريخ انتهاء. الصلاحيات الحالية بدون تغيير. migration perm_admin_v2

alter table public.opd_user_perms add column if not exists expires_at timestamptz;

create table if not exists public.opd_perm_audit (
  id bigserial primary key, user_id uuid not null, perm text not null, action text not null, expires_at timestamptz, note text,
  actor uuid, at timestamptz not null default now());
create table if not exists public.opd_roles (
  id bigserial primary key, name text not null unique, description text, job_title text, perms text[] not null default '{}',
  updated_by uuid, updated_at timestamptz not null default now());
create table if not exists public.opd_role_members (
  role_id bigint not null references public.opd_roles(id) on delete cascade, user_id uuid not null, added_by uuid, added_at timestamptz not null default now(),
  primary key (role_id, user_id));
create index if not exists opd_role_members_user_idx on public.opd_role_members(user_id);
create table if not exists public.opd_perm_reviews (
  id bigserial primary key, user_id uuid not null, perm text not null, quarter text not null, decision text not null check (decision in ('keep','remove','extend')),
  actor uuid, at timestamptz not null default now());
create index if not exists opd_perm_reviews_q_idx on public.opd_perm_reviews(quarter, user_id, perm);
alter table public.opd_perm_audit enable row level security;
alter table public.opd_roles enable row level security;
alter table public.opd_role_members enable row level security;
alter table public.opd_perm_reviews enable row level security;
revoke all on public.opd_perm_audit, public.opd_roles, public.opd_role_members, public.opd_perm_reviews from anon, authenticated;

-- الأدوار الأولى من صلاحيات الوظائف الافتراضية الموجودة في المنصة (JOB_DEFAULTS)، بدون أعضاء
insert into public.opd_roles (name, description, job_title, perms) values
 ('موظف استقبال','الصلاحيات الأساسية لموظف استقبال العيادات','reception','{appt_fu_request,appt_fu_handle,pe_handle,nc_submit}'),
 ('كير لينك','الصلاحيات الأساسية لموظفة كير لينك','carelink','{appt_fu_request,appt_fu_handle,pe_handle,nc_submit}'),
 ('تجربة المريض','موظف تجربة المريض','pe_agent','{pe_submit,nc_submit}'),
 ('تنسيق العمليات','موظف تنسيق العمليات','ops','{ops_handle,nc_submit}'),
 ('موظف علاج طبيعي','قسم العلاج الطبيعي','physio','{pt_staff}'),
 ('رئيس قسم العلاج الطبيعي','قسم العلاج الطبيعي','physio_head','{pt_head}'),
 ('موظف تنسيق طبي','سجل التحويل الخارجي','med_coord','{extref_coord}'),
 ('مشرف التنسيق الطبي','سجل التحويل الخارجي','med_coord_head','{extref_coord,extref_head}'),
 ('مشرف','مشرف فترة','supervisor','{nc_submit}')
on conflict (name) do nothing;

-- الصلاحية المنتهية ما تنحسب (فوراً)، وتنشال يومياً بالوظيفة الموجودة opd-trainee-expire
create or replace function public.opd_has_perm(p text) returns boolean language sql stable security definer set search_path to 'public' as $function$
  select public.opd_kpi_is_admin()
      or exists (select 1 from public.opd_user_perms u
                 join public.opd_appt_members m on m.user_id = u.user_id and m.status = 'approved'
                 where u.user_id = auth.uid() and u.perm = p and (u.expires_at is null or u.expires_at > now()));
$function$;

create or replace function public.opd_perm_expire() returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  with d as (delete from public.opd_user_perms where expires_at is not null and expires_at <= now() returning user_id, perm, expires_at)
  insert into public.opd_perm_audit (user_id, perm, action, expires_at, note) select user_id, perm, 'expired', expires_at, 'انتهت المدة' from d;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.opd_perm_expire() from public, anon, authenticated;

create or replace function public.opd_perm_quarter_() returns text language sql stable as $$
  select to_char((now() at time zone 'Asia/Riyadh'), 'YYYY') || '-Q' || to_char((now() at time zone 'Asia/Riyadh'), 'Q') $$;

-- كل البيانات للشاشات الأربع (المدير فقط)
create or replace function public.opd_perm_matrix() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare q text := public.opd_perm_quarter_();
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return jsonb_build_object('quarter', q,
    'members', (select coalesce(jsonb_agg(jsonb_build_object('user_id', m.user_id, 'name', m.full_name, 'job', m.job_title, 'role', m.role, 'status', m.status) order by m.full_name), '[]'::jsonb)
                from public.opd_appt_members m where m.status in ('approved','pending')),
    'grants', (select coalesce(jsonb_agg(jsonb_build_object('user_id', u.user_id, 'perm', u.perm, 'expires_at', u.expires_at, 'granted_at', u.granted_at, 'by', g.full_name)), '[]'::jsonb)
               from public.opd_user_perms u left join public.opd_appt_members g on g.user_id = u.granted_by),
    'roles', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'description', r.description, 'job', r.job_title, 'perms', r.perms,
               'members', (select coalesce(jsonb_agg(rm.user_id), '[]'::jsonb) from public.opd_role_members rm where rm.role_id = r.id)) order by r.name), '[]'::jsonb) from public.opd_roles r),
    'reviews', (select coalesce(jsonb_agg(jsonb_build_object('user_id', v.user_id, 'perm', v.perm, 'decision', v.decision, 'at', v.at)), '[]'::jsonb) from public.opd_perm_reviews v where v.quarter = q),
    'audit', (select coalesce(jsonb_agg(x order by (x->>'at') desc), '[]'::jsonb) from (select jsonb_build_object('user', um.full_name, 'perm', a.perm, 'action', a.action, 'expires_at', a.expires_at, 'note', a.note, 'by', am.full_name, 'at', a.at) x
               from public.opd_perm_audit a left join public.opd_appt_members um on um.user_id = a.user_id left join public.opd_appt_members am on am.user_id = a.actor order by a.id desc limit 100) z));
end $$;

-- إعطاء صلاحية لعدة موظفين (دائمة أو لين تاريخ، تنتهي آخر اليوم بتوقيت الرياض)
create or replace function public.opd_perm_grant(p_users uuid[], p_perm text, p_until date default null, p_note text default null) returns int
language plpgsql security definer set search_path = public as $$
declare u uuid; n int := 0; ex timestamptz := case when p_until is null then null else ((p_until + 1)::timestamp at time zone 'Asia/Riyadh') end;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if p_until is not null and p_until < (now() at time zone 'Asia/Riyadh')::date then raise exception 'تاريخ الانتهاء لازم يكون اليوم أو بعده'; end if;
  foreach u in array coalesce(p_users, '{}') loop
    if u = auth.uid() then continue; end if;
    if not exists (select 1 from public.opd_appt_members where user_id = u) then continue; end if;
    insert into public.opd_user_perms (user_id, perm, granted_by, expires_at) values (u, p_perm, auth.uid(), ex)
      on conflict (user_id, perm) do update set expires_at = excluded.expires_at, granted_by = excluded.granted_by;
    insert into public.opd_perm_audit (user_id, perm, action, expires_at, note, actor) values (u, p_perm, 'grant', ex, nullif(btrim(p_note),''), auth.uid());
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function public.opd_perm_revoke(p_users uuid[], p_perm text, p_note text default null) returns int
language plpgsql security definer set search_path = public as $$
declare u uuid; n int := 0;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  foreach u in array coalesce(p_users, '{}') loop
    if u = auth.uid() then continue; end if;
    delete from public.opd_user_perms where user_id = u and perm = p_perm;
    if found then
      insert into public.opd_perm_audit (user_id, perm, action, note, actor) values (u, p_perm, 'revoke', nullif(btrim(p_note),''), auth.uid());
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;

-- الأدوار: حفظ (تعريف فقط، ما يغيّر صلاحيات أحد)، حذف، إضافة أعضاء (تعطيهم صلاحيات الدور)، شيل عضو (العضوية فقط)
create or replace function public.opd_role_save(p_id bigint, p_name text, p_description text, p_job text, p_perms text[]) returns bigint
language plpgsql security definer set search_path = public as $$
declare i bigint;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if length(btrim(coalesce(p_name,''))) < 2 then raise exception 'اكتب اسم الدور'; end if;
  if p_id is null then
    insert into public.opd_roles (name, description, job_title, perms, updated_by) values (btrim(p_name), nullif(btrim(p_description),''), nullif(p_job,''), coalesce(p_perms,'{}'), auth.uid()) returning id into i;
  else
    update public.opd_roles set name = btrim(p_name), description = nullif(btrim(p_description),''), job_title = nullif(p_job,''), perms = coalesce(p_perms,'{}'), updated_by = auth.uid(), updated_at = now() where id = p_id returning id into i;
    if i is null then raise exception 'الدور غير موجود'; end if;
  end if;
  insert into public.opd_perm_audit (user_id, perm, action, note, actor) values (auth.uid(), 'role:' || i, 'role_save', btrim(p_name) || ': ' || array_to_string(coalesce(p_perms,'{}'), ', '), auth.uid());
  return i;
end $$;

create or replace function public.opd_role_delete(p_id bigint) returns void language plpgsql security definer set search_path = public as $$
declare nm text;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  delete from public.opd_roles where id = p_id returning name into nm;
  if nm is null then raise exception 'الدور غير موجود'; end if;
  insert into public.opd_perm_audit (user_id, perm, action, note, actor) values (auth.uid(), 'role:' || p_id, 'role_delete', nm || ' (صلاحيات الأعضاء باقية)', auth.uid());
end $$;

create or replace function public.opd_role_assign(p_role bigint, p_users uuid[]) returns int language plpgsql security definer set search_path = public as $$
declare r public.opd_roles; u uuid; p text; n int := 0;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  select * into r from public.opd_roles where id = p_role;
  if not found then raise exception 'الدور غير موجود'; end if;
  foreach u in array coalesce(p_users, '{}') loop
    if u = auth.uid() or not exists (select 1 from public.opd_appt_members where user_id = u) then continue; end if;
    insert into public.opd_role_members (role_id, user_id, added_by) values (p_role, u, auth.uid()) on conflict do nothing;
    foreach p in array r.perms loop
      if not exists (select 1 from public.opd_user_perms where user_id = u and perm = p) then
        insert into public.opd_user_perms (user_id, perm, granted_by) values (u, p, auth.uid());
        insert into public.opd_perm_audit (user_id, perm, action, note, actor) values (u, p, 'grant', 'من الدور: ' || r.name, auth.uid());
      end if;
    end loop;
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function public.opd_role_unassign(p_role bigint, p_user uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  delete from public.opd_role_members where role_id = p_role and user_id = p_user;
  insert into public.opd_perm_audit (user_id, perm, action, note, actor) values (p_user, 'role:' || p_role, 'role_unassign', 'شيل من الدور (صلاحياته باقية)', auth.uid());
end $$;

-- المراجعة الربعية: إبقاء أو شيل أو تمديد
create or replace function public.opd_perm_review(p_user uuid, p_perm text, p_decision text, p_until date default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if p_decision not in ('keep','remove','extend') then raise exception 'اختر القرار'; end if;
  if p_decision = 'remove' then perform public.opd_perm_revoke(array[p_user], p_perm, 'المراجعة الربعية');
  elsif p_decision = 'extend' then
    if p_until is null then raise exception 'اختر تاريخ التمديد'; end if;
    perform public.opd_perm_grant(array[p_user], p_perm, p_until, 'تمديد من المراجعة');
  end if;
  insert into public.opd_perm_reviews (user_id, perm, quarter, decision, actor) values (p_user, p_perm, public.opd_perm_quarter_(), p_decision, auth.uid());
end $$;

revoke all on function public.opd_perm_matrix(), public.opd_perm_grant(uuid[],text,date,text), public.opd_perm_revoke(uuid[],text,text), public.opd_role_save(bigint,text,text,text,text[]),
  public.opd_role_delete(bigint), public.opd_role_assign(bigint,uuid[]), public.opd_role_unassign(bigint,uuid), public.opd_perm_review(uuid,text,text,date) from public, anon;
grant execute on function public.opd_perm_matrix(), public.opd_perm_grant(uuid[],text,date,text), public.opd_perm_revoke(uuid[],text,text), public.opd_role_save(bigint,text,text,text,text[]),
  public.opd_role_delete(bigint), public.opd_role_assign(bigint,uuid[]), public.opd_role_unassign(bigint,uuid), public.opd_perm_review(uuid,text,text,date) to authenticated;

-- الانتهاء اليومي داخل الوظيفة الموجودة (بدون وظيفة جديدة)
select cron.alter_job((select jobid from cron.job where jobname = 'opd-trainee-expire'), command := ' select public.opd_trainee_expire(); select public.opd_perm_expire(); ');
