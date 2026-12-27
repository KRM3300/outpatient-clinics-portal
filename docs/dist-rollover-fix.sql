-- [2026-12-28] تصحيح الترحيل: يعتمد على وقت نهاية فترة الطلب (الليل ينتهي 7:30 الصبح) بدل ترتيب الفترات داخل اليوم، عشان طلبات الليل تترحّل للفترة الأولى. opd_dist_roll_run(p_now) للاختبار بوقت محدد.
create or replace function public.opd_dist_roll_run(p_now timestamptz)
returns int language plpgsql security definer set search_path to '' as $$
declare s public.opd_dist_settings; cur record; r record; pk record; n int := 0; chg boolean;
begin
  select * into s from public.opd_dist_settings where id = 1;
  if s is null or (p_now at time zone 'Asia/Riyadh')::date < s.active_from then return 0; end if;
  select * into cur from public.opd_dist_period(p_now - interval '30 minutes');
  for r in
    select a.* from public.opd_dist_assign a
    where a.closed_at is null
      and not (a.day = cur.day and a.period = cur.period)
      -- نهاية فترة الطلب: الفترات بأوقاتها، والليل ينتهي 7:30 الصبح (نفس اليوم إذا انسند قبلها، وإلا اليوم اللي بعده)
      and p_now >= case a.period
            when 'P1' then (a.day + time '11:30') at time zone 'Asia/Riyadh'
            when 'P2' then (a.day + time '15:30') at time zone 'Asia/Riyadh'
            when 'P3' then (a.day + time '19:30') at time zone 'Asia/Riyadh'
            else case when a.assigned_at < (a.day + time '07:30') at time zone 'Asia/Riyadh'
                      then (a.day + time '07:30') at time zone 'Asia/Riyadh'
                      else (a.day + 1 + time '07:30') at time zone 'Asia/Riyadh' end
          end
  loop
    select * into pk from public.opd_dist_pick(r.grp, r.clinic, cur.day, cur.period);
    chg := pk.assignee is not null and pk.assignee is distinct from r.assignee;
    update public.opd_dist_assign a set day = cur.day, period = cur.period,
      assignee = case when chg then pk.assignee else a.assignee end,
      how = case when chg then 'roll' else a.how end,
      assigned_at = case when chg then p_now else a.assigned_at end,
      seen = case when chg then false else a.seen end
    where a.source = r.source and a.ref = r.ref;
    if chg then
      insert into public.opd_dist_rollover (source, ref, from_user, to_user, from_day, from_period, to_day, to_period, at)
      values (r.source, r.ref, r.assignee, pk.assignee, r.day, r.period, cur.day, cur.period, p_now);
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;
revoke all on function public.opd_dist_roll_run(timestamptz) from public, anon, authenticated;
create or replace function public.opd_dist_roll_run()
returns int language sql security definer set search_path to '' as $$ select public.opd_dist_roll_run(now()) $$;
revoke all on function public.opd_dist_roll_run() from public, anon, authenticated;

-- [2026-12-28] رسالة «ترحّل من عندك» تجمع كل اللي ترحّل من الموظف وما شافه (بدون حد 36 ساعة):
-- عمود seen_at في opd_dist_rollover، ودالة opd_dist_roll_ack() يناديها زر «تمام»، وopd_my_ping: roll_n = غير المشاهد.
