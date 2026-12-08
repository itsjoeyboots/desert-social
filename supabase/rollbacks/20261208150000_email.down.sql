-- Undo 20261208150000_email.sql.
--
-- Stops the scheduled jobs, removes the email triggers and functions, and
-- puts the team alerts back on their original sender. The email log
-- (communications) keeps its rows but loses the columns 008 added; club news
-- messages (broadcasts) are deleted. Unsubscribes, consents and suppressions
-- stay: they belong to the core migration and must never be lost.
-- pg_cron stays installed (harmless; remove it under Database → Extensions).

do $$
begin
  if to_regclass('cron.job') is not null then
    perform cron.unschedule(jobname) from cron.job where jobname in ('dsc-email-sweep', 'dsc-email-daily');
  end if;
end;
$$;

drop trigger if exists email_on_queue on public.communications;
drop trigger if exists email_on_submission on public.form_submissions;
drop trigger if exists email_on_application on public.applications;
drop trigger if exists email_on_registration on public.registrations;
drop trigger if exists email_on_membership on public.memberships;

drop function if exists public.admin_segments();
drop function if exists public.admin_broadcast(text, text, text, text, boolean);
drop function if exists public.admin_broadcasts();
drop function if exists public.admin_unsubscribe(uuid);
drop function if exists public.email_claim(integer);
drop function if exists public.email_result(uuid, text, text, text, text);
drop function if exists public.email_event(text, text);
drop function if exists public.email_preferences(uuid);
drop function if exists public.email_unsubscribe(uuid, text);
drop function if exists public.email_resubscribe(uuid, text);

drop function if exists app_private.email_on_queue();
drop function if exists app_private.email_on_submission();
drop function if exists app_private.email_on_application();
drop function if exists app_private.email_on_registration();
drop function if exists app_private.email_on_membership();
drop function if exists app_private.queue_event_emails(date);
drop function if exists app_private.queue_email(uuid, text, text, jsonb, text);
drop function if exists app_private.email_sweep();
drop function if exists app_private.email_go_live();
drop function if exists app_private.kick_email_worker();
drop function if exists app_private.email_data(public.communications);
drop function if exists app_private.event_info(public.events, boolean);
drop function if exists app_private.mask_email(text);
drop function if exists app_private.news_eligible(public.contacts);
drop function if exists app_private.segment_ids(text, text);

drop index if exists public.communications_dedupe_idx;
drop index if exists public.communications_queued_idx;
drop index if exists public.communications_broadcast_idx;
alter table public.communications
  drop column if exists payload,
  drop column if exists dedupe_key,
  drop column if exists to_email,
  drop column if exists attempts,
  drop column if exists claimed_at,
  drop column if exists broadcast_id;
drop table if exists public.broadcasts;

-- The team alerts, exactly as 005 and 006 left them.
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

create or replace function app_private.alert_admin(subject text, body text)
returns void
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare v_key text;
begin
  if to_regclass('vault.decrypted_secrets') is null or to_regproc('net.http_post') is null then
    return;
  end if;
  execute 'select decrypted_secret from vault.decrypted_secrets where name = $1 limit 1' into v_key using 'resend_api_key';
  if coalesce(v_key, '') = '' then
    return;
  end if;
  execute 'select net.http_post(url := $1, headers := $2, body := $3)'
    using 'https://api.resend.com/emails',
          jsonb_build_object('Authorization', 'Bearer ' || v_key, 'Content-Type', 'application/json'),
          jsonb_build_object('from', 'Desert Social Club <onboarding@resend.dev>',
                             'to', jsonb_build_array('info@desertsocialaz.com'),
                             'subject', left(subject, 150), 'text', body);
exception when others then
  return;
end;
$$;
revoke all on all functions in schema app_private from public, anon, authenticated;

drop function if exists app_private.email_from();
drop table if exists app_private.email_settings;

notify pgrst, 'reload schema';
