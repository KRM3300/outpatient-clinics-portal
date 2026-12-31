-- [2026-12-31] قرار خالد: قوالب الرسائل + رسائل رفض «مواعيد لم تُحجز» بصياغة واضحة وأسباب جاهزة، وتعديلها أو إلغاء الرفض قبل الإرسال،
-- و«إرجاع للتعديل» من سجل الرسائل. صلاحية جديدة msg_templates لصفحة /templates/. migration msg_templates_fu_reject

-- 1) الصلاحية
alter table public.opd_user_perms drop constraint opd_user_perms_perm_check;
alter table public.opd_user_perms add constraint opd_user_perms_perm_check check (perm = any (array['appt_er_request','corr_view','corr_edit','bot_review','appt_fu_request','appt_er_handle','appt_fu_handle','pe_submit','pe_handle','pe_supervisor','pe_alert','nc_submit','nc_view','nc_edit','kpi_view','guide_view','schedule_view','prod_view','appt_affiliate_request','appt_low_back_request','appt_breast_request','appt_phc_triage_request','appt_booking_handle','appt_booking_admin','perf_report','eservices','doctor_contacts','ops_handle','ops_supervisor','tasks_manage','reports_audio','reports_optic','overdue_book','overdue_supervise','pe_book','prog_register','perf_guide','vq_nurse','vq_issue','vq_supervise','directory_view','doctor_leaves_view','cl_staff','cl_supervisor','cl_priority_add','vida_sync','appt_rejref_request','extref_coord','extref_view','extref_head','rr_book','clinic_book','cor_view','cor_alert','imp_view','cor_manage','pt_head','pt_staff','cl_pathways','spec_file','msg_templates']::text[]));

-- 2) القوالب وسجلها (مقفلة، الوصول بالدوال)
create table if not exists public.opd_msg_templates (
  key text primary key, grp text not null, label text not null, body text not null, fixed boolean not null default false,
  active boolean not null default true, sort int not null default 0, updated_by uuid, updated_at timestamptz not null default now());
create table if not exists public.opd_msg_templates_log (
  id bigserial primary key, key text not null, before jsonb, after jsonb, actor uuid, at timestamptz not null default now());
alter table public.opd_msg_templates enable row level security;
alter table public.opd_msg_templates_log enable row level security;
revoke all on public.opd_msg_templates, public.opd_msg_templates_log from anon, authenticated;

insert into public.opd_msg_templates (key, grp, label, body, fixed, sort) values
 ('fu_greet','fu','التحية','السلام عليكم، معكم العيادات الخارجية بمستشفى الرس العام.',true,1),
 ('fu_head','fu','سطر الطلب','بخصوص طلبكم رقم {رقم} (موعد لم يُحجز في عيادة {العيادة}):',true,2),
 ('fu_visit','fu','الرفض: يحتاج مراجعة العيادة','نحتاج مراجعتكم للعيادة أولاً، وبعدها يُحجز موعدكم.',true,3),
 ('fu_none','fu','الرفض: لا يلزم موعد','راجعنا طلبكم، ولا يلزم حجز موعد حالياً.',true,4),
 ('fu_close','fu','الختام','نتمنى لكم دوام الصحة والعافية.',true,5),
 ('fu_r1','fu_reason','سبب','لا يوجد لكم موعد سابق في هذه العيادة.',false,1),
 ('fu_r2','fu_reason','سبب','تم تحويلكم إلى عيادة أخرى، وموعدكم فيها قائم.',false,2),
 ('fu_r3','fu_reason','سبب','لديكم موعد قائم في العيادة نفسها.',false,3),
 ('fu_r4','fu_reason','سبب','حضرتم موعدكم في العيادة.',false,4)
on conflict (key) do nothing;

create or replace function public.opd_msg_tpl_can() returns boolean language sql stable security definer set search_path = public as $$
  select public.opd_kpi_is_admin() or public.opd_has_perm('msg_templates') $$;

create or replace function public.opd_msg_tpl_get_(k text) returns text language sql stable security definer set search_path = public as $$
  select body from public.opd_msg_templates where key = k $$;
revoke all on function public.opd_msg_tpl_get_(text) from public, anon, authenticated;

