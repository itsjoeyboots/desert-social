-- Undo 004 · submit_form_v2(). The new site's forms stop saving (they show
-- "email us" instead). The live site's submit_form() is unaffected.
-- Stored data stays in place.
drop function if exists public.submit_form_v2(text, jsonb, text, integer, text, text, jsonb, text, text);
drop function if exists app_private.check_text(jsonb, text, text, boolean, integer, integer, text);
drop function if exists app_private.check_choice(jsonb, text, text, text[], boolean);
drop function if exists app_private.check_box(jsonb, text, jsonb);
drop function if exists app_private.check_email(jsonb, text);
drop function if exists app_private.check_phone(jsonb, text, text);
notify pgrst, 'reload schema';
