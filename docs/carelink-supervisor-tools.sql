-- [2026-12-30] طلبات مشرفة كير لينك (قرار خالد): الموظفة الميدانية، وتوزيع مرضى الأولوية.
-- الميدانية: لا يُوزَّع عليها تلقائياً (التوزيع بالتساوي)، ويبقى الإسناد اليدوي ممكناً. المشرفة والمدير فقط.
create table if not exists public.opd_cl_field (
  user_id uuid primary key,
  set_by uuid, set_at timestamptz not null default now()
);
alter table public.opd_cl_field enable row level security;
create trigger opd_audit_row after insert or update or delete on public.opd_cl_field for each row execute function public.opd_audit_row_trg('full');

-- إسناد مرضى الأولوية (بيانات المرضى في الشيت، هنا رقم السجل والمسؤولة فقط)
create table if not exists public.opd_cl_pts_assign (
  ref text primary key check (char_length(ref) between 1 and 40),
  assignee text check (char_length(assignee) <= 120),
  log jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.opd_cl_pts_assign enable row level security;
create trigger opd_audit_row after insert or update or delete on public.opd_cl_pts_assign for each row execute function public.opd_audit_row_trg('full');

create or replace function public.opd_cl_team_meta() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when public.opd_cl_role() in ('admin', 'supervisor') then coalesce((
    select jsonb_agg(jsonb_build_object('name', n, 'field', f) order by n) from (
      select distinct on (btrim(m.full_name)) btrim(m.full_name) n, exists (select 1 from public.opd_cl_field x where x.user_id = m.user_id) f
      from public.opd_appt_members m
      where m.status = 'approved' and coalesce(btrim(m.full_name), '') <> ''
        and exists (select 1 from public.opd_user_perms u where u.user_id = m.user_id and u.perm in ('cl_staff', 'cl_supervisor'))) s), '[]'::jsonb) end;
$$;

create or replace function public.opd_cl_set_field(p_name text, p_field boolean) returns void language plpgsql security definer set search_path to ''
as $$
declare uid uuid;
begin
  if public.opd_cl_role() not in ('admin', 'supervisor') then raise exception 'غير مصرح'; end if;
  select m.user_id into uid from public.opd_appt_members m
   where btrim(m.full_name) = btrim(p_name) and m.status = 'approved'
     and exists (select 1 from public.opd_user_perms u where u.user_id = m.user_id and u.perm in ('cl_staff', 'cl_supervisor')) limit 1;
  if uid is null then raise exception 'الموظفة غير موجودة في فريق كير لينك'; end if;
  if p_field then insert into public.opd_cl_field (user_id, set_by) values (uid, auth.uid()) on conflict (user_id) do update set set_by = excluded.set_by, set_at = now();
  else delete from public.opd_cl_field where user_id = uid; end if;
end $$;

create or replace function public.opd_cl_pts_assign_list() returns jsonb language sql stable security definer set search_path to ''
as $$ select case when public.opd_cl_role() is not null then coalesce((select jsonb_object_agg(ref, assignee) from public.opd_cl_pts_assign where assignee is not null), '{}'::jsonb) end $$;

create or replace function public.opd_cl_pts_assign_set(p_refs text[], p_assignee text) returns int language plpgsql security definer set search_path to ''
as $$
declare r text; n int := 0; who text := nullif(btrim(coalesce(p_assignee, '')), ''); me text;
begin
  if public.opd_cl_role() not in ('admin', 'supervisor') then raise exception 'غير مصرح'; end if;
  if cardinality(p_refs) > 2000 then raise exception 'عدد كبير'; end if;
  if who is not null and not (who = any (public.opd_cl_team_names())) then raise exception 'الموظفة غير موجودة في فريق كير لينك'; end if;
  me := coalesce(public.opd_my_full_name(), 'المشرفة');
  foreach r in array p_refs loop
    r := left(btrim(r), 40);
    continue when r = '';
    insert into public.opd_cl_pts_assign (ref, assignee, log, updated_at)
    values (r, who, jsonb_build_array(jsonb_build_object('at', now(), 'by', me, 'assign', who)), now())
    on conflict (ref) do update set assignee = excluded.assignee, updated_at = now(),
      log = public.opd_cl_pts_assign.log || jsonb_build_array(jsonb_build_object('at', now(), 'by', me, 'assign', who));
    n := n + 1;
  end loop;
  return n;
end $$;

revoke all on function public.opd_cl_team_meta(), public.opd_cl_set_field(text, boolean), public.opd_cl_pts_assign_list(), public.opd_cl_pts_assign_set(text[], text) from public, anon;
grant execute on function public.opd_cl_team_meta(), public.opd_cl_set_field(text, boolean), public.opd_cl_pts_assign_list(), public.opd_cl_pts_assign_set(text[], text) to authenticated;