-- القائمة: أسباب الرفض المفعّلة لمن يعتمد الطلبات، والكل لصاحب الصلاحية
create or replace function public.opd_msg_tpl_list() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare can boolean := public.opd_msg_tpl_can();
begin
  if not (can or public.opd_fu_any()) then raise exception 'Not authorized'; end if;
  return jsonb_build_object('can_edit', can,
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('key', t.key, 'grp', t.grp, 'label', t.label, 'body', t.body, 'fixed', t.fixed, 'active', t.active,
              'updated_at', t.updated_at, 'by', m.full_name) order by t.grp, t.sort, t.key), '[]'::jsonb)
             from public.opd_msg_templates t left join public.opd_appt_members m on m.user_id = t.updated_by where can or (t.grp = 'fu_reason' and t.active)),
    'notes', case when can then (select coalesce(jsonb_object_agg(s.sheet, s.arr), '{}'::jsonb) from (select sheet, jsonb_agg(note order by sort, note) arr from public.opd_es_notes group by sheet) s) end,
    'log', case when can then (select coalesce(jsonb_agg(x order by x->>'at' desc), '[]'::jsonb) from (select jsonb_build_object('key', l.key, 'before', l.before, 'after', l.after, 'at', l.at, 'by', m.full_name) x
             from public.opd_msg_templates_log l left join public.opd_appt_members m on m.user_id = l.actor order by l.id desc limit 50) z) end);
end $$;

-- حفظ قالب أو سبب (مفتاح فاضي = سبب جديد)
create or replace function public.opd_msg_tpl_save(p_key text, p_body text, p_active boolean default true) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t public.opd_msg_templates; b text := btrim(regexp_replace(coalesce(p_body,''), '[ \t]+', ' ', 'g')); k text := nullif(btrim(p_key),'');
begin
  if not public.opd_msg_tpl_can() then raise exception 'ليست لديك صلاحية تعديل قوالب الرسائل'; end if;
  if b = '' or length(b) > 500 or b like '=%' then raise exception 'اكتب نصاً من 1 إلى 500 حرف'; end if;
  if k is null then
    k := 'fu_r' || (select coalesce(max(substring(key from 5)::int), 0) + 1 from public.opd_msg_templates where key ~ '^fu_r[0-9]+$');
    insert into public.opd_msg_templates (key, grp, label, body, sort, updated_by) values (k, 'fu_reason', 'سبب', b, (select coalesce(max(sort),0)+1 from public.opd_msg_templates where grp='fu_reason'), auth.uid());
    insert into public.opd_msg_templates_log (key, before, after, actor) values (k, null, jsonb_build_object('body', b, 'active', true), auth.uid());
    return jsonb_build_object('key', k);
  end if;
  select * into t from public.opd_msg_templates where key = k for update;
  if not found then raise exception 'القالب غير موجود، حدّث الصفحة'; end if;
  if t.fixed and not coalesce(p_active, true) then raise exception 'هذا القالب أساسي ولا يُوقف، عدّل نصه فقط'; end if;
  if k = 'fu_head' and (position('{رقم}' in b) = 0 or position('{العيادة}' in b) = 0) then raise exception 'أبقِ {رقم} و{العيادة} في سطر الطلب'; end if;
  if t.body = b and t.active = coalesce(p_active, true) then return jsonb_build_object('key', k, 'changed', false); end if;
  update public.opd_msg_templates set body = b, active = coalesce(p_active, true), updated_by = auth.uid(), updated_at = now() where key = k;
  insert into public.opd_msg_templates_log (key, before, after, actor) values (k, jsonb_build_object('body', t.body, 'active', t.active), jsonb_build_object('body', b, 'active', coalesce(p_active, true)), auth.uid());
  return jsonb_build_object('key', k, 'changed', true);
end $$;

