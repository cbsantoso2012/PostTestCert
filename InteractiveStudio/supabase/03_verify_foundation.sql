-- Read-only checks. Expected: 16 IPS tables, all RLS enabled, no anon access,
-- authenticated SELECT only, and at least one authorized presenter after step 02.
select c.relname as table_name, c.relrowsecurity as rls_enabled,
  has_table_privilege('anon',c.oid,'SELECT') as anon_read,
  has_table_privilege('authenticated',c.oid,'SELECT') as authenticated_read,
  (has_table_privilege('authenticated',c.oid,'INSERT') or has_table_privilege('authenticated',c.oid,'UPDATE') or has_table_privilege('authenticated',c.oid,'DELETE')) as authenticated_write
from pg_class c join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public' and c.relkind='r' and c.relname in ('ips_presenters','ips_presentations','ips_presentation_versions','ips_media','ips_slides','ips_slide_options','ips_quiz_keys','ips_sessions','ips_session_participants','ips_session_state','ips_quiz_answers','ips_poll_responses','ips_question_bank','ips_themes','ips_settings','ips_activity_logs') order by c.relname;
select count(*) as registered_presenters from public.ips_presenters;
