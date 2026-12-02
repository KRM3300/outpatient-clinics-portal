-- تقارير المؤشرات: السماح بنوع «المواعيد وعدم الحضور» (appointments_daily) — 2 ديسمبر 2026
alter table public.opd_kpi_reports drop constraint opd_kpi_reports_report_type_check;
alter table public.opd_kpi_reports add constraint opd_kpi_reports_report_type_check
  check (report_type = any (array['referrals_daily','reverse_daily','reverse_weekly','adaa_weekly','no_show','appointments_daily','other']));
