-- Undo 005 · alerts for the new forms. Submissions keep being saved.
drop trigger if exists notify_form_submission on public.form_submissions;
drop function if exists app_private.notify_form_submission();
