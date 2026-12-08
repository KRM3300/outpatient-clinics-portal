-- برنامج الخلوع الولادية (9 ديسمبر 2026). إضافة فقط.
-- صلاحية واحدة: prog_register (الطبيب والممرض والفريق الطبي: تسجيل مريض في قائمة البرنامج وتوثيق حالته).
-- البيانات تبقى في تبويب «حجز البرامج» في شيت OPD Services Responses عبر دالة opscoord؛ لا تُخزَّن بيانات المرضى هنا.
do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('''prog_register''' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check '
            || replace(d, ']', ', ''prog_register''::text]');
  end if;
end $$;
