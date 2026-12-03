-- مواعيد تحتاج حجز (المواعيد المتجاوزة اللي مهلتها ما انتهت) — 3 ديسمبر 2026
-- الحالات نفسها في شيت «مواعيد تحتاج حجز – العيادات الخارجية» عبر دالة overdue؛ لا تُخزَّن بيانات المرضى هنا.
-- هنا فقط: الصلاحيتان، وسجل التدقيق (أعداد الاستيراد ورقم الموعد).
do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('''overdue_book''' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check '
            || replace(d, ']', ', ''overdue_book''::text, ''overdue_supervise''::text]');
  end if;
end $$;

create or replace function public.opd_overdue_audit(p_action text, p_detail jsonb)
returns void language plpgsql security definer set search_path = '' as $fn$
declare v jsonb;
begin
  if p_action not in ('overdue_import', 'overdue_done', 'overdue_fail') then raise exception 'invalid'; end if;
  if not (public.opd_kpi_is_admin() or public.opd_has_perm('overdue_book') or public.opd_has_perm('overdue_supervise')) then
    raise exception 'Not authorized';
  end if;
  if p_action = 'overdue_import' then
    v := jsonb_build_object('added', (p_detail->>'added')::int, 'updated', (p_detail->>'updated')::int,
                            'closed', (p_detail->>'closed')::int, 'date', left(coalesce(p_detail->>'date', ''), 10));
  else
    v := jsonb_build_object('mid', left(regexp_replace(coalesce(p_detail->>'mid', ''), '[^A-Za-z0-9_-]', '', 'g'), 40));
  end if;
  insert into public.opd_audit_log (action, detail) values (p_action, v);
end $fn$;
revoke all on function public.opd_overdue_audit(text, jsonb) from public, anon;
grant execute on function public.opd_overdue_audit(text, jsonb) to authenticated;
