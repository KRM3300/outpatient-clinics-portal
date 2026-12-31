-- [2026-12-31] تحية الرئيسية: ملخص مهام صاحب الحساب فقط (منجزة اليوم، مفتوحة، مستحقة اليوم، متأخرة، وأول مهمتين)
-- المتأخرة بنفس تعريف صفحة المهام: مهلة الإنجاز (sla_done_due) أو التاريخ والوقت، أو مهلة المشرف (owner_due)، وتُستثنى المعلّقة لسبب خارجي
create or replace function public.opd_my_greeting() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); nowr timestamp := (now() at time zone 'Asia/Riyadh'); today date := nowr::date; m record; r jsonb;
begin
  select full_name, status into m from public.opd_appt_members where user_id = uid;
  if uid is null or m is null or m.status <> 'approved' then return jsonb_build_object('ok', false); end if;
  with t as (
    select id, title, status, due, due_time, done_at,
      (status <> 'done' and not (status = 'waiting' and coalesce(wait_reason,'') in ('dept','patient','doctor'))
        and ((sla_done_due is not null and sla_done_due < now())
          or (sla_done_due is null and due is not null and (due + coalesce(due_time, time '23:59')) < nowr)
          or (owner_due is not null and owner_due < now()))) as late
    from public.opd_tasks where assignee = uid and cancelled_at is null
  )
  select jsonb_build_object('ok', true, 'name', m.full_name,
    'done_today', count(*) filter (where status = 'done' and (done_at at time zone 'Asia/Riyadh')::date = today),
    'open', count(*) filter (where status <> 'done'),
    'due_today', count(*) filter (where status <> 'done' and due = today),
    'late', count(*) filter (where late),
    'top', coalesce((select jsonb_agg(x) from (select id, title, late from t where status <> 'done'
             order by late desc, (due + coalesce(due_time, time '23:59')) nulls last, id limit 2) x), '[]'::jsonb))
  into r from t;
  return r;
end $$;
revoke all on function public.opd_my_greeting() from public, anon;
grant execute on function public.opd_my_greeting() to authenticated;
