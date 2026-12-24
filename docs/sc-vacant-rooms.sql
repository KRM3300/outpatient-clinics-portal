-- الغرف الشاغرة في «طلبات تشغيل العيادات» (24 ديسمبر 2026)
-- الشاغر نوعان: فترة ما عليها أحد في الجدول الأسبوعي، أو فترة طبيب إجازته «تم» (مؤقتة طول الإجازة فقط).
-- العيادات المستمرة (الفرز، الخلوع، Nose Ear Surgery، التوقف الواحد، الجراحة الصغرى) لا تُعد شاغرة وقت الإجازة.
-- الإجازات تقرؤها الدالة scvacant من سكربت الإجازات (كل 10 دقائق على الأكثر). ما يصل صفحة الطبيب أي اسم.
create table public.opd_sc_leaves (emp text not null, from_on date not null, to_on date not null check (to_on >= from_on), primary key (emp, from_on, to_on));
create table public.opd_sc_leaves_sync (id int primary key default 1 check (id = 1), tried_at timestamptz, ok_at timestamptz);
insert into public.opd_sc_leaves_sync default values;
alter table public.opd_sc_leaves enable row level security;
alter table public.opd_sc_leaves_sync enable row level security;
revoke all on public.opd_sc_leaves, public.opd_sc_leaves_sync from public, anon, authenticated;

create function public.opd_sc_leaves_claim() returns boolean language plpgsql security definer set search_path = '' as $$
begin
  update public.opd_sc_leaves_sync set tried_at = now() where id = 1
    and (tried_at is null or tried_at < now() - interval '10 minutes' or (coalesce(ok_at, '-infinity') < tried_at and tried_at < now() - interval '1 minute'));
  return found;
end $$;
create function public.opd_sc_leaves_put(p jsonb) returns int language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if jsonb_typeof(p) is distinct from 'array' then raise exception 'BAD'; end if;
  delete from public.opd_sc_leaves where true;
  insert into public.opd_sc_leaves (emp, from_on, to_on)
    select distinct x->>'emp', (x->>'from')::date, (x->>'to')::date from jsonb_array_elements(p) x
    where x->>'emp' ~ '^[0-9]{3,12}$' and (x->>'to')::date >= (x->>'from')::date;
  get diagnostics n = row_count;
  update public.opd_sc_leaves_sync set ok_at = now() where id = 1;
  return n;
end $$;

-- كل الشواغر. غرف مركز العيون (eye) ترقيمها مستقل عن العيادات الرئيسية، ودوامها فترتان.
create function public.opd_sc_vac_() returns table (room text, eye boolean, d int, p int, src text, from_on date, to_on date)
language sql stable security definer set search_path = '' as $$
  with s as (
    select q->>'room' room, (q->>'clinic') ~ '(Optom|Ophthal)' eye, (q->>'day')::int d, (q->>'period')::int p, q->>'fullName' nm,
      (coalesce(q->>'triage', '') <> '' or (q->>'clinic') ~* '(screening|triage|DDH|nose ear|one.?stop|minor surgery)') cont
    from public.opd_clinic_schedule c, jsonb_array_elements(c.data->'SCH_DATA') q where c.id = 1 and coalesce(q->>'room', '') <> ''
  ), r as (select distinct s.room, s.eye from s),
  today as (select (now() at time zone 'Asia/Riyadh')::date t)
  select r.room, r.eye, d.d, p.p, 'empty', null::date, null::date
    from r cross join generate_series(0, 4) d(d) cross join generate_series(0, 2) p(p)
    where (not r.eye or p.p < 2) and not exists (select 1 from s where s.room = r.room and s.eye = r.eye and s.d = d.d and s.p = p.p)
  union all
  select s.room, s.eye, s.d, s.p, 'leave', l.from_on, l.to_on
    from s join public.opd_sc_doctors o on o.full_name = s.nm join public.opd_sc_leaves l on l.emp = o.emp cross join today
    where not s.cont and l.to_on > today.t
      and exists (select 1 from public.opd_sc_leaves_sync y where y.id = 1 and y.ok_at > now() - interval '24 hours')
      and not exists (select 1 from s z where z.room = s.room and z.eye = s.eye and z.d = s.d and z.p = s.p and (z.cont or z.nm is distinct from s.nm))
      and exists (select 1 from generate_series(greatest(l.from_on, today.t + 1), least(l.to_on, greatest(l.from_on, today.t + 1) + 6), interval '1 day') g where extract(dow from g)::int = s.d);
