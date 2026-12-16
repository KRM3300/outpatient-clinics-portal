-- المراسلات والتوصيات (/correspondence/) — نُفّذ في Supabase بتاريخ 16-12-2026 (migrations: corr_register_v1, corr_register_grants)
-- ثلاثة جداول + عرضان + سجل تدقيق في opd_audit_log + RLS: اطلاع corr_view، تسجيل وتحديث corr_edit، حذف للمدير فقط.
-- المرفقات لا تُخزن هنا: رابط الدرايف ورقم القيد في «بين» فقط. لا بيانات مرضى.

create table public.opd_corr_letters (
  id uuid primary key default gen_random_uuid(),
  seq int generated always as identity,
  internal_no text,
  bain_ref text,
  direction text not null default 'صادر' check (direction in ('صادر','وارد')),
  kind text not null default 'خطاب' check (kind in ('خطاب','تعميم','رد','تكليف','مذكرة')),
  letter_date date not null default current_date,
  party_group text not null check (party_group in ('مدير المستشفى','المدير الطبي','الموارد البشرية','الإدارات والأقسام','رؤساء الأقسام الطبية','موظفو العيادات','جهات خارجية')),
  party text not null,
  subject text not null,
  priority text not null default 'عادي' check (priority in ('عادي','مهم','عاجل')),
  needs_reply boolean not null default false,
  reply_due date,
  reply_to uuid references public.opd_corr_letters(id) on delete set null,
  owner_text text,
  status text not null default 'مُرسل' check (status in ('مسودة','مُرسل','بانتظار رد','وصل الرد','مغلق')),
  done_note text,
  drive_url text,
  source text,
  closed_at date,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.opd_corr_meetings (
  id uuid primary key default gen_random_uuid(),
  meet_date date not null,
  committee text not null,
  attendees text,
  summary text,
  minutes_url text,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.opd_corr_actions (
  id uuid primary key default gen_random_uuid(),
  seq int generated always as identity,
  meeting_id uuid references public.opd_corr_meetings(id) on delete cascade,
  letter_id uuid references public.opd_corr_letters(id) on delete cascade,
  body text not null,
  owner_user uuid,
  owner_text text,
  due date,
  status text not null default 'مفتوحة' check (status in ('مفتوحة','قيد التنفيذ','منفذة')),
  done_note text,
  evidence_url text,
  closed_at date,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint corr_action_source check (meeting_id is not null or letter_id is not null),
  constraint corr_action_close_needs_proof check (status <> 'منفذة' or coalesce(btrim(done_note),'') <> '' or coalesce(btrim(evidence_url),'') <> '')
);
create index on public.opd_corr_letters (status, letter_date desc);
create index on public.opd_corr_letters (party_group);
create index on public.opd_corr_actions (status, due);

create or replace function public.opd_corr_touch() returns trigger language plpgsql set search_path = public as $$
begin
  new.updated_at := now();
  if tg_table_name = 'opd_corr_letters' then
    if new.status = 'مغلق' and new.closed_at is null then new.closed_at := current_date; end if;
    if new.status <> 'مغلق' then new.closed_at := null; end if;
  elsif tg_table_name = 'opd_corr_actions' then
    if new.status = 'منفذة' and new.closed_at is null then new.closed_at := current_date; end if;
    if new.status <> 'منفذة' then new.closed_at := null; end if;
  end if;
  return new;
end $$;
create trigger t_corr_letters_touch before insert or update on public.opd_corr_letters for each row execute function public.opd_corr_touch();
create trigger t_corr_meetings_touch before insert or update on public.opd_corr_meetings for each row execute function public.opd_corr_touch();
create trigger t_corr_actions_touch before insert or update on public.opd_corr_actions for each row execute function public.opd_corr_touch();

create or replace function public.opd_corr_audit() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.opd_audit_log (actor, action, target, detail)
  values (auth.uid(), 'corr_' || tg_table_name || '_' || lower(tg_op), coalesce(new.id, old.id),
          case when tg_op = 'DELETE' then to_jsonb(old)
               when tg_op = 'UPDATE' then jsonb_build_object('before', to_jsonb(old), 'after', to_jsonb(new))
               else to_jsonb(new) end);
  return coalesce(new, old);
end $$;
create trigger t_corr_letters_audit after insert or update or delete on public.opd_corr_letters for each row execute function public.opd_corr_audit();
create trigger t_corr_meetings_audit after insert or update or delete on public.opd_corr_meetings for each row execute function public.opd_corr_audit();
create trigger t_corr_actions_audit after insert or update or delete on public.opd_corr_actions for each row execute function public.opd_corr_audit();

alter table public.opd_corr_letters enable row level security;
alter table public.opd_corr_meetings enable row level security;
alter table public.opd_corr_actions enable row level security;
do $$ declare t text; begin
  foreach t in array array['opd_corr_letters','opd_corr_meetings','opd_corr_actions'] loop
    execute format('create policy corr_sel on public.%I for select to authenticated using (public.opd_has_perm(''corr_view'') or public.opd_has_perm(''corr_edit''))', t);
    execute format('create policy corr_ins on public.%I for insert to authenticated with check (public.opd_has_perm(''corr_edit''))', t);
    execute format('create policy corr_upd on public.%I for update to authenticated using (public.opd_has_perm(''corr_edit'')) with check (public.opd_has_perm(''corr_edit''))', t);
    execute format('create policy corr_del on public.%I for delete to authenticated using (public.opd_kpi_is_admin())', t);
  end loop;
end $$;
revoke all on public.opd_corr_letters, public.opd_corr_meetings, public.opd_corr_actions from anon;

-- overdue: موعد رد أو تنفيذ مضى. archived: أُغلق قبل أكثر من 90 يوماً (يبقى في الأرشيف ولا يُحذف)
create or replace view public.opd_corr_letters_v with (security_invoker = true) as
select l.*,
  (l.needs_reply and l.status in ('مُرسل','بانتظار رد') and l.reply_due is not null and l.reply_due < current_date) as overdue,
  (l.status = 'مغلق' and l.closed_at < current_date - 90) as archived
from public.opd_corr_letters l;
create or replace view public.opd_corr_actions_v with (security_invoker = true) as
select a.*,
  (a.status <> 'منفذة' and a.due is not null and a.due < current_date) as overdue,
  (a.status = 'منفذة' and a.closed_at < current_date - 90) as archived
from public.opd_corr_actions a;
revoke all on public.opd_corr_letters_v, public.opd_corr_actions_v from anon;

grant select, insert, update, delete on public.opd_corr_letters, public.opd_corr_meetings, public.opd_corr_actions to authenticated;
grant select on public.opd_corr_letters_v, public.opd_corr_actions_v to authenticated;

-- تعبئة البداية (16-12-2026): 38 خطاباً من شيت «أرشيف الخطابات» (درايف alrass.opd1) + 5 من «بين»، و5 محاضر اجتماعات بـ20 توصية من الدرايف. نُفّذت مرة واحدة ولا تُعاد.
