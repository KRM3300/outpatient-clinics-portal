-- مؤشرات المساعد الذكي (واتساب) في لوحة المؤشرات — 10 ديسمبر 2026.
-- المساعد يرسل كل ليلة صف أرقام يومية (بدون أي نص أو بيانات مرضى) لدالة «botkpi».
-- المفتاح يولّده المساعد على الجهاز، ولا يُحفظ هنا إلا بصمته SHA-256 (نفس نمط مفتاح الإنتاج المعتمد 4 ديسمبر).
-- الأرقام تنحفظ في opd_kpi_reports (report_type 'other'، summary.kind = 'assistant') صف لكل يوم؛ نفس اليوم يستبدل القديم.

create table if not exists public.opd_botkpi_link (
  id int primary key default 1 check (id = 1),
  key_hash text,
  updated_at timestamptz not null default now()
);
insert into public.opd_botkpi_link (id) values (1) on conflict do nothing;
alter table public.opd_botkpi_link enable row level security;
revoke all on public.opd_botkpi_link from anon, authenticated;
grant select on public.opd_botkpi_link to service_role;

-- المدير يسجّل بصمة المفتاح (64 حرف hex). البصمة ليست سراً.
create or replace function public.opd_botkpi_set_hash(p_hash text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  if lower(coalesce(p_hash, '')) !~ '^[0-9a-f]{64}$' then raise exception 'bad_hash'; end if;
  update public.opd_botkpi_link set key_hash = lower(p_hash), updated_at = now() where id = 1;
end $$;
revoke all on function public.opd_botkpi_set_hash(text) from public;
grant execute on function public.opd_botkpi_set_hash(text) to authenticated;

-- دالة botkpi (الخادم فقط) تكتب صف اليوم وتحذف نسخته القديمة
grant select, insert, delete on public.opd_kpi_reports to service_role;