$$;
-- طلب مفتوح (أو مؤقت منفذ لم ينته) على نفس الغرفة والفترة ويتقاطع مع المدة
create function public.opd_sc_held_(p_room text, p_eye boolean, p_d int, p_p int, p_from date, p_to date) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.opd_sc_requests r, jsonb_array_elements(r.items) i
    where (r.state in ('new','approved','failed') or (r.state = 'done' and r.clinic_type = 'temporary' and r.end_on >= (now() at time zone 'Asia/Riyadh')::date))
      and i->>'room2' = p_room and coalesce((i->>'eye2')::boolean, false) = p_eye and (i->>'d2')::int = p_d and (i->>'p2')::int = p_p
      and r.start_on <= coalesce(p_to, 'infinity') and coalesce(r.end_on, 'infinity') >= coalesce(p_from, '-infinity'));
$$;

create function public.opd_sc_vacant(p_tok text) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare e text := public.opd_sc_emp_(p_tok); t date := (now() at time zone 'Asia/Riyadh')::date;
begin
  return jsonb_build_object(
    'leaves_ok', (select coalesce(ok_at > now() - interval '24 hours', false) from public.opd_sc_leaves_sync where id = 1),
    'rooms', (select coalesce(jsonb_agg(jsonb_build_object('room', z.room, 'eye', z.eye, 'clinics', z.cs) order by z.eye, z.room::int), '[]') from
      (select q->>'room' room, (q->>'clinic') ~ '(Optom|Ophthal)' eye, jsonb_agg(distinct public.opd_sc_base_(q->>'clinic')) cs
       from public.opd_clinic_schedule s, jsonb_array_elements(s.data->'SCH_DATA') q where s.id = 1 and q->>'room' ~ '^[0-9]{1,4}$' group by 1, 2) z),
    'slots', (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('room', v.room, 'eye', v.eye, 'd', v.d, 'p', v.p, 'src', v.src,
        'from', case when v.src = 'leave' then greatest(v.from_on, t + 1) end, 'to', v.to_on,
        'held', case when public.opd_sc_held_(v.room, v.eye, v.d, v.p, v.from_on, v.to_on) then true end)) order by v.d, v.p, v.from_on), '[]') from public.opd_sc_vac_() v));
end $$;

-- الطلب اللي راح شاغره: تعدلت الإجازة أو انلغت، أو انشغلت الفترة
create function public.opd_sc_lost_(r public.opd_sc_requests) returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg('الغرفة ' || (i->>'room2') || case when (i->>'eye2')::boolean then ' (مركز العيون)' else '' end || '، ' || public.opd_sc_slot_((i->>'d2')::int, (i->>'p2')::int)
      || case when i->>'src' = 'leave' then ': الإجازة تعدلت أو انلغت، والغرفة ما عادت شاغرة طول المدة' else ': ما عادت شاغرة في الجدول' end), '[]')
  from jsonb_array_elements(r.items) i
  where i ? 'room2' and (r.state in ('new','approved','failed') or (r.state = 'done' and r.clinic_type = 'temporary' and r.end_on >= (now() at time zone 'Asia/Riyadh')::date))
    and (i->>'src' <> 'leave' or exists (select 1 from public.opd_sc_leaves_sync y where y.id = 1 and y.ok_at > now() - interval '24 hours'))
    and not exists (select 1 from public.opd_clinic_schedule c, jsonb_array_elements(c.data->'SCH_DATA') q where c.id = 1 and q->>'fullName' = r.full_name
      and q->>'room' = i->>'room2' and q->>'day' = i->>'d2' and q->>'period' = i->>'p2')
    and not exists (select 1 from public.opd_sc_vac_() v where v.room = i->>'room2' and v.eye = coalesce((i->>'eye2')::boolean, false) and v.d = (i->>'d2')::int and v.p = (i->>'p2')::int
      and (v.src = 'empty' or (r.end_on is not null and v.from_on <= r.start_on and v.to_on >= r.end_on)));
$$;