-- ملاحظات «لم يتم» في الخدمات الإلكترونية: إضافة (p_prev فاضي) أو تعديل أو حذف (p_note فاضي). الطلبات السابقة تبقى بنصها
create or replace function public.opd_msg_es_note_save(p_sheet text, p_prev text, p_note text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n text := public.opd_es_clean_(p_note, 501); pv text := public.opd_es_clean_(p_prev); who text := coalesce(nullif(btrim(public.opd_my_full_name()),''), 'المدير');
begin
  if not public.opd_msg_tpl_can() then raise exception 'ليست لديك صلاحية تعديل قوالب الرسائل'; end if;
  if p_sheet not in (select distinct sheet from public.opd_es_notes) and p_sheet not in ('تجديد الموعد','تعديل الموعد','إثبات المراجعة','إعادة جدولة تعطل النظام') then raise exception 'الخدمة غير معروفة'; end if;
  if pv = '' then
    if n = '' or length(n) > 500 or n like '=%' then raise exception 'اكتب ملاحظة من 1 إلى 500 حرف'; end if;
    if exists (select 1 from public.opd_es_notes where sheet = p_sheet and public.opd_es_clean_(note) = n) then raise exception 'هذه الملاحظة موجودة'; end if;
    insert into public.opd_es_notes (sheet, note, sort) values (p_sheet, n, (select coalesce(max(sort),0)+1 from public.opd_es_notes where sheet = p_sheet));
    insert into public.opd_es_events (actor, action, before, after) values (who, 'addNote', jsonb_build_object('sheet', p_sheet), jsonb_build_object('note', n));
  elsif n = '' then
    delete from public.opd_es_notes where sheet = p_sheet and public.opd_es_clean_(note) = pv;
    if not found then raise exception 'تغيّرت الملاحظة. حدّث الصفحة ثم حاول مجدداً'; end if;
    insert into public.opd_es_events (actor, action, before, after) values (who, 'deleteNote', jsonb_build_object('sheet', p_sheet, 'note', pv), null);
  else
    perform public.opd_es_edit_note(p_sheet, p_prev, p_note, who);
  end if;
  return jsonb_build_object('options', (select coalesce(jsonb_agg(note order by sort, note), '[]'::jsonb) from public.opd_es_notes where sheet = p_sheet));
end $$;

revoke all on function public.opd_msg_tpl_can(), public.opd_msg_tpl_list(), public.opd_msg_tpl_save(text,text,boolean), public.opd_msg_es_note_save(text,text,text) from public, anon;
grant execute on function public.opd_msg_tpl_can(), public.opd_msg_tpl_list(), public.opd_msg_tpl_save(text,text,boolean), public.opd_msg_es_note_save(text,text,text) to authenticated;

-- 3) «مواعيد لم تُحجز»: من رفض، وسبب المريض، والرسالة المعدّلة
alter table public.opd_fu_cases add column if not exists reject_by uuid, add column if not exists reason_key text, add column if not exists patient_msg text;

create or replace function public.opd_fu_build_msg_(c public.opd_fu_cases) returns text language plpgsql stable security definer set search_path = public as $$
declare r text;
begin
  if c.reason_key is not null then select body into r from public.opd_msg_templates where key = c.reason_key; end if;
  return public.opd_msg_tpl_get_('fu_greet') || E'\n' ||
    replace(replace(public.opd_msg_tpl_get_('fu_head'), '{رقم}', c.id::text), '{العيادة}', coalesce(nullif(c.clinic,''),'العيادات الخارجية')) || E'\n' ||
    public.opd_msg_tpl_get_(case c.decision when 'visit' then 'fu_visit' else 'fu_none' end) ||
    coalesce(E'\nالسبب: ' || nullif(btrim(r),''), '') || E'\n' || public.opd_msg_tpl_get_('fu_close');
end $$;
revoke all on function public.opd_fu_build_msg_(public.opd_fu_cases) from public, anon, authenticated;

create or replace function public.opd_fu_queue_msg_(p_id bigint) returns void
language plpgsql security definer set search_path to 'public' as $f$
declare c public.opd_fu_cases; r jsonb;
begin
  select * into c from public.opd_fu_cases where id = p_id;
  if not found or c.state <> 'done' or c.decision not in ('visit','none') or c.notified_at is not null then return; end if;
  r := public.opd_es_put_msg('مواعيد لم تُحجز#FU#' || c.id, c.patient_name, c.mobile, coalesce(c.clinic,''), coalesce(c.patient_msg, public.opd_fu_build_msg_(c)));
  if coalesce((r->>'ok')::boolean, false) then
    update public.opd_fu_cases set notified_at = now() where id = p_id;
    insert into public.opd_fu_events (case_id, action) values (p_id, 'أُضيفت رسالة الرفض لسجل الرسائل');
  else
    insert into public.opd_fu_events (case_id, action, note) values (p_id, 'تعذّرت إضافة رسالة الرفض لسجل الرسائل', r->>'error');
  end if;
end $f$;
revoke all on function public.opd_fu_queue_msg_(bigint) from public, anon, authenticated;

