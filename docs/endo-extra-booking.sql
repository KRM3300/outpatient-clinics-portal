-- [2026-12-29] حجز إضافي للمناظير: لموظف تنسيق العمليات صاحب صلاحية clinic_book فقط (قرار خالد: مشاري)
create or replace function public.opd_endo_doctors() returns jsonb language sql stable security definer set search_path to ''
as $$
  select case when public.opd_has_perm('clinic_book') and exists (select 1 from public.opd_appt_members m where m.user_id = auth.uid() and m.status = 'approved' and m.job_title = 'ops')
    then coalesce((select jsonb_agg(jsonb_build_object('name', d.name_ar, 'en', d.name_en) order by d.sort, d.name_ar)
      from public.opd_directory_people d
      where d.active and (d.specialty_en ilike '%endoscop%' or exists (select 1 from public.opd_vida_sessions s where s.clinic = 'Endoscopy' and ltrim(s.emp, '0') = ltrim(d.employee_no, '0')))), '[]'::jsonb)
  end;
$$;
revoke all on function public.opd_endo_doctors() from public, anon;
grant execute on function public.opd_endo_doctors() to authenticated;
