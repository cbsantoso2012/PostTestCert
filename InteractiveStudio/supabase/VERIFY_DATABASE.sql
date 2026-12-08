-- Read-only verification. Expect 18 tables, all with RLS enabled.
select c.relname as table_name,c.relrowsecurity as rls_enabled,has_table_privilege('anon',c.oid,'SELECT') as anon_select,has_table_privilege('anon',c.oid,'INSERT') as anon_insert from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and c.relname like 'ips\_%' escape '\' order by c.relname;
select id,name,public,file_size_limit from storage.buckets where id='ips-media';
select p.proname,pg_get_function_identity_arguments(p.oid) as args,has_function_privilege('anon',p.oid,'EXECUTE') as anon_execute,has_function_privilege('authenticated',p.oid,'EXECUTE') as authenticated_execute from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'ips\_%' escape '\' order by p.proname;
select u.email,p.created_at from public.ips_presenters p join auth.users u on u.id=p.user_id;
