-- [2026-12-31] قرار خالد: «المشاكل المتكررة» من تقارير عدم الالتزام لمن يرفع التقارير: اسم الطبيب والقسم وعدد كل مشكلة والإجراء المسجل،
-- والأقسام الأخرى بنوع المشكلة بدون أسماء، وتقارير موظفي العيادات (استقبال) لا تظهر، ولا يظهر اسم من رفع. الإجراء يسجله المدير. migration nc_board
create table if not exists public.opd_nc_actions (
  id bigserial primary key, subject_name text not null, specialty text, action text not null, created_by uuid, created_at timestamptz not null default now());
alter table public.opd_nc_actions enable row level security;
revoke all on public.opd_nc_actions from anon, authenticated;

create or replace function public.opd_nc_norm_(t text) returns text language sql immutable as $$ select lower(regexp_replace(btrim(coalesce(t,'')), '\s+', ' ', 'g')) $$;

create or replace function public.opd_nc_board(p_period text default 'month') returns jsonb language plpgsql stable security definer set search_path = public as $$
declare since timestamptz := case when p_period = 'q' then now() - interval '90 days'
  else date_trunc('month', now() at time zone 'Asia/Riyadh') at time zone 'Asia/Riyadh' end; adm boolean := public.opd_kpi_is_admin();
begin
  if not (adm or public.opd_nc_can_submit() or public.opd_has_perm('nc_view')) then raise exception 'Not authorized'; end if;
  return jsonb_build_object('admin', adm, 'since', since,
    'reports', (select count(*) from public.opd_nc_reports where occurred_at >= since),
    'actions', (select count(*) from public.opd_nc_actions where created_at >= since),
    'doctors', (select coalesce(jsonb_agg(d order by (d->>'n')::int desc, d->>'name'), '[]'::jsonb) from (
        select jsonb_build_object('name', min(btrim(r.employee_name)), 'specialty', min(r.specialty), 'n', count(*),
          'problems', (select jsonb_agg(jsonb_build_object('t', x.t, 'n', x.n) order by x.n desc) from (
              select r2.observation_type t, count(*) n from public.opd_nc_reports r2
              where r2.work_nature = 'طبيب' and r2.occurred_at >= since and public.opd_nc_norm_(r2.employee_name) = public.opd_nc_norm_(min(r.employee_name)) group by 1) x),
          'action', (select jsonb_build_object('text', a.action, 'at', a.created_at) from public.opd_nc_actions a
              where public.opd_nc_norm_(a.subject_name) = public.opd_nc_norm_(min(r.employee_name)) order by a.id desc limit 1)) d
        from public.opd_nc_reports r where r.work_nature = 'طبيب' and r.occurred_at >= since and btrim(coalesce(r.employee_name,'')) <> ''
        group by public.opd_nc_norm_(r.employee_name)) z),
    'others', (select coalesce(jsonb_agg(jsonb_build_object('nature', o.work_nature, 't', o.observation_type, 'n', o.n) order by o.n desc), '[]'::jsonb) from (
        select work_nature, observation_type, count(*) n from public.opd_nc_reports
        where occurred_at >= since and work_nature not in ('طبيب','استقبال') group by 1, 2) o));
end $$;

create or replace function public.opd_nc_action_add(p_name text, p_specialty text, p_action text) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'تسجيل الإجراء للمدير فقط'; end if;
  if length(btrim(coalesce(p_name,''))) < 3 then raise exception 'اسم الطبيب ناقص'; end if;
  if length(btrim(coalesce(p_action,''))) < 3 or length(p_action) > 300 then raise exception 'اكتب الإجراء (من 3 إلى 300 حرف)'; end if;
  insert into public.opd_nc_actions (subject_name, specialty, action, created_by) values (btrim(p_name), nullif(btrim(p_specialty),''), btrim(p_action), auth.uid());
  insert into public.opd_audit_log (action, detail) values ('nc_action_add', jsonb_build_object('doctor', btrim(p_name)));
end $$;

revoke all on function public.opd_nc_board(text), public.opd_nc_action_add(text,text,text) from public, anon;
grant execute on function public.opd_nc_board(text), public.opd_nc_action_add(text,text,text) to authenticated;
