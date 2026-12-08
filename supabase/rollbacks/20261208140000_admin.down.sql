-- Undo 20261208140000_admin.sql: removes the admin functions.
-- No data is lost: staff roles and the audit log belong to the core migration
-- and stay. The /admin/ pages then show "No access" until it is re-applied.

do $$
declare
  f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname like 'admin\_%'
  loop
    execute format('drop function if exists %s', f);
  end loop;
end;
$$;

drop function if exists app_private.bootstrap_owner(text);
drop function if exists app_private.full_name(public.contacts);
drop function if exists app_private.audit(text, text, text, jsonb);
drop function if exists app_private.require_staff(text[]);

notify pgrst, 'reload schema';
