-- Run in SQL Editor after 04. Does not modify data.
select id,public,file_size_limit from storage.buckets where id='ips-media';
select column_name from information_schema.columns where table_schema='public' and table_name='ips_slides' and column_name='source_media_id';
select p.proname, has_function_privilege('authenticated',p.oid,'EXECUTE') as presenter_rpc,has_function_privilege('anon',p.oid,'EXECUTE') as anon_rpc from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('ips_save_presentation','ips_register_media');
select policyname,cmd from pg_policies where schemaname='storage' and tablename='objects' and policyname like 'ips_media_p2_%';
