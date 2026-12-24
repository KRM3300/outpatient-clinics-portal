-- الطب المنزلي في طلبات الجداول، ومعه الجمعة والسبت (24 ديسمبر 2026)
-- عيادة ثابتة 'Home Medicine' ليست في جدول المنصة الأسبوعي. الأيام 5 (الجمعة) و6 (السبت) لها وحدها، وتُقبل فقط من تخصص الطب المنزلي.
create or replace function public.opd_sc_slot_(d integer, p integer) returns text language sql immutable set search_path to '' as $$
  select (array['الأحد','الاثنين','الثلاثاء','الأربعاء','الخميس','الجمعة','السبت'])[d + 1] || ' ' || (array['الفترة الأولى','الفترة الثانية','الفترة الثالثة'])[p + 1];
$$;
do $do$
declare f text := pg_get_functiondef('public.opd_sc_eval_(text,jsonb)'::regprocedure); a text[]; subs text[][] := array[
  ['if coalesce(x->>''d2'','''') !~ ''^[0-4]$''', 'if coalesce(x->>''d2'','''') !~ ''^[0-6]$'''],
  ['    if c2 is null or not exists (select 1 from public.opd_clinic_schedule s,', '    if c2 = ''Home Medicine'' and coalesce(p->>''spec'', '''') !~ ''HOME MEDICINE'' then raise exception ''CLINIC''; end if;
    if (x->>''d2'')::int > 4 and c2 is distinct from ''Home Medicine'' then raise exception ''DAY''; end if;
    if c2 is null or (c2 <> ''Home Medicine'' and not exists (select 1 from public.opd_clinic_schedule s,'],
  ['public.opd_sc_base_(q->>''clinic'') = c2)) then raise exception ''CLINIC''', 'public.opd_sc_base_(q->>''clinic'') = c2))) then raise exception ''CLINIC''']];
begin
  foreach a slice 1 in array subs loop
    if length(f) - length(replace(f, a[1], '')) <> length(a[1]) then raise exception 'patch: %', a[1]; end if;
    f := replace(f, a[1], a[2]);
  end loop;
  execute f;
end $do$;
