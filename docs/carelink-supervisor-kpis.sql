-- [2026-12-29] كير لينك (قرار خالد): المشرفة تشوف كل المؤشرات (العمل، الإطار، المسارات والجولة، الملاحظات حسب الطبيب)
-- بدون اسم من وثّقت الملاحظة؛ اسم الموثِّقة لها هي وللمدير فقط. إنجاز كل موظفة باسمها (المبادرات لكل فنية،
-- إنجاز المسارات لكل موظفة) يبقى للمدير فقط (قانون تقارير الموظفين)، والمشرفة تشوف المجموع.

-- 1) قائمة التنبيهات والرصد: اسم الموثِّقة وسجلها للموثِّقة والمدير فقط
create or replace function public.opd_clo_list()
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare lead boolean := public.opd_clp_lead(); adm boolean := public.opd_kpi_is_admin();
begin
  if not public.opd_clp_can() then raise exception 'Not authorized'; end if;
  return jsonb_build_object('lead', lead, 'now', now(),
    'rows', (select coalesce(jsonb_agg(
               case when adm or o.created_by = auth.uid()
                 then to_jsonb(o) - 'created_by' || jsonb_build_object('by', public.opd_clp_name(o.created_by))
                 else to_jsonb(o) - 'created_by' - 'log' end
               || jsonb_build_object('mine', o.created_by = auth.uid(),
               'repeat', case when lead and o.party_name is not null then (select count(*) from public.opd_cl_obs x where x.kind = 'alert' and x.party_name = o.party_name and x.topic = o.topic and x.started_at > now() - interval '30 days') else null end)
               order by (o.resolved_at is null) desc, o.started_at desc), '[]')
             from public.opd_cl_obs o
             where (lead or o.created_by = auth.uid()) and (o.resolved_at is null or o.started_at > now() - interval '60 days')));
end $function$;

-- 2) مؤشرات الإطار والمسارات والملاحظات: للمدير والمشرفة؛ الجداول باسم كل موظفة للمدير فقط
do $$
declare d text;
begin
  d := pg_get_functiondef('public.opd_clo_stats'::regproc);
  if position('opd_clp_lead()' in d) = 0 then
    d := replace(d, $q$if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;$q$,
                    $q$if not (public.opd_kpi_is_admin() or public.opd_clp_lead()) then raise exception 'Not authorized'; end if;$q$);
    d := replace(d, $q$'initiatives', (select$q$, $q$'initiatives_total', (select count(*) from public.opd_cl_initiatives i where i.quarter = q),
    'initiatives', case when not public.opd_kpi_is_admin() then '[]'::jsonb else (select$q$);
    d := replace(d, $q$from (select (e->>'id')::uuid id from jsonb_array_elements(public.opd_clp_team()) e) m),$q$,
                    $q$from (select (e->>'id')::uuid id from jsonb_array_elements(public.opd_clp_team()) e) m) end,$q$);
    if position('opd_clp_lead()' in d) = 0 or position('initiatives_total' in d) = 0 or position(') m) end,' in d) = 0 then raise exception 'clo_stats patch failed'; end if;
    execute d;
  end if;

  d := pg_get_functiondef('public.opd_clp_stats'::regproc);
  if position('opd_clp_lead()' in d) = 0 then
    d := replace(d, $q$if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;$q$,
                    $q$if not (public.opd_kpi_is_admin() or public.opd_clp_lead()) then raise exception 'Not authorized'; end if;$q$);
    d := replace(d, $q$'staff', (select$q$, $q$'staff', case when not public.opd_kpi_is_admin() then '[]'::jsonb else (select$q$);
    d := replace(d, $q$from public.opd_clp_cases where assignee is not null group by assignee) s),$q$,
                    $q$from public.opd_clp_cases where assignee is not null group by assignee) s) end,$q$);
    if position('opd_clp_lead()' in d) = 0 or position('group by assignee) s) end,' in d) = 0 then raise exception 'clp_stats patch failed'; end if;
    execute d;
  end if;

  d := pg_get_functiondef('public.opd_clo_party_stats'::regproc);
  if position('opd_clp_lead()' in d) = 0 then
    d := replace(d, $q$if not public.opd_kpi_is_admin() then raise exception 'غير مصرح'; end if;$q$,
                    $q$if not (public.opd_kpi_is_admin() or public.opd_clp_lead()) then raise exception 'غير مصرح'; end if;$q$);
    if position('opd_clp_lead()' in d) = 0 then raise exception 'party_stats patch failed'; end if;
    execute d;
  end if;
end $$;
