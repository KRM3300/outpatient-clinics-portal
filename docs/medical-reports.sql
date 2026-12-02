-- التقارير الطبية (السمعيات والبصريات) — 3 ديسمبر 2026
-- التقارير نفسها في شيت «التقارير الطبية – العيادات الخارجية» عبر دالة medreports؛ لا تُخزَّن بيانات المرضى هنا.
-- هنا فقط: الصلاحيتان، وسجل التدقيق (رقم التقرير ونوعه).
do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('''reports_audio''' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check '
            || replace(d, ']', ', ''reports_audio''::text, ''reports_optic''::text]');
  end if;
end $$;

create or replace function public.opd_report_audit(p_action text, p_ref text, p_kind text)
returns void language plpgsql security definer set search_path = '' as $fn$
begin
  if p_action not in ('report_issue', 'report_open') then raise exception 'invalid'; end if;
  if p_ref !~ '^(AUD|OPT)-[0-9]{4}-[0-9]{4,6}$' then raise exception 'invalid'; end if;
  if not (public.opd_kpi_is_admin() or public.opd_has_perm('reports_audio') or public.opd_has_perm('reports_optic')) then
    raise exception 'Not authorized';
  end if;
  insert into public.opd_audit_log (action, detail) values (p_action, jsonb_build_object('ref', p_ref, 'kind', left(p_kind, 10)));
end $fn$;
revoke all on function public.opd_report_audit(text, text, text) from public, anon;
grant execute on function public.opd_report_audit(text, text, text) to authenticated;