-- تعديل دوال الطلب القائمة (استبدال مواضع محددة، ويتوقف إذا اختلف النص)
do $do$
declare f text; a text[]; subs text[][];
begin
  f := pg_get_functiondef('public.opd_sc_eval_(text,jsonb)'::regprocedure);
  subs := array[
    ['strict_ boolean := p ? ''ctype'';', 'strict_ boolean := p ? ''ctype''; v_eye boolean; v_src text;'],
    ['if v_end <= s_from or', 'if v_end < s_from or'],
    ['    cur := (select e.value from jsonb_array_elements(wk) e where v_op = ''move''',
     $x$    v_src := null; v_eye := coalesce(x->>'eye2', '') = 'true';
    if coalesce(x->>'room2', '') <> '' then
      select v.src into v_src from public.opd_sc_vac_() v where v.room = x->>'room2' and v.eye = v_eye and v.d = (x->>'d2')::int and v.p = (x->>'p2')::int
        and (v.src = 'empty' or (v_end is not null and v.from_on <= s_from and v.to_on >= v_end)) limit 1;
      if v_src is null then
        if exists (select 1 from public.opd_sc_vac_() v where v.room = x->>'room2' and v.eye = v_eye and v.d = (x->>'d2')::int and v.p = (x->>'p2')::int) then raise exception 'ROOM_DATES'; end if;
        raise exception 'ROOM_TAKEN';
      end if;
      if v_eye <> (c2 ~ eye) then raise exception 'ROOM_EYE'; end if;
      if public.opd_sc_held_(x->>'room2', v_eye, (x->>'d2')::int, (x->>'p2')::int, s_from, v_end)
         or exists (select 1 from jsonb_array_elements(out) o where o->>'room2' = x->>'room2' and o->>'d2' = x->>'d2' and o->>'p2' = x->>'p2') then raise exception 'ROOM_HELD'; end if;
    elsif v_op = 'add' then
      w := w || to_jsonb('ما اختار غرفة لفترة ' || public.opd_sc_slot_((x->>'d2')::int, (x->>'p2')::int) || '، حددها قبل الاعتماد');
    end if;
    cur := (select e.value from jsonb_array_elements(wk) e where v_op = 'move'$x$],
    ['''room'', cur->>''room'', ''kind'', v_k)', '''room'', cur->>''room'', ''kind'', v_k, ''room2'', case when v_src is not null then x->>''room2'' end, ''eye2'', case when v_src is not null and v_eye then true end, ''src'', v_src)'],
    ['where s.id = 1 and coalesce(cur->>''room'', '''') <> ''''', 'where s.id = 1 and v_src is null and coalesce(cur->>''room'', '''') <> ''''']];
  foreach a slice 1 in array subs loop
    if (length(f) - length(replace(f, a[1], ''))) <> length(a[1]) then raise exception 'patch: %', a[1]; end if;
    f := replace(f, a[1], a[2]);
  end loop;
  execute f;

  f := pg_get_functiondef('public.opd_sc_submit(text,jsonb)'::regprocedure);
  a := array['  v := public.opd_sc_eval_(e, p);', '  perform pg_advisory_xact_lock(hashtext(''opd_sc_rooms''));' || chr(10) || '  v := public.opd_sc_eval_(e, p);'];
  if position(a[1] in f) = 0 then raise exception 'patch submit'; end if;
  execute replace(f, a[1], a[2]);

  f := pg_get_functiondef('public.opd_sc_list()'::regprocedure);
  a := array['to_jsonb(r) - ''decided_by'' || jsonb_build_object(', 'to_jsonb(r) - ''decided_by'' || jsonb_build_object(''lost'', public.opd_sc_lost_(r),'];
  if position(a[1] in f) = 0 then raise exception 'patch list'; end if;
  execute replace(f, a[1], a[2]);

  f := pg_get_functiondef('public.opd_sc_alerts()'::regprocedure);
  a := array['from public.opd_sc_requests where state in (''new'',''failed'') or (auto_of is not null and state = ''approved''))',
    'from public.opd_sc_requests r where state in (''new'',''failed'') or (auto_of is not null and state = ''approved'') or (state in (''approved'',''done'') and public.opd_sc_lost_(r) <> ''[]''))'];
  if position(a[1] in f) = 0 then raise exception 'patch alerts'; end if;
  execute replace(f, a[1], a[2]);
end $do$;

revoke all on function public.opd_sc_leaves_claim(), public.opd_sc_leaves_put(jsonb), public.opd_sc_vac_(), public.opd_sc_held_(text,boolean,int,int,date,date),
  public.opd_sc_vacant(text), public.opd_sc_lost_(public.opd_sc_requests) from public, anon, authenticated;
grant execute on function public.opd_sc_leaves_claim(), public.opd_sc_leaves_put(jsonb), public.opd_sc_vacant(text) to service_role;
