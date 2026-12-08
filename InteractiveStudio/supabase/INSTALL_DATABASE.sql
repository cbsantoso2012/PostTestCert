-- Interactive Studio V1.0 FULL RELEASE. Jalankan seluruh file sekali di SQL Editor.
-- Transaksi tunggal: jika gagal, perubahan IPS dibatalkan. Tidak menyentuh tabel lama.
begin;

-- 01_foundation.sql
-- Interactive Studio V1 / Package 1. Run as project administrator in SQL Editor.
-- Additive migration. No old application tables, policies or functions are altered.
-- Participant write RPCs, session transitions and quiz scoring are intentionally deferred.

create table if not exists public.ips_presenters (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
create table if not exists public.ips_presentations (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid() references auth.users(id),
  title text not null check (length(trim(title)) between 1 and 250), description text not null default '',
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(), unique(id,owner_id)
);
create table if not exists public.ips_presentation_versions (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid(), presentation_id uuid not null,
  version_no integer not null check(version_no > 0), state text not null default 'draft' check(state in ('draft','published','archived')),
  created_at timestamptz not null default now(), unique(id,owner_id), unique(id,presentation_id,owner_id), unique(presentation_id,version_no),
  foreign key(presentation_id,owner_id) references public.ips_presentations(id,owner_id)
);
create table if not exists public.ips_media (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid() references auth.users(id),
  storage_path text not null unique, file_name text not null, mime_type text not null, bytes bigint check(bytes >= 0),
  created_at timestamptz not null default now(), unique(id,owner_id), check(split_part(storage_path,'/',1)=owner_id::text)
);
create table if not exists public.ips_slides (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid(), version_id uuid not null,
  position integer not null check(position >= 0), slide_type text not null check(slide_type in ('content','quiz','poll','leaderboard')),
  title text not null default '', content jsonb not null default '{}'::jsonb, media_id uuid, timer_seconds integer check(timer_seconds between 1 and 3600),
  created_at timestamptz not null default now(), unique(id,owner_id), unique(id,version_id,owner_id), unique(version_id,position),
  foreign key(version_id,owner_id) references public.ips_presentation_versions(id,owner_id),
  foreign key(media_id,owner_id) references public.ips_media(id,owner_id)
);
create table if not exists public.ips_slide_options (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid(), slide_id uuid not null,
  position integer not null check(position >= 0), label text not null, unique(id,owner_id), unique(slide_id,position),
  foreign key(slide_id,owner_id) references public.ips_slides(id,owner_id)
);
-- Keys kept separate from participant-visible content. No participant grants in P1.
create table if not exists public.ips_quiz_keys (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid(), slide_id uuid not null unique,
  answer_key jsonb not null, explanation text not null default '', max_points integer not null default 1000 check(max_points > 0),
  foreign key(slide_id,owner_id) references public.ips_slides(id,owner_id)
);
create table if not exists public.ips_sessions (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid(), presentation_id uuid not null, version_id uuid not null,
  class_name text not null check(length(trim(class_name)) between 1 and 200), session_name text not null default '', academic_year text, semester text check(semester in ('ganjil','genap')),
  meeting_no integer check(meeting_no > 0), pin text not null check(pin ~ '^[0-9]{6}$'), status text not null default 'draft' check(status in ('draft','lobby','live','paused','closed')),
  created_at timestamptz not null default now(), started_at timestamptz, closed_at timestamptz,
  unique(id,owner_id), unique(id,version_id,owner_id),
  foreign key(version_id,presentation_id,owner_id) references public.ips_presentation_versions(id,presentation_id,owner_id)
);
create unique index if not exists ips_active_pin_uq on public.ips_sessions(pin) where status in ('lobby','live','paused');
create table if not exists public.ips_session_participants (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null, session_id uuid not null,
  nim text not null check(length(nim) between 1 and 40 and nim=upper(trim(nim))), full_name text not null check(length(trim(full_name)) between 1 and 180),
  joined_at timestamptz not null default now(), unique(session_id,nim), unique(id,session_id,owner_id),
  foreign key(session_id,owner_id) references public.ips_sessions(id,owner_id)
);
create table if not exists public.ips_session_state (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null, session_id uuid not null unique, version_id uuid not null, active_slide_id uuid,
  phase text not null default 'waiting' check(phase in ('waiting','presenting','answering','results','leaderboard','closed')),
  opened_at timestamptz, deadline_at timestamptz, revision bigint not null default 0, updated_at timestamptz not null default now(),
  foreign key(session_id,version_id,owner_id) references public.ips_sessions(id,version_id,owner_id),
  foreign key(active_slide_id,version_id,owner_id) references public.ips_slides(id,version_id,owner_id),
  check(deadline_at is null or (opened_at is not null and deadline_at >= opened_at))
);
create table if not exists public.ips_quiz_answers (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null, session_id uuid not null, version_id uuid not null, participant_id uuid not null, slide_id uuid not null,
  response jsonb not null, is_correct boolean not null, academic_points numeric(10,2) not null check(academic_points >= 0), game_points integer not null check(game_points >= 0),
  elapsed_ms integer not null check(elapsed_ms >= 0), submitted_at timestamptz not null default now(), unique(session_id,participant_id,slide_id),
  foreign key(session_id,version_id,owner_id) references public.ips_sessions(id,version_id,owner_id),
  foreign key(participant_id,session_id,owner_id) references public.ips_session_participants(id,session_id,owner_id),
  foreign key(slide_id,version_id,owner_id) references public.ips_slides(id,version_id,owner_id)
);
create table if not exists public.ips_poll_responses (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null, session_id uuid not null, version_id uuid not null, participant_id uuid not null, slide_id uuid not null,
  response jsonb not null, moderation_status text not null default 'pending' check(moderation_status in ('pending','approved','rejected')),
  submitted_at timestamptz not null default now(), unique(session_id,participant_id,slide_id),
  foreign key(session_id,version_id,owner_id) references public.ips_sessions(id,version_id,owner_id),
  foreign key(participant_id,session_id,owner_id) references public.ips_session_participants(id,session_id,owner_id),
  foreign key(slide_id,version_id,owner_id) references public.ips_slides(id,version_id,owner_id)
);
create table if not exists public.ips_question_bank (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid() references auth.users(id),
  title text not null, question_type text not null, payload jsonb not null default '{}'::jsonb, created_at timestamptz not null default now()
);
create table if not exists public.ips_themes (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid() references auth.users(id),
  name text not null, settings jsonb not null default '{}'::jsonb, unique(owner_id,name)
);
create table if not exists public.ips_settings (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid() references auth.users(id),
  settings jsonb not null default '{}'::jsonb, unique(owner_id)
);
create table if not exists public.ips_activity_logs (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null references auth.users(id),
  event_type text not null, details jsonb not null default '{}'::jsonb, created_at timestamptz not null default now()
);
-- Allowlist: only SQL administrators can add/remove presenters; no client writes.
alter table public.ips_presenters enable row level security;
revoke all on public.ips_presenters from public, anon, authenticated;
grant select on public.ips_presenters to authenticated;
drop policy if exists ips_presenters_self_read on public.ips_presenters;
create policy ips_presenters_self_read on public.ips_presenters for select to authenticated using(user_id = (select auth.uid()));
-- Fail closed: no anonymous access and no direct client writes on all domain tables in P1.
-- P2+ will add explicitly scoped write APIs, version immutability, participant token validation and scoring.
do $$ declare t text; begin
  foreach t in array array['ips_presentations','ips_presentation_versions','ips_media','ips_slides','ips_slide_options','ips_quiz_keys','ips_sessions','ips_session_participants','ips_session_state','ips_quiz_answers','ips_poll_responses','ips_question_bank','ips_themes','ips_settings','ips_activity_logs'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('drop policy if exists ips_owner_read on public.%I', t);
    execute format('create policy ips_owner_read on public.%I for select to authenticated using(owner_id = (select auth.uid()) and exists(select 1 from public.ips_presenters p where p.user_id = (select auth.uid())))', t);
    execute format('create index if not exists %I on public.%I(owner_id)', t||'_owner_idx',t);
  end loop;
end $$;
-- Useful history indexes. The uniqueness constraints cover repeated responses within a session.
create index if not exists ips_sessions_owner_history_idx on public.ips_sessions(owner_id,created_at desc);
create index if not exists ips_session_participants_nim_idx on public.ips_session_participants(owner_id,nim);
create index if not exists ips_quiz_answers_session_slide_idx on public.ips_quiz_answers(session_id,slide_id);
create index if not exists ips_poll_responses_session_slide_idx on public.ips_poll_responses(session_id,slide_id);


-- 04_presentation_builder.sql
-- IPS P2 only. Run once after P1; additive and safe to repeat. No changes to old app.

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


-- 06_session_management.sql
-- P3 additive migration. Apply after 01 and 04. No existing PostTestCert objects changed.

create table if not exists public.ips_participant_tokens (
 participant_id uuid primary key, session_id uuid not null, owner_id uuid not null,
 token_hash bytea not null check(octet_length(token_hash)=32), created_at timestamptz not null default now(),
 foreign key(participant_id,session_id,owner_id) references public.ips_session_participants(id,session_id,owner_id) on delete cascade,
 unique(session_id,token_hash)
);
alter table public.ips_participant_tokens enable row level security;
revoke all on public.ips_participant_tokens from public, anon, authenticated;
-- Private token helper; future answer RPCs must use this instead of trusting NIM/client IDs.
create or replace function public.ips_token_participant(p_session uuid,p_token text) returns uuid
language sql stable security definer set search_path=pg_catalog,public as $$
 select participant_id from public.ips_participant_tokens where session_id=p_session
 and p_token ~ '^[0-9a-f]{64}$' and token_hash=sha256(convert_to(p_token,'UTF8'));
$$;
revoke all on function public.ips_token_participant(uuid,text) from public,anon,authenticated;

create or replace function public.ips_create_session(p_presentation uuid,p_version uuid,p_class text,p_name text,p_year text,p_semester text,p_meeting integer) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare u uuid:=auth.uid(); sid uuid; code text; n integer;
begin
 if u is null or not exists(select 1 from public.ips_presenters where user_id=u) then raise exception 'Presenter tidak diizinkan'; end if;
 if not exists(select 1 from public.ips_presentation_versions where id=p_version and presentation_id=p_presentation and owner_id=u) or not exists(select 1 from public.ips_slides where version_id=p_version and owner_id=u) then raise exception 'Versi presentasi tidak tersedia atau belum memiliki slide'; end if;
 if length(trim(coalesce(p_class,''))) not between 1 and 200 or length(coalesce(p_name,''))>250 or (p_year is not null and p_year !~ '^[0-9]{4}/[0-9]{4}$') or (p_semester is not null and p_semester not in ('ganjil','genap')) or (p_meeting is not null and p_meeting not between 1 and 999) then raise exception 'Metadata sesi tidak valid'; end if;
 -- Serialize PIN creation within IPS, without touching any legacy table.
 perform pg_advisory_xact_lock(73928461);
 for n in 1..40 loop
  code:=lpad((floor(random()*1000000)::integer)::text,6,'0');
  -- Prefer a PIN never used before. The existing partial unique index prevents active collisions.
  if exists(select 1 from public.ips_sessions where pin=code) then continue; end if;
  begin
   insert into public.ips_sessions(owner_id,presentation_id,version_id,class_name,session_name,academic_year,semester,meeting_no,pin,status)
   values(u,p_presentation,p_version,trim(p_class),trim(coalesce(p_name,'')),p_year,p_semester,p_meeting,code,'lobby') returning id into sid;
   exit;
  exception when unique_violation then sid:=null; end;
 end loop;
 if sid is null then raise exception 'PIN belum tersedia, coba kembali'; end if;
 insert into public.ips_session_state(owner_id,session_id,version_id,phase) values(u,sid,p_version,'waiting');
 return jsonb_build_object('session_id',sid,'pin',code);
end $$;

create or replace function public.ips_session_control(p_session uuid,p_action text,p_revision bigint,p_position integer default null) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare u uuid:=auth.uid(); s public.ips_sessions%rowtype; st public.ips_session_state%rowtype; target uuid; pos integer; newstatus text; newphase text;
begin
 if u is null or not exists(select 1 from public.ips_presenters where user_id=u) then raise exception 'Presenter tidak diizinkan'; end if;
 select * into s from public.ips_sessions where id=p_session and owner_id=u for update;
 if not found then raise exception 'Sesi tidak ditemukan'; end if;
 select * into st from public.ips_session_state where session_id=p_session for update;
 if not found or p_revision is distinct from st.revision then raise exception 'Status berubah. Muat ulang sebelum melanjutkan'; end if;
 if s.status='closed' then raise exception 'Sesi sudah ditutup'; end if;
 target:=st.active_slide_id; newstatus:=s.status; newphase:=st.phase;
 if p_action='start' and s.status='lobby' then
  select id into target from public.ips_slides where version_id=s.version_id order by position limit 1;
  if target is null then raise exception 'Tidak ada slide'; end if;
  newstatus:='live'; newphase:='presenting';
 elsif p_action='pause' and s.status='live' and st.phase='presenting' then newstatus:='paused';
 elsif p_action='resume' and s.status='paused' then newstatus:='live';
 elsif p_action in ('next','prev','goto') and s.status='live' and st.phase='presenting' then
  select position into pos from public.ips_slides where id=st.active_slide_id;
  if p_action='next' then pos:=pos+1; elsif p_action='prev' then pos:=pos-1; else pos:=p_position; end if;
  select id into target from public.ips_slides where version_id=s.version_id and position=pos;
  if target is null then raise exception 'Slide di luar rentang'; end if;
 elsif p_action='close' then newstatus:='closed'; newphase:='closed';
 else raise exception 'Perintah tidak berlaku pada status ini'; end if;
 update public.ips_sessions set status=newstatus,started_at=case when p_action='start' then now() else started_at end,closed_at=case when newstatus='closed' then now() else closed_at end where id=s.id;
 update public.ips_session_state set active_slide_id=target,phase=newphase,opened_at=null,deadline_at=null,revision=revision+1,updated_at=now() where session_id=s.id returning * into st;
 return jsonb_build_object('revision',st.revision,'status',newstatus);
end $$;

-- PIN lookup exposes only minimal lobby metadata, never names, NIMs, tokens or keys.
create or replace function public.ips_lookup_session(p_pin text,p_session uuid default null) returns jsonb
language sql stable security definer set search_path=pg_catalog,public as $$
 select jsonb_build_object('session_id',s.id,'class_name',s.class_name,'session_name',s.session_name,'title',p.title,'status',s.status)
 from public.ips_sessions s join public.ips_presentations p on p.id=s.presentation_id
 where p_pin ~ '^[0-9]{6}$' and s.pin=p_pin and (p_session is null or s.id=p_session) and s.status in ('lobby','live','paused');
$$;

create or replace function public.ips_join_session(p_session uuid,p_pin text,p_nim text,p_name text,p_token text) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare s public.ips_sessions%rowtype; pt public.ips_session_participants%rowtype; nm text:=upper(trim(coalesce(p_nim,''))); fn text:=trim(coalesce(p_name,'')); existing uuid;
begin
 if p_token is null or p_token !~ '^[0-9a-f]{64}$' or p_pin is null or p_pin !~ '^[0-9]{6}$' or length(nm) not between 1 and 40 or length(fn) not between 1 and 180 or nm ~ '[[:cntrl:]]' or fn ~ '[[:cntrl:]]' then raise exception 'NIM, nama, PIN atau token tidak valid'; end if;
 select * into s from public.ips_sessions where id=p_session and pin=p_pin for update;
 if not found or s.status not in ('lobby','live','paused') then raise exception 'Sesi tidak tersedia'; end if;
 existing:=public.ips_token_participant(s.id,p_token);
 if existing is not null then
  select * into pt from public.ips_session_participants where id=existing;
  if pt.nim<>nm then raise exception 'Perangkat ini sudah terdaftar dengan NIM lain pada sesi ini'; end if;
  return jsonb_build_object('participant_id',pt.id,'full_name',pt.full_name);
 end if;
 if s.status='paused' then raise exception 'Sesi dijeda; tunggu presenter melanjutkan'; end if;
 if exists(select 1 from public.ips_session_participants where session_id=s.id and nim=nm) then raise exception 'NIM sudah terdaftar. Gunakan browser/perangkat sebelumnya'; end if;
 if (select count(*) from public.ips_session_participants where session_id=s.id)>=500 then raise exception 'Batas 500 peserta sesi tercapai'; end if;
 insert into public.ips_session_participants(owner_id,session_id,nim,full_name) values(s.owner_id,s.id,nm,fn) returning * into pt;
 insert into public.ips_participant_tokens(participant_id,session_id,owner_id,token_hash) values(pt.id,s.id,s.owner_id,sha256(convert_to(p_token,'UTF8')));
 return jsonb_build_object('participant_id',pt.id,'full_name',pt.full_name);
end $$;

create or replace function public.ips_participant_state(p_session uuid,p_token text) returns jsonb
language sql stable security definer set search_path=pg_catalog,public as $$
 select jsonb_build_object('session_id',s.id,'status',s.status,'class_name',s.class_name,'session_name',s.session_name,'title',p.title,'full_name',pt.full_name,'nim',pt.nim,
 'revision',st.revision,'phase',st.phase,'slide_type',sl.slide_type,'slide_title',sl.title,'position',sl.position,
 'slide_count',(select count(*) from public.ips_slides where version_id=s.version_id))
 from public.ips_session_participants pt join public.ips_sessions s on s.id=pt.session_id join public.ips_session_state st on st.session_id=s.id
 join public.ips_presentations p on p.id=s.presentation_id left join public.ips_slides sl on sl.id=st.active_slide_id
 where pt.id=public.ips_token_participant(p_session,p_token) and pt.session_id=p_session;
$$;
revoke all on function public.ips_create_session(uuid,uuid,text,text,text,text,integer),public.ips_session_control(uuid,text,bigint,integer),public.ips_lookup_session(text,uuid),public.ips_join_session(uuid,text,text,text,text),public.ips_participant_state(uuid,text) from public,anon,authenticated;
grant execute on function public.ips_create_session(uuid,uuid,text,text,text,text,integer),public.ips_session_control(uuid,text,bigint,integer) to authenticated;
grant execute on function public.ips_lookup_session(text,uuid),public.ips_join_session(uuid,text,text,text,text),public.ips_participant_state(uuid,text) to anon,authenticated;
-- Presenter/display receive owner-filtered events. Participants have NO table read permissions.
do $$ declare t text; begin
 if exists(select 1 from pg_publication where pubname='supabase_realtime' and not puballtables) then
  foreach t in array array['ips_sessions','ips_session_state','ips_session_participants'] loop
   if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=t) then
    execute format('alter publication supabase_realtime add table public.%I',t);
   end if;
  end loop;
 end if;
end $$;


-- 08_live_release.sql
-- V1 live activities, scoring and reporting. Only IPS objects are changed.

create table if not exists public.ips_activity_rounds (
 session_id uuid not null, version_id uuid not null, owner_id uuid not null, slide_id uuid not null,
 opened_at timestamptz not null, deadline_at timestamptz, closed_at timestamptz,
 primary key(session_id,slide_id),
 foreign key(session_id,version_id,owner_id) references public.ips_sessions(id,version_id,owner_id),
 foreign key(slide_id,version_id,owner_id) references public.ips_slides(id,version_id,owner_id),
 check(deadline_at is null or deadline_at>=opened_at)
);
alter table public.ips_activity_rounds enable row level security;
revoke all on public.ips_activity_rounds from public,anon,authenticated;
grant select on public.ips_activity_rounds to authenticated;
drop policy if exists ips_owner_read on public.ips_activity_rounds;
create policy ips_owner_read on public.ips_activity_rounds for select to authenticated using(owner_id=(select auth.uid()) and exists(select 1 from public.ips_presenters where user_id=(select auth.uid())));

create or replace function public.ips_session_control(p_session uuid,p_action text,p_revision bigint,p_position integer default null) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare u uuid:=auth.uid(); s public.ips_sessions%rowtype; st public.ips_session_state%rowtype; sl public.ips_slides%rowtype; rr public.ips_activity_rounds%rowtype; target uuid; pos integer; ns text; ph text; op timestamptz; dl timestamptz; t timestamptz;
begin
 if u is null or not exists(select 1 from public.ips_presenters where user_id=u) then raise exception 'Presenter tidak diizinkan'; end if;
 select * into s from public.ips_sessions where id=p_session and owner_id=u for update;
 if not found then raise exception 'Sesi tidak ditemukan'; end if;
 select * into st from public.ips_session_state where session_id=s.id for update;
 if not found or p_revision is distinct from st.revision then raise exception 'Status berubah. Muat ulang'; end if;
 if s.status='closed' then raise exception 'Sesi sudah ditutup'; end if;
 t:=clock_timestamp(); target:=st.active_slide_id; ns:=s.status; ph:=st.phase; op:=st.opened_at; dl:=st.deadline_at;
 if p_action='start' and s.status='lobby' then
  select id into target from public.ips_slides where version_id=s.version_id order by position limit 1;
  if target is null then raise exception 'Tidak ada slide'; end if; ns:='live'; ph:='presenting';
 elsif p_action='pause' and s.status='live' and st.phase<>'answering' then ns:='paused';
 elsif p_action='resume' and s.status='paused' then ns:='live';
 elsif p_action in ('next','prev','goto') and s.status='live' and st.phase<>'answering' then
  select position into pos from public.ips_slides where id=st.active_slide_id;
  if p_action='next' then pos:=pos+1; elsif p_action='prev' then pos:=pos-1; else pos:=p_position; end if;
  select id into target from public.ips_slides where version_id=s.version_id and position=pos;
  if target is null then raise exception 'Slide di luar rentang'; end if;
 elsif p_action='open' and s.status='live' and st.phase='presenting' then
  select * into sl from public.ips_slides where id=target and version_id=s.version_id;
  if not found or sl.slide_type not in ('quiz','poll') then raise exception 'Bukan aktivitas'; end if;
  if exists(select 1 from public.ips_activity_rounds where session_id=s.id and slide_id=target) then raise exception 'Aktivitas sudah pernah dibuka. Gunakan sesi baru untuk mengulang'; end if;
  op:=t+interval '3 seconds'; dl:=case when sl.timer_seconds is not null then op+make_interval(secs=>sl.timer_seconds) else null end; ph:='answering';
  insert into public.ips_activity_rounds(session_id,version_id,owner_id,slide_id,opened_at,deadline_at) values(s.id,s.version_id,u,target,op,dl);
 elsif p_action='results' and s.status='live' and st.phase='answering' then
  update public.ips_activity_rounds set closed_at=t where session_id=s.id and slide_id=target and closed_at is null; ph:='results';
 elsif p_action='leaderboard' and s.status='live' and st.phase='results' then
  select * into sl from public.ips_slides where id=target; if sl.slide_type<>'quiz' then raise exception 'Leaderboard hanya untuk kuis'; end if; ph:='leaderboard';
 elsif p_action='back_results' and s.status='live' and st.phase='leaderboard' then
  select * into sl from public.ips_slides where id=target; if sl.slide_type<>'quiz' then raise exception 'Bukan slide kuis'; end if; ph:='results';
 elsif p_action='close' then
  update public.ips_activity_rounds set closed_at=t where session_id=s.id and closed_at is null; ns:='closed'; ph:='closed';
 else raise exception 'Perintah tidak berlaku pada status ini'; end if;
 if p_action in ('start','next','prev','goto') then
  select * into sl from public.ips_slides where id=target; select * into rr from public.ips_activity_rounds where session_id=s.id and slide_id=target;
  if found then ph:='results'; op:=rr.opened_at; dl:=rr.deadline_at;
  else ph:=case when sl.slide_type='leaderboard' then 'leaderboard' else 'presenting' end; op:=null; dl:=null; end if;
 end if;
 update public.ips_sessions set status=ns,started_at=case when p_action='start' then t else started_at end,closed_at=case when ns='closed' then t else closed_at end where id=s.id;
 update public.ips_session_state set active_slide_id=target,phase=ph,opened_at=op,deadline_at=dl,revision=revision+1,updated_at=t where session_id=s.id returning * into st;
 return jsonb_build_object('revision',st.revision,'status',ns);
end $$;

-- All participant writes validate token, active slide, deadline, choices, ownership and one submission.
create or replace function public.ips_submit_response(p_session uuid,p_token text,p_slide uuid,p_response jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare pid uuid; s public.ips_sessions%rowtype; st public.ips_session_state%rowtype; sl public.ips_slides%rowtype; ky public.ips_quiz_keys%rowtype; typ text; n int; txt text; opts jsonb; correct boolean:=false; elapsed int; gp int:=0; t timestamptz; rating int;
begin
 pid:=public.ips_token_participant(p_session,p_token); if pid is null then raise exception 'Token peserta tidak valid'; end if;
 select * into s from public.ips_sessions where id=p_session for share;
 select * into st from public.ips_session_state where session_id=p_session for share;
 select * into sl from public.ips_slides where id=p_slide and version_id=s.version_id;
 if not found or sl.slide_type not in ('quiz','poll') then raise exception 'Aktivitas tidak valid'; end if;
 if exists(select 1 from public.ips_quiz_answers where session_id=s.id and participant_id=pid and slide_id=sl.id) or exists(select 1 from public.ips_poll_responses where session_id=s.id and participant_id=pid and slide_id=sl.id) then return jsonb_build_object('accepted',true,'duplicate',true); end if;
 t:=clock_timestamp(); if s.status<>'live' or st.phase<>'answering' or st.active_slide_id is distinct from sl.id or st.opened_at is null or t<st.opened_at or (st.deadline_at is not null and t>=st.deadline_at) then raise exception 'Aktivitas belum dibuka atau waktu sudah habis'; end if;
 if p_response is null or octet_length(p_response::text)>12000 or jsonb_typeof(p_response)<>'object' then raise exception 'Jawaban tidak valid'; end if;
 typ:=case when sl.slide_type='quiz' then sl.content->>'quiz_type' else sl.content->>'poll_type' end;
 if typ in ('single','multi','true_false','dropdown','yes_no') then
  opts:=p_response->'option_ids';
  if jsonb_typeof(opts) is distinct from 'array' then raise exception 'Pilih jawaban'; end if;
  n:=jsonb_array_length(opts);
  if n not between 1 and 20 or (typ<>'multi' and n<>1) or (select count(distinct value) from jsonb_array_elements(opts))<>n or exists(select 1 from jsonb_array_elements_text(opts) x(v) where not exists(select 1 from public.ips_slide_options o where o.slide_id=sl.id and o.id::text=x.v)) then raise exception 'Pilihan tidak valid'; end if;
  p_response:=jsonb_build_object('option_ids',opts);
 elsif typ in ('short','free','wordcloud') then
  if jsonb_typeof(p_response->'text') is distinct from 'string' then raise exception 'Isi jawaban'; end if;
  txt:=trim(p_response->>'text'); if length(txt) not between 1 and (case when typ='wordcloud' then 80 else 500 end) then raise exception 'Panjang jawaban tidak valid'; end if;
  p_response:=jsonb_build_object('text',txt);
 elsif typ='rating' then
  if jsonb_typeof(p_response->'rating') is distinct from 'number' or (p_response->>'rating') !~ '^[0-9]+$' then raise exception 'Rating tidak valid'; end if;
  rating:=(p_response->>'rating')::int; if rating not between 1 and (case when sl.content->>'rating_max'='10' then 10 else 5 end) then raise exception 'Rating di luar skala'; end if;
  p_response:=jsonb_build_object('rating',rating);
 else raise exception 'Jenis aktivitas tidak didukung'; end if;
 if sl.slide_type='poll' then
  insert into public.ips_poll_responses(owner_id,session_id,version_id,participant_id,slide_id,response,moderation_status) values(s.owner_id,s.id,s.version_id,pid,sl.id,p_response,case when typ in ('free','wordcloud') then 'pending' else 'approved' end) on conflict(session_id,participant_id,slide_id) do nothing;
 else
  select * into strict ky from public.ips_quiz_keys where slide_id=sl.id;
  if typ='short' then correct:=exists(select 1 from jsonb_array_elements_text(ky.answer_key->'accepted_answers') a(v) where lower(trim(a.v))=lower(txt));
  else correct:=coalesce(opts @> (ky.answer_key->'option_ids') and (ky.answer_key->'option_ids') @> opts,false); end if;
  elapsed:=greatest(0,least(2147483647, floor(extract(epoch from (t-st.opened_at))*1000)))::int;
  if correct then gp:=ky.max_points; if sl.content->>'speed_bonus'='true' then gp:=gp+floor(ky.max_points*0.5*greatest(0,1-elapsed::numeric/(greatest(1,sl.timer_seconds)*1000)))::int; end if; end if;
  insert into public.ips_quiz_answers(owner_id,session_id,version_id,participant_id,slide_id,response,is_correct,academic_points,game_points,elapsed_ms) values(s.owner_id,s.id,s.version_id,pid,sl.id,p_response,correct,case when correct then ky.max_points else 0 end,gp,elapsed) on conflict(session_id,participant_id,slide_id) do nothing;
 end if;
 return jsonb_build_object('accepted',true);
end $$;

-- Private aggregate ranks only include closed rounds. Stable tie-break by correct count then elapsed time.
create or replace function public.ips_rank_rows(p_session uuid) returns table(participant_id uuid,full_name text,nim text,game_points bigint,academic_points numeric,correct_count bigint,rank bigint)
language sql stable security definer set search_path=pg_catalog,public as $$
 with a as (select p.id,p.full_name,p.nim,coalesce(sum(q.game_points),0)::bigint gp,coalesce(sum(q.academic_points),0) ap,count(q.id) filter(where q.is_correct) cc,coalesce(sum(q.elapsed_ms),0) elapsed from public.ips_session_participants p left join public.ips_quiz_answers q on q.participant_id=p.id and q.session_id=p.session_id and exists(select 1 from public.ips_activity_rounds r where r.session_id=q.session_id and r.slide_id=q.slide_id and r.closed_at is not null) where p.session_id=p_session and exists(select 1 from public.ips_activity_rounds ar join public.ips_slides sl on sl.id=ar.slide_id where ar.session_id=p_session and ar.closed_at is not null and sl.slide_type='quiz') group by p.id,p.full_name,p.nim)
 select id,full_name,nim,gp,ap,cc,dense_rank() over(order by gp desc,cc desc,elapsed asc) from a;
$$;
revoke all on function public.ips_rank_rows(uuid) from public,anon,authenticated;

create or replace function public.ips_participant_state(p_session uuid,p_token text) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare pid uuid; s public.ips_sessions%rowtype; st public.ips_session_state%rowtype; sl public.ips_slides%rowtype; pt public.ips_session_participants%rowtype; a public.ips_quiz_answers%rowtype; poll public.ips_poll_responses%rowtype; ky public.ips_quiz_keys%rowtype; answer jsonb; feedback jsonb; personal jsonb; choices jsonb; streak int:=0; answer_ok boolean;
begin
 pid:=public.ips_token_participant(p_session,p_token); if pid is null then return null; end if;
 select * into s from public.ips_sessions where id=p_session; select * into pt from public.ips_session_participants where id=pid; select * into st from public.ips_session_state where session_id=s.id; select * into sl from public.ips_slides where id=st.active_slide_id;
 if sl.slide_type in ('quiz','poll') then
  select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',label) order by case when sl.content->>'shuffle_options'='true' then md5(pid::text||id::text) else lpad(position::text,5,'0') end),'[]') into choices from public.ips_slide_options where slide_id=sl.id;
  if sl.slide_type='quiz' then
   select * into a from public.ips_quiz_answers where session_id=s.id and participant_id=pid and slide_id=sl.id; answer:=a.response;
   if st.phase in ('results','closed') then select * into ky from public.ips_quiz_keys where slide_id=sl.id; feedback:=jsonb_build_object('correct',a.is_correct,'game_points',coalesce(a.game_points,0),'academic_points',coalesce(a.academic_points,0),'explanation',ky.explanation,'key',ky.answer_key); end if;
  else select * into poll from public.ips_poll_responses where session_id=s.id and participant_id=pid and slide_id=sl.id; answer:=poll.response; end if;
 end if;
 if st.phase in ('results','leaderboard','closed') then
  for answer_ok in select coalesce(q.is_correct,false) from public.ips_activity_rounds ar join public.ips_slides l on l.id=ar.slide_id left join public.ips_quiz_answers q on q.session_id=ar.session_id and q.slide_id=ar.slide_id and q.participant_id=pid where ar.session_id=s.id and ar.closed_at is not null and l.slide_type='quiz' order by ar.opened_at desc loop if not answer_ok then exit; end if; streak:=streak+1; end loop;
  select jsonb_build_object('rank',r.rank,'game_points',r.game_points,'academic_points',r.academic_points,'streak',streak) into personal from public.ips_rank_rows(s.id) r where r.participant_id=pid; end if;
 return jsonb_build_object('session_id',s.id,'status',s.status,'class_name',s.class_name,'session_name',s.session_name,'title',(select title from public.ips_presentations where id=s.presentation_id),'full_name',pt.full_name,'nim',pt.nim,'revision',st.revision,'phase',st.phase,'slide_id',sl.id,'slide_type',sl.slide_type,'slide_title',sl.title,'position',sl.position,'slide_count',(select count(*) from public.ips_slides where version_id=s.version_id),'content',sl.content,'options',choices,'opened_at',st.opened_at,'deadline_at',st.deadline_at,'server_now',statement_timestamp(),'answer',answer,'feedback',feedback,'personal',personal);
end $$;

-- Owner-only aggregates for presenter/projector; free text is shown only when approved.
create or replace function public.ips_live_summary(p_session uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare u uuid:=auth.uid(); s public.ips_sessions%rowtype; st public.ips_session_state%rowtype; sl public.ips_slides%rowtype; n int:=0; rows jsonb:='[]'; pending jsonb:='[]'; ranks jsonb:='[]'; ky jsonb; explain text; vis boolean;
begin
 select * into s from public.ips_sessions where id=p_session and owner_id=u; if not found or not exists(select 1 from public.ips_presenters where user_id=u) then raise exception 'Presenter tidak diizinkan'; end if;
 select * into st from public.ips_session_state where session_id=s.id; select * into sl from public.ips_slides where id=st.active_slide_id;
 if sl.slide_type='poll' then
  select count(*) into n from public.ips_poll_responses where session_id=s.id and slide_id=sl.id;
  vis:=st.phase in ('results','closed') or (st.phase='answering' and coalesce(sl.content->>'show_results','live')='live');
  if vis then
   if sl.content->>'poll_type' in ('free','wordcloud') then
    select coalesce(jsonb_agg(to_jsonb(x)),'[]') into rows from (select lower(trim(response->>'text')) label,count(*) n from public.ips_poll_responses where session_id=s.id and slide_id=sl.id and moderation_status='approved' group by 1 order by 2 desc,1 limit 100) x;
   elsif sl.content->>'poll_type'='rating' then
    select coalesce(jsonb_agg(to_jsonb(x)),'[]') into rows from (select g::text label,count(r.id) n from generate_series(1,case when sl.content->>'rating_max'='10' then 10 else 5 end) g left join public.ips_poll_responses r on r.session_id=s.id and r.slide_id=sl.id and r.moderation_status='approved' and r.response->>'rating'=g::text group by g order by g) x;
   else select coalesce(jsonb_agg(to_jsonb(x)),'[]') into rows from (select o.label,count(r.id) n from public.ips_slide_options o left join public.ips_poll_responses r on r.session_id=s.id and r.slide_id=sl.id and r.moderation_status='approved' and (r.response->'option_ids') @> jsonb_build_array(o.id) where o.slide_id=sl.id group by o.id,o.label,o.position order by o.position) x; end if;
  end if;
  select coalesce(jsonb_agg(to_jsonb(x)),'[]') into pending from (select id,response->>'text' as text from public.ips_poll_responses where session_id=s.id and slide_id=sl.id and moderation_status='pending' order by submitted_at limit 500) x;
 elsif sl.slide_type='quiz' then
  select count(*) into n from public.ips_quiz_answers where session_id=s.id and slide_id=sl.id;
  if st.phase in ('results','closed') then
   select answer_key,explanation into ky,explain from public.ips_quiz_keys where slide_id=sl.id;
   if sl.content->>'quiz_type'='short' then select coalesce(jsonb_agg(to_jsonb(x)),'[]') into rows from (select case when is_correct then 'Benar' else 'Salah' end label,count(*) n,is_correct correct from public.ips_quiz_answers where session_id=s.id and slide_id=sl.id group by is_correct) x;
   else select coalesce(jsonb_agg(to_jsonb(x)),'[]') into rows from (select o.label,count(q.id) n,coalesce((ky->'option_ids') @> jsonb_build_array(o.id),false) correct from public.ips_slide_options o left join public.ips_quiz_answers q on q.session_id=s.id and q.slide_id=sl.id and (q.response->'option_ids') @> jsonb_build_array(o.id) where o.slide_id=sl.id group by o.id,o.label,o.position order by o.position) x; end if;
  end if;
 end if;
 if st.phase in ('results','leaderboard','closed') then select coalesce(jsonb_agg(to_jsonb(x)),'[]') into ranks from (select r.full_name,r.game_points,r.rank from public.ips_rank_rows(s.id) r order by r.rank,r.full_name,r.participant_id limit 20) x; end if;
 return jsonb_build_object('revision',st.revision,'submitted',n,'rows',rows,'pending',pending,'ranks',ranks,'explanation',explain,'server_now',statement_timestamp());
end $$;

create or replace function public.ips_moderate_poll(p_response uuid,p_approved boolean) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if not exists(select 1 from public.ips_presenters where user_id=auth.uid()) then raise exception 'Presenter tidak diizinkan'; end if;
 update public.ips_poll_responses set moderation_status=case when p_approved then 'approved' else 'rejected' end where id=p_response and owner_id=auth.uid(); if not found then raise exception 'Respons tidak ditemukan'; end if;
end $$;
-- Bank only allows presenter's own inserts/deletes, never participant access.
grant insert,delete on public.ips_question_bank to authenticated;
drop policy if exists ips_bank_insert on public.ips_question_bank;
create policy ips_bank_insert on public.ips_question_bank for insert to authenticated with check(owner_id=(select auth.uid()) and exists(select 1 from public.ips_presenters where user_id=(select auth.uid())));
drop policy if exists ips_bank_delete on public.ips_question_bank;
create policy ips_bank_delete on public.ips_question_bank for delete to authenticated using(owner_id=(select auth.uid()) and exists(select 1 from public.ips_presenters where user_id=(select auth.uid())));
revoke all on function public.ips_submit_response(uuid,text,uuid,jsonb),public.ips_participant_state(uuid,text),public.ips_live_summary(uuid),public.ips_moderate_poll(uuid,boolean),public.ips_session_control(uuid,text,bigint,integer) from public,anon,authenticated;
grant execute on function public.ips_submit_response(uuid,text,uuid,jsonb),public.ips_participant_state(uuid,text) to anon,authenticated;
grant execute on function public.ips_live_summary(uuid),public.ips_moderate_poll(uuid,boolean),public.ips_session_control(uuid,text,bigint,integer) to authenticated;
do $$ declare t text; begin if exists(select 1 from pg_publication where pubname='supabase_realtime' and not puballtables) then foreach t in array array['ips_quiz_answers','ips_poll_responses'] loop if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=t) then execute format('alter publication supabase_realtime add table public.%I',t); end if; end loop; end if; end $$;


-- Akun presenter existing dipertahankan; akun baru didaftarkan terpisah oleh admin.
commit;
