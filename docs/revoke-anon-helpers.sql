-- 22 ديسمبر 2026: الدوال المساعدة الداخلية ما تُشغَّل بدون دخول
revoke execute on function public.opd_shift_on_leave(uuid, date) from public, anon;
revoke execute on function public.opd_shift_plan_(jsonb) from public, anon;
revoke execute on function public.opd_shift_items_(jsonb) from public, anon;
revoke execute on function public.opd_shift_name_(uuid) from public, anon;
revoke execute on function public.opd_doc_applies_(public.opd_doc_types, uuid) from public, anon;
grant execute on function public.opd_shift_on_leave(uuid, date), public.opd_shift_plan_(jsonb), public.opd_shift_items_(jsonb), public.opd_shift_name_(uuid), public.opd_doc_applies_(public.opd_doc_types, uuid) to authenticated, service_role;
