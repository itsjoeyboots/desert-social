-- Undo 003 · stop copying the original form tables into the CRM.
-- The original tables are never changed by 003, so nothing there needs undoing.
-- Copied rows stay in the CRM tables until 002/001 are rolled back.
do $$
declare t text;
begin
  foreach t in array array['membership_applications', 'partner_inquiries', 'contact_messages', 'event_rsvps'] loop
    continue when to_regclass('public.' || t) is null;
    execute format('drop trigger if exists %1$s_to_crm on public.%1$I', t);
  end loop;
end;
$$;
drop function if exists app_private.sync_legacy_trigger();
drop function if exists app_private.sync_legacy();
drop function if exists app_private.legacy_rsvps();
