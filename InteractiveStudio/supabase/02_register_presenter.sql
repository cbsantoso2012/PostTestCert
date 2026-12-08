-- Run only after 01_foundation.sql. Create/confirm a user in Authentication > Users first.
-- Replace the sample email exactly before execution. A missing account aborts safely.
do $$ declare target_email text := 'GANTI_EMAIL_PRESENTER@example.invalid'; target_id uuid; begin
  select id into strict target_id from auth.users where lower(email)=lower(target_email);
  insert into public.ips_presenters(user_id) values(target_id) on conflict(user_id) do nothing;
end $$;
-- Optional revoke (only IPS authorization, not the user's account):
-- delete from public.ips_presenters where user_id = 'UUID-PRESENTER';
