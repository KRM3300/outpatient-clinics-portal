-- مراجعة ردود المساعد (/bot-replies/) — تجربة للمدير. جدول واحد + دوال؛ RLS مقفل والوصول بالدوال فقط.
-- الصلاحية bot_review: تراجع وتعتمد وتعدّل وترفض ثم «إرسال». الجديد والمعدّل وما فيه رقم أو وقت يرجع للمدير.
-- لا أرقام مراجعين ولا أسماء: قيد في الجدول يمنع أرقام الجوال والهوية في نص السؤال.
create table public.opd_bot_replies (
  id bigint generated always as identity primary key,
  question text not null,
  q_norm text not null unique,
  intent text,
  kind text not null check (kind in ('خدمة','استفسار','متابعة وشكوى','أقسام وأماكن','تقارير وإجازات','تحية وسياق')),
  topic text not null,
  reply text not null default '',
  note text,
  confirm_q text,
  is_new boolean not null default false,
  source text not null default 'nightly' check (source in ('nightly','dictionary','base')),
  asked_on date,
  decision text check (decision in ('approved','edited','rejected')),
  final_text text,
  comment text check (char_length(comment) <= 1000),
  decided_by uuid,
  decided_by_owner boolean not null default false,
  decided_at timestamptz,
  submitted_at timestamptz,
  in_bot boolean not null default false,
  applied_at timestamptz,
  created_at timestamptz not null default now(),
  constraint bot_q_no_pii check (question !~ '(05[0-9]{8}|9665[0-9]{8}|(^|[^0-9])[12][0-9]{9}([^0-9]|$))'),
  constraint bot_edit_text check (decision is distinct from 'edited' or coalesce(btrim(final_text),'') <> '')
);
create index on public.opd_bot_replies (kind, topic);
alter table public.opd_bot_replies enable row level security;
revoke all on public.opd_bot_replies from anon, authenticated;

-- يحتاج المدير: رد جديد، أو يحتاج تأكيد، أو معدّل، أو فيه رقم أو وقت (الروابط لا تُحسب)
create or replace function public.opd_bot_needs_owner(r public.opd_bot_replies) returns boolean
language sql immutable set search_path = public as $$
  select r.is_new or r.confirm_q is not null or coalesce(r.decision,'') = 'edited'
      or regexp_replace(translate(r.reply,'٠١٢٣٤٥٦٧٨٩','0123456789'), 'https?://\S+', '', 'g') ~ '([0-9]{6,}|[0-9]{1,2}:[0-9]{2}|[0-9]+ *(ساعة|يوم|شهر|أشهر|أيام|صباح|مساء))'
$$;
create or replace function public.opd_bot_state(r public.opd_bot_replies) returns text
language sql immutable set search_path = public as $$
  select case
    when r.decision is null then 'pending'
    when r.submitted_at is null then 'draft'
    when r.decision = 'rejected' then 'rejected'
    when not r.decided_by_owner and public.opd_bot_needs_owner(r) then 'owner'
    when r.in_bot or r.applied_at is not null then 'in_bot'
    else 'approved' end
$$;

create or replace function public.opd_bot_list() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.opd_has_perm('bot_review') then raise exception 'Not authorized'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'id', r.id, 'q', r.question, 'intent', r.intent, 'kind', r.kind, 'topic', r.topic, 'reply', r.reply,
      'note', r.note, 'confirm', r.confirm_q, 'is_new', r.is_new, 'asked_on', r.asked_on, 'source', r.source,
      'decision', r.decision, 'final_text', r.final_text, 'comment', r.comment, 'decided_at', r.decided_at,
      'by', case when r.decided_by is null then null else m.full_name end,
      'mine', coalesce(r.decided_by = auth.uid(), false),
      'needs_owner', public.opd_bot_needs_owner(r), 'state', public.opd_bot_state(r)
    ) order by r.asked_on desc nulls last, r.id), '[]'::jsonb)
    from public.opd_bot_replies r left join public.opd_appt_members m on m.user_id = r.decided_by);
end $$;

