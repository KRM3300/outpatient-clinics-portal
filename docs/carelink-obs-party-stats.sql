-- [2026-12-29] كير لينك، «التنبيهات والرصد»: مؤشرات حسب الطبيب والعيادة والبند (قرار خالد). للمدير فقط.
-- الاسم يُوحَّد (بدون «د.» و«الدكتور» والمسافات الزائدة) حتى لا يُحسب الطبيب الواحد مرتين.
create or replace function public.opd_clo_norm_name(t text)
returns text language sql immutable set search_path to ''
as $$ select nullif(btrim(translate(regexp_replace(regexp_replace(coalesce(t, ''), '^\s*(د\.?|الدكتور|الدكتورة|دكتور|دكتورة|dr\.?)\s*', '', 'i'), '\s+', ' ', 'g'), 'أإآةى', 'اااهي')), '') $$;

create or replace function public.opd_clo_party_stats()
returns jsonb language plpgsql stable security definer set search_path to ''
as $$
declare d30 timestamptz := now() - interval '30 days';
  q0 timestamptz := (date_trunc('quarter', (now() at time zone 'Asia/Riyadh')) at time zone 'Asia/Riyadh');
begin
  if not public.opd_kpi_is_admin() then raise exception 'غير مصرح'; end if;
  return jsonb_build_object(
    'quarter_from', (date_trunc('quarter', (now() at time zone 'Asia/Riyadh')))::date,
    'doctors', (select coalesce(jsonb_agg(x order by (x->>'nq')::int desc, (x->>'n30')::int desc), '[]'::jsonb) from (
      select jsonb_build_object(
        'name', mode() within group (order by btrim(o.party_name)),
        'clinic', mode() within group (order by btrim(o.dept)),
        'n30', count(*) filter (where o.started_at >= d30),
        'nq', count(*) filter (where o.started_at >= q0),
        'total', count(*),
        'repeat', count(*) - count(distinct o.topic),
        'top', mode() within group (order by o.topic)) x
      from public.opd_cl_obs o
      where o.kind = 'alert' and o.party_type = 'طبيب' and public.opd_clo_norm_name(o.party_name) is not null
      group by public.opd_clo_norm_name(o.party_name)) s),
    'clinics', (select coalesce(jsonb_agg(jsonb_build_object('clinic', c, 'n30', n30, 'nq', nq, 'total', t, 'top', top) order by nq desc, n30 desc), '[]'::jsonb) from (
      select btrim(o.dept) c, count(*) filter (where o.started_at >= d30) n30, count(*) filter (where o.started_at >= q0) nq, count(*) t, mode() within group (order by o.topic) top
      from public.opd_cl_obs o where nullif(btrim(o.dept), '') is not null group by btrim(o.dept)) s),
    'topics', (select coalesce(jsonb_agg(jsonb_build_object('topic', topic, 'kind', kind, 'n30', n30, 'nq', nq, 'total', t) order by nq desc, n30 desc), '[]'::jsonb) from (
      select o.topic, o.kind, count(*) filter (where o.started_at >= d30) n30, count(*) filter (where o.started_at >= q0) nq, count(*) t
      from public.opd_cl_obs o group by o.topic, o.kind) s)
  );
end $$;
revoke all on function public.opd_clo_party_stats() from public, anon;
grant execute on function public.opd_clo_party_stats() to authenticated;
