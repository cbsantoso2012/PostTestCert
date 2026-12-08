-- V1 live activities, scoring and reporting. Only IPS objects are changed.
begin;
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
commit;
