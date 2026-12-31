-- [2026-12-31] قرار خالد: «مواعيد لم تُحجز»: «إرجاع للتعديل» بسبب إجباري، والرفض (visit/none) يضيف رسالة لسجل الرسائل (opd_es_put_msg)، والحجز يقفل الإبلاغ (فيدا ترسل). migration fu_return_edit_reject_msglog
create or replace function public.opd_fu_queue_msg_(p_id bigint) returns void
language plpgsql security definer set search_path to 'public' as $f$
declare c public.opd_fu_cases; t text; r jsonb;
begin
  select * into c from public.opd_fu_cases where id = p_id;
  if not found or c.state <> 'done' or c.decision not in ('visit','none') or c.notified_at is not null then return; end if;
  t := 'بخصوص طلبكم رقم ' || c.id || ' عن موعد لم يُحجز في عيادة ' || coalesce(nullif(c.clinic,''),'العيادات الخارجية') || ': ' ||
       case c.decision when 'visit' then 'نحتاج مراجعتكم للعيادة قبل حجز الموعد.' || coalesce(' ملاحظة: ' || nullif(btrim(c.decision_note),'') || '.', '')
            else 'راجعنا طلبكم، ولا يلزم حجز موعد حالياً.' || coalesce(' السبب: ' || nullif(btrim(c.decision_note),'') || '.', '') end;
  r := public.opd_es_put_msg('مواعيد لم تُحجز#FU#' || c.id, c.patient_name, c.mobile, coalesce(c.clinic,''), t);
  if coalesce((r->>'ok')::boolean, false) then
    update public.opd_fu_cases set notified_at = now() where id = p_id;
    insert into public.opd_fu_events (case_id, action) values (p_id, 'أُضيفت رسالة الرفض لسجل الرسائل');
  else
    insert into public.opd_fu_events (case_id, action, note) values (p_id, 'تعذّرت إضافة رسالة الرفض لسجل الرسائل', r->>'error');
  end if;
end $f$;
revoke all on function public.opd_fu_queue_msg_(bigint) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.opd_fu_act(p_id bigint, p_action text, p_note text DEFAULT NULL::text, p_decision text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c public.opd_fu_cases; need text; n text := nullif(btrim(p_note),''); lbl text; st text;
begin
  select * into c from public.opd_fu_cases where id = p_id for update;
  if not found then raise exception 'الحالة غير موجودة'; end if;
  if p_action = 'note' then
    if not public.opd_fu_any() then raise exception 'Not authorized'; end if;
    if n is null then raise exception 'اكتب الملاحظة'; end if;
    insert into public.opd_fu_events (case_id, action, note) values (p_id, 'ملاحظة متابعة', n);
    return c.state;
  elsif p_action = 'notified' then
    if not public.opd_fu_ok('fu_book') then raise exception 'Not authorized'; end if;
    if c.state <> 'done' then raise exception 'الحالة لم تنتهِ'; end if;
    update public.opd_fu_cases set notified_at = now() where id = p_id;
    insert into public.opd_fu_events (case_id, action) values (p_id, 'تم إبلاغ المريض');
    return c.state;
  end if;
  need := case c.state when 'triage' then 'fu_triage' when 'decide' then 'fu_triage' when 'book' then 'fu_book' end;
  if need is null then raise exception 'الحالة منتهية'; end if;
  if not public.opd_fu_ok(need) then raise exception 'Not authorized'; end if;
  if p_action = 'release' then
    if c.claimed_by is distinct from auth.uid() and not public.opd_kpi_is_admin() then raise exception 'الحالة عند موظف آخر'; end if;
    update public.opd_fu_cases set claimed_by = null, claimed_at = null where id = p_id; lbl := 'ترك الحالة'; st := c.state;
  else
    if c.claimed_by is not null and c.claimed_by <> auth.uid() and c.claimed_at > now() - interval '30 minutes' then raise exception 'الحالة مستلمة من موظف آخر'; end if;
    if p_action = 'claim' then update public.opd_fu_cases set claimed_by = auth.uid(), claimed_at = now() where id = p_id; lbl := 'استلم الحالة'; st := c.state;
    elsif p_action = 'found' and c.state in ('triage','decide') then
      if n is null then raise exception 'اكتب تاريخ الموعد الموجود'; end if; st := 'done'; lbl := 'الموعد موجود';
    elsif p_action = 'duplicate' and c.state in ('triage','decide') then st := 'closed'; lbl := 'طلب مكرر';
    elsif p_action = 'decide' and c.state in ('triage','decide') then
      if p_decision is null or p_decision not in ('book','refer','visit','none') then raise exception 'اختر القرار'; end if;
      if p_decision in ('refer','none') and n is null then raise exception 'اكتب العيادة أو السبب'; end if;
      st := case when p_decision in ('book','refer') then 'book' else 'done' end;
      lbl := case p_decision when 'book' then 'اعتُمد: حجز موعد جديد، وتحول للخدمات الإلكترونية' when 'refer' then 'اعتُمد: حجز موعد جديد في عيادة ثانية، وتحول للخدمات الإلكترونية' when 'visit' then 'القرار: يحتاج مراجعة الطبيب' else 'القرار: لا يحتاج إلى موعد' end;
      update public.opd_fu_cases set decision = p_decision, decision_note = n where id = p_id;
    elsif p_action = 'booked' and c.state = 'book' then
      if n is null then raise exception 'اكتب تاريخ الموعد ووقته'; end if; st := 'done'; lbl := 'تم الحجز';
    elsif p_action = 'back' and c.state = 'book' then
      if n is null then raise exception 'اكتب سبب الإرجاع للتعديل'; end if; st := 'triage'; lbl := 'أُرجعت للتعديل';
    else raise exception 'إجراء غير متاح'; end if;
    if p_action <> 'claim' then
      update public.opd_fu_cases set state = st, claimed_by = null, claimed_at = null, closed_at = case when st in ('done','closed') then now() end,
        result_note = case when st in ('done','closed') then n else result_note end,
        -- [2026-12-31] قرار خالد: الحجز والموعد الموجود ما لهم رسالة منا (فيدا ترسل للمريض)، فينقفل الإبلاغ مباشرة
        notified_at = case when p_action in ('booked','found') then now() else notified_at end where id = p_id;
    end if;
  end if;
  insert into public.opd_fu_events (case_id, action, note) values (p_id, lbl, n);
  -- [2026-12-31] الرفض (يحتاج مراجعة الطبيب / لا يحتاج موعد) يضيف رسالة المريض لسجل الرسائل بالخدمات الإلكترونية
  if p_action = 'decide' and p_decision in ('visit','none') then perform public.opd_fu_queue_msg_(p_id); end if;
  insert into public.opd_audit_log (action, detail) values ('fu_' || p_action, jsonb_build_object('case', p_id));
  return st;
end $function$
;
