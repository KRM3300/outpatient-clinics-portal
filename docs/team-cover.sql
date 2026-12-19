-- تغطية الفترة المسائية بالدور (/staff/ تبويب «تغطية المسائي»). تجربة للمدير: الوصول للمدير فقط مثل الجدول والإجازات.
-- كل سطر = مرة طُلب فيها موظف من الشفت الأول لتغطية فترة بعد الظهر: سُحب أو اعتذر. الاعتذار يأخذ دوره.
create table public.opd_team_cover (
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references public.opd_team(id) on delete cascade,
  cover_date date not null,
  to_shift text not null check (to_shift in ('B', 'C')),
  hours numeric(4,1) check (hours is null or (hours > 0 and hours <= 12)),
  outcome text not null check (outcome in ('pulled', 'excused')),
  note text check (char_length(note) <= 300),
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);
create index opd_team_cover_date_idx on public.opd_team_cover (cover_date desc);
create index opd_team_cover_staff_idx on public.opd_team_cover (staff_id);
alter table public.opd_team_cover enable row level security;
create policy team_cover_admin on public.opd_team_cover for all to authenticated
  using (public.opd_kpi_is_admin()) with check (public.opd_kpi_is_admin());
revoke all on public.opd_team_cover from anon;
grant select, insert, delete on public.opd_team_cover to authenticated;

-- 19 ديسمبر 2026: السحب أسبوعي (الأحد إلى الخميس) ويُحسب دور واحد. cover_date = أحد الأسبوع، والساعات يومية.
alter table public.opd_team_cover add constraint opd_team_cover_sunday check (extract(dow from cover_date) = 0);
comment on column public.opd_team_cover.cover_date is 'أحد الأسبوع: السحب يغطي الأحد إلى الخميس';
comment on column public.opd_team_cover.hours is 'ساعات يومياً';
