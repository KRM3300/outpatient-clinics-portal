-- حجز موعد إضافي (تجربة المريض) — 5 ديسمبر 2026
-- الحجوزات وسجل الرسائل في شيت «حجز موعد إضافي – تجربة المريض» عبر دالة pebook؛ لا تُخزَّن بيانات المرضى هنا.
-- هنا فقط: الصلاحية pe_book، وسجل التدقيق (رقم الحجز).
do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('''pe_book''' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check '
            || replace(d, ']', ', ''pe_book''::text]');
  end if;
end $$;

create or replace function public.opd_pebook_audit(p_action text, p_ref text)
returns void language plpgsql security definer set search_path = '' as $fn$
begin
  if p_action not in ('pb_book', 'pb_sent') then raise exception 'invalid'; end if;
  if p_ref !~ '^EXB-[0-9]{4}-[0-9]{4,6}$' then raise exception 'invalid'; end if;
  if not (public.opd_kpi_is_admin() or public.opd_has_perm('pe_book')) then raise exception 'Not authorized'; end if;
  insert into public.opd_audit_log (action, detail) values (p_action, jsonb_build_object('ref', p_ref));
end $fn$;
revoke all on function public.opd_pebook_audit(text, text) from public, anon;
grant execute on function public.opd_pebook_audit(text, text) to authenticated;
