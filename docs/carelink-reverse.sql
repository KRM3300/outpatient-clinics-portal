-- كير لينك: الإحالة العكسية (27 ديسمبر 2026، قرار خالد: البيانات في المنصة). مقفل، والوصول عبر دالة carelink فقط.
-- (migration carelink_reverse)
create table if not exists public.opd_cl_reverse (
  id text primary key,                 -- رقم الموعد في موعد
  book_day date,
  name text not null,
  nid text,
  mobile text,
  from_spec text,
  center text,
  appt_date date,
  appt_time text,
  appt_status text,
  loaded_at timestamptz not null default now(),
  assignee text,
  contact text check (contact is null or contact in ('تم التواصل','لم يرد','رقم غير صحيح')),
  plan text check (plan is null or plan in ('نعم','لا')),
  back text check (back is null or back in ('نعم','لا')),
  note text,
  followed_at timestamptz,
  followed_by text,
  log jsonb not null default '[]'::jsonb
);
create index if not exists opd_cl_reverse_book_day on public.opd_cl_reverse (book_day desc);
create index if not exists opd_cl_reverse_assignee on public.opd_cl_reverse (assignee);
alter table public.opd_cl_reverse enable row level security;
revoke all on public.opd_cl_reverse from public, anon, authenticated;
grant select, insert, update on public.opd_cl_reverse to service_role;
