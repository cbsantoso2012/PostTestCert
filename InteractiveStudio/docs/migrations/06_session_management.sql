-- P3 additive migration. Apply after 01 and 04. No existing PostTestCert objects changed.
begin;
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
commit;
