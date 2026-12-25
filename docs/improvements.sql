-- مبادرات تحسين العيادات (migration improvements_log، 25 ديسمبر 2026)
-- القيد opd_user_perms_perm_check أُضيف له 'imp_view'.
create table public.opd_improvements (
  id bigint generated always as identity primary key,
  title text not null check (length(btrim(title)) between 3 and 200),
  kind text not null default 'platform' check (kind in ('platform','script','app','policy','report','process','other')),
  axis text check (axis in ('patient','staff','quality','governance','efficiency','safety')),
  status text not null default 'live' check (status in ('draft','trial','live','stopped')),
  done_on date not null default (now() at time zone 'Asia/Riyadh')::date,
  before text check (length(before) <= 2000), change text check (length(change) <= 3000), after text check (length(after) <= 2000),
  metric text check (length(metric) <= 300), ref text check (length(ref) <= 300),
  created_by uuid default auth.uid(), created_at timestamptz not null default now(), updated_at timestamptz not null default now());
alter table public.opd_improvements enable row level security;
revoke all on public.opd_improvements from anon;
grant select, insert, update, delete on public.opd_improvements to authenticated;
create policy imp_read on public.opd_improvements for select to authenticated using (public.opd_has_perm('imp_view'));
create policy imp_ins on public.opd_improvements for insert to authenticated with check (public.opd_kpi_is_admin());
create policy imp_upd on public.opd_improvements for update to authenticated using (public.opd_kpi_is_admin()) with check (public.opd_kpi_is_admin());
create policy imp_del on public.opd_improvements for delete to authenticated using (public.opd_kpi_is_admin());
