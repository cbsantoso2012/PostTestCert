-- Interactive Studio V1 / Package 1. Run as project administrator in SQL Editor.
-- Additive migration. No old application tables, policies or functions are altered.
-- Participant write RPCs, session transitions and quiz scoring are intentionally deferred.
begin;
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
commit;
