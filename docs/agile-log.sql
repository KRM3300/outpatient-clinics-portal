-- [2026-12-29] سجل المشروع بمنهجية أجايل (قرار خالد): للمدير فقط. الدورات (sprint)، قائمة العمل (backlog)، الدروس (lesson).
-- كل تعديل على المنصة يُضاف كسطر في body للدورة الجارية (status=current) في نفس الرفع.
create table if not exists public.opd_agile_items (
  id bigserial primary key,
  kind text not null check (kind in ('sprint', 'backlog', 'lesson')),
  no int,
  title text not null check (char_length(title) between 2 and 300),
  period text check (char_length(period) <= 100),
  body text check (char_length(body) <= 8000),
  status text not null default 'open' check (status in ('open', 'current', 'done', 'keep', 'improve')),
  sort int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.opd_agile_items enable row level security;
drop policy if exists agile_admin on public.opd_agile_items;
create policy agile_admin on public.opd_agile_items for all to authenticated using ((select public.opd_kpi_is_admin())) with check ((select public.opd_kpi_is_admin()));
grant select, insert, update, delete on public.opd_agile_items to authenticated;
grant usage on sequence public.opd_agile_items_id_seq to authenticated;
do $$ begin
  if not exists (select 1 from pg_trigger where tgname = 'opd_audit_row' and tgrelid = 'public.opd_agile_items'::regclass) then
    create trigger opd_audit_row after insert or update or delete on public.opd_agile_items for each row execute function public.opd_audit_row_trg('full');
  end if;
end $$;
