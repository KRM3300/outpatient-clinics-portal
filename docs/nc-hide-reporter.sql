-- يُطبّق عند نشر فرع nc-anon (يلغي المنح المؤقت nc_hide_reporter_hold)
revoke select on public.opd_nc_reports from authenticated, anon;
grant select (id, occurred_at, employee_name, work_nature, specialty, observation_type, notes, patient_file, source, created_at, ref_code, ref_clause, ref_version)
  on public.opd_nc_reports to authenticated;
-- الدالتان opd_nc_reporters() و opd_nc_mine() مطبّقتان في migration nc_hide_reporter
