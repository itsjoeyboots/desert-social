-- 005 · Email alert to the club for every new-site submission.
--
-- Same mechanism as supabase/alerts.sql (Resend through pg_net, key in
-- Supabase Vault as 'resend_api_key'), but for submit_form_v2(): one plain
-- email to info@desertsocialaz.com per stored submission.
--
-- An email problem never blocks a submission: if pg_net, Vault or the key is
-- missing, or the request fails, the submission is still saved.
-- Safe to run twice. Rollback: supabase/rollbacks/20261208120400_alerts_v2.down.sql

create or replace function app_private.notify_form_submission()
returns trigger
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  alert_to  constant text := 'info@desertsocialaz.com';
  v_key     text;
  p         jsonb := new.payload;
  v_name    text := btrim(coalesce(p->>'first_name', '') || ' ' || coalesce(p->>'last_name', ''));
  v_subject text;
  v_lines   text[];
  v_field   record;
begin
  if to_regclass('vault.decrypted_secrets') is null or to_regproc('net.http_post') is null then
    return new;
  end if;
  execute 'select decrypted_secret from vault.decrypted_secrets where name = $1 limit 1'
     into v_key using 'resend_api_key';
  if coalesce(v_key, '') = '' then
    return new;
  end if;

  v_subject := case new.form_name
    when 'waitlist'   then 'Stay in the loop: '
    when 'membership' then 'Membership application: '
    when 'sponsor'    then 'Sponsor inquiry: ' || coalesce(p->>'company', '') || ' – '
    when 'contact'    then 'Message (' || coalesce(p->>'topic', '') || '): '
    else 'Access request: ' || initcap(replace(coalesce(p->>'event', ''), '-', ' ')) || ' – '
  end || v_name;

  v_lines := array['Source: ' || coalesce(new.source, '—') || coalesce('  ·  page ' || new.page, ''), ''];
  for v_field in
    select key, value from jsonb_each(p)
     where key not in ('first_name', 'last_name') and key not like 'consent_%'
  loop
    v_lines := v_lines || (initcap(replace(v_field.key, '_', ' ')) || ': ' ||
      case jsonb_typeof(v_field.value)
        when 'array'   then coalesce(nullif(array_to_string(array(select jsonb_array_elements_text(v_field.value)), ', '), ''), '—')
        when 'boolean' then case when v_field.value = 'true'::jsonb then 'yes' else 'no' end
        else coalesce(nullif(v_field.value #>> '{}', ''), '—')
      end);
  end loop;
  v_lines := v_lines || array['', 'Email updates: ' ||
    case when p->'consent_email' = 'true'::jsonb then 'yes' else 'no' end,
    '', 'Reply to this email to answer them directly.'];

  execute 'select net.http_post(url := $1, headers := $2, body := $3)'
    using 'https://api.resend.com/emails',
          jsonb_build_object('Authorization', 'Bearer ' || v_key, 'Content-Type', 'application/json'),
          jsonb_build_object(
            'from',     'Desert Social Club <onboarding@resend.dev>',
            'to',       jsonb_build_array(alert_to),
            'reply_to', p->>'email',
            'subject',  left(v_subject, 150),
            'text',     array_to_string(v_lines, E'\n'));
  return new;
exception when others then
  return new;
end;
$$;

revoke all on function app_private.notify_form_submission() from public, anon, authenticated;

drop trigger if exists notify_form_submission on public.form_submissions;
create trigger notify_form_submission after insert on public.form_submissions
  for each row execute function app_private.notify_form_submission();
