-- IPS P2 only. Run once after P1; additive and safe to repeat. No changes to old app.
begin;
alter table public.ips_slides add column if not exists source_media_id uuid;
do $$ begin
 if not exists(select 1 from pg_constraint where conname='ips_slides_source_owner_fk' and conrelid='public.ips_slides'::regclass) then
  alter table public.ips_slides add constraint ips_slides_source_owner_fk foreign key(source_media_id,owner_id) references public.ips_media(id,owner_id);
 end if;
end $$;
-- Dedicated private bucket. Refuse unexpected preexisting public bucket.
do $$ begin
 if exists(select 1 from storage.buckets where id='ips-media' and public) then raise exception 'ips-media is public; inspect collision before continuing'; end if;
end $$;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('ips-media','ips-media',false,26214400,array['image/png','application/pdf','application/vnd.openxmlformats-officedocument.presentationml.presentation'])
on conflict(id) do nothing;
drop policy if exists ips_media_p2_read on storage.objects;
create policy ips_media_p2_read on storage.objects for select to authenticated using(bucket_id='ips-media' and (storage.foldername(name))[1]=(select auth.uid())::text and exists(select 1 from public.ips_presenters p where p.user_id=(select auth.uid())));
drop policy if exists ips_media_p2_insert on storage.objects;
create policy ips_media_p2_insert on storage.objects for insert to authenticated with check(bucket_id='ips-media' and (storage.foldername(name))[1]=(select auth.uid())::text and exists(select 1 from public.ips_presenters p where p.user_id=(select auth.uid())));
-- Register uploads using a guarded RPC, idempotent for an existing path.
create or replace function public.ips_register_media(p_path text,p_name text,p_mime text,p_bytes bigint) returns uuid
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); mid uuid;
begin
 if u is null or not exists(select 1 from public.ips_presenters where user_id=u) then raise exception 'Presenter only'; end if;
 if p_path is null or split_part(p_path,'/',1)<>u::text or p_bytes is null or p_bytes not between 1 and 26214400 or p_mime is null or p_mime not in ('image/png','application/pdf','application/vnd.openxmlformats-officedocument.presentationml.presentation') or length(coalesce(p_name,'')) not between 1 and 250 then raise exception 'Invalid media'; end if;
 if not exists(select 1 from storage.objects where bucket_id='ips-media' and name=p_path) then raise exception 'Object not uploaded'; end if;
 insert into public.ips_media(owner_id,storage_path,file_name,mime_type,bytes) values(u,p_path,p_name,p_mime,p_bytes)
 on conflict(storage_path) do nothing returning id into mid;
 if mid is null then select id into mid from public.ips_media where storage_path=p_path and owner_id=u; end if;
 return mid;
