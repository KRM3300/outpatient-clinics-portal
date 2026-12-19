-- سياق المحادثة في مراجعة ردود المساعد: آخر 10 رسائل مُقنّعة قبل السؤال (الأرقام والأسماء محذوفة من المصدر).
-- يُحذف بعد القرار النهائي، ولا يظهر بعد 30 يوماً ويُحذف مع أول عملية على الجدول بعدها.
alter table public.opd_bot_replies add column if not exists context jsonb
  check (context is null or (jsonb_typeof(context) = 'array' and jsonb_array_length(context) <= 10));

create or replace function public.opd_bot_ctx_clean() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.context is not null and (public.opd_bot_state(new) in ('approved','in_bot','rejected') or new.created_at < now() - interval '30 days') then
    new.context := null;
  end if;
  return new;
end $$;
create or replace function public.opd_bot_ctx_purge() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if pg_trigger_depth() = 1 then
    update public.opd_bot_replies set context = null where context is not null and created_at < now() - interval '30 days';
  end if;
  return null;
end $$;
create trigger t_bot_ctx_clean before insert or update on public.opd_bot_replies for each row execute function public.opd_bot_ctx_clean();
create trigger t_bot_ctx_purge after insert or update on public.opd_bot_replies for each statement execute function public.opd_bot_ctx_purge();
revoke all on function public.opd_bot_ctx_clean(), public.opd_bot_ctx_purge() from public, anon, authenticated;

-- opd_bot_list: إضافة context (فقط أقل من 30 يوماً)
do $$ declare d text; begin
  select pg_get_functiondef('public.opd_bot_list()'::regprocedure) into d;
  if d not like '%''context''%' then
    d := replace(d, '''note'', r.note,', '''note'', r.note, ''context'', case when r.created_at > now() - interval ''30 days'' then r.context end,');
    execute d;
  end if;
end $$;