-- رسالة الرفض في السجل (آخر نسخة غير مخفية)
create or replace function public.opd_fu_msg_row_(p_id bigint) returns public.opd_es_messages language sql stable security definer set search_path = public as $$
  select * from public.opd_es_messages where (key = 'مواعيد لم تُحجز#FU#' || p_id or starts_with(key, 'مواعيد لم تُحجز#FU#' || p_id || '#')) and not hidden order by id desc limit 1 $$;
revoke all on function public.opd_fu_msg_row_(bigint) from public, anon, authenticated;

drop function if exists public.opd_fu_act(bigint, text, text, text);
create or replace function public.opd_fu_act(p_id bigint, p_action text, p_note text default null, p_decision text default null, p_reason text default null)
 returns text language plpgsql security definer set search_path to 'public' as $function$
declare c public.opd_fu_cases; need text; n text := nullif(btrim(p_note),''); lbl text; st text; m public.opd_es_messages;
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
  -- [2026-12-31] رسالة الرفض قبل إرسالها: تعديل نصها أو إلغاء الرفض (من رفض والمدير)، أو «إرجاع للتعديل» من سجل الرسائل (موظف الخدمات الإلكترونية)
  elsif p_action in ('msg_edit','unreject','msg_back') then
    if c.state <> 'done' or c.decision not in ('visit','none') then raise exception 'هذه الحالة ليست مرفوضة'; end if;
    if p_action = 'msg_back' then
      if not (public.opd_kpi_is_admin() or public.opd_has_perm('eservices')) then raise exception 'Not authorized'; end if;
    elsif not (public.opd_kpi_is_admin() or c.reject_by = auth.uid()) then raise exception 'التعديل لمن رفض الطلب أو المدير'; end if;
    m := public.opd_fu_msg_row_(p_id);
    if m.id is not null and m.status = 'تم' then raise exception 'انرسلت الرسالة للمريض، ولا يمكن تعديلها أو إلغاؤها'; end if;
    if p_action = 'msg_edit' then
      if n is null or length(n) > 1500 then raise exception 'اكتب نص الرسالة'; end if;
      update public.opd_fu_cases set patient_msg = n where id = p_id;
      if m.id is not null then update public.opd_es_messages set note = n, updated_at = now() where id = m.id; end if;
      insert into public.opd_fu_events (case_id, action, note) values (p_id, 'عُدّلت رسالة الرفض قبل الإرسال', null);
      insert into public.opd_audit_log (action, detail) values ('fu_msg_edit', jsonb_build_object('case', p_id));
      return c.state;
    end if;
    if p_action = 'msg_back' and n is null then raise exception 'اكتب سبب الإرجاع للتعديل'; end if;
    if m.id is not null then update public.opd_es_messages set hidden = true, updated_at = now() where id = m.id; end if;
    update public.opd_fu_cases set state = 'triage', decision = null, decision_note = null, reason_key = null, patient_msg = null, notified_at = null,
      closed_at = null, result_note = null, claimed_by = null, claimed_at = null, assignee = coalesce(reject_by, assignee) where id = p_id;
    lbl := case p_action when 'msg_back' then 'أُرجعت للتعديل من سجل الرسائل' else 'أُرجعت للتعديل: أُلغي الرفض' end;
    insert into public.opd_fu_events (case_id, action, note) values (p_id, lbl, n);
    insert into public.opd_audit_log (action, detail) values ('fu_' || p_action, jsonb_build_object('case', p_id));
    return 'triage';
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
      if p_decision = 'refer' and n is null then raise exception 'اكتب العيادة'; end if;
      -- [2026-12-31] سبب «لا يحتاج إلى موعد» للمريض من القائمة الجاهزة، والملاحظة داخلية ما تنرسل
      if p_decision = 'none' and not exists (select 1 from public.opd_msg_templates where key = p_reason and grp = 'fu_reason' and active) then raise exception 'اختر سبب عدم الحاجة إلى موعد من القائمة'; end if;
      st := case when p_decision in ('book','refer') then 'book' else 'done' end;
      lbl := case p_decision when 'book' then 'اعتُمد: حجز موعد جديد، وتحول للخدمات الإلكترونية' when 'refer' then 'اعتُمد: حجز موعد جديد في عيادة ثانية، وتحول للخدمات الإلكترونية' when 'visit' then 'القرار: يحتاج مراجعة الطبيب' else 'القرار: لا يحتاج إلى موعد' end;
      update public.opd_fu_cases set decision = p_decision, decision_note = n, patient_msg = null,
        reason_key = case when p_decision = 'none' then p_reason end, reject_by = case when p_decision in ('visit','none') then auth.uid() end where id = p_id;
      if p_decision = 'none' then n := coalesce(n || ' · ', '') || 'السبب للمريض: ' || (select body from public.opd_msg_templates where key = p_reason); end if;
    elsif p_action = 'booked' and c.state = 'book' then
      if n is null then raise exception 'اكتب تاريخ الموعد ووقته'; end if; st := 'done'; lbl := 'تم الحجز';
    elsif p_action = 'back' and c.state = 'book' then
      if n is null then raise exception 'اكتب سبب الإرجاع للتعديل'; end if; st := 'triage'; lbl := 'أُرجعت للتعديل';
    else raise exception 'إجراء غير متاح'; end if;
    if p_action <> 'claim' then
      update public.opd_fu_cases set state = st, claimed_by = null, claimed_at = null, closed_at = case when st in ('done','closed') then now() end,
        result_note = case when st in ('done','closed') and p_action <> 'decide' then n else result_note end,
        notified_at = case when p_action in ('booked','found') then now() else notified_at end where id = p_id;
    end if;
  end if;
  insert into public.opd_fu_events (case_id, action, note) values (p_id, lbl, n);
  if p_action = 'decide' and p_decision in ('visit','none') then perform public.opd_fu_queue_msg_(p_id); end if;
  insert into public.opd_audit_log (action, detail) values ('fu_' || p_action, jsonb_build_object('case', p_id));
  return st;
