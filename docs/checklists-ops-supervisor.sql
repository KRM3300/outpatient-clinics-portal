-- [2026-12-27] قرار خالد: قوائم تحقق تنسيق العمليات يديرها مشرف العمليات (ops_supervisor): يفعّل ويوقف ويعدّل بنود قوائم job_title='ops' فقط، ويتابع إنجازها.
create policy cl_tpl_ops_sup on public.opd_checklist_templates for update to authenticated
  using (public.opd_has_perm('ops_supervisor') and job_title = 'ops')
  with check (public.opd_has_perm('ops_supervisor') and job_title = 'ops');
create policy cl_tpl_ops_sup_ins on public.opd_checklist_templates for insert to authenticated
  with check (public.opd_has_perm('ops_supervisor') and job_title = 'ops');

create or replace function public.opd_checklist_report(p_from date, p_to date)
 returns table(run_date date, template text, staff text, done integer, total integer, completed boolean, note text)
 language sql stable security definer set search_path to 'public' as $function$
  select r.run_date, t.name, coalesce(nullif(btrim(m.full_name), ''), 'بدون اسم'),
         jsonb_array_length(r.checked), r.total, r.completed_at is not null, r.note
  from public.opd_checklist_runs r
  join public.opd_checklist_templates t on t.id = r.template_id
  left join public.opd_appt_members m on m.user_id = r.user_id
  where (public.opd_has_perm('tasks_manage') or (public.opd_has_perm('ops_supervisor') and t.job_title = 'ops'))
    and r.run_date between p_from and p_to
  order by r.run_date desc, t.name, 3;
$function$;
