-- [2026-12-27] ترحيل الطلبات بين الفترات (قرار المدير):
-- أي طلب موزّع ما انقفل وانتهت فترته يترحّل لموظفي الفترة الحالية (الأولى ← الثانية 11:30، الثانية ← الثالثة 3:30،
-- الثالثة ← مناوب الليل 7:30 م، الليل ← الأولى 7:30 ص)، بنفس قاعدة التوزيع (صاحب المجموعة إذا عنده صلاحية العيادة، وإلا غيره).
-- الموظف الجديد يجيه تنبيه «طلب جديد عليك»، والموظف الأول يطلع له أول ما يدخل فترته: «ترحّل من عندك N طلب».
-- يشتغل من opd_shift_run كل 15 دقيقة.
create table if not exists public.opd_dist_rollover (
  id bigserial primary key,
  source text not null, ref text not null,
  from_user uuid, to_user uuid,
  from_day date, from_period text, to_day date, to_period text,
  at timestamptz not null default now()
);
create index if not exists opd_dist_rollover_from_idx on public.opd_dist_rollover (from_user, at);
alter table public.opd_dist_rollover enable row level security;
revoke all on public.opd_dist_rollover from anon, authenticated;

create or replace function public.opd_dist_roll_run()
returns int language plpgsql security definer set search_path to '' as $$
declare s public.opd_dist_settings; cur record; r record; pk record; n int := 0; chg boolean;
begin
  select * into s from public.opd_dist_settings where id = 1;
  if s is null or (now() at time zone 'Asia/Riyadh')::date < s.active_from then return 0; end if;
  select * into cur from public.opd_dist_period(now() - interval '30 minutes');
  for r in
    select * from public.opd_dist_assign a
    where a.closed_at is null
      and (a.day < cur.day or (a.day = cur.day and array_position(array['P1','P2','P3','N'], a.period) < array_position(array['P1','P2','P3','N'], cur.period)))
  loop
    select * into pk from public.opd_dist_pick(r.grp, r.clinic, cur.day, cur.period);
    chg := pk.assignee is not null and pk.assignee is distinct from r.assignee;
    update public.opd_dist_assign a set day = cur.day, period = cur.period,
      assignee = case when chg then pk.assignee else a.assignee end,
      how = case when chg then 'roll' else a.how end,
      assigned_at = case when chg then now() else a.assigned_at end,
      seen = case when chg then false else a.seen end
    where a.source = r.source and a.ref = r.ref;
    if chg then
      insert into public.opd_dist_rollover (source, ref, from_user, to_user, from_day, from_period, to_day, to_period)
      values (r.source, r.ref, r.assignee, pk.assignee, r.day, r.period, cur.day, cur.period);
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;
revoke all on function public.opd_dist_roll_run() from public, anon, authenticated;

-- opd_shift_run: سطر opd_dist_roll_run بعد opd_fu_task_open_due.
-- opd_my_ping: roll_n وroll_last (آخر 36 ساعة) والصفحة تعرض «ترحّل من عندك N» مرة وحدة (assets/auth-otp.js rollNotice).