end $$;
revoke all on function public.ips_register_media(text,text,text,bigint) from public,anon,authenticated;
grant execute on function public.ips_register_media(text,text,text,bigint) to authenticated;
-- Atomic save: lock master, reject stale revision, insert a new immutable version.
-- Positions and option_positions are zero-based. Each option receives a new UUID.
create or replace function public.ips_save_presentation(p_id uuid,p_expected uuid,p_title text,p_description text,p_slides jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); pid uuid:=p_id; vid uuid; latest uuid; vn integer; s jsonb; sid uuid; typ text; cfg jsonb; opts jsonb; ky jsonb; subtype text; i integer:=0; j integer; n integer; a jsonb; optid uuid; keys jsonb; m uuid; src uuid; tm integer; pts integer;
begin
 if u is null or not exists(select 1 from public.ips_presenters where user_id=u) then raise exception 'Presenter only'; end if;
 if length(trim(coalesce(p_title,''))) not between 1 and 250 or length(coalesce(p_description,''))>5000 then raise exception 'Invalid presentation title/description'; end if;
 if jsonb_typeof(p_slides) is distinct from 'array' then raise exception 'Slides must be an array'; end if;
 if jsonb_array_length(p_slides) not between 1 and 200 or octet_length(p_slides::text)>2097152 then raise exception 'Invalid slide count or size'; end if;
 if pid is null then
  if p_expected is not null then raise exception 'Unexpected revision'; end if;
  insert into public.ips_presentations(owner_id,title,description) values(u,trim(p_title),coalesce(p_description,'')) returning id into pid;
  vn:=1;
 else
  perform 1 from public.ips_presentations where id=pid and owner_id=u for update;
  if not found then raise exception 'Presentation not found'; end if;
  select id,version_no into latest,vn from public.ips_presentation_versions where presentation_id=pid and owner_id=u order by version_no desc limit 1;
  if latest is distinct from p_expected then raise exception 'Version conflict: reload library before saving'; end if;
  vn:=coalesce(vn,0)+1;
  update public.ips_presentations set title=trim(p_title),description=coalesce(p_description,''),updated_at=now() where id=pid and owner_id=u;
 end if;
 insert into public.ips_presentation_versions(owner_id,presentation_id,version_no,state) values(u,pid,vn,'draft') returning id into vid;
 for s in select value from jsonb_array_elements(p_slides) loop
  typ:=s->>'slide_type'; cfg:=coalesce(s->'content','{}'); opts:=coalesce(s->'options','[]'); ky:=coalesce(s->'key','{}');
  if typ is null or typ not in ('content','quiz','poll','leaderboard') or jsonb_typeof(cfg) is distinct from 'object' or jsonb_typeof(opts) is distinct from 'array' or jsonb_typeof(ky) is distinct from 'object' or length(coalesce(s->>'title',''))>1000 or length(coalesce(cfg->>'body',''))>12000 then raise exception 'Invalid slide %',i+1; end if;
  -- Whitelist participant-visible settings; never store keys in content.
  cfg:=jsonb_strip_nulls(jsonb_build_object('body',cfg->'body','theme',cfg->'theme','poll_type',cfg->'poll_type','quiz_type',cfg->'quiz_type','show_results',cfg->'show_results','speed_bonus',cfg->'speed_bonus','shuffle_options',cfg->'shuffle_options','source_kind',cfg->'source_kind','page',cfg->'page','leaderboard_limit',cfg->'leaderboard_limit','rating_max',cfg->'rating_max','sound',cfg->'sound'));
  n:=jsonb_array_length(opts); if n>20 then raise exception 'Max 20 options'; end if;
  m:=nullif(s->>'media_id','')::uuid; src:=nullif(s->>'source_media_id','')::uuid; tm:=nullif(s->>'timer_seconds','')::integer;
  if m is not null and not exists(select 1 from public.ips_media where id=m and owner_id=u and mime_type='image/png') then raise exception 'Invalid slide image'; end if;
  if src is not null and not exists(select 1 from public.ips_media where id=src and owner_id=u and mime_type in ('application/pdf','application/vnd.openxmlformats-officedocument.presentationml.presentation')) then raise exception 'Invalid source'; end if;
  if tm is not null and tm not between 1 and 3600 then raise exception 'Invalid timer'; end if;
  if typ='quiz' then
   subtype:=cfg->>'quiz_type';
   if subtype is null or subtype not in ('single','multi','true_false','short') or tm is null or length(trim(coalesce(s->>'title','')))=0 then raise exception 'Invalid quiz %',i+1; end if;
   pts:=coalesce((ky->>'max_points')::integer,1000); if pts not between 1 and 100000 then raise exception 'Invalid points'; end if;
   if subtype='short' then
    if n<>0 or jsonb_typeof(ky->'accepted_answers') is distinct from 'array' then raise exception 'Short answer needs accepted answers'; end if;
    if jsonb_array_length(ky->'accepted_answers') not between 1 and 20 then raise exception 'Invalid accepted answers'; end if;
    for a in select value from jsonb_array_elements(ky->'accepted_answers') loop if jsonb_typeof(a)<>'string' or length(trim(a#>>'{}')) not between 1 and 500 then raise exception 'Invalid accepted answer'; end if; end loop;
   else
    if n<2 or (subtype='true_false' and (n<>2 or opts<> '["Benar","Salah"]'::jsonb)) or jsonb_typeof(ky->'option_positions') is distinct from 'array' then raise exception 'Quiz needs options and correct answer'; end if;
    if jsonb_array_length(ky->'option_positions') not between 1 and n or (subtype<>'multi' and jsonb_array_length(ky->'option_positions')<>1) then raise exception 'Invalid number of correct answers'; end if;
    for a in select value from jsonb_array_elements(ky->'option_positions') loop if jsonb_typeof(a)<>'number' or (a#>>'{}') !~ '^[0-9]+$' or (a#>>'{}')::integer>=n then raise exception 'Invalid correct option'; end if; end loop;
    if (select count(distinct value) from jsonb_array_elements(ky->'option_positions'))<>jsonb_array_length(ky->'option_positions') then raise exception 'Duplicate correct options'; end if;
   end if;
  elsif typ='poll' then
   subtype:=cfg->>'poll_type';
   if subtype is null or subtype not in ('single','multi','dropdown','free','wordcloud','rating','yes_no') or length(trim(coalesce(s->>'title','')))=0 then raise exception 'Invalid poll %',i+1; end if;
   if (subtype in ('single','multi','dropdown','yes_no') and n<2) or (subtype='yes_no' and opts<>'["Ya","Tidak"]'::jsonb) or (subtype in ('free','wordcloud','rating') and n<>0) then raise exception 'Invalid poll choices'; end if;
  elsif n<>0 then raise exception 'Non-interactive slide cannot have options'; end if;
  if (select count(distinct lower(trim(value#>>'{}'))) from jsonb_array_elements(opts))<>n then raise exception 'Duplicate choices'; end if;
  insert into public.ips_slides(owner_id,version_id,position,slide_type,title,content,media_id,source_media_id,timer_seconds) values(u,vid,i,typ,coalesce(s->>'title',''),cfg,m,src,tm) returning id into sid;
  j:=0; keys:='[]'::jsonb;
  for a in select value from jsonb_array_elements(opts) loop
   if jsonb_typeof(a)<>'string' or length(trim(a#>>'{}')) not between 1 and 500 then raise exception 'Invalid option'; end if;
   insert into public.ips_slide_options(owner_id,slide_id,position,label) values(u,sid,j,trim(a#>>'{}')) returning id into optid;
   if typ='quiz' and (ky->'option_positions') @> jsonb_build_array(j) then keys:=keys||jsonb_build_array(optid); end if;
   j:=j+1;
  end loop;
  if typ='quiz' then
   insert into public.ips_quiz_keys(owner_id,slide_id,answer_key,explanation,max_points) values(u,sid,case when subtype='short' then jsonb_build_object('accepted_answers',ky->'accepted_answers') else jsonb_build_object('option_ids',keys) end,left(coalesce(ky->>'explanation',''),5000),pts);
  end if;
  i:=i+1;
 end loop;
 return jsonb_build_object('presentation_id',pid,'version_id',vid,'version_no',vn);
end $$;
revoke all on function public.ips_save_presentation(uuid,uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.ips_save_presentation(uuid,uuid,text,text,jsonb) to authenticated;
commit;
