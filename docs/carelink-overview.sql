-- [2026-12-29] كير لينك: «حجم العمل الكلي» لفريق كير لينك (قرار خالد): أرقام عامة فقط، بدون أسماء موظفات أو مرضى
-- وبدون أرقام لكل موظفة (قانون تقارير الموظفين). تفتح لكل من له دور في كير لينك (opd_cl_role).
create or replace function public.opd_cl_overview()
returns jsonb language plpgsql stable security definer set search_path to ''
as $$
declare t date := (now() at time zone 'Asia/Riyadh')::date;
begin
  if public.opd_cl_role() is null then raise exception 'غير مصرح'; end if;
  return jsonb_build_object(
    'at', now(),
    'rev', (select jsonb_build_object('days', 90, 'total', count(*),
        'done', count(*) filter (where contact = 'تم التواصل' and plan = 'نعم' and back = 'نعم'),
        'partial', count(*) filter (where contact = 'تم التواصل' and not (plan = 'نعم' and back = 'نعم')),
        'none', count(*) filter (where contact is null),
        'noanswer', count(*) filter (where contact = 'لم يرد'),
        'badnum', count(*) filter (where contact = 'رقم غير صحيح'),
        'unassigned', count(*) filter (where assignee is null))
      from public.opd_cl_reverse where book_day >= t - 90),
    'tri', (select jsonb_build_object('days', 60, 'total', count(*),
        'reached', count(*) filter (where contact = 'تم التواصل'),
        'wants', count(*) filter (where contact = 'تم التواصل' and wants = 'نعم'),
        'none', count(*) filter (where contact is null),
        'noanswer', count(*) filter (where contact = 'لم يرد'),
        'badnum', count(*) filter (where contact = 'رقم غير صحيح'),
        'unassigned', count(*) filter (where assignee is null))
      from public.opd_cl_triage_ns where appt_date >= t - 60),
    'clp', (select coalesce(jsonb_agg(jsonb_build_object('pathway', pathway, 'open', o, 'done', d) order by pathway), '[]'::jsonb)
      from (select pathway, count(*) filter (where col <> 'done') o, count(*) filter (where col = 'done') d from public.opd_clp_cases group by pathway) x)
  );
end $$;
revoke all on function public.opd_cl_overview() from public, anon;
grant execute on function public.opd_cl_overview() to authenticated;