-- p_decision: approved / edited / rejected / null (تراجع). بعد الإرسال يغيّره المدير فقط.
create or replace function public.opd_bot_decide(p_id bigint, p_decision text, p_text text default null, p_comment text default null) returns text
language plpgsql security definer set search_path = public as $$
declare r public.opd_bot_replies; v_admin boolean := public.opd_kpi_is_admin();
begin
  if not public.opd_has_perm('bot_review') then raise exception 'Not authorized'; end if;
  if p_decision is not null and p_decision not in ('approved','edited','rejected') then raise exception 'Invalid decision'; end if;
  select * into r from public.opd_bot_replies where id = p_id for update;
  if not found then raise exception 'Not found'; end if;
  if not v_admin and (r.submitted_at is not null or r.in_bot or r.applied_at is not null) then
    raise exception 'القرار مُرسل، والتغيير عند المدير'; end if;
  if not v_admin and r.decided_by is not null and r.decided_by <> auth.uid() then
    raise exception 'هذا السؤال عليه قرار لمراجع آخر'; end if;
  -- اعتماد المدير لرد عدّله المراجع يحفظ نص التعديل
  if v_admin and p_decision = 'approved' and r.decision = 'edited' then p_decision := 'edited'; p_text := r.final_text; end if;
  update public.opd_bot_replies set decision = p_decision,
    final_text = case when p_decision = 'edited' then btrim(p_text) end,
    comment = case when p_decision is null then null else coalesce(nullif(btrim(p_comment),''), case when v_admin then r.comment end) end,
    decided_by = case when p_decision is null then null else auth.uid() end,
    decided_by_owner = v_admin and p_decision is not null,
    decided_at = case when p_decision is null then null else now() end,
    submitted_at = case when p_decision is not null and r.submitted_at is not null then now() end,
    in_bot = case when p_decision = 'approved' then r.in_bot else false end,
    applied_at = case when p_decision = 'approved' then r.applied_at end
  where id = p_id returning * into r;
  insert into public.opd_audit_log (action, detail) values ('bot_reply_decide', jsonb_build_object('id', p_id, 'decision', p_decision));
  return public.opd_bot_state(r);
end $$;

create or replace function public.opd_bot_submit() returns jsonb
language plpgsql security definer set search_path = public as $$
declare n int; o int;
begin
  if not public.opd_has_perm('bot_review') then raise exception 'Not authorized'; end if;
  with u as (update public.opd_bot_replies r set submitted_at = now()
    where r.decided_by = auth.uid() and r.decision is not null and r.submitted_at is null
    returning r.decision, r.decided_by_owner, public.opd_bot_needs_owner(r) as no)
  select count(*), count(*) filter (where decision <> 'rejected' and not decided_by_owner and no) into n, o from u;
  if n > 0 then insert into public.opd_audit_log (action, detail) values ('bot_reply_submit', jsonb_build_object('count', n, 'to_owner', o)); end if;
  return jsonb_build_object('sent', n, 'owner', o);
end $$;

-- استيراد القاموس الحالي لمرة وحدة (للمدير فقط). المكرر يُتجاهل.
create or replace function public.opd_bot_import(p jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  insert into public.opd_bot_replies (question, q_norm, intent, kind, topic, reply, note, confirm_q, is_new, source, asked_on,
      decision, decided_by, decided_by_owner, decided_at, submitted_at, in_bot)
  select x->>0, x->>1, x->>2, x->>3, x->>4, p->'replies'->>((x->>5)::int), x->>6, x->>7, (x->>8)::int = 1, x->>9, (x->>10)::date,
      case when (x->>11)::int = 0 then 'approved' end, case when (x->>11)::int = 0 then auth.uid() end, (x->>11)::int = 0,
      case when (x->>11)::int = 0 then now() end, case when (x->>11)::int = 0 then now() end, (x->>12)::int = 1
  from jsonb_array_elements(p->'rows') x
  on conflict (q_norm) do nothing;
  get diagnostics n = row_count;
  insert into public.opd_audit_log (action, detail) values ('bot_reply_import', jsonb_build_object('count', n));
  return n;
end $$;

revoke all on function public.opd_bot_import(jsonb), public.opd_bot_list(), public.opd_bot_decide(bigint,text,text,text), public.opd_bot_submit(),
  public.opd_bot_needs_owner(public.opd_bot_replies), public.opd_bot_state(public.opd_bot_replies) from public, anon, authenticated;
grant execute on function public.opd_bot_import(jsonb), public.opd_bot_list(), public.opd_bot_decide(bigint,text,text,text), public.opd_bot_submit() to authenticated;

-- إضافة الصلاحية للقائمة المسموحة بدون تغيير الموجود
do $$ declare d text; begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conname = 'opd_user_perms_perm_check';
  if d not like '%bot_review%' then
    d := replace(d, '''appt_er_request''::text', '''appt_er_request''::text, ''bot_review''::text');
    alter table public.opd_user_perms drop constraint opd_user_perms_perm_check;
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check ' || d;
  end if;
end $$;
