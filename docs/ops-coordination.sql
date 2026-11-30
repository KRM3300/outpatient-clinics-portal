-- قسم «تنسيق العمليات» (30 نوفمبر 2026). إضافة فقط.
-- صلاحيتان: ops_handle (معالجة الطلبات وسجل رسائل العمليات) و ops_supervisor (المعالجة + تعديل الملاحظات الجاهزة).
-- البيانات تبقى في شيت OPD Services Responses (تبويبات «تأجيل وإلغاء العمليات» و«حجز البرامج» و«سجل رسائل العمليات»)
-- ولا تُخزَّن بيانات المرضى في Supabase؛ الصفحة تكلّم دالة opscoord الوسيطة.
do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('''ops_handle''' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check '
            || replace(d, ']', ', ''ops_handle''::text, ''ops_supervisor''::text]');
  end if;
end $$;

-- وظيفة «تنسيق العمليات» (ops) ضمن قائمة الوظائف المقبولة في دوال التسجيل وتعديل الوظيفة (1 ديسمبر 2026)
do $$
declare r record; d text;
begin
  for r in select p.oid from pg_proc p join pg_namespace s on s.oid = p.pronamespace
           where s.nspname = 'public' and p.prokind = 'f'
             and p.proname in ('opd_member_update_job', 'opd_member_admin_profile', 'opd_member_resubmit') loop
    d := pg_get_functiondef(r.oid);
    if position('''pe_agent'',''ops'',' in d) = 0 and position('''pe_agent'',''supervisor''' in d) > 0 then
      execute replace(d, '''pe_agent'',''supervisor''', '''pe_agent'',''ops'',''supervisor''');
    end if;
  end loop;
end $$;