end $function$;
revoke all on function public.opd_fu_act(bigint,text,text,text,text) from public, anon;
grant execute on function public.opd_fu_act(bigint,text,text,text,text) to authenticated;

-- 4) القائمة: نص رسالة الرفض وحالتها، ومن يقدر يعدّلها
create or replace function public.opd_fu_list() returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare s public.opd_fu_settings; t date := (now() at time zone 'Asia/Riyadh')::date; adm boolean := public.opd_kpi_is_admin();
begin
  if not public.opd_fu_any() then raise exception 'Not authorized'; end if;
  select * into s from public.opd_fu_settings where id = 1;
  return jsonb_build_object(
    'me', jsonb_build_object('admin', adm, 'triage', public.opd_fu_ok('fu_triage'), 'decide', public.opd_fu_ok('fu_triage'), 'book', public.opd_fu_ok('fu_book'),
      'post', case when public.opd_fu_is('cl_supervisor') then 'cl_supervisor' when public.opd_fu_is('deputy') then 'deputy' when public.opd_fu_is('manager') then 'manager' end),
    'settings', to_jsonb(s), 'decider_on_leave', false,
    'contacts', (select jsonb_agg(jsonb_build_object('role', c.role, 'users', public.opd_fu_names(c.role), 'leave_from', c.leave_from, 'leave_to', c.leave_to)) from public.opd_fu_contacts c),
    'cases', (select coalesce(jsonb_agg(to_jsonb(c) - 'claimed_by' - 'created_by' - 'assignee' - 'reject_by' - 'patient_msg' || jsonb_build_object(
        'waiting', c.show_on > t, 'claimer', m.full_name, 'assignee_name', (select am.full_name from public.opd_appt_members am where am.user_id = c.assignee), 'assigned_me', coalesce(c.assignee = auth.uid(), false), 'mine', coalesce(c.claimed_by = auth.uid(), false),
        'hours', round(h.v), 'level', case when c.state in ('done','closed') or c.show_on > t then 0 else least(3, c.esc_level) end,
        'reject_by_name', (select rm.full_name from public.opd_appt_members rm where rm.user_id = c.reject_by),
        'reason_text', (select body from public.opd_msg_templates where key = c.reason_key),
        'msg', case when c.state = 'done' and c.decision in ('visit','none') then (select jsonb_build_object('note', x.note, 'sent', x.status = 'تم', 'status', x.status) from public.opd_fu_msg_row_(c.id) x where x.id is not null) end,
        'can_fix', c.state = 'done' and c.decision in ('visit','none') and (adm or c.reject_by = auth.uid()),
        'events', (select coalesce(jsonb_agg(jsonb_build_object('at', e.at, 'action', e.action, 'note', e.note, 'by', em.full_name) order by e.id), '[]'::jsonb)
                   from public.opd_fu_events e left join public.opd_appt_members em on em.user_id = e.actor where e.case_id = c.id)
      ) order by h.v desc, c.id), '[]'::jsonb)
      from public.opd_fu_cases c left join public.opd_appt_members m on m.user_id = c.claimed_by
      cross join lateral (select public.opd_fu_hours_of(c) v) h
      where (c.state not in ('done','closed') or c.closed_at > now() - interval '90 days') and (not c.sample or not s.live)));
