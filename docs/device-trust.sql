-- «جهازي الشخصي» (5 ديسمبر 2026): تسجيل تفعيل/إلغاء عدم الخروج التلقائي على متصفح الموظف في سجل التدقيق.
create or replace function public.opd_device_trust_log(p_on boolean)
returns text language plpgsql security definer set search_path = '' as $fn$
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  insert into public.opd_audit_log (action, target, detail)
  values (case when p_on then 'device_trust' else 'device_untrust' end, auth.uid(), '{}'::jsonb);
  return 'ok';
end $fn$;
revoke all on function public.opd_device_trust_log(boolean) from public, anon;
grant execute on function public.opd_device_trust_log(boolean) to authenticated;