end $function$;

-- 5) المهمة ترجع لصاحبها إذا رجع الطلب من «منتهية» (إلغاء الرفض أو إرجاعه من سجل الرسائل)
create or replace function public.opd_fu_task_after() returns trigger language plpgsql security definer set search_path to 'public' as $function$
declare adm uuid := '32b73b9b-ec97-42d2-be51-7d37c865dccc'; tid uuid; tst text; nm text; onm text; hrs numeric; ref text := 'fu-' || new.id;
begin
  if new.sample then return null; end if;
  perform set_config('opd.series_sys', '1', true);
  select id, status into tid, tst from public.opd_tasks where source = 'followup' and source_ref = ref limit 1;
  if new.state in ('done','closed','book') then
    if tid is not null and tst <> 'done' then
      update public.opd_tasks set status = 'done' where id = tid;
      insert into public.opd_task_comments (task_id, author, body) values (tid, adm,
        case when new.state = 'book' then 'اعتُمدت وتحولت للخدمات الإلكترونية لحجز موعد جديد.' else 'أُغلقت الحالة في «مواعيد لم تُحجز».' end);
    end if;
  elsif new.assignee is not null then
    if tid is null then
      if coalesce(new.show_on, (now() at time zone 'Asia/Riyadh')::date) <= (now() at time zone 'Asia/Riyadh')::date then
        insert into public.opd_tasks (title, details, priority, status, assignee, created_by, due, source, source_ref)
        values (left('مواعيد لم تُحجز – ' || public.opd_fu_kind_label(new.kind) || ' – ' || coalesce(new.clinic,'') || ' – طلب ' || new.id, 200),
                public.opd_fu_task_details_(new), 'normal', 'new', new.assignee, adm, null, 'followup', ref);
      end if;
    elsif tg_op = 'UPDATE' and (new.assignee is distinct from old.assignee or (tst = 'done' and old.state in ('book','done'))) then
      select full_name into nm from public.opd_appt_members where user_id = new.assignee;
      select full_name into onm from public.opd_appt_members where user_id = old.assignee;
      update public.opd_tasks set assignee = new.assignee, status = case when status = 'done' then 'new' else status end, details = public.opd_fu_task_details_(new) where id = tid;
      if new.assignee is distinct from old.assignee and new.esc_level > coalesce(old.esc_level, 0) then
        select step_hours into hrs from public.opd_fu_settings where id = 1;
        insert into public.opd_task_comments (task_id, author, body) values (tid, adm,
          'تصعّدت من ' || coalesce(onm, '—') || ' إلى ' || coalesce(nm, 'موظف آخر') || ': مضى ' || coalesce(hrs, 24) || ' ساعة عمل بدون اعتماد.');
        if old.assignee is not null then
          insert into public.opd_task_watchers (task_id, user_id, added_by) values (tid, old.assignee, adm) on conflict do nothing;
        end if;
      else
        insert into public.opd_task_comments (task_id, author, body) values (tid, adm,
          case when new.assignee is distinct from old.assignee then 'أُسندت' || coalesce(' من ' || onm, '') || ' إلى ' || coalesce(nm, 'موظف آخر') || '.'
               when old.state = 'done' then 'رجعت للتعديل بعد الرفض.' else 'رجعت للاعتماد.' end);
      end if;
    end if;
  end if;
  perform set_config('opd.series_sys', '', true);
  return null;
end $function$;

-- 6) من رفض الحالات السابقة (من سجلها)، وإعادة صياغة الرسالة اللي ما انرسلت
update public.opd_fu_cases c set reject_by = e.actor
  from (select distinct on (case_id) case_id, actor from public.opd_fu_events where action in ('القرار: يحتاج مراجعة الطبيب','القرار: لا يحتاج إلى موعد') order by case_id, id desc) e
 where e.case_id = c.id and c.decision in ('visit','none') and c.reject_by is null;
update public.opd_es_messages x set note = public.opd_fu_build_msg_(c), updated_at = now()
  from public.opd_fu_cases c where x.key = 'مواعيد لم تُحجز#FU#' || c.id and x.status <> 'تم' and not x.hidden and c.decision in ('visit','none');
