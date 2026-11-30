-- Melo database setup: paste this whole file into Supabase → SQL Editor → New query, then Run.
-- Generated from supabase/migrations + supabase/seed.sql. Run it once on a fresh project.

-- ===== supabase/migrations/20261103000001_schema.sql =====
-- Melo schema. Postgres on Supabase. Every table has row level security.
create extension if not exists citext;

-- ---------------------------------------------------------------
-- Reference catalog
-- ---------------------------------------------------------------
create table public.genres (
  id text primary key,
  name text not null
);

create table public.artists (
  id text primary key,
  name text not null,
  cc text not null,
  genres text[] not null default '{}'
);

create table public.catalog_items (
  id text primary key,
  type text not null check (type in ('album','episode','show')),
  title text not null check (char_length(title) between 1 and 200),
  artist_id text references public.artists(id),
  artist_name text not null,
  show_id text references public.catalog_items(id),
  year int check (year between 1900 and 2100),
  cc text not null default 'US',
  genre text references public.genres(id),
  dur_min int check (dur_min between 1 and 1000),
  source text not null default 'user' check (source in ('seed','user')),
  added_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index catalog_items_artist on public.catalog_items(artist_id);
create index catalog_items_show on public.catalog_items(show_id);
create index catalog_items_title on public.catalog_items using gin (to_tsvector('simple', title || ' ' || artist_name));

-- ---------------------------------------------------------------
-- People
-- ---------------------------------------------------------------
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  handle citext unique not null check (handle ~ '^[a-z0-9_]{3,20}$'),
  name text not null check (char_length(name) between 1 and 40),
  bio text not null default '' check (char_length(bio) <= 160),
  city text not null default '' check (char_length(city) <= 40),
  cc text not null default 'US',
  top4 text[] not null default '{}' check (cardinality(top4) <= 4),
  color text not null default '#047eef',
  is_admin boolean not null default false,
  accepted_terms_at timestamptz,
  created_at timestamptz not null default now()
);

create or replace function public.is_admin(uid uuid default auth.uid())
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select is_admin from public.profiles where id = uid), false)
$$;

create table public.follows (
  follower uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('user','artist','genre')),
  target text not null,
  created_at timestamptz not null default now(),
  primary key (follower, kind, target)
);
create index follows_target on public.follows(kind, target);

create table public.blocks (
  blocker uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  blocked uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker, blocked),
  check (blocker <> blocked)
);

-- ---------------------------------------------------------------
-- Listening diary
-- ---------------------------------------------------------------
create table public.logs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  item_id text not null references public.catalog_items(id) on delete cascade,
  rating smallint check (rating between 1 and 10),
  liked boolean not null default false,
  listened_at timestamptz not null default now()
);
create index logs_item on public.logs(item_id);
create index logs_user on public.logs(user_id, listened_at desc);
create index logs_recent on public.logs(listened_at desc);

-- ---------------------------------------------------------------
-- Posts and conversation
-- ---------------------------------------------------------------
create table public.posts (
  id uuid primary key default gen_random_uuid(),
  author uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('review','take','thread')),
  target_type text check (target_type in ('item','artist','genre')),
  target_id text,
  rating smallint check (rating between 1 and 10),
  title text check (char_length(title) <= 140),
  body text not null default '' check (char_length(body) <= 6000),
  spoiler boolean not null default false,
  created_at timestamptz not null default now(),
  check ((target_type is null) = (target_id is null)),
  check (kind <> 'review' or coalesce(target_type = 'item' and rating is not null, false)),
  check (kind <> 'take' or char_length(body) between 1 and 280),
  check (kind <> 'thread' or coalesce(char_length(title) >= 1, false))
);
create index posts_created on public.posts(created_at desc);
create index posts_target on public.posts(target_type, target_id);
create index posts_author on public.posts(author, created_at desc);

create table public.forecasts (
  id text primary key default replace(gen_random_uuid()::text,'-',''),
  question text not null check (char_length(question) between 10 and 200),
  detail text not null default '' check (char_length(detail) <= 1000),
  closes_on date not null,
  target_type text check (target_type in ('item','artist','genre')),
  target_id text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create table public.comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid references public.posts(id) on delete cascade,
  forecast_id text references public.forecasts(id) on delete cascade,
  author uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  reply_to uuid references public.comments(id) on delete set null,
  body text not null check (char_length(body) between 1 and 2000),
  created_at timestamptz not null default now(),
  check ((post_id is null) <> (forecast_id is null))
);
create index comments_post on public.comments(post_id, created_at);
create index comments_forecast on public.comments(forecast_id, created_at);

create table public.votes (
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  post_id uuid not null references public.posts(id) on delete cascade,
  value text not null check (value in ('agree','disagree')),
  created_at timestamptz not null default now(),
  primary key (user_id, post_id)
);

create table public.reactions (
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  target_type text not null check (target_type in ('post','comment')),
  target_id uuid not null,
  kind text not null check (kind in ('like','laugh')),
  created_at timestamptz not null default now(),
  primary key (user_id, target_type, target_id, kind)
);
create index reactions_target on public.reactions(target_type, target_id);

create table public.moments (
  id uuid primary key default gen_random_uuid(),
  item_id text not null references public.catalog_items(id) on delete cascade,
  author uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  t_seconds int not null check (t_seconds between 0 and 86400),
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
create index moments_item on public.moments(item_id, t_seconds);

-- ---------------------------------------------------------------
-- Forecasts
-- ---------------------------------------------------------------
create table public.forecast_predictions (
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  forecast_id text not null references public.forecasts(id) on delete cascade,
  p smallint not null check (p between 1 and 99),
  updated_at timestamptz not null default now(),
  primary key (user_id, forecast_id)
);

create table public.forecast_resolutions (
  forecast_id text primary key references public.forecasts(id) on delete cascade,
  outcome text not null check (outcome in ('yes','no')),
  resolved_by uuid references public.profiles(id) on delete set null,
  resolved_at timestamptz not null default now()
);

-- predictions lock once a question closes or resolves
create or replace function public.guard_prediction() returns trigger language plpgsql as $$
declare f public.forecasts;
begin
  select * into f from public.forecasts where id = new.forecast_id;
  if f.closes_on < current_date then raise exception 'This forecast is closed'; end if;
  if exists (select 1 from public.forecast_resolutions r where r.forecast_id = new.forecast_id) then
    raise exception 'This forecast is resolved';
  end if;
  new.updated_at := now();
  return new;
end $$;
create trigger forecast_predictions_guard before insert or update on public.forecast_predictions
  for each row execute function public.guard_prediction();

-- ---------------------------------------------------------------
-- Wiki
-- ---------------------------------------------------------------
create table public.wiki_pages (
  key text primary key check (key ~ '^(a|r|g):[a-z0-9_-]+$'),
  body text not null check (char_length(body) between 20 and 20000),
  rev int not null default 1,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);
create table public.wiki_revisions (
  id bigint generated always as identity primary key,
  key text not null references public.wiki_pages(key) on delete cascade,
  body text not null,
  rev int not null,
  edited_by uuid references public.profiles(id) on delete set null,
  edited_at timestamptz not null default now()
);
create index wiki_revisions_key on public.wiki_revisions(key, rev desc);

-- ---------------------------------------------------------------
-- Chats
-- ---------------------------------------------------------------
create table public.chats (
  id uuid primary key default gen_random_uuid(),
  name text not null default '' check (char_length(name) <= 50),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  last_message_at timestamptz,
  last_message_preview text,
  last_message_by uuid
);
create table public.chat_members (
  chat_id uuid not null references public.chats(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  last_read_at timestamptz not null default now(),
  joined_at timestamptz not null default now(),
  primary key (chat_id, user_id)
);
create index chat_members_user on public.chat_members(user_id);
create table public.messages (
  id uuid primary key default gen_random_uuid(),
  chat_id uuid not null references public.chats(id) on delete cascade,
  author uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  body text check (char_length(body) <= 2000),
  share_type text check (share_type in ('post','comment','item','artist','genre','forecast')),
  share_id text,
  created_at timestamptz not null default now(),
  check (body is not null or share_type is not null),
  check ((share_type is null) = (share_id is null))
);
create index messages_chat on public.messages(chat_id, created_at);

create or replace function public.is_chat_member(c uuid, uid uuid default auth.uid())
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.chat_members where chat_id = c and user_id = uid)
$$;

create or replace function public.touch_chat() returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.chats set last_message_at = new.created_at,
    last_message_preview = coalesce(left(new.body, 80), 'Shared something'),
    last_message_by = new.author
  where id = new.chat_id;
  update public.chat_members set last_read_at = new.created_at where chat_id = new.chat_id and user_id = new.author;
  return new;
end $$;
create trigger messages_touch after insert on public.messages for each row execute function public.touch_chat();

-- ---------------------------------------------------------------
-- Safety and growth
-- ---------------------------------------------------------------
create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  target_type text not null check (target_type in ('post','comment','message','profile','moment')),
  target_id text not null,
  reason text not null default '' check (char_length(reason) <= 500),
  status text not null default 'open' check (status in ('open','actioned','dismissed')),
  created_at timestamptz not null default now()
);

create table public.waitlist (
  email citext primary key check (email ~ '^[^@\s]+@[^@\s]+\.[^@\s]{2,}$'),
  platform text check (char_length(platform) <= 40),
  album text check (char_length(album) <= 120),
  source text check (char_length(source) <= 60),
  created_at timestamptz not null default now()
);

-- ===== supabase/migrations/20261103000002_security.sql =====
-- Row level security. Reads are public unless noted (the website shows public pages).
-- Writes always belong to the signed-in person, or to admins for moderation.

alter table public.genres enable row level security;
alter table public.artists enable row level security;
alter table public.catalog_items enable row level security;
alter table public.profiles enable row level security;
alter table public.follows enable row level security;
alter table public.blocks enable row level security;
alter table public.logs enable row level security;
alter table public.posts enable row level security;
alter table public.forecasts enable row level security;
alter table public.comments enable row level security;
alter table public.votes enable row level security;
alter table public.reactions enable row level security;
alter table public.moments enable row level security;
alter table public.forecast_predictions enable row level security;
alter table public.forecast_resolutions enable row level security;
alter table public.wiki_pages enable row level security;
alter table public.wiki_revisions enable row level security;
alter table public.chats enable row level security;
alter table public.chat_members enable row level security;
alter table public.messages enable row level security;
alter table public.reports enable row level security;
alter table public.waitlist enable row level security;

-- catalog
create policy "catalog readable" on public.genres for select using (true);
create policy "artists readable" on public.artists for select using (true);
create policy "items readable" on public.catalog_items for select using (true);
create policy "members add items" on public.catalog_items for insert to authenticated
  with check (added_by = auth.uid() and source = 'user');
create policy "admins edit items" on public.catalog_items for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admins delete items" on public.catalog_items for delete to authenticated using (public.is_admin());

-- profiles: the admin flag can never be set by its owner
create policy "profiles readable" on public.profiles for select using (true);
create policy "create own profile" on public.profiles for insert to authenticated with check (id = auth.uid() and is_admin = false);
create policy "edit own profile" on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
revoke update on public.profiles from authenticated, anon;
grant update (handle, name, bio, city, cc, top4, color, accepted_terms_at) on public.profiles to authenticated;

-- per-person rows: everyone reads, each person writes their own
create policy "follows readable" on public.follows for select using (true);
create policy "follow as self" on public.follows for insert to authenticated with check (follower = auth.uid());
create policy "unfollow as self" on public.follows for delete to authenticated using (follower = auth.uid());

create policy "own blocks" on public.blocks for select to authenticated using (blocker = auth.uid());
create policy "block as self" on public.blocks for insert to authenticated with check (blocker = auth.uid());
create policy "unblock as self" on public.blocks for delete to authenticated using (blocker = auth.uid());

create policy "logs readable" on public.logs for select using (true);
create policy "log as self" on public.logs for insert to authenticated with check (user_id = auth.uid());
create policy "edit own logs" on public.logs for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "delete own logs" on public.logs for delete to authenticated using (user_id = auth.uid());

create policy "votes readable" on public.votes for select using (true);
create policy "vote as self" on public.votes for insert to authenticated with check (user_id = auth.uid());
create policy "change own vote" on public.votes for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "remove own vote" on public.votes for delete to authenticated using (user_id = auth.uid());

create policy "reactions readable" on public.reactions for select using (true);
create policy "react as self" on public.reactions for insert to authenticated with check (user_id = auth.uid());
create policy "unreact as self" on public.reactions for delete to authenticated using (user_id = auth.uid());

create policy "predictions readable" on public.forecast_predictions for select using (true);
create policy "predict as self" on public.forecast_predictions for insert to authenticated with check (user_id = auth.uid());
create policy "update own prediction" on public.forecast_predictions for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

-- authored content: everyone reads, authors write, admins moderate
create policy "posts readable" on public.posts for select using (true);
create policy "post as self" on public.posts for insert to authenticated with check (author = auth.uid());
create policy "edit own post" on public.posts for update to authenticated using (author = auth.uid()) with check (author = auth.uid());
create policy "delete own post or moderate" on public.posts for delete to authenticated using (author = auth.uid() or public.is_admin());

create policy "comments readable" on public.comments for select using (true);
create policy "comment as self" on public.comments for insert to authenticated with check (author = auth.uid());
create policy "delete own comment or moderate" on public.comments for delete to authenticated using (author = auth.uid() or public.is_admin());

create policy "moments readable" on public.moments for select using (true);
create policy "moment as self" on public.moments for insert to authenticated with check (author = auth.uid());
create policy "delete own moment or moderate" on public.moments for delete to authenticated using (author = auth.uid() or public.is_admin());

create policy "forecasts readable" on public.forecasts for select using (true);
create policy "ask as self" on public.forecasts for insert to authenticated with check (created_by = auth.uid());
create policy "admins edit forecasts" on public.forecasts for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admins delete forecasts" on public.forecasts for delete to authenticated using (public.is_admin());

create policy "resolutions readable" on public.forecast_resolutions for select using (true);
create policy "admins resolve" on public.forecast_resolutions for insert to authenticated with check (public.is_admin() and resolved_by = auth.uid());
create policy "admins reopen" on public.forecast_resolutions for delete to authenticated using (public.is_admin());

-- wiki: read by all, written only through edit_wiki()
create policy "wiki readable" on public.wiki_pages for select using (true);
create policy "wiki history readable" on public.wiki_revisions for select using (true);

-- chats: only members see anything
create policy "members see chat" on public.chats for select to authenticated using (public.is_chat_member(id));
create policy "members rename chat" on public.chats for update to authenticated using (public.is_chat_member(id)) with check (public.is_chat_member(id));
create policy "members see members" on public.chat_members for select to authenticated using (public.is_chat_member(chat_id));
create policy "mark own read" on public.chat_members for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "leave chat" on public.chat_members for delete to authenticated using (user_id = auth.uid());
create policy "members read messages" on public.messages for select to authenticated using (public.is_chat_member(chat_id));
create policy "members send messages" on public.messages for insert to authenticated with check (author = auth.uid() and public.is_chat_member(chat_id));
create policy "delete own message" on public.messages for delete to authenticated using (author = auth.uid());

-- safety
create policy "report as self" on public.reports for insert to authenticated with check (reporter = auth.uid());
create policy "admins read reports" on public.reports for select to authenticated using (public.is_admin());
create policy "admins triage reports" on public.reports for update to authenticated using (public.is_admin()) with check (public.is_admin());

-- waitlist: anyone can join, nobody but admins can read
create policy "anyone joins waitlist" on public.waitlist for insert to anon, authenticated with check (true);
create policy "admins read waitlist" on public.waitlist for select to authenticated using (public.is_admin());

-- ===== supabase/migrations/20261103000003_functions.sql =====
-- Derived data and the operations that need more than one write.

-- ---------------------------------------------------------------
-- Feed: posts with author and engagement counts, plus a hot score
-- ---------------------------------------------------------------
create or replace view public.post_feed with (security_invoker = true) as
select p.*,
  pr.handle as author_handle, pr.name as author_name, pr.color as author_color, pr.cc as author_cc,
  coalesce(r.likes,0) as likes, coalesce(r.laughs,0) as laughs,
  coalesce(c.n,0) as comment_count,
  coalesce(v.agree,0) as agree, coalesce(v.disagree,0) as disagree,
  (1 + coalesce(r.likes,0) + coalesce(r.laughs,0)*1.4 + coalesce(c.n,0)*3 + (coalesce(v.agree,0)+coalesce(v.disagree,0))*0.4)
    / power(extract(epoch from (now() - p.created_at))/3600 + 2, 1.3) as hot
from public.posts p
join public.profiles pr on pr.id = p.author
left join (select target_id, count(*) filter (where kind='like') likes, count(*) filter (where kind='laugh') laughs
           from public.reactions where target_type='post' group by target_id) r on r.target_id = p.id
left join (select post_id, count(*) n from public.comments where post_id is not null group by post_id) c on c.post_id = p.id
left join (select post_id, count(*) filter (where value='agree') agree, count(*) filter (where value='disagree') disagree
           from public.votes group by post_id) v on v.post_id = p.id;

create or replace view public.comment_feed with (security_invoker = true) as
select c.*, pr.handle as author_handle, pr.name as author_name, pr.color as author_color,
  coalesce((select count(*) from public.reactions x where x.target_type='comment' and x.target_id=c.id and x.kind='like'),0) as likes
from public.comments c join public.profiles pr on pr.id = c.author;

-- ---------------------------------------------------------------
-- Ratings: each person's latest rating per item
-- ---------------------------------------------------------------
create or replace view public.item_ratings with (security_invoker = true) as
with latest as (
  select distinct on (user_id, item_id) user_id, item_id, rating
  from public.logs where rating is not null
  order by user_id, item_id, listened_at desc
)
select item_id, round(avg(rating)::numeric/2, 2) as avg_stars, count(*)::int as n,
  array[count(*) filter (where rating=1), count(*) filter (where rating=2), count(*) filter (where rating=3), count(*) filter (where rating=4), count(*) filter (where rating=5),
        count(*) filter (where rating=6), count(*) filter (where rating=7), count(*) filter (where rating=8), count(*) filter (where rating=9), count(*) filter (where rating=10)]::int[] as histogram
from latest group by item_id;

-- ---------------------------------------------------------------
-- Ear score: Brier skill on resolved forecasts.
-- skill = 1 - mean((p - outcome)^2) / 0.25 ; ear = clamp(50 + 50*skill, 0, 100)
-- ---------------------------------------------------------------
create or replace view public.ear_scores with (security_invoker = true) as
select fp.user_id,
  count(*)::int as resolved,
  round(avg(power(fp.p/100.0 - (case when r.outcome='yes' then 1 else 0 end), 2))::numeric, 4) as brier,
  round((1 - avg(power(fp.p/100.0 - (case when r.outcome='yes' then 1 else 0 end), 2)) / 0.25)::numeric, 4) as skill,
  greatest(0, least(100, round(50 + 50 * (1 - avg(power(fp.p/100.0 - (case when r.outcome='yes' then 1 else 0 end), 2)) / 0.25))))::int as ear
from public.forecast_predictions fp
join public.forecast_resolutions r on r.forecast_id = fp.forecast_id
group by fp.user_id;

-- Crowd forecast: mean probability weighted by 1 + 2*max(0, skill)
create or replace view public.forecast_consensus with (security_invoker = true) as
select f.id as forecast_id,
  case when count(fp.p) = 0 then null
       else round(sum(fp.p * (1 + 2*greatest(0, coalesce(e.skill,0)))) / sum(1 + 2*greatest(0, coalesce(e.skill,0))))::int end as crowd_p,
  count(fp.p)::int as forecasters,
  array[count(*) filter (where fp.p < 10), count(*) filter (where fp.p >= 10 and fp.p < 20), count(*) filter (where fp.p >= 20 and fp.p < 30),
        count(*) filter (where fp.p >= 30 and fp.p < 40), count(*) filter (where fp.p >= 40 and fp.p < 50), count(*) filter (where fp.p >= 50 and fp.p < 60),
        count(*) filter (where fp.p >= 60 and fp.p < 70), count(*) filter (where fp.p >= 70 and fp.p < 80), count(*) filter (where fp.p >= 80 and fp.p < 90),
        count(*) filter (where fp.p >= 90)]::int[] as distribution,
  r.outcome, r.resolved_at
from public.forecasts f
left join public.forecast_predictions fp on fp.forecast_id = f.id
left join public.ear_scores e on e.user_id = fp.user_id
left join public.forecast_resolutions r on r.forecast_id = f.id
group by f.id, r.outcome, r.resolved_at;

-- ---------------------------------------------------------------
-- Breakout Radar: rising listening per artist (or show), weighted by Ear skill
-- ---------------------------------------------------------------
create or replace function public.breakout_radar(window_days int default 7, max_rows int default 10)
returns table (subject_id text, subject_type text, recent numeric, baseline numeric, listeners int, score numeric)
language sql stable set search_path = public as $$
  with l as (
    select coalesce(ci.artist_id, ci.show_id, ci.id) as subject_id,
           case when ci.artist_id is not null then 'artist' else 'item' end as subject_type,
           g.user_id, g.listened_at,
           1 + 2*greatest(0, coalesce(e.skill,0)) as w
    from public.logs g
    join public.catalog_items ci on ci.id = g.item_id
    left join public.ear_scores e on e.user_id = g.user_id
    where g.listened_at > now() - make_interval(days => window_days*4)
  )
  select subject_id, subject_type,
    sum(w) filter (where listened_at > now() - make_interval(days => window_days)) as recent,
    coalesce(sum(w) filter (where listened_at <= now() - make_interval(days => window_days)), 0) / 3 as baseline,
    count(distinct user_id) filter (where listened_at > now() - make_interval(days => window_days))::int as listeners,
    coalesce(sum(w) filter (where listened_at > now() - make_interval(days => window_days)),0)
      - coalesce(sum(w) filter (where listened_at <= now() - make_interval(days => window_days)), 0) / 3 as score
  from l group by subject_id, subject_type
  having sum(w) filter (where listened_at > now() - make_interval(days => window_days)) > 0
  order by score desc limit max_rows
$$;

-- ---------------------------------------------------------------
-- Profile stats
-- ---------------------------------------------------------------
create or replace view public.profile_stats with (security_invoker = true) as
select p.id,
  (select count(*) from public.follows f where f.kind='user' and f.target = p.id::text)::int as followers,
  (select count(*) from public.follows f where f.kind='user' and f.follower = p.id)::int as following,
  (select count(*) from public.logs g where g.user_id = p.id)::int as logged,
  (select count(*) from public.posts x where x.author = p.id)::int as posts,
  (select ear from public.ear_scores e where e.user_id = p.id) as ear
from public.profiles p;

create or replace view public.follow_counts with (security_invoker = true) as
select kind, target, count(*)::int as n from public.follows group by kind, target;

-- ---------------------------------------------------------------
-- Operations
-- ---------------------------------------------------------------
create or replace function public.handle_available(h text) returns boolean
language sql stable security definer set search_path = public as $$
  select h ~ '^[a-z0-9_]{3,20}$' and not exists (select 1 from public.profiles where handle = h::citext and id <> coalesce(auth.uid(), '00000000-0000-0000-0000-000000000000'::uuid))
$$;

create or replace function public.edit_wiki(p_key text, p_body text) returns int
language plpgsql security definer set search_path = public as $$
declare v_rev int; v_kind text := split_part(p_key, ':', 1); v_id text := split_part(p_key, ':', 2);
begin
  if auth.uid() is null or not exists (select 1 from public.profiles where id = auth.uid()) then
    raise exception 'Sign in to edit the wiki';
  end if;
  if char_length(trim(p_body)) < 20 then raise exception 'A wiki needs at least a sentence or two'; end if;
  if v_kind = 'a' and not exists (select 1 from public.catalog_items where id = v_id)
     or v_kind = 'r' and not exists (select 1 from public.artists where id = v_id)
     or v_kind = 'g' and not exists (select 1 from public.genres where id = v_id) then
    raise exception 'Unknown wiki page';
  end if;
  insert into public.wiki_pages as w (key, body, rev, updated_by, updated_at)
  values (p_key, trim(p_body), 1, auth.uid(), now())
  on conflict (key) do update set body = excluded.body, rev = w.rev + 1, updated_by = excluded.updated_by, updated_at = now()
  returning rev into v_rev;
  insert into public.wiki_revisions (key, body, rev, edited_by) values (p_key, trim(p_body), v_rev, auth.uid());
  return v_rev;
end $$;

create or replace function public.create_chat(p_name text, p_members uuid[]) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid; m uuid;
begin
  if auth.uid() is null then raise exception 'Sign in to start a chat'; end if;
  if coalesce(cardinality(p_members),0) = 0 then raise exception 'Pick at least one person'; end if;
  if cardinality(p_members) > 50 then raise exception 'Groups hold up to 51 people'; end if;
  insert into public.chats (name, created_by) values (coalesce(left(p_name,50),''), auth.uid()) returning id into v_id;
  insert into public.chat_members (chat_id, user_id) values (v_id, auth.uid());
  foreach m in array p_members loop
    if m <> auth.uid() and exists (select 1 from public.profiles where id = m)
       and not exists (select 1 from public.blocks b where b.blocker = m and b.blocked = auth.uid()) then
      insert into public.chat_members (chat_id, user_id) values (v_id, m) on conflict do nothing;
    end if;
  end loop;
  return v_id;
end $$;

create or replace function public.open_dm(p_user uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'Sign in to send messages'; end if;
  if p_user = auth.uid() then raise exception 'That is you'; end if;
  if exists (select 1 from public.blocks b where b.blocker = p_user and b.blocked = auth.uid()) then
    raise exception 'You can''t message this person';
  end if;
  select c.id into v_id from public.chats c
  where (select count(*) from public.chat_members x where x.chat_id = c.id) = 2
    and exists (select 1 from public.chat_members x where x.chat_id = c.id and x.user_id = auth.uid())
    and exists (select 1 from public.chat_members x where x.chat_id = c.id and x.user_id = p_user)
    and c.name = ''
  limit 1;
  if v_id is null then v_id := public.create_chat('', array[p_user]); end if;
  return v_id;
end $$;

-- App Store guideline 5.1.1(v): people can delete their account from inside the app.
create or replace function public.delete_account() returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  delete from auth.users where id = auth.uid();
end $$;

revoke all on function public.delete_account() from public, anon;
grant execute on function public.delete_account() to authenticated;
revoke all on function public.edit_wiki(text,text) from public, anon;
grant execute on function public.edit_wiki(text,text) to authenticated;
revoke all on function public.create_chat(text,uuid[]) from public, anon;
grant execute on function public.create_chat(text,uuid[]) to authenticated;
revoke all on function public.open_dm(uuid) from public, anon;
grant execute on function public.open_dm(uuid) to authenticated;
grant execute on function public.handle_available(text) to anon, authenticated;
grant execute on function public.breakout_radar(int,int) to anon, authenticated;
grant select on public.post_feed, public.comment_feed, public.item_ratings, public.ear_scores, public.forecast_consensus, public.profile_stats, public.follow_counts to anon, authenticated;

-- Live updates for chats and conversations (Supabase Realtime)
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.messages, public.chats, public.comments, public.posts;
  end if;
end $$;

-- ===== supabase/migrations/20261104000001_apple_catalog.sql =====
-- Apple catalog import: real artwork, any album or podcast, artists created on demand.
-- Album art and podcast art come from Apple's public Search API and are shown with a link back to
-- Apple Music / Apple Podcasts, as Apple's promotional terms require.

alter table public.artists
  add column if not exists apple_id bigint unique,
  add column if not exists artwork_url text,
  add column if not exists source text not null default 'seed' check (source in ('seed','apple')),
  add column if not exists created_at timestamptz not null default now();
alter table public.artists alter column cc set default 'US';

alter table public.catalog_items
  add column if not exists apple_id bigint unique,
  add column if not exists artwork_url text,
  add column if not exists apple_url text,
  add column if not exists release_date date,
  add column if not exists track_count int;
alter table public.catalog_items drop constraint if exists catalog_items_source_check;
alter table public.catalog_items add constraint catalog_items_source_check check (source in ('seed','user','apple'));

create index if not exists artists_name on public.artists using gin (to_tsvector('simple', name));

-- Map Apple's genre names onto Melo's genres. Unknown genres stay null.
create or replace function public.melo_genre(apple_genre text)
returns text language sql immutable as $$
  select case
    when apple_genre is null then null
    when apple_genre ~* 'hip-hop|rap' then 'hiphop'
    when apple_genre ~* 'r&b|soul' then 'rnb'
    when apple_genre ~* 'afro' then 'afro'
    when apple_genre ~* 'latin|reggaeton|urbano|salsa|bachata' then 'latin'
    when apple_genre ~* 'j-pop|city pop' then 'citypop'
    when apple_genre ~* 'brazil|mpb|bossa|samba' then 'brazil'
    when apple_genre ~* 'alternative|indie' then 'indie'
    when apple_genre ~* 'rock|metal|punk' then 'rock'
    when apple_genre ~* 'electronic|dance|house|techno' then 'electronic'
    when apple_genre ~* 'jazz' then 'jazz'
    when apple_genre ~* 'pop|k-pop' then 'pop'
    when apple_genre ~* 'world|african' then 'afro'
    else null
  end
$$;

/*
  import_apple: add an album, podcast or podcast episode from Apple's catalog, or return the existing row.
  Ids are derived from Apple ids so the same album always lands on the same Melo page:
    album am<collectionId> · artist ar<artistId> · podcast pc<collectionId> · episode ep<trackId>
  Input (jsonb): kind ('album'|'show'|'episode'), apple_id, title, artist, artist_apple_id, artwork, url,
                 release_date, genre, track_count, dur_min, show_apple_id, show_title, show_artwork, show_url
*/
create or replace function public.import_apple(p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare
  k text := p->>'kind';
  aid bigint := (p->>'apple_id')::bigint;
  item_id text;
  artist_row_id text;
  show_row_id text;
  art text := nullif(p->>'artwork', '');
  url text := nullif(p->>'url', '');
  rel date := nullif(left(p->>'release_date', 10), '')::date;
  -- Apple reports the store's country, not where the artist is from, so imports carry no country.
  cc text := '';
begin
  if auth.uid() is null then raise exception 'sign in to add to Melo' using errcode = '28000'; end if;
  if k not in ('album','show','episode') then raise exception 'unknown kind %', k; end if;
  if aid is null or aid <= 0 then raise exception 'missing Apple id'; end if;
  if coalesce(char_length(p->>'title'), 0) not between 1 and 200 then raise exception 'bad title'; end if;
  -- Only accept Apple's own image and store hosts.
  if art is not null and art !~ '^https://is[0-9]+-ssl\.mzstatic\.com/' then art := null; end if;
  if url is not null and url !~ '^https://(music|podcasts|itunes)\.apple\.com/' then url := null; end if;

  item_id := case k when 'album' then 'am' when 'show' then 'pc' else 'ep' end || aid;
  if exists (select 1 from catalog_items where id = item_id) then return item_id; end if;
  select id into item_id from catalog_items where apple_id = aid;
  if found then return item_id; end if;
  item_id := case k when 'album' then 'am' when 'show' then 'pc' else 'ep' end || aid;

  if k = 'album' and (p->>'artist_apple_id') is not null then
    -- Reuse the artist Melo already has (by Apple id, then by name) before creating a new one.
    select id into artist_row_id from artists where apple_id = (p->>'artist_apple_id')::bigint;
    if artist_row_id is null then
      select id into artist_row_id from artists where lower(name) = lower(p->>'artist') and apple_id is null order by source desc limit 1;
      if artist_row_id is not null then
        update artists set apple_id = (p->>'artist_apple_id')::bigint, artwork_url = coalesce(artwork_url, art) where id = artist_row_id;
      else
        artist_row_id := 'ar' || (p->>'artist_apple_id')::bigint;
        insert into artists (id, name, cc, genres, apple_id, artwork_url, source)
        values (artist_row_id, left(p->>'artist', 200), cc,
                coalesce(array_remove(array[melo_genre(p->>'genre')], null), '{}'),
                (p->>'artist_apple_id')::bigint, art, 'apple');
      end if;
    end if;
  end if;

  -- An album or podcast Melo already has without Apple data (seeded or added by hand) gets Apple's art and link.
  if k in ('album','show') then
    select id into show_row_id from catalog_items c
     where c.type = k and c.apple_id is null and lower(c.title) = lower(p->>'title')
       and (k = 'show' or c.artist_id = artist_row_id or lower(c.artist_name) = lower(p->>'artist'))
     limit 1;
    if show_row_id is not null then
      update catalog_items set apple_id = aid, artwork_url = coalesce(artwork_url, art), apple_url = coalesce(apple_url, url),
             release_date = coalesce(release_date, rel), track_count = coalesce(track_count, nullif(p->>'track_count', '')::int),
             artist_id = coalesce(artist_id, artist_row_id)
       where id = show_row_id;
      return show_row_id;
    end if;
    show_row_id := null;
  end if;

  if k = 'episode' then
    if (p->>'show_apple_id') is null then raise exception 'episode needs its podcast'; end if;
    select id into show_row_id from catalog_items where type = 'show' and apple_id = (p->>'show_apple_id')::bigint;
    if show_row_id is null then
      select id into show_row_id from catalog_items where type = 'show' and apple_id is null and lower(title) = lower(coalesce(p->>'show_title', '')) limit 1;
      if show_row_id is not null then
        update catalog_items set apple_id = (p->>'show_apple_id')::bigint where id = show_row_id;
      end if;
    end if;
    show_row_id := coalesce(show_row_id, 'pc' || (p->>'show_apple_id')::bigint);
    insert into catalog_items (id, type, title, artist_name, cc, genre, source, added_by, apple_id, artwork_url, apple_url)
    values (show_row_id, 'show', left(coalesce(p->>'show_title', p->>'artist'), 200), left(coalesce(p->>'artist', ''), 200), cc, 'podcasts', 'apple', auth.uid(),
            (p->>'show_apple_id')::bigint,
            case when coalesce(p->>'show_artwork', p->>'artwork') ~ '^https://is[0-9]+-ssl\.mzstatic\.com/' then coalesce(p->>'show_artwork', p->>'artwork') end,
            case when p->>'show_url' ~ '^https://(podcasts|itunes)\.apple\.com/' then p->>'show_url' end)
    on conflict do nothing;
  end if;

  insert into catalog_items (id, type, title, artist_id, artist_name, show_id, year, cc, genre, dur_min, source, added_by,
                             apple_id, artwork_url, apple_url, release_date, track_count)
  values (item_id, k, left(p->>'title', 200), artist_row_id, left(coalesce(p->>'artist', ''), 200), show_row_id,
          case when extract(year from rel) between 1900 and 2100 then extract(year from rel)::int end,
          cc, case when k = 'album' then melo_genre(p->>'genre') else 'podcasts' end,
          case when (p->>'dur_min')::int between 1 and 1000 then (p->>'dur_min')::int end,
          'apple', auth.uid(), aid, art, url, rel, nullif(p->>'track_count', '')::int)
  on conflict do nothing;
  return item_id;
end $$;

revoke all on function public.import_apple(jsonb) from public;
grant execute on function public.import_apple(jsonb) to authenticated;
grant execute on function public.melo_genre(text) to anon, authenticated;

-- ===== supabase/migrations/20261104000002_moderation_notifications.sql =====
-- Moderation queue, bans, notifications and push tokens.

-- ---------------------------------------------------------------
-- Moderation
-- ---------------------------------------------------------------
alter table public.reports
  add column if not exists resolved_by uuid references public.profiles(id) on delete set null,
  add column if not exists resolved_at timestamptz;
create index if not exists reports_open on public.reports(status, created_at) where status = 'open';

alter table public.profiles add column if not exists banned_at timestamptz;
-- banned_at is set only by moderate(); people cannot update it (column grants in the security migration stay as they are).

create or replace function public.is_banned(uid uuid default auth.uid())
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select banned_at is not null from public.profiles where id = uid), false)
$$;

-- Banned accounts can still read and delete their account, but can't post anything new.
create or replace function public.block_banned() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.is_banned(auth.uid()) then raise exception 'This account has been suspended for breaking the community guidelines.' using errcode = '42501'; end if;
  return new;
end $$;
do $$ declare t text; begin
  foreach t in array array['posts','comments','messages','moments','forecasts','forecast_predictions','reactions','votes','chats','logs'] loop
    execute format('drop trigger if exists block_banned on public.%I', t);
    execute format('create trigger block_banned before insert on public.%I for each row execute function public.block_banned()', t);
  end loop;
end $$;

/* The admin queue: each open report with the reported content and its author, so a moderator can decide in one look. */
create or replace function public.report_queue(p_status text default 'open', p_limit int default 100)
returns table (id uuid, target_type text, target_id text, reason text, status text, created_at timestamptz,
               reporter_handle text, author_id uuid, author_handle text, author_banned boolean, content text, link text, reports_on_target bigint)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  return query
  select r.id, r.target_type, r.target_id, r.reason, r.status, r.created_at,
         rp.handle::text,
         a.author, ap.handle::text, ap.banned_at is not null, a.content, a.link,
         (select count(*) from reports r2 where r2.target_type = r.target_type and r2.target_id = r.target_id)
    from reports r
    left join profiles rp on rp.id = r.reporter
    left join lateral (
      select p.author, coalesce(p.title || ': ', '') || p.body as content, '/p/' || p.id as link from posts p where r.target_type = 'post' and p.id::text = r.target_id
      union all select c.author, c.body, coalesce('/p/' || c.post_id, '/forecasts/' || c.forecast_id) from comments c where r.target_type = 'comment' and c.id::text = r.target_id
      union all select m.author, coalesce(m.body, '[shared ' || m.share_type || ']'), null from messages m where r.target_type = 'message' and m.id::text = r.target_id
      union all select mo.author, mo.body, '/album/' || mo.item_id from moments mo where r.target_type = 'moment' and mo.id::text = r.target_id
      union all select pr.id, pr.name || ' · ' || pr.bio, '/u/' || pr.handle from profiles pr where r.target_type = 'profile' and pr.id::text = r.target_id
    ) a on true
    left join profiles ap on ap.id = a.author
   where r.status = p_status
   order by r.created_at
   limit p_limit;
end $$;

/*
  moderate: act on a report. Every open report on the same target closes with it.
    'remove'  deletes the reported content (a profile report removes nothing; use 'ban')
    'ban'     removes the content and suspends the author
    'dismiss' closes the report with no action
*/
create or replace function public.moderate(p_report uuid, p_action text)
returns void language plpgsql security definer set search_path = public as $$
declare r reports; v_author uuid;
begin
  if not public.is_admin() then raise exception 'Admins only' using errcode = '42501'; end if;
  if p_action not in ('remove','ban','dismiss','unban') then raise exception 'Unknown action %', p_action; end if;
  select * into r from reports where id = p_report;
  if not found then raise exception 'Report not found'; end if;

  select author into v_author from (
    select author from posts where r.target_type = 'post' and id::text = r.target_id
    union all select author from comments where r.target_type = 'comment' and id::text = r.target_id
    union all select author from messages where r.target_type = 'message' and id::text = r.target_id
    union all select author from moments where r.target_type = 'moment' and id::text = r.target_id
    union all select id from profiles where r.target_type = 'profile' and id::text = r.target_id) x limit 1;

  if p_action in ('remove','ban') then
    if r.target_type = 'post' then delete from posts where id::text = r.target_id;
    elsif r.target_type = 'comment' then delete from comments where id::text = r.target_id;
    elsif r.target_type = 'message' then delete from messages where id::text = r.target_id;
    elsif r.target_type = 'moment' then delete from moments where id::text = r.target_id;
    end if;
  end if;
  if p_action = 'ban' and v_author is not null then
    if public.is_admin(v_author) then raise exception 'Admins cannot be banned here'; end if;
    update profiles set banned_at = now() where id = v_author;
  end if;
  if p_action = 'unban' and v_author is not null then update profiles set banned_at = null where id = v_author; end if;

  update reports set status = case when p_action = 'dismiss' then 'dismissed' else 'actioned' end, resolved_by = auth.uid(), resolved_at = now()
   where target_type = r.target_type and target_id = r.target_id and status = 'open';
end $$;

revoke all on function public.report_queue(text, int) from public, anon;
revoke all on function public.moderate(uuid, text) from public, anon;
grant execute on function public.report_queue(text, int) to authenticated;
grant execute on function public.moderate(uuid, text) to authenticated;

-- ---------------------------------------------------------------
-- Notifications
-- ---------------------------------------------------------------
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  actor uuid references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('comment','reply','follow','like','laugh','resolved','message')),
  post_id uuid references public.posts(id) on delete cascade,
  comment_id uuid references public.comments(id) on delete cascade,
  forecast_id text references public.forecasts(id) on delete cascade,
  chat_id uuid references public.chats(id) on delete cascade,
  body text,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists notifications_user on public.notifications(user_id, created_at desc);
alter table public.notifications enable row level security;
drop policy if exists "read own notifications" on public.notifications;
create policy "read own notifications" on public.notifications for select to authenticated using (user_id = auth.uid());
drop policy if exists "mark own notifications" on public.notifications;
create policy "mark own notifications" on public.notifications for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "clear own notifications" on public.notifications;
create policy "clear own notifications" on public.notifications for delete to authenticated using (user_id = auth.uid());
revoke update on public.notifications from authenticated;
grant select, delete on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;

-- One place decides whether a notification is sent: never to yourself, never from someone you blocked.
create or replace function public.notify(p_user uuid, p_kind text, p_post uuid default null, p_comment uuid default null,
                                         p_forecast text default null, p_chat uuid default null, p_body text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_user is null or p_user = auth.uid() then return; end if;
  if exists (select 1 from blocks where blocker = p_user and blocked = auth.uid()) then return; end if;
  -- a like or laugh toggled again within a day doesn't notify twice
  if p_kind in ('like','laugh') and exists (select 1 from notifications where user_id = p_user and actor = auth.uid() and kind = p_kind
       and post_id is not distinct from p_post and comment_id is not distinct from p_comment and created_at > now() - interval '1 day') then return; end if;
  insert into notifications (user_id, actor, kind, post_id, comment_id, forecast_id, chat_id, body)
  values (p_user, auth.uid(), p_kind, p_post, p_comment, p_forecast, p_chat, left(p_body, 140));
end $$;
revoke all on function public.notify(uuid, text, uuid, uuid, text, uuid, text) from public, anon, authenticated;

create or replace function public.on_comment_notify() returns trigger language plpgsql security definer set search_path = public as $$
declare parent uuid; owner uuid;
begin
  if new.reply_to is not null then
    select author into parent from comments where id = new.reply_to;
    perform public.notify(parent, 'reply', new.post_id, new.id, new.forecast_id, null, new.body);
  end if;
  if new.post_id is not null then
    select author into owner from posts where id = new.post_id;
    if owner is distinct from parent then perform public.notify(owner, 'comment', new.post_id, new.id, null, null, new.body); end if;
  end if;
  return new;
end $$;
drop trigger if exists comment_notify on public.comments;
create trigger comment_notify after insert on public.comments for each row execute function public.on_comment_notify();

create or replace function public.on_follow_notify() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.kind = 'user' then perform public.notify(new.target::uuid, 'follow'); end if;
  return new;
end $$;
drop trigger if exists follow_notify on public.follows;
create trigger follow_notify after insert on public.follows for each row execute function public.on_follow_notify();

create or replace function public.on_reaction_notify() returns trigger language plpgsql security definer set search_path = public as $$
declare owner uuid; p uuid;
begin
  if new.target_type = 'post' then select author, id into owner, p from posts where id = new.target_id;
    perform public.notify(owner, new.kind, p);
  else select author, post_id into owner, p from comments where id = new.target_id;
    perform public.notify(owner, new.kind, p, new.target_id);
  end if;
  return new;
end $$;
drop trigger if exists reaction_notify on public.reactions;
create trigger reaction_notify after insert on public.reactions for each row execute function public.on_reaction_notify();

create or replace function public.on_resolution_notify() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into notifications (user_id, actor, kind, forecast_id, body)
  select fp.user_id, null, 'resolved', new.forecast_id, 'Resolved ' || upper(new.outcome) || '. You said ' || fp.p || '%.'
    from forecast_predictions fp where fp.forecast_id = new.forecast_id;
  return new;
end $$;
drop trigger if exists resolution_notify on public.forecast_resolutions;
create trigger resolution_notify after insert on public.forecast_resolutions for each row execute function public.on_resolution_notify();

-- Chat messages notify the other members (for push); the in-app list skips these and shows unread chats instead.
create or replace function public.on_message_notify() returns trigger language plpgsql security definer set search_path = public as $$
declare m record;
begin
  for m in select user_id from chat_members where chat_id = new.chat_id and user_id <> new.author loop
    perform public.notify(m.user_id, 'message', null, null, null, new.chat_id, coalesce(new.body, 'Shared something with you'));
  end loop;
  return new;
end $$;
drop trigger if exists message_notify on public.messages;
create trigger message_notify after insert on public.messages for each row execute function public.on_message_notify();

create or replace function public.mark_notifications_read() returns void language sql security definer set search_path = public as $$
  update notifications set read_at = now() where user_id = auth.uid() and read_at is null
$$;
revoke all on function public.mark_notifications_read() from public, anon;
grant execute on function public.mark_notifications_read() to authenticated;

-- ---------------------------------------------------------------
-- Push tokens (Expo push). Delivery: supabase/functions/push, wired with a Database Webhook on notifications inserts.
-- ---------------------------------------------------------------
create table if not exists public.push_tokens (
  token text primary key check (token ~ '^(Exponent|Expo)PushToken\[.+\]$'),
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  platform text not null default 'ios' check (platform in ('ios','android')),
  updated_at timestamptz not null default now()
);
create index if not exists push_tokens_user on public.push_tokens(user_id);
alter table public.push_tokens enable row level security;
drop policy if exists "own push tokens" on public.push_tokens;
create policy "own push tokens" on public.push_tokens for select to authenticated using (user_id = auth.uid());
drop policy if exists "add own push token" on public.push_tokens;
create policy "add own push token" on public.push_tokens for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "update own push token" on public.push_tokens;
create policy "update own push token" on public.push_tokens for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "remove own push token" on public.push_tokens;
create policy "remove own push token" on public.push_tokens for delete to authenticated using (user_id = auth.uid());
grant select, insert, update, delete on public.push_tokens to authenticated;

-- Live in-app badge
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin alter publication supabase_realtime add table public.notifications; exception when duplicate_object then null; end;
  end if;
end $$;

-- ===== supabase/migrations/20261105000001_images.sql =====
-- Real images: artist photos from Wikimedia Commons (free licenses, credited) and genre mosaics from album art.

alter table public.artists
  add column if not exists image_url text,
  add column if not exists image_credit text,
  add column if not exists image_source text,
  add column if not exists image_checked_at timestamptz;

/*
  set_artist_image: any signed-in person's app can fill in a missing artist photo after looking it up.
  Only Wikimedia hosts are accepted, an existing photo is never replaced (admins can), and a null url records
  "looked, found nothing" so apps don't keep searching for 30 days.
*/
create or replace function public.set_artist_image(p_id text, p_url text, p_credit text default null, p_source text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode = '28000'; end if;
  if p_url is not null and p_url !~ '^https://upload\.wikimedia\.org/' then raise exception 'Unsupported image host'; end if;
  if p_source is not null and p_source !~ '^https://commons\.wikimedia\.org/' then p_source := null; end if;
  update artists set
    image_url = case when p_url is null then image_url else p_url end,
    image_credit = case when p_url is null then image_credit else left(p_credit, 300) end,
    image_source = case when p_url is null then image_source else p_source end,
    image_checked_at = now()
  where id = p_id
    and (public.is_admin() or (image_url is null and (image_checked_at is null or image_checked_at < now() - interval '30 days')));
end $$;
revoke all on function public.set_artist_image(text, text, text, text) from public, anon;
grant execute on function public.set_artist_image(text, text, text, text) to authenticated;

-- Up to four album covers per genre, newest additions first, for genre mosaics.
create or replace view public.genre_art with (security_invoker = true) as
select genre, array_agg(artwork_url order by rn) as covers
  from (select genre, artwork_url, row_number() over (partition by genre order by (source = 'seed') desc, created_at) as rn
          from public.catalog_items
         where artwork_url is not null and genre is not null and type in ('album','show')) x
 where rn <= 4
 group by genre;
grant select on public.genre_art to anon, authenticated;

-- ===== supabase/migrations/20261105000002_history_charts.sql =====
-- Listening-history imports and the weekly charts.

-- ---------------------------------------------------------------
-- Imports: a log can come from Melo itself or from an imported Spotify / Apple Music history.
-- Imported logs fill diaries and taste, but never count toward charts or the Breakout Radar.
-- ---------------------------------------------------------------
alter table public.logs
  add column if not exists source text not null default 'melo' check (source in ('melo','spotify','apple')),
  add column if not exists plays int check (plays is null or plays between 1 and 1000000);
create unique index if not exists logs_one_import on public.logs(user_id, item_id, source) where source <> 'melo';

create or replace function public.clamp_listened_at() returns trigger language plpgsql as $$
begin
  if new.listened_at > now() + interval '1 hour' then new.listened_at := now(); end if;
  return new;
end $$;
drop trigger if exists clamp_listened_at on public.logs;
create trigger clamp_listened_at before insert or update on public.logs for each row execute function public.clamp_listened_at();

create or replace function public.breakout_radar(window_days int default 7, max_rows int default 10)
returns table (subject_id text, subject_type text, recent numeric, baseline numeric, listeners int, score numeric)
language sql stable set search_path = public as $$
  with l as (
    select coalesce(ci.artist_id, ci.show_id, ci.id) as subject_id,
           case when ci.artist_id is not null then 'artist' else 'item' end as subject_type,
           g.user_id, g.listened_at,
           1 + 2*greatest(0, coalesce(e.skill,0)) as w
    from public.logs g
    join public.catalog_items ci on ci.id = g.item_id
    left join public.ear_scores e on e.user_id = g.user_id
    where g.listened_at > now() - make_interval(days => window_days*4) and g.source = 'melo'
  )
  select subject_id, subject_type,
    sum(w) filter (where listened_at > now() - make_interval(days => window_days)) as recent,
    coalesce(sum(w) filter (where listened_at <= now() - make_interval(days => window_days)), 0) / 3 as baseline,
    count(distinct user_id) filter (where listened_at > now() - make_interval(days => window_days))::int as listeners,
    coalesce(sum(w) filter (where listened_at > now() - make_interval(days => window_days)),0)
      - coalesce(sum(w) filter (where listened_at <= now() - make_interval(days => window_days)), 0) / 3 as score
  from l group by subject_id, subject_type
  having sum(w) filter (where listened_at > now() - make_interval(days => window_days)) > 0
  order by score desc limit max_rows
$$;

-- ---------------------------------------------------------------
-- Charts: what's most listened to this week, on all of Melo or among the people you follow.
-- Ranked by distinct listeners, then average rating, then logs. Movement compares with the week before.
-- ---------------------------------------------------------------
create or replace function public.chart(p_scope text default 'public', p_kind text default 'albums', p_days int default 7, p_limit int default 50)
returns table (subject_id text, subject_type text, rank int, prev_rank int, listeners int, logs int, avg_rating numeric)
language sql stable set search_path = public as $$
  with circle as (
    select f.target::uuid as user_id from public.follows f where p_scope = 'friends' and f.kind = 'user' and f.follower = auth.uid()
    union select auth.uid() where p_scope = 'friends'
  ),
  l as (
    select case p_kind when 'artists' then ci.artist_id when 'podcasts' then coalesce(ci.show_id, ci.id) else ci.id end as subject_id,
           g.user_id, g.rating, g.listened_at,
           (g.listened_at > now() - make_interval(days => p_days)) as this_week
      from public.logs g
      join public.catalog_items ci on ci.id = g.item_id
     where g.source = 'melo'
       and g.listened_at > now() - make_interval(days => p_days * 2)
       and (p_scope = 'public' or g.user_id in (select user_id from circle))
       and case p_kind when 'albums' then ci.type = 'album' when 'artists' then ci.artist_id is not null else ci.type in ('episode','show') end
  ),
  cur as (
    select subject_id, count(distinct user_id)::int as listeners, count(*)::int as logs, round(avg(rating) / 2.0, 2) as avg_rating
      from l where this_week group by subject_id
  ),
  prev as (
    select subject_id, row_number() over (order by count(distinct user_id) desc, avg(rating) desc nulls last, count(*) desc)::int as r
      from l where not this_week group by subject_id
  ),
  ranked as (
    select c.*, row_number() over (order by c.listeners desc, c.avg_rating desc nulls last, c.logs desc, c.subject_id)::int as r from cur c
  )
  select r.subject_id, case p_kind when 'artists' then 'artist' else 'item' end, r.r, p.r, r.listeners, r.logs, r.avg_rating
    from ranked r left join prev p using (subject_id)
   where r.subject_id is not null
   order by r.r
   limit least(p_limit, 100)
$$;
grant execute on function public.chart(text, text, int, int) to anon, authenticated;

/* import_logs: adds imported history to the caller's diary. One row per album per source; importing again updates it.
   Input: [{ "item_id": "...", "plays": 12, "listened_at": "2025-03-01T..." }, ...] (at most 500). */
create or replace function public.import_logs(p_source text, p_rows jsonb)
returns int language plpgsql set search_path = public as $$
declare n int;
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode = '28000'; end if;
  if p_source not in ('spotify','apple') then raise exception 'Unknown source %', p_source; end if;
  if jsonb_array_length(p_rows) > 500 then raise exception 'Import at most 500 at a time'; end if;
  insert into logs (user_id, item_id, source, plays, listened_at)
  select auth.uid(), r.item_id, p_source, greatest(1, least(r.plays, 1000000)), coalesce(r.listened_at, now())
    from jsonb_to_recordset(p_rows) as r(item_id text, plays int, listened_at timestamptz)
   where exists (select 1 from catalog_items c where c.id = r.item_id)
  on conflict (user_id, item_id, source) where source <> 'melo'
  do update set plays = excluded.plays, listened_at = greatest(logs.listened_at, excluded.listened_at);
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.import_logs(text, jsonb) from public, anon;
grant execute on function public.import_logs(text, jsonb) to authenticated;

-- ===== supabase/migrations/20261105000003_taste_lists.sql =====
-- Taste match between two people, "people who hear like you", and Letterboxd-style lists.

-- ---------------------------------------------------------------
-- Taste match
-- ---------------------------------------------------------------
/*
  Score 0–100 from three signals, each explainable on screen:
    artists you both listen to (Jaccard overlap, 40%),
    albums and episodes you both logged (Jaccard overlap, 30%),
    how close your ratings are on what you both rated (30%, trusted fully after 5 shared ratings).
  Square roots lift small overlaps, which are normal between two real people.
*/
create or replace function public.taste_match(p_a uuid, p_b uuid)
returns table (score int, shared_items int, shared_artists int, co_rated int, agreement numeric, top_shared text[], both_loved text[])
language sql stable set search_path = public as $$
  with la as (select distinct on (item_id) item_id, rating from logs where user_id = p_a order by item_id, (rating is null), listened_at desc),
       lb as (select distinct on (item_id) item_id, rating from logs where user_id = p_b order by item_id, (rating is null), listened_at desc),
       aa as (select distinct ci.artist_id from la join catalog_items ci on ci.id = la.item_id where ci.artist_id is not null),
       ab as (select distinct ci.artist_id from lb join catalog_items ci on ci.id = lb.item_id where ci.artist_id is not null),
       both_items as (select la.item_id, la.rating ra, lb.rating rb from la join lb using (item_id)),
       s as (
         select (select count(*) from both_items)::int as si,
                (select count(*) from (select item_id from la union select item_id from lb) u)::int as ui,
                (select count(*) from aa join ab using (artist_id))::int as sa,
                (select count(*) from (select artist_id from aa union select artist_id from ab) u)::int as ua,
                (select count(*) from both_items where ra is not null and rb is not null)::int as cr,
                (select avg(1 - abs(ra - rb) / 9.0) from both_items where ra is not null and rb is not null) as ag
       )
  select case when p_a = p_b then 100 when s.ui = 0 then 0 else
           round(100 * (0.4 * sqrt(coalesce(s.sa::numeric / nullif(s.ua, 0), 0))
                      + 0.3 * sqrt(coalesce(s.si::numeric / nullif(s.ui, 0), 0))
                      + 0.3 * (0.5 + (coalesce(s.ag, 0.5) - 0.5) * least(1, s.cr / 5.0))))::int end,
         s.si, s.sa, s.cr, round(s.ag, 2),
         (select array_agg(item_id order by coalesce(ra, 5) + coalesce(rb, 5) desc) from (select * from both_items order by coalesce(ra, 5) + coalesce(rb, 5) desc limit 6) t),
         (select array_agg(item_id) from (select item_id from both_items where ra >= 8 and rb >= 8 order by ra + rb desc limit 6) t)
    from s
$$;
grant execute on function public.taste_match(uuid, uuid) to anon, authenticated;

/* People whose taste is closest to yours: anyone sharing at least two albums or artists, scored, best first. Blocked people never appear. */
create or replace function public.similar_listeners(p_limit int default 20)
returns table (user_id uuid, score int, shared_items int, shared_artists int)
language sql stable set search_path = public as $$
  with mine as (select distinct l.item_id, ci.artist_id from logs l join catalog_items ci on ci.id = l.item_id where l.user_id = auth.uid()),
  cand as (
    select l.user_id, count(distinct l.item_id) filter (where l.item_id in (select item_id from mine))
                   + count(distinct ci.artist_id) filter (where ci.artist_id in (select artist_id from mine)) as overlap
      from logs l join catalog_items ci on ci.id = l.item_id
     where l.user_id <> auth.uid()
       and (l.item_id in (select item_id from mine) or ci.artist_id in (select artist_id from mine where artist_id is not null))
       and not exists (select 1 from blocks b where (b.blocker = auth.uid() and b.blocked = l.user_id) or (b.blocker = l.user_id and b.blocked = auth.uid()))
       and exists (select 1 from profiles p where p.id = l.user_id and p.banned_at is null)
     group by l.user_id
    having count(distinct l.item_id) filter (where l.item_id in (select item_id from mine))
         + count(distinct ci.artist_id) filter (where ci.artist_id in (select artist_id from mine)) >= 2
     order by 2 desc limit 200
  )
  select c.user_id, t.score, t.shared_items, t.shared_artists
    from cand c cross join lateral public.taste_match(auth.uid(), c.user_id) t
   where auth.uid() is not null
   order by t.score desc, t.shared_items desc
   limit least(p_limit, 50)
$$;
grant execute on function public.similar_listeners(int) to authenticated;

-- ---------------------------------------------------------------
-- Lists
-- ---------------------------------------------------------------
create table if not exists public.lists (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 100),
  description text not null default '' check (char_length(description) <= 1000),
  ranked boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists lists_owner on public.lists(owner, updated_at desc);

create table if not exists public.list_items (
  list_id uuid not null references public.lists(id) on delete cascade,
  item_id text not null references public.catalog_items(id) on delete cascade,
  position int not null default 0,
  note text not null default '' check (char_length(note) <= 280),
  added_at timestamptz not null default now(),
  primary key (list_id, item_id)
);
create index if not exists list_items_item on public.list_items(item_id);

alter table public.lists enable row level security;
alter table public.list_items enable row level security;
drop policy if exists "lists readable" on public.lists;
create policy "lists readable" on public.lists for select using (true);
drop policy if exists "make own lists" on public.lists;
create policy "make own lists" on public.lists for insert to authenticated with check (owner = auth.uid());
drop policy if exists "edit own lists" on public.lists;
create policy "edit own lists" on public.lists for update to authenticated using (owner = auth.uid()) with check (owner = auth.uid());
drop policy if exists "delete own lists" on public.lists;
create policy "delete own lists" on public.lists for delete to authenticated using (owner = auth.uid() or public.is_admin());
drop policy if exists "list items readable" on public.list_items;
create policy "list items readable" on public.list_items for select using (true);
drop policy if exists "fill own lists" on public.list_items;
create policy "fill own lists" on public.list_items for insert to authenticated with check (exists (select 1 from public.lists l where l.id = list_id and l.owner = auth.uid()));
drop policy if exists "edit own list items" on public.list_items;
create policy "edit own list items" on public.list_items for update to authenticated using (exists (select 1 from public.lists l where l.id = list_id and l.owner = auth.uid()));
drop policy if exists "remove own list items" on public.list_items;
create policy "remove own list items" on public.list_items for delete to authenticated using (exists (select 1 from public.lists l where l.id = list_id and l.owner = auth.uid()) or public.is_admin());
grant select on public.lists, public.list_items to anon, authenticated;
grant insert, update, delete on public.lists, public.list_items to authenticated;

-- New items go to the end, lists cap at 250, and editing a list bumps it to the top of its owner's lists.
create or replace function public.list_item_defaults() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if (select count(*) from list_items where list_id = new.list_id) >= 250 then raise exception 'A list can hold 250 items'; end if;
    new.position := coalesce((select max(position) + 1 from list_items where list_id = new.list_id), 0);
  end if;
  update lists set updated_at = now() where id = new.list_id;
  return new;
end $$;
drop trigger if exists list_item_defaults on public.list_items;
create trigger list_item_defaults before insert or update on public.list_items for each row execute function public.list_item_defaults();

do $$ begin
  drop trigger if exists block_banned on public.lists;
  create trigger block_banned before insert on public.lists for each row execute function public.block_banned();
  drop trigger if exists block_banned on public.list_items;
  create trigger block_banned before insert on public.list_items for each row execute function public.block_banned();
end $$;

/* Reorders a list in one call: p_items is the full new order. */
create or replace function public.reorder_list(p_list uuid, p_items text[])
returns void language plpgsql set search_path = public as $$
begin
  if not exists (select 1 from lists where id = p_list and owner = auth.uid()) then raise exception 'Not your list' using errcode = '42501'; end if;
  update list_items li set position = o.ord - 1
    from unnest(p_items) with ordinality as o(item_id, ord)
   where li.list_id = p_list and li.item_id = o.item_id;
end $$;
grant execute on function public.reorder_list(uuid, text[]) to authenticated;

-- List cards: owner, size and the first four covers, for grids of lists.
create or replace view public.list_cards with (security_invoker = true) as
select l.*, p.handle as owner_handle, p.name as owner_name, p.color as owner_color,
       (select count(*) from list_items li where li.list_id = l.id)::int as item_count,
       (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'title', c.title, 'type', c.type, 'artwork_url', c.artwork_url) order by li.position), '[]'::jsonb)
          from (select * from list_items where list_id = l.id order by position limit 4) li join catalog_items c on c.id = li.item_id) as preview
  from lists l join profiles p on p.id = l.owner;
grant select on public.list_cards to anon, authenticated;

-- ===== supabase/migrations/20261106000001_genres.sql =====
-- More genres for Apple's charts: K-pop, J-pop, Indian & Bollywood, Country, Soundtracks & Musicals. J-pop no longer lands in City Pop.
create or replace function public.melo_genre(apple_genre text)
returns text language sql immutable as $$
  select case
    when apple_genre is null then null
    when apple_genre ~* 'k-pop' then 'kpop'
    when apple_genre ~* 'j-pop|anime|j-rock|vocaloid' then 'jpop'
    when apple_genre ~* 'bollywood|indian|tamil|telugu|punjabi|hindi|bhangra' then 'indian'
    when apple_genre ~* 'country|americana|bluegrass' then 'country'
    when apple_genre ~* 'soundtrack|musical|original score|cast recording' then 'soundtrack'
    when apple_genre ~* 'hip-hop|rap' then 'hiphop'
    when apple_genre ~* 'r&b|soul' then 'rnb'
    when apple_genre ~* 'afro' then 'afro'
    when apple_genre ~* 'latin|reggaeton|urbano|salsa|bachata|regional mexicano|corrido' then 'latin'
    when apple_genre ~* 'city pop' then 'citypop'
    when apple_genre ~* 'brazil|mpb|bossa|samba|sertanejo|pagode' then 'brazil'
    when apple_genre ~* 'alternative|indie' then 'indie'
    when apple_genre ~* 'rock|metal|punk' then 'rock'
    when apple_genre ~* 'electronic|dance|house|techno' then 'electronic'
    when apple_genre ~* 'jazz' then 'jazz'
    when apple_genre ~* 'pop' then 'pop'
    when apple_genre ~* 'world|african' then 'afro'
    else null
  end
$$;

-- Wikimedia now serves thumbnails from thumb.wikimedia.org as well as upload.wikimedia.org. Accept both, Commons files only.
create or replace function public.set_artist_image(p_id text, p_url text, p_credit text default null, p_source text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode = '28000'; end if;
  if p_url is not null and p_url !~ '^https://(upload|thumb)\.wikimedia\.org/' then raise exception 'Unsupported image host'; end if;
  if p_source is not null and p_source !~ '^https://commons\.wikimedia\.org/' then p_source := null; end if;
  update artists set
    image_url = case when p_url is null then image_url else p_url end,
    image_credit = case when p_url is null then image_credit else left(p_credit, 300) end,
    image_source = case when p_url is null then image_source else p_source end,
    image_checked_at = now()
  where id = p_id
    and (public.is_admin() or (image_url is null and (image_checked_at is null or image_checked_at < now() - interval '30 days')));
end $$;

-- ===== supabase/migrations/20261107000001_library.sql =====
-- Melo's library: tens of thousands of artists and their full discographies, loaded in bulk by the Library job
-- (scripts/library.mts on GitHub Actions) using the service role. Covers and links come from Apple, bios and photos
-- from Wikipedia and Wikimedia Commons (credited), artist identity from Wikidata.

create extension if not exists pg_trgm with schema extensions;

alter table public.artists add column if not exists library_synced_at timestamptz;
alter table public.artists add column if not exists wikidata_id text check (wikidata_id ~ '^Q[0-9]+$');
alter table public.artists add column if not exists popularity int not null default 0;
alter table public.catalog_items add column if not exists popularity int not null default 0;

-- Substring search stays fast with hundreds of thousands of rows.
-- (Trigram indexes serve the ILIKE searches the apps send.)
create index if not exists artists_name_trgm on public.artists using gin (name extensions.gin_trgm_ops);
create index if not exists catalog_items_title_trgm on public.catalog_items using gin (title extensions.gin_trgm_ops);
create index if not exists catalog_items_artist_name_trgm on public.catalog_items using gin (artist_name extensions.gin_trgm_ops);
create index if not exists catalog_items_genre_pop on public.catalog_items (genre, popularity desc);
create index if not exists artists_pop on public.artists (popularity desc);
create index if not exists artists_library_synced on public.artists (library_synced_at nulls first);

-- Genre mosaics: the four most popular covers per genre, read straight off the (genre, popularity) index.
create or replace view public.genre_art with (security_invoker = true) as
select g.id as genre,
       array(select c.artwork_url from public.catalog_items c
              where c.genre = g.id and c.artwork_url is not null and c.type in ('album','show')
              order by c.popularity desc, c.created_at limit 4) as covers
  from public.genres g;
grant select on public.genre_art to anon, authenticated;

/*
  library_import(p) — one batch from the Library job.
  p = { artists: [{ apple_id, name, cc, genres[], wikidata_id, popularity, image_url, image_credit, image_source, wiki, synced }],
        albums:  [{ apple_id, artist_apple_id, type, title, artist_name, year, release_date, genre (Apple name), artwork_url, apple_url, track_count }] }
  Rules: an artist is matched by Apple id first, then by exact name among artists with no Apple id (the hand-picked ones).
  Nothing a person or admin set is overwritten: photos, bios and covers only fill gaps. Albums are matched by Apple id,
  then by title + artist, so the hand-picked albums are enriched instead of duplicated.
*/
-- New genres for the full library: Classical, Reggae & Dancehall, Blues, Folk & Singer-Songwriter, Gospel & Christian.
insert into public.genres (id, name) values ('classical', 'Classical'), ('reggae', 'Reggae & Dancehall'), ('blues', 'Blues'), ('folk', 'Folk & Singer-Songwriter'), ('gospel', 'Gospel & Christian') on conflict (id) do nothing;
create or replace function public.melo_genre(apple_genre text)
returns text language sql immutable as $fn$
  select case
    when apple_genre is null then null
    when apple_genre ~* 'classical|opera' then 'classical'
    when apple_genre ~* 'reggae|dancehall|ska|dub' then 'reggae'
    when apple_genre ~* 'blues' then 'blues'
    when apple_genre ~* 'gospel|christian' then 'gospel'
    when apple_genre ~* 'folk|singer/songwriter' then 'folk'
    when apple_genre ~* 'k-pop' then 'kpop'
    when apple_genre ~* 'j-pop|anime|j-rock|vocaloid' then 'jpop'
    when apple_genre ~* 'bollywood|indian|tamil|telugu|punjabi|hindi|bhangra' then 'indian'
    when apple_genre ~* 'country|americana|bluegrass' then 'country'
    when apple_genre ~* 'soundtrack|musical|original score|cast recording' then 'soundtrack'
    when apple_genre ~* 'hip-hop|rap' then 'hiphop'
    when apple_genre ~* 'r&b|soul' then 'rnb'
    when apple_genre ~* 'afro' then 'afro'
    when apple_genre ~* 'latin|reggaeton|urbano|salsa|bachata|regional mexicano|corrido' then 'latin'
    when apple_genre ~* 'city pop' then 'citypop'
    when apple_genre ~* 'brazil|mpb|bossa|samba|sertanejo|pagode' then 'brazil'
    when apple_genre ~* 'alternative|indie' then 'indie'
    when apple_genre ~* 'rock|metal|punk' then 'rock'
    when apple_genre ~* 'electronic|dance|house|techno' then 'electronic'
    when apple_genre ~* 'jazz' then 'jazz'
    when apple_genre ~* 'pop' then 'pop'
    when apple_genre ~* 'world|african' then 'afro'
    else null
  end
$fn$;

create or replace function public.library_import(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  a jsonb; r jsonb; v_id text; v_artist text; n_art int := 0; n_new_art int := 0; n_alb int := 0; n_new_alb int := 0; n_wiki int := 0;
begin
  for a in select * from jsonb_array_elements(coalesce(p->'artists', '[]')) loop
    if (a->>'apple_id') is null or coalesce(a->>'name', '') = '' then continue; end if;
    select id into v_id from artists where apple_id = (a->>'apple_id')::bigint;
    if v_id is null then
      select id into v_id from artists where apple_id is null and lower(name) = lower(a->>'name') limit 1;
    end if;
    if v_id is null then
      v_id := 'ar' || (a->>'apple_id');
      insert into artists (id, name, cc, genres, apple_id, source)
      values (v_id, left(a->>'name', 200), coalesce(nullif(a->>'cc', ''), ''),
              coalesce(array(select g from jsonb_array_elements_text(a->'genres') g where exists (select 1 from genres where id = g)), '{}'),
              (a->>'apple_id')::bigint, 'apple')
      on conflict (id) do nothing;
      n_new_art := n_new_art + 1;
    end if;
    update artists set
      apple_id = coalesce(apple_id, case when not exists (select 1 from artists x where x.apple_id = (a->>'apple_id')::bigint and x.id <> v_id) then (a->>'apple_id')::bigint end),
      wikidata_id = coalesce(wikidata_id, a->>'wikidata_id'),
      cc = case when coalesce(cc, '') = '' then coalesce(nullif(a->>'cc', ''), '') else cc end,
      genres = case when coalesce(cardinality(genres), 0) = 0 then coalesce(array(select g from jsonb_array_elements_text(a->'genres') g where exists (select 1 from genres where id = g)), '{}') else genres end,
      popularity = greatest(popularity, coalesce((a->>'popularity')::int, 0)),
      image_url = coalesce(image_url, a->>'image_url'),
      image_credit = case when image_url is null then left(a->>'image_credit', 300) else image_credit end,
      image_source = case when image_url is null then a->>'image_source' else image_source end,
      image_checked_at = case when a->>'image_url' is not null or (a->>'synced')::boolean then coalesce(image_checked_at, now()) else image_checked_at end,
      library_synced_at = case when (a->>'synced')::boolean then now() else library_synced_at end
    where id = v_id;
    n_art := n_art + 1;
    if coalesce(a->>'wiki', '') <> '' and char_length(a->>'wiki') between 20 and 20000 and v_id ~ '^[a-z0-9_-]+$' then
      insert into wiki_pages (key, body, rev) values ('a:' || v_id, a->>'wiki', 1) on conflict (key) do nothing;
      if found then n_wiki := n_wiki + 1; end if;
    end if;
  end loop;

  for r in select * from jsonb_array_elements(coalesce(p->'albums', '[]')) loop
    if (r->>'apple_id') is null or coalesce(r->>'title', '') = '' then continue; end if;
    select id into v_artist from artists where apple_id = (r->>'artist_apple_id')::bigint;
    if v_artist is null then continue; end if;
    -- Already in Melo under this Apple id: fill gaps only.
    select id into v_id from catalog_items where apple_id = (r->>'apple_id')::bigint;
    if v_id is null then
      select id into v_id from catalog_items where artist_id = v_artist and lower(title) = lower(r->>'title') and type = 'album' limit 1;
    end if;
    if v_id is null then
      v_id := 'am' || (r->>'apple_id');
      insert into catalog_items (id, type, title, artist_id, artist_name, year, cc, genre, source, apple_id, artwork_url, apple_url, release_date, track_count, popularity)
      values (v_id, 'album', left(r->>'title', 200), v_artist, left(coalesce(r->>'artist_name', ''), 200),
              case when (r->>'year') ~ '^[0-9]{4}$' and (r->>'year')::int between 1900 and 2100 then (r->>'year')::int end,
              coalesce((select cc from artists where id = v_artist), ''), melo_genre(r->>'genre'), 'apple', (r->>'apple_id')::bigint,
              case when r->>'artwork_url' ~ '^https://is[0-9]+-ssl\.mzstatic\.com/' then r->>'artwork_url' end,
              case when r->>'apple_url' ~ '^https://(music|itunes)\.apple\.com/' then r->>'apple_url' end,
              nullif(r->>'release_date', '')::date, nullif(r->>'track_count', '')::int, coalesce((r->>'popularity')::int, 0))
      on conflict (id) do nothing;
      n_new_alb := n_new_alb + 1;
    else
      update catalog_items set
        artwork_url = coalesce(artwork_url, case when r->>'artwork_url' ~ '^https://is[0-9]+-ssl\.mzstatic\.com/' then r->>'artwork_url' end),
        apple_url = coalesce(apple_url, case when r->>'apple_url' ~ '^https://(music|itunes)\.apple\.com/' then r->>'apple_url' end),
        release_date = coalesce(release_date, nullif(r->>'release_date', '')::date),
        track_count = coalesce(track_count, nullif(r->>'track_count', '')::int),
        genre = coalesce(genre, melo_genre(r->>'genre')),
        popularity = greatest(popularity, coalesce((r->>'popularity')::int, 0)),
        apple_id = coalesce(apple_id, case when not exists (select 1 from catalog_items x where x.apple_id = (r->>'apple_id')::bigint) then (r->>'apple_id')::bigint end)
      where id = v_id;
    end if;
    n_alb := n_alb + 1;
  end loop;
  return jsonb_build_object('artists', n_art, 'new_artists', n_new_art, 'albums', n_alb, 'new_albums', n_new_alb, 'wiki', n_wiki);
end $$;

-- Which of these Apple artist ids were synced within the last p_days (so the job can resume where it left off).
create or replace function public.library_synced(p_ids bigint[], p_days int default 60)
returns setof bigint language sql stable security definer set search_path = public as $$
  select apple_id from artists where apple_id = any(p_ids) and library_synced_at > now() - make_interval(days => p_days)
$$;

create or replace function public.library_stats()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'artists', (select count(*) from artists),
    'artists_synced', (select count(*) from artists where library_synced_at is not null),
    'artists_with_photo', (select count(*) from artists where image_url is not null),
    'albums', (select count(*) from catalog_items where type = 'album'),
    'albums_with_art', (select count(*) from catalog_items where type = 'album' and artwork_url is not null),
    'artist_bios', (select count(*) from wiki_pages where key like 'a:%'),
    'database_mb', (select round(pg_database_size(current_database()) / 1048576.0))
  )
$$;

-- Only the Library job (service role) may call these.
revoke all on function public.library_import(jsonb) from public, anon, authenticated;
revoke all on function public.library_synced(bigint[], int) from public, anon, authenticated;
revoke all on function public.library_stats() from public, anon, authenticated;
grant execute on function public.library_import(jsonb) to service_role;
grant execute on function public.library_synced(bigint[], int) to service_role;
grant execute on function public.library_stats() to service_role;

-- ===== supabase/seed.sql =====
-- Generated by scripts/gen-seed.mjs. Do not edit by hand.
insert into public.genres (id,name) values
('hiphop','Hip-hop'),
('rnb','R&B'),
('pop','Pop'),
('afro','Afrobeat & Afrobeats'),
('latin','Latin'),
('rock','Rock & Alternative'),
('electronic','Electronic'),
('citypop','City Pop'),
('brazil','Brazilian'),
('mbalax','Mbalax'),
('indie','Indie'),
('jazz','Jazz & Beyond'),
('kpop','K-pop'),
('jpop','J-pop'),
('country','Country'),
('reggae','Reggae & Dancehall'),
('blues','Blues'),
('folk','Folk & Singer-Songwriter'),
('gospel','Gospel & Christian'),
('classical','Classical'),
('indian','Indian & Bollywood'),
('soundtrack','Soundtracks & Musicals'),
('podcasts','Music Podcasts')
on conflict (id) do update set name=excluded.name;

insert into public.artists (id,name,cc,genres) values
('kendrick','Kendrick Lamar','US',array['hiphop']::text[]),
('charli','Charli xcx','GB',array['pop','electronic']::text[]),
('frank','Frank Ocean','US',array['rnb']::text[]),
('madvillain','Madvillain','US',array['hiphop']::text[]),
('fela','Fela Kuti','NG',array['afro']::text[]),
('badbunny','Bad Bunny','PR',array['latin']::text[]),
('radiohead','Radiohead','GB',array['rock','electronic']::text[]),
('mariya','Mariya Takeuchi','JP',array['citypop']::text[]),
('sza','SZA','US',array['rnb']::text[]),
('tems','Tems','NG',array['afro','rnb']::text[]),
('rosalia','Rosalía','ES',array['pop','latin']::text[]),
('burna','Burna Boy','NG',array['afro']::text[]),
('youssou','Youssou N''Dour','SN',array['mbalax']::text[]),
('hyukoh','HYUKOH','KR',array['indie','rock']::text[]),
('beyonce','Beyoncé','US',array['rnb','pop']::text[]),
('fleetwood','Fleetwood Mac','GB',array['rock']::text[]),
('daftpunk','Daft Punk','FR',array['electronic']::text[]),
('jorgeben','Jorge Ben Jor','BR',array['brazil']::text[]),
('tyler','Tyler, the Creator','US',array['hiphop']::text[]),
('lauryn','Lauryn Hill','US',array['hiphop','rnb']::text[]),
('arooj','Arooj Aftab','PK',array['jazz']::text[]),
('amy','Amy Winehouse','GB',array['rnb','jazz']::text[]),
('davido','Davido','NG',array['afro']::text[]),
('karolg','Karol G','CO',array['latin']::text[])
on conflict (id) do update set name=excluded.name, cc=excluded.cc, genres=excluded.genres;

insert into public.catalog_items (id,type,title,artist_id,artist_name,year,cc,genre,source) values
('gnx','album','GNX','kendrick','Kendrick Lamar',2024,'US','hiphop','seed'),
('tpab','album','To Pimp a Butterfly','kendrick','Kendrick Lamar',2015,'US','hiphop','seed'),
('damn','album','DAMN.','kendrick','Kendrick Lamar',2017,'US','hiphop','seed'),
('brat','album','BRAT','charli','Charli xcx',2024,'GB','pop','seed'),
('blonde','album','Blonde','frank','Frank Ocean',2016,'US','rnb','seed'),
('orange','album','channel ORANGE','frank','Frank Ocean',2012,'US','rnb','seed'),
('madvillainy','album','Madvillainy','madvillain','Madvillain',2004,'US','hiphop','seed'),
('zombie','album','Zombie','fela','Fela Kuti',1976,'NG','afro','seed'),
('uvst','album','Un Verano Sin Ti','badbunny','Bad Bunny',2022,'PR','latin','seed'),
('dtmf','album','Debí Tirar Más Fotos','badbunny','Bad Bunny',2025,'PR','latin','seed'),
('okc','album','OK Computer','radiohead','Radiohead',1997,'GB','rock','seed'),
('kida','album','Kid A','radiohead','Radiohead',2000,'GB','rock','seed'),
('inrainbows','album','In Rainbows','radiohead','Radiohead',2007,'GB','rock','seed'),
('variety','album','Variety','mariya','Mariya Takeuchi',1984,'JP','citypop','seed'),
('ctrl','album','Ctrl','sza','SZA',2017,'US','rnb','seed'),
('sos','album','SOS','sza','SZA',2022,'US','rnb','seed'),
('bitw','album','Born in the Wild','tems','Tems',2024,'NG','afro','seed'),
('elmal','album','El Mal Querer','rosalia','Rosalía',2018,'ES','pop','seed'),
('motomami','album','MOTOMAMI','rosalia','Rosalía',2022,'ES','pop','seed'),
('giant','album','African Giant','burna','Burna Boy',2019,'NG','afro','seed'),
('tall','album','Twice as Tall','burna','Burna Boy',2020,'NG','afro','seed'),
('immigres','album','Immigrés','youssou','Youssou N''Dour',1984,'SN','mbalax','seed'),
('h23','album','23','hyukoh','HYUKOH',2017,'KR','indie','seed'),
('lemonade','album','Lemonade','beyonce','Beyoncé',2016,'US','rnb','seed'),
('renaissance','album','Renaissance','beyonce','Beyoncé',2022,'US','pop','seed'),
('rumours','album','Rumours','fleetwood','Fleetwood Mac',1977,'GB','rock','seed'),
('discovery','album','Discovery','daftpunk','Daft Punk',2001,'FR','electronic','seed'),
('ram','album','Random Access Memories','daftpunk','Daft Punk',2013,'FR','electronic','seed'),
('africabrasil','album','África Brasil','jorgeben','Jorge Ben Jor',1976,'BR','brazil','seed'),
('igor','album','IGOR','tyler','Tyler, the Creator',2019,'US','hiphop','seed'),
('miseducation','album','The Miseducation of Lauryn Hill','lauryn','Lauryn Hill',1998,'US','hiphop','seed'),
('vulture','album','Vulture Prince','arooj','Arooj Aftab',2021,'PK','jazz','seed'),
('b2b','album','Back to Black','amy','Amy Winehouse',2006,'GB','rnb','seed'),
('timeless','album','Timeless','davido','Davido',2023,'NG','afro','seed'),
('msb','album','Mañana Será Bonito','karolg','Karol G',2023,'CO','latin','seed'),
('songexploder','show','Song Exploder',null,'Hrishikesh Hirway',null,'US','podcasts','seed'),
('switchedonpop','show','Switched on Pop',null,'Nate Sloan & Charlie Harding',null,'US','podcasts','seed'),
('popcast','show','Popcast',null,'The New York Times',null,'US','podcasts','seed'),
('dissect','show','Dissect',null,'Cole Cuchna',null,'US','podcasts','seed'),
('brokenrecord','show','Broken Record',null,'Rick Rubin, Malcolm Gladwell & Bruce Headlam',null,'US','podcasts','seed')
on conflict (id) do update set title=excluded.title, artist_name=excluded.artist_name, year=excluded.year, genre=excluded.genre;

-- Artwork for the hand-picked catalog
update public.catalog_items c set artwork_url = coalesce(c.artwork_url, v.art), apple_url = coalesce(c.apple_url, v.url),
  release_date = coalesce(c.release_date, v.rd::date), track_count = coalesce(c.track_count, v.tc::int),
  apple_id = case when c.apple_id is null and not exists (select 1 from public.catalog_items x where x.apple_id = v.aid::bigint) then v.aid::bigint else c.apple_id end
from (values
('gnx',1781316864,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/54/28/14/54281424-eece-0935-299d-fdd2ab403f92/24UM1IM28978.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/gnx/1781316864?uo=4','2024-11-21',12),
('tpab',1440871877,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/b5/a6/91/b5a69171-5232-3d5b-9c15-8963802f83dd/15UMGIM15814.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/to-pimp-a-butterfly/1440871877?uo=4','2015-03-15',17),
('damn',1440881722,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/ab/16/ef/ab16efe9-e7f1-66ec-021c-5592a23f0f9e/17UMGIM88793.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/damn/1440881722?uo=4','2017-04-14',15),
('brat',1739079974,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/88/4e/63/884e6321-ad41-aab1-f6f0-20efcafcfd55/075679666130.jpg/600x600bb.jpg','https://music.apple.com/us/album/brat/1739079974?uo=4','2024-06-07',15),
('blonde',1146195596,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/bb/45/68/bb4568f3-68cd-619d-fbcb-4e179916545d/BlondCover-Final.jpg/600x600bb.jpg','https://music.apple.com/us/album/blonde/1146195596?uo=4','2016-08-20',17),
('orange',1440765580,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/04/f8/63/04f863fc-2852-604f-c910-a97ac069506b/12UMGIM40339.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/channel-orange/1440765580?uo=4','2012-07-10',17),
('madvillainy',887699504,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/2d/33/99/2d33992f-4550-269a-bab2-a2558996e5c3/816.jpg/600x600bb.jpg','https://music.apple.com/us/album/madvillainy/887699504?uo=4','2004-03-23',22),
('zombie',559710299,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/6b/aa/9b/6baa9b5e-d508-63ac-7327-e29043205984/720841206194_Cover.jpg/600x600bb.jpg','https://music.apple.com/us/album/zombie/559710299?uo=4','1977-01-01',4),
('uvst',1622045624,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/3e/04/eb/3e04ebf6-370f-f59d-ec84-2c2643db92f1/196626945068.jpg/600x600bb.jpg','https://music.apple.com/us/album/un-verano-sin-ti/1622045624?uo=4','2022-05-06',23),
('dtmf',1787022393,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/90/5e/7e/905e7ed5-a8fa-a8f3-cd06-0028fdf3afaa/199066342442.jpg/600x600bb.jpg','https://music.apple.com/us/album/deb%C3%AD-tirar-m%C3%A1s-fotos/1787022393?uo=4','2025-01-05',17),
('okc',1097861387,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/07/60/ba/0760ba0f-148c-b18f-d0ff-169ee96f3af5/634904078164.png/600x600bb.jpg','https://music.apple.com/us/album/ok-computer/1097861387?uo=4','1997-05-21',12),
('kida',1097862870,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/bd/8e/13/bd8e1358-b367-a689-cb84-cebd0b067dc4/634904078263.png/600x600bb.jpg','https://music.apple.com/us/album/kid-a/1097862870?uo=4','2000-10-02',11),
('inrainbows',1109714933,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/dd/50/c7/dd50c790-99ac-d3d0-5ab8-e3891fb8fd52/634904032463.png/600x600bb.jpg','https://music.apple.com/us/album/in-rainbows/1109714933?uo=4','2007-10-10',10),
('variety',1591437245,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/c9/8c/a6/c98ca691-2006-6116-81f6-52ec22f5e25c/825646183807.jpg/600x600bb.jpg','https://music.apple.com/jp/album/variety-30th-anniversary-edition/1591437245?uo=4','2014-11-19',18),
('ctrl',1239977075,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/a2/bc/ad/a2bcad46-b389-4be1-8bac-5a0959b0b8e4/886446548449.jpg/600x600bb.jpg','https://music.apple.com/us/album/ctrl/1239977075?uo=4','2017-06-09',14),
('sos',1658650093,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/62/93/13/6293132e-20ff-67ab-3d1f-96bb6797a6ba/196589564955.jpg/600x600bb.jpg','https://music.apple.com/us/album/sos/1658650093?uo=4','2022-12-09',23),
('bitw',1750361972,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/11/d4/91/11d4914d-4d97-91e8-e9db-690e0951f11c/196871994477.jpg/600x600bb.jpg','https://music.apple.com/us/album/born-in-the-wild/1750361972?uo=4','2024-06-06',18),
('elmal',1436309944,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/2c/55/e1/2c55e13f-15d8-1c7c-1826-c5fa55deaa8f/886447217139.jpg/600x600bb.jpg','https://music.apple.com/us/album/el-mal-querer/1436309944?uo=4','2018-11-02',11),
('motomami',1607918350,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/5b/da/8d/5bda8d04-7f2f-4417-12a0-e039dd011152/886449800193.jpg/600x600bb.jpg','https://music.apple.com/us/album/motomami/1607918350?uo=4','2022-03-18',16),
('giant',1743940966,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/6c/f1/b9/6cf1b924-e42b-99cd-ef22-0d8b4c44f372/ticket.bmscjchf.jpg/600x600bb.jpg','https://music.apple.com/us/album/african-giant/1743940966?uo=4','2019-07-24',19),
('tall',1527617123,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a6/cd/68/a6cd68db-7fe1-f0bb-a604-9978b52aa42e/075679804952.jpg/600x600bb.jpg','https://music.apple.com/us/album/twice-as-tall/1527617123?uo=4','2020-08-12',15),
('immigres',451472765,'https://is1-ssl.mzstatic.com/image/thumb/Music/37/2f/35/mzi.mwvvrzdl.jpg/600x600bb.jpg','https://music.apple.com/us/album/immigr%C3%A9s/451472765?uo=4','1985-01-01',4),
('h23',1450778313,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/20/de/43/20de43fe-733e-3734-cab9-7bd787411260/Cover_HYUKOH_23.jpg/600x600bb.jpg','https://music.apple.com/us/album/23/1450778313?uo=4','2017-04-24',12),
('lemonade',1460471924,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/3b/3c/65/3b3c6590-55e0-9a55-2e1d-96af51343117/886447691168.jpg/600x600bb.jpg','https://music.apple.com/us/album/lemonade/1460471924?uo=4','2016-04-23',15),
('renaissance',1636789969,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/fe/ba/43/feba43be-99e8-ad8c-9fad-1bfdea7a4e98/196589344267.jpg/600x600bb.jpg','https://music.apple.com/us/album/renaissance/1636789969?uo=4','2022-07-29',16),
('rumours',594061854,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/4d/13/ba/4d13bac3-d3d5-7581-2c74-034219eadf2b/081227970949.jpg/600x600bb.jpg','https://music.apple.com/us/album/rumours/594061854?uo=4','1977-02-04',11),
('discovery',697194953,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/fd/4a/77/fd4a77db-0ebc-d043-41a2-f32fa1bb0fb4/dj.qrikkdwj.jpg/600x600bb.jpg','https://music.apple.com/us/album/discovery/697194953?uo=4','2001-03-12',14),
('ram',617154241,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/e8/43/5f/e8435ffa-b6b9-b171-40ab-4ff3959ab661/886443919266.jpg/600x600bb.jpg','https://music.apple.com/us/album/random-access-memories/617154241?uo=4','2013-05-17',14),
('africabrasil',1444050820,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/fe/8f/08/fe8f0815-5573-0fd9-bc5d-3d6a69841d97/07UMGIM12579.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/africa-brasil/1444050820?uo=4','1976-01-01',11),
('igor',1463409338,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/0c/06/05/0c060581-6242-6a2a-a677-20170f2cf8da/886447710180.jpg/600x600bb.jpg','https://music.apple.com/us/album/igor/1463409338?uo=4','2019-05-17',12),
('miseducation',1276760743,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/09/6b/55/096b55c4-ee8f-23bd-df8f-0ca0821f3028/886446727189.jpg/600x600bb.jpg','https://music.apple.com/us/album/the-miseducation-of-lauryn-hill/1276760743?uo=4','1998-08-19',16),
('vulture',1598994270,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/e7/ed/f0/e7edf00e-3cee-d8d1-d6ee-d4f11fc11831/21UM1IM51529.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/vulture-prince/1598994270?uo=4','2021-04-23',7),
('b2b',1440856219,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/cf/3f/09/cf3f0994-980d-d8ed-088d-ae89af256b73/15UMGIM24224.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/back-to-black/1440856219?uo=4','2006-10-27',11),
('timeless',1675379314,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/40/12/87/4012878d-d267-09b8-7fe0-8c3fd8fdf169/886449553617.jpg/600x600bb.jpg','https://music.apple.com/us/album/timeless/1675379314?uo=4','2023-03-30',17),
('msb',1670245862,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/9b/01/44/9b0144e6-21ae-b53f-2b25-ef6c594b18a3/22UM1IM38716.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/ma%C3%B1ana-ser%C3%A1-bonito/1670245862?uo=4','2023-02-24',17),
('songexploder',788236947,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/05/7b/35/057b3588-c74c-0334-d8ef-c6b8166d4afc/mza_12324100546486323942.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/song-exploder/id788236947?uo=4','2026-11-25',383),
('switchedonpop',934552872,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/d0/23/60/d02360bb-d259-0b5a-9a36-191fc0b9ada7/mza_16956768187482662583.jpeg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/switched-on-pop/id934552872?uo=4','2026-11-17',563),
('popcast',120315823,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/ed/61/f3/ed61f32a-d457-8cda-3444-d4c6bece6e33/mza_11706990639249263276.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/popcast/id120315823?uo=4','2026-11-20',593),
('dissect',1143845868,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/3e/d8/f5/3ed8f5f4-4113-9049-ddf9-6900d2d2969d/mza_6863756797238193337.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/dissect/id1143845868?uo=4','2026-11-24',349),
('brokenrecord',1610613142,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/97/31/bc/9731bc77-e43b-a9bd-483d-fec1ea73d379/mza_15957777511186071295.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/broken-record/id1610613142?uo=4','2024-06-05',105)
) v(id, aid, art, url, rd, tc) where c.id = v.id;

-- Artists from Apple's charts
insert into public.artists (id,name,cc,genres,apple_id,source)
select v.id, v.name, '', v.genres, v.aid, 'apple' from (values
('ar996166916','Anuel AA',array['latin']::text[],996166916::bigint),
('ar957498371','YFN Lucci',array['hiphop']::text[],957498371::bigint),
('ar1276656483','Lil Baby',array['hiphop']::text[],1276656483::bigint),
('ar979458609','Olivia Rodrigo',array['pop']::text[],979458609::bigint),
('ar271256','Drake',array['rnb']::text[],271256::bigint),
('ar1662748050','Belly Gang Kushington',array['hiphop']::text[],1662748050::bigint),
('ar328583953','Noah Kahan',array['indie']::text[],328583953::bigint),
('ar1140623439','Rod Wave',array['hiphop']::text[],1140623439::bigint),
('ar2084011','Vince Guaraldi Trio',array['soundtrack']::text[],2084011::bigint),
('ar1493554874','Silent Chills',array[]::text[],1493554874::bigint),
('ar829142092','Morgan Wallen',array['country']::text[],829142092::bigint),
('ar993038489','SleepTherapy',array[]::text[],993038489::bigint),
('ar799597','Michael Bublé',array[]::text[],799597::bigint),
('ar1482508209','BigXthaPlug',array['hiphop']::text[],1482508209::bigint),
('ar198431322','Jhené Aiko',array['rnb']::text[],198431322::bigint),
('ar1487253329','Olivia Dean',array['pop']::text[],1487253329::bigint),
('ar1436413980','Zach Bryan',array['country']::text[],1436413980::bigint),
('ar940778269','Baby Lullaby Academy',array[]::text[],940778269::bigint),
('ar159260351','Taylor Swift',array['pop']::text[],159260351::bigint),
('ar1820264140','KPop Demon Hunters Cast, HUNTR/X & Saja Boys',array['kpop']::text[],1820264140::bigint),
('ar1237012992','Don Toliver',array['hiphop']::text[],1237012992::bigint),
('ar1712935965','Raq baby',array['hiphop']::text[],1712935965::bigint),
('ar1384373733','Ella Langley',array['country']::text[],1384373733::bigint),
('ar1733956832','Ms. Rachel',array[]::text[],1733956832::bigint),
('ar1450554836','Gracie Abrams',array['pop']::text[],1450554836::bigint),
('ar1210275020','Steve Lacy',array['indie']::text[],1210275020::bigint),
('ar412778295','Ariana Grande',array['pop']::text[],412778295::bigint),
('ar1793284156','Mack Geiger',array['country']::text[],1793284156::bigint),
('ar689177365','Babyface Ray',array['hiphop']::text[],689177365::bigint),
('ar329027198','Lin-Manuel Miranda, Leslie Odom, Jr., Phillipa Soo, Daveed Diggs & Christopher Jackson',array['soundtrack']::text[],329027198::bigint),
('ar666648192','PARTYNEXTDOOR & Drake',array['rnb']::text[],666648192::bigint),
('ar1223869670','Remi Wolf',array['pop']::text[],1223869670::bigint),
('ar1456620250','Pooh Shiesty',array['hiphop']::text[],1456620250::bigint),
('ar128050210','Future',array['hiphop']::text[],128050210::bigint),
('ar91853','Mariah Carey',array['rnb']::text[],91853::bigint),
('ar1341828470','Fontaines D.C.',array['indie']::text[],1341828470::bigint),
('ar1533522190','Cheema Y & Gur Sidhu',array[]::text[],1533522190::bigint),
('ar1745678083','SIENNA SPIRO',array['pop']::text[],1745678083::bigint),
('ar446274578','Rain Sounds',array['afro']::text[],446274578::bigint),
('ar27496674','James Blunt',array['pop']::text[],27496674::bigint),
('ar78500','U2',array['indie']::text[],78500::bigint),
('ar1883403','Kings of Leon',array['indie']::text[],1883403::bigint),
('ar697833299','Phoebe Bridgers',array['indie']::text[],697833299::bigint),
('ar471260289','Harry Styles',array['pop']::text[],471260289::bigint),
('ar167376669','Skepta',array['hiphop']::text[],167376669::bigint),
('ar1524860782','Benj Pasek & Justin Paul, Hugh Jackman',array['soundtrack']::text[],1524860782::bigint),
('ar13653352','Take That',array['pop']::text[],13653352::bigint),
('ar261686','RAYE',array['pop']::text[],261686::bigint),
('ar56747388','Chip',array['hiphop']::text[],56747388::bigint),
('ar924923478','2Baba',array[]::text[],924923478::bigint),
('ar62820413','Arctic Monkeys',array['indie']::text[],62820413::bigint),
('ar456023325','Kristen Anderson-Lopez & Robert Lopez, Idina Menzel, Kristen Bell & Christophe Beck',array['soundtrack']::text[],456023325::bigint),
('ar284363062','Carly Rae Jepsen',array['pop']::text[],284363062::bigint),
('ar183313439','Ed Sheeran',array['pop']::text[],183313439::bigint),
('ar1765924916','ADÉLA',array['pop']::text[],1765924916::bigint),
('ar115433','Peter Gabriel',array['rock']::text[],115433::bigint),
('ar867607626','Bugzy Malone',array['hiphop']::text[],867607626::bigint),
('ar28721078','Sia',array['pop']::text[],28721078::bigint),
('ar1249595','The Rolling Stones',array['rock']::text[],1249595::bigint),
('ar389401008','Olamide',array['afro']::text[],389401008::bigint),
('ar1571944412','FOLA',array['afro']::text[],1571944412::bigint),
('ar1466080951','Seyi Vibez',array['afro']::text[],1466080951::bigint),
('ar1304716885','Rema',array['afro']::text[],1304716885::bigint),
('ar1436064480','Asake',array['afro']::text[],1436064480::bigint),
('ar1548010465','BhadBoi OML',array['afro']::text[],1548010465::bigint),
('ar1459319359','OMAH LAY',array['afro']::text[],1459319359::bigint),
('ar1525349313','T.I BLAZE',array['afro']::text[],1525349313::bigint),
('ar1663972108','Tml Vibez',array['afro']::text[],1663972108::bigint),
('ar1842475980','scottyolorin',array['afro']::text[],1842475980::bigint),
('ar1033968464','Blaqbonez',array['afro']::text[],1033968464::bigint),
('ar1347142581','BNXN',array['afro']::text[],1347142581::bigint),
('ar309335750','Wizkid',array['afro']::text[],309335750::bigint),
('ar514017875','Phyno',array['afro']::text[],514017875::bigint),
('ar1456464026','Victony',array['afro']::text[],1456464026::bigint),
('ar1680875385','Mavo',array['afro']::text[],1680875385::bigint),
('ar1437009453','Fireboy DML',array['afro']::text[],1437009453::bigint),
('ar1718414006','Zaylevelten',array['hiphop']::text[],1718414006::bigint),
('ar1688474315','Boy Muller',array['afro']::text[],1688474315::bigint),
('ar1236267297','Gunna',array['hiphop']::text[],1236267297::bigint),
('ar1528869332','Greatman Takit',array[]::text[],1528869332::bigint),
('ar1536429348','Ayra Starr',array['afro']::text[],1536429348::bigint),
('ar597214610','Anitta',array['latin']::text[],597214610::bigint),
('ar36270','Vários intérpretes',array[]::text[],36270::bigint),
('ar1451633044','Som De Chuva e Trovoadas',array[]::text[],1451633044::bigint),
('ar173410059','IZA',array['pop']::text[],173410059::bigint),
('ar1198758946','Jão',array['pop']::text[],1198758946::bigint),
('ar1627313242','Felipe e Rodrigo',array['brazil']::text[],1627313242::bigint),
('ar1337429178','Barulho De Chuva',array[]::text[],1337429178::bigint),
('ar20044','Madonna',array['pop']::text[],20044::bigint),
('ar1458516589','João Gomes, Mestrinho & Jota.pê',array['brazil']::text[],1458516589::bigint),
('ar883131348','BTS',array['pop']::text[],883131348::bigint),
('ar157738712','Orochi & Mc GP',array['hiphop']::text[],157738712::bigint),
('ar331122','Vários intérpretes',array['brazil']::text[],331122::bigint),
('ar464835513','Tinashe',array['pop']::text[],464835513::bigint),
('ar377492004','Marina Sena',array['pop']::text[],377492004::bigint),
('ar1424342162','Slayyyter',array['pop']::text[],1424342162::bigint),
('ar1294854589','Chuva Para Dormir',array[]::text[],1294854589::bigint),
('ar723844870','Marília Mendonça',array['brazil']::text[],723844870::bigint),
('ar589477027','Henrique & Juliano',array['brazil']::text[],589477027::bigint),
('ar1494828149','Som De Chuva E Tempestades',array['electronic']::text[],1494828149::bigint),
('ar1173165419','Matuê',array['hiphop']::text[],1173165419::bigint),
('ar1444637054','Ícaro e Gilmar, Xand Avião, Humberto & Ronaldo & Zé Vaqueiro',array[]::text[],1444637054::bigint),
('ar1065981054','Billie Eilish',array['indie']::text[],1065981054::bigint),
('ar1171421960','Pabllo Vittar',array['pop']::text[],1171421960::bigint),
('ar390647681','Sabrina Carpenter',array['pop']::text[],390647681::bigint),
('ar573502408','PRISCILLA',array['pop']::text[],573502408::bigint),
('ar277293880','Lady Gaga',array['pop']::text[],277293880::bigint),
('ar435966642','TAEYEON',array['kpop']::text[],435966642::bigint),
('ar1091407312','Liniker',array['brazil']::text[],1091407312::bigint),
('ar419624008','Pablo',array[]::text[],419624008::bigint),
('ar1508635562','Natanzinho Lima',array[]::text[],1508635562::bigint),
('ar464296584','Lana Del Rey',array['pop']::text[],464296584::bigint),
('ar783852351','Felipe Araújo',array['brazil']::text[],783852351::bigint),
('ar1442094707','Grupo Menos É Mais',array[]::text[],1442094707::bigint),
('ar962221033','Mrs. GREEN APPLE',array['rock']::text[],962221033::bigint),
('ar74456960','スピッツ',array['rock']::text[],74456960::bigint),
('ar555230743','Hey! Say! JUMP',array['jpop']::text[],555230743::bigint),
('ar1772019148','Snow Man',array['jpop']::text[],1772019148::bigint),
('ar1304823362','Stray Kids',array['kpop']::text[],1304823362::bigint),
('ar1104839687','ちゃんみな',array['jpop']::text[],1104839687::bigint),
('ar1649344367','Travis Japan',array['jpop']::text[],1649344367::bigint),
('ar1579021180','BE:FIRST',array['jpop']::text[],1579021180::bigint),
('ar1486113150','藤井 風',array['pop']::text[],1486113150::bigint),
('ar923192068','Relax α Wave',array[]::text[],923192068::bigint),
('ar1792783458','HANA',array['jpop']::text[],1792783458::bigint),
('ar252239625','ONE OK ROCK',array['rock']::text[],252239625::bigint),
('ar422510610','RELAX WORLD',array[]::text[],422510610::bigint),
('ar1554819302','Yvng Patra',array['hiphop']::text[],1554819302::bigint),
('ar302361237','back number',array['jpop']::text[],302361237::bigint),
('ar1187144298','α Healing',array['soundtrack']::text[],1187144298::bigint),
('ar6816826384','KAITO',array['jpop']::text[],6816826384::bigint),
('ar530814268','米津玄師',array['jpop']::text[],530814268::bigint),
('ar1356706755','M!LK',array['jpop']::text[],1356706755::bigint),
('ar18756224','宇多田ヒカル',array['jpop']::text[],18756224::bigint),
('ar428909573','Mr.Children',array['jpop']::text[],428909573::bigint),
('ar1838696637','STARGLOW',array['jpop']::text[],1838696637::bigint),
('ar960568308','Official髭男dism',array['jpop']::text[],960568308::bigint),
('ar1487570516','Vaundy',array['rock']::text[],1487570516::bigint),
('ar635154255','aiko',array['jpop']::text[],635154255::bigint),
('ar6798112601','超かぐや姫!',array['jpop']::text[],6798112601::bigint),
('ar1734748690','ピカブー',array[]::text[],1734748690::bigint),
('ar252312257','サカナクション',array['rock']::text[],252312257::bigint),
('ar318754656','BIGBANG',array['pop']::text[],318754656::bigint),
('ar998838184','키드밀리 & OKASHII',array['hiphop']::text[],998838184::bigint),
('ar722071359','씨잼',array['hiphop']::text[],722071359::bigint),
('ar365442996','검정치마',array['indie']::text[],365442996::bigint),
('ar1265125493','양홍원',array['kpop']::text[],1265125493::bigint),
('ar1587319780','오월오일',array['rock']::text[],1587319780::bigint),
('ar1208839599','NCT DREAM',array['kpop']::text[],1208839599::bigint),
('ar1451173894','Unofficialboyy',array['hiphop']::text[],1451173894::bigint),
('ar1210027731','Colde',array['kpop']::text[],1210027731::bigint),
('ar1812849650','SYSTEM SEOUL',array['hiphop']::text[],1812849650::bigint),
('ar1406242696','로제',array['kpop']::text[],1406242696::bigint),
('ar918231350','저스틴 허위츠, 벤지 파섹, 저스틴 노블 폴, 엠마 스톤 & 라이언 고슬링',array[]::text[],918231350::bigint),
('ar1635469693','뉴진스',array['kpop']::text[],1635469693::bigint),
('ar887777364','창모',array['hiphop']::text[],887777364::bigint),
('ar1044952521','식케이 & 릴 모쉬핏',array['hiphop']::text[],1044952521::bigint),
('ar6828416071','Riggy',array['hiphop']::text[],6828416071::bigint),
('ar1477295619','wave to earth',array['indie']::text[],1477295619::bigint),
('ar1585441872','플로우뮤직',array[]::text[],1585441872::bigint),
('ar1073594183','재지팩트',array['hiphop']::text[],1073594183::bigint),
('ar913944','제니',array['kpop']::text[],913944::bigint),
('ar1831651635','코르티스',array['kpop']::text[],1831651635::bigint),
('ar320569549','Justin Bieber',array['pop']::text[],320569549::bigint),
('ar1613668993','한로로',array['rock']::text[],1613668993::bigint),
('ar1713474161','Victor Mendivil',array['latin']::text[],1713474161::bigint),
('ar1715073363','Rey Quinto',array['latin']::text[],1715073363::bigint),
('ar1480741185','Nsqk',array['latin']::text[],1480741185::bigint),
('ar1442059565','Junior H',array['latin']::text[],1442059565::bigint),
('ar1275690475','Fuerza Regida',array['latin']::text[],1275690475::bigint),
('ar1500139475','Peso Pluma & Tito Double P',array['latin']::text[],1500139475::bigint),
('ar1789644329','Omar Camacho',array['latin']::text[],1789644329::bigint),
('ar1370744631','Omar Courtz',array['latin']::text[],1370744631::bigint),
('ar332360809','Ed Maverick',array['latin']::text[],332360809::bigint),
('ar1690905306','Tito Double P',array['latin']::text[],1690905306::bigint),
('ar1686896695','Neton Vega',array['latin']::text[],1686896695::bigint),
('ar1550107106','Calle 24',array['latin']::text[],1550107106::bigint),
('ar336904','Luis Miguel',array['pop']::text[],336904::bigint),
('ar1406984792','Natanael Cano',array['latin']::text[],1406984792::bigint),
('ar1766532018','Chuyin',array['latin']::text[],1766532018::bigint),
('ar1107186883','Rauw Alejandro',array['latin']::text[],1107186883::bigint),
('ar1570164065','Tombochio',array['latin']::text[],1570164065::bigint),
('ar193167653','Tainy',array['latin']::text[],193167653::bigint),
('ar1455262408','Fred again.. & LATIN MAFIA',array['electronic']::text[],1455262408::bigint),
('ar1525011514','Música Infantil TV',array[]::text[],1525011514::bigint),
('ar1531646916','Ivan Cornejo',array['latin']::text[],1531646916::bigint),
('ar7044841','Álvaro Díaz',array['latin']::text[],7044841::bigint),
('ar455690468','SDM',array['hiphop']::text[],455690468::bigint),
('ar301345693','Leto',array['hiphop']::text[],301345693::bigint),
('ar320366644','Ninho',array['hiphop']::text[],320366644::bigint),
('ar1628384979','RnBoi',array['rnb']::text[],1628384979::bigint),
('ar1326906077','L2B',array['hiphop']::text[],1326906077::bigint),
('ar1334731593','Tiakola',array['hiphop']::text[],1334731593::bigint),
('ar1590123413','Mauvais Djo',array['hiphop']::text[],1590123413::bigint),
('ar1790549673','Marine',array[]::text[],1790549673::bigint),
('ar49056296','Niro',array['hiphop']::text[],49056296::bigint),
('ar1237131130','Adèle Castillon',array['pop']::text[],1237131130::bigint),
('ar1641583283','Zed',array['hiphop']::text[],1641583283::bigint),
('ar1699016233','TRIANGLE DES BERMUDES',array[]::text[],1699016233::bigint),
('ar347191506','Bouss',array['hiphop']::text[],347191506::bigint),
('ar1042004371','Aya Nakamura',array[]::text[],1042004371::bigint),
('ar1551454180','Caballero',array['hiphop']::text[],1551454180::bigint),
('ar1850450570','Lagui',array['hiphop']::text[],1850450570::bigint),
('ar1880631993','TeddyBear',array['pop']::text[],1880631993::bigint),
('ar370571621','PNL',array['hiphop']::text[],370571621::bigint),
('ar1521956435','Moha MMZ',array['hiphop']::text[],1521956435::bigint),
('ar1087921238','Djadja & Dinaz',array['hiphop']::text[],1087921238::bigint),
('ar1551258720','Werenoi',array['hiphop']::text[],1551258720::bigint),
('ar603535478','Louane',array[]::text[],603535478::bigint),
('ar871234256','Vianney',array[]::text[],871234256::bigint),
('ar132793877','Mylène Farmer',array[]::text[],132793877::bigint),
('ar1373339414','Angèle',array['pop']::text[],1373339414::bigint),
('ar633585653','Bekar',array['hiphop']::text[],633585653::bigint),
('ar26485617','Booba',array['hiphop']::text[],26485617::bigint),
('ar498198638','Pomme',array[]::text[],498198638::bigint),
('ar1642969481','Ino Casablanca',array['hiphop']::text[],1642969481::bigint),
('ar938877810','La superstar des comptines rondes et berceuses',array[]::text[],938877810::bigint),
('ar1606213832','Le Crime',array['hiphop']::text[],1606213832::bigint),
('ar316583534','PLK',array['hiphop']::text[],316583534::bigint),
('ar250647018','Jul',array['hiphop']::text[],250647018::bigint),
('ar654464861','Bruit Blanc & Bruit Blanc Calme',array[]::text[],654464861::bigint),
('ar1643630538','K1llbrady',array['hiphop']::text[],1643630538::bigint),
('ar1021730955','Kabza De Small',array['electronic']::text[],1021730955::bigint),
('ar1693489739','Rhuza De Prod',array['afro']::text[],1693489739::bigint),
('ar1287413348','MDU aka TRP',array['electronic']::text[],1287413348::bigint),
('ar1475354228','Loatinover Pounds',array['hiphop']::text[],1475354228::bigint),
('ar1364913180','Khuzani',array['afro']::text[],1364913180::bigint),
('ar1668449775','Usimamane',array['hiphop']::text[],1668449775::bigint),
('ar312866508','Nathi',array['afro']::text[],312866508::bigint),
('ar1708453224','Stixx',array['afro']::text[],1708453224::bigint),
('ar1303479456','Dj Clen & A-Reece',array['hiphop']::text[],1303479456::bigint),
('ar1836589404','Nkeshemba',array['folk']::text[],1836589404::bigint),
('ar1305671349','Dlala Thukzin',array['electronic']::text[],1305671349::bigint),
('ar213619033','Young Stunna',array['electronic']::text[],213619033::bigint),
('ar82051343','Spirit of Praise',array['gospel']::text[],82051343::bigint),
('ar1445744979','Blxckie',array['hiphop']::text[],1445744979::bigint),
('ar459710289','Cleo Sol',array['rnb']::text[],459710289::bigint),
('ar1628855274','Jabulile Majola',array['indie']::text[],1628855274::bigint),
('ar674220249','Benny Mayengani',array['afro']::text[],674220249::bigint),
('ar1688549495','Makhadzi Entertainment',array['electronic']::text[],1688549495::bigint),
('ar956074379','DJ Maphorisa & Xduppy',array['afro']::text[],956074379::bigint),
('ar1516057436','Mr Post',array['afro']::text[],1516057436::bigint),
('ar1470506647','Ndu Browns',array['electronic']::text[],1470506647::bigint),
('ar1552925732','Tyla',array['pop']::text[],1552925732::bigint),
('ar891968156','Snoh Aalegra',array['rnb']::text[],891968156::bigint),
('ar1499341089','Mr JazziQ',array['afro']::text[],1499341089::bigint),
('ar1438113649','Rain Sounds Lab & Rain',array[]::text[],1438113649::bigint),
('ar73705833','J. Cole',array['hiphop']::text[],73705833::bigint),
('ar1350008791','Mlindo The Vocalist',array['rnb']::text[],1350008791::bigint),
('ar1406309020','Kelvin Momo',array['electronic']::text[],1406309020::bigint),
('ar1858805881','Dhem scott',array['indie']::text[],1858805881::bigint),
('ar760860454','EnoSoul',array['electronic']::text[],760860454::bigint),
('ar1587312513','Djy Ma''Ten',array['afro']::text[],1587312513::bigint),
('ar1483468827','Tman Xpress & Mellow & Sleazy',array['afro']::text[],1483468827::bigint),
('ar1562043337','Mick Man',array['afro']::text[],1562043337::bigint),
('ar841365189','Imfez''emnyama',array['afro']::text[],841365189::bigint),
('ar569184847','Vignesh Shivan, Thamizh Aadhavan, Anirudh Ravichander, Ritesh G Rao, Arunraja Kamaraj, Super Subu & HEISENBERG',array['indian']::text[],569184847::bigint),
('ar827484156','Sushin Shyam',array['indian']::text[],827484156::bigint),
('ar1652280551','Sai Abhyankkar',array['indian']::text[],1652280551::bigint),
('ar1206967804','Shashwat Sachdev & Irshad Kamil',array['indian']::text[],1206967804::bigint),
('ar6790094254','Shreyas Dharmadhikari, Sadhu Tiwari, Dhirendra Mulkalwar, Rishi Pathak, Suneel Lodhi, Shantanu Sudame, Guru Goraksh Nath, Sant Kavi Samarth Ramdas & Vishal Chaturvedi',array['indian']::text[],6790094254::bigint),
('ar914892130','Karan Aujla & Ikky',array['pop']::text[],914892130::bigint),
('ar480976476','Anirudh Ravichander, Heisenberg, Vedan & Ashwin Krishna',array['indian']::text[],480976476::bigint),
('ar3249567','A.R. Rahman',array['indian']::text[],3249567::bigint),
('ar1705976897','Rambabu Gosala, Srinivasa Mouli, Super Subu, Krishna Kanth, Asura, Heisenberg, Anirudh Ravichander & Bhaskara Bhatla',array['indian']::text[],1705976897::bigint),
('ar266194090','Mithoon, Ankit Tiwari & Jeet Gannguli',array['indian']::text[],266194090::bigint),
('ar862626825','Gur Sidhu & Kaptaan',array['indian']::text[],862626825::bigint),
('ar1259082689','Sachet-Parampara, Vishal Mishra, Mithoon, Akhil Sachdeva & Amaal Mallik',array['indian']::text[],1259082689::bigint),
('ar1417482282','Navaan Sandhu',array['pop']::text[],1417482282::bigint),
('ar117755361','Yuvan Shankar Raja, Anirudh Ravichander, Devi Sri Prasad, Vijay Antony, A.R. Rahman & Harris Jayaraj',array['indian']::text[],117755361::bigint),
('ar366286202','G.V. Prakash Kumar & Sreemani',array['indian']::text[],366286202::bigint),
('ar1478949528','Real Boss',array['pop']::text[],1478949528::bigint),
('ar479756766','The Weeknd',array['electronic']::text[],479756766::bigint),
('ar213157068','Pritam',array['indian']::text[],213157068::bigint),
('ar423087540','Diljit Dosanjh',array['indian']::text[],423087540::bigint),
('ar1189926963','Jordan Sandhu',array['hiphop']::text[],1189926963::bigint),
('ar993446875','Manan Bhardwaj, Vishal Mishra, Pritam, Shreyas Puranik, Harshavardhan Rameshwar, Jaani, Ashim Kemson, A.R. Rahman, Bhupinder Babbal, Siddharth-Garima, Manoj Muntashir, Raj Shekhar & Traditional',array['indian']::text[],993446875::bigint),
('ar1671322917','Jxggi',array['hiphop']::text[],1671322917::bigint),
('ar1090453929','Anand Bhaskar, Parry G, Junaid Kumar, Ray, Dhanda Nyoliwala, Ginny Diwan, Kumaar, Nusrat Fateh Ali Khan & Tejpal',array['indian']::text[],1090453929::bigint),
('ar1065583569','Parmish Verma',array['indian']::text[],1065583569::bigint),
('ar1485783998','Hariharan',array[]::text[],1485783998::bigint),
('ar1426451834','Arjan Dhillon & MXRCI',array['rock']::text[],1426451834::bigint),
('ar1595118244','Lucho RK',array['latin']::text[],1595118244::bigint),
('ar1588276787','Ultraligera',array['rock']::text[],1588276787::bigint),
('ar156075489','La Pantera',array['hiphop']::text[],156075489::bigint),
('ar27384332','Estopa',array['latin']::text[],27384332::bigint),
('ar1455258609','Diego 900',array[]::text[],1455258609::bigint),
('ar1466505110','Arde Bogotá',array['latin']::text[],1466505110::bigint),
('ar377761784','Quevedo',array['latin']::text[],377761784::bigint),
('ar95906480','SFDK',array['hiphop']::text[],95906480::bigint),
('ar1302824608','Aitana',array['latin']::text[],1302824608::bigint),
('ar1438242777','Guitarricadelafuente',array['latin']::text[],1438242777::bigint),
('ar104112776','El Barrio',array['pop']::text[],104112776::bigint),
('ar1575261425','Barry B',array['latin']::text[],1575261425::bigint),
('ar1674937423','Clarent',array['latin']::text[],1674937423::bigint),
('ar264654132','Metrika',array['latin']::text[],264654132::bigint),
('ar1454521713','Linda Beldad',array[]::text[],1454521713::bigint),
('ar1715924692','Guxo',array['pop']::text[],1715924692::bigint),
('ar1204327935','Raül Refree',array[]::text[],1204327935::bigint),
('ar15889103','El Último de la Fila',array['latin']::text[],15889103::bigint),
('ar1174817313','Bad Gyal',array['latin']::text[],1174817313::bigint),
('ar164376380','Jay Wheeler',array['latin']::text[],164376380::bigint),
('ar1607830552','Los Villancicos',array['latin']::text[],1607830552::bigint),
('ar434832774','Romeo Santos & Prince Royce',array['pop']::text[],434832774::bigint),
('ar1603999441','Chiara Oliver',array['latin']::text[],1603999441::bigint),
('ar1186116587','Manuel Turizo',array['latin']::text[],1186116587::bigint),
('ar1151805030','Ananda Calma',array[]::text[],1151805030::bigint),
('ar1458516434','Al Safir',array['hiphop']::text[],1458516434::bigint),
('ar1629220171','Música Ambiente',array['electronic']::text[],1629220171::bigint),
('ar408527217','Duki',array['latin']::text[],408527217::bigint),
('ar40787335','Los Niños Cantores de Navidad',array[]::text[],40787335::bigint),
('ar194502100','Feid',array['latin']::text[],194502100::bigint),
('ar1505405328','Hector Nazza',array['latin']::text[],1505405328::bigint),
('ar640083120','Varios Artistas',array['latin']::text[],640083120::bigint),
('ar1470139605','Beéle',array['latin']::text[],1470139605::bigint),
('ar594279149','Kris R.',array['latin']::text[],594279149::bigint),
('ar1457386767','Camilo',array['latin']::text[],1457386767::bigint),
('ar1481245915','Blessd',array['latin']::text[],1481245915::bigint),
('ar131870730','Pastor López',array['latin']::text[],131870730::bigint),
('ar1597598951','Milo j',array['latin']::text[],1597598951::bigint),
('ar199869221','Binomio de Oro de América',array['latin']::text[],199869221::bigint),
('ar1263552447','Ryan Castro',array['latin']::text[],1263552447::bigint),
('ar1573761238','Kapo',array['latin']::text[],1573761238::bigint),
('ar283578837','Ozuna',array['latin']::text[],283578837::bigint),
('ar1557784234','Topboy TGR',array['latin']::text[],1557784234::bigint),
('ar1210225867','Myke Towers',array['latin']::text[],1210225867::bigint),
('ar1275242928','JHAYCO',array['latin']::text[],1275242928::bigint),
('ar42264594','Sido',array['hiphop']::text[],42264594::bigint),
('ar397732566','Simone Sommerland, Karsten Glück & Die Kita-Frösche',array[]::text[],397732566::bigint),
('ar825559','Verschiedene Interpret:innen',array[]::text[],825559::bigint),
('ar289622519','Rolf Zuckowski und seine Freunde',array[]::text[],289622519::bigint),
('ar80204262','Verschiedene Interpret:innen',array[]::text[],80204262::bigint),
('ar1044990457','DIKKA',array[]::text[],1044990457::bigint),
('ar13432258','Rea Garvey',array[]::text[],13432258::bigint),
('ar1579561486','Pajel',array['hiphop']::text[],1579561486::bigint),
('ar408932','Rammstein',array['rock']::text[],408932::bigint),
('ar120785706','Helene Fischer',array[]::text[],120785706::bigint),
('ar254258781','Torsten Abrolat & Regen Macher',array[]::text[],254258781::bigint),
('ar971154213','Wincent Weiss',array['pop']::text[],971154213::bigint),
('ar1177984235','Capital Bra & Samra',array['hiphop']::text[],1177984235::bigint),
('ar882054','Verschiedene Interpreten',array[]::text[],882054::bigint),
('ar13498146','Rolf Zuckowski & Rolf Zuckowski und seine Freunde',array[]::text[],13498146::bigint),
('ar17316752','Joy Denalane',array['pop']::text[],17316752::bigint),
('ar31187844','Morten Harket',array['pop']::text[],31187844::bigint),
('ar1215385364','BHZ',array['hiphop']::text[],1215385364::bigint),
('ar48987815','Frank Schöbel, Aurora Lacasa, Odette & Dominique',array['pop']::text[],48987815::bigint),
('ar465342017','Dick Brave',array['rock']::text[],465342017::bigint),
('ar530800076','Danger Dan',array['pop']::text[],530800076::bigint),
('ar1750778695','Schlaflieder für Kinder',array[]::text[],1750778695::bigint),
('ar5237267','Sarah Connor',array['pop']::text[],5237267::bigint),
('ar17973','Robbie Williams',array['pop']::text[],17973::bigint),
('ar13478930','Shakin'' Stevens',array['pop']::text[],13478930::bigint),
('ar894337','George Michael',array['pop']::text[],894337::bigint),
('ar1689012716','PaulK',array['hiphop']::text[],1689012716::bigint),
('ar1633245914','BLOK3',array['hiphop']::text[],1633245914::bigint),
('ar148662','LINKIN PARK',array['rock']::text[],148662::bigint),
('ar151566958','Verschiedene Interpret:innen',array[]::text[],151566958::bigint),
('ar1446365464','Tate McRae',array['pop']::text[],1446365464::bigint),
('ar535066','Dolly Parton & Kenny Rogers',array['country']::text[],535066::bigint),
('ar466047278','Pentatonix',array['rock']::text[],466047278::bigint),
('ar2715720','Kanye West',array['hiphop']::text[],2715720::bigint),
('ar2357209','Boney M.',array['rnb']::text[],2357209::bigint)
) v(id, name, genres, aid) where not exists (select 1 from public.artists x where x.apple_id = v.aid and x.id <> v.id)
on conflict (id) do update set name = excluded.name;

-- Artist photos (Wikimedia Commons, credited) and newest covers
update public.artists a set image_url = coalesce(a.image_url, v.img), image_credit = case when a.image_url is null then v.credit else a.image_credit end,
  image_source = case when a.image_url is null then v.src else a.image_source end, artwork_url = coalesce(v.art, a.artwork_url),
  image_checked_at = coalesce(a.image_checked_at, now()),
  apple_id = case when a.apple_id is null and v.aid is not null and not exists (select 1 from public.artists x where x.apple_id = v.aid::bigint) then v.aid::bigint else a.apple_id end
from (values
('kendrick','https://thumb.wikimedia.org/wikipedia/commons/thumb/3/32/Pulitzer2018-portraits-kendrick-lamar.jpg/960px-Pulitzer2018-portraits-kendrick-lamar.jpg','Photo by Fuzheado (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Pulitzer2018-portraits-kendrick-lamar.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/54/28/14/54281424-eece-0935-299d-fdd2ab403f92/24UM1IM28978.rgb.jpg/600x600bb.jpg',368183298),
('charli','https://thumb.wikimedia.org/wikipedia/commons/thumb/a/a4/Charli_xcx_at_Berlinale_2026-1.jpg/960px-Charli_xcx_at_Berlinale_2026-1.jpg','Photo by Elena Ternovaja (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Charli_xcx_at_Berlinale_2026-1.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/34/bd/5c/34bd5c11-fc93-a067-f495-12293a4bb9c1/075679573865.jpg/600x600bb.jpg',432942256),
('frank','https://thumb.wikimedia.org/wikipedia/commons/thumb/e/e3/Frank_Ocean_2022_Blonded.jpg/960px-Frank_Ocean_2022_Blonded.jpg','Photo by Andras Ladocsi (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Frank_Ocean_2022_Blonded.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/bb/45/68/bb4568f3-68cd-619d-fbcb-4e179916545d/BlondCover-Final.jpg/600x600bb.jpg',442122051),
('madvillain','https://thumb.wikimedia.org/wikipedia/commons/thumb/2/2a/Madvillain.jpg/960px-Madvillain.jpg','Photo by GreatMusicLover, Possan~commonswiki, Carl Pocket (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Madvillain.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/2d/33/99/2d33992f-4550-269a-bab2-a2558996e5c3/816.jpg/600x600bb.jpg',27519442),
('fela','https://upload.wikimedia.org/wikipedia/commons/1/12/Fela_Kuti_circa_1986.jpg','Photo by Distributed by Celluloid Records (Public domain) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Fela_Kuti_circa_1986.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/6b/aa/9b/6baa9b5e-d508-63ac-7327-e29043205984/720841206194_Cover.jpg/600x600bb.jpg',55088),
('badbunny','https://thumb.wikimedia.org/wikipedia/commons/thumb/b/b1/Bad_Bunny_2019_by_Glenn_Francis_%28cropped%29.jpg/960px-Bad_Bunny_2019_by_Glenn_Francis_%28cropped%29.jpg','Photo by Toglenn (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Bad_Bunny_2019_by_Glenn_Francis_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/90/5e/7e/905e7ed5-a8fa-a8f3-cd06-0028fdf3afaa/199066342442.jpg/600x600bb.jpg',1126808565),
('radiohead','https://thumb.wikimedia.org/wikipedia/commons/thumb/a/a1/RadioheadO2211125_composite.jpg/960px-RadioheadO2211125_composite.jpg','Photo by Raph_PH (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:RadioheadO2211125_composite.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/dd/50/c7/dd50c790-99ac-d3d0-5ab8-e3891fb8fd52/634904032463.png/600x600bb.jpg',657515),
('mariya','https://upload.wikimedia.org/wikipedia/commons/5/53/Mariya_Takeuchi_%28cropped%29.jpg','Photo by Kamasami Kong (CC0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Mariya_Takeuchi_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/c9/8c/a6/c98ca691-2006-6116-81f6-52ec22f5e25c/825646183807.jpg/600x600bb.jpg',41754449),
('sza','https://thumb.wikimedia.org/wikipedia/commons/thumb/f/f4/KendrickSZASPurs230725-19_-_54683179509_%28cropped%29_%28cropped%29.jpg/960px-KendrickSZASPurs230725-19_-_54683179509_%28cropped%29_%28cropped%29.jpg','Photo by Raph_PH (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:KendrickSZASPurs230725-19_-_54683179509_(cropped)_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/73/05/7d/73057d8f-846c-01b8-2760-6d3c3071c48a/196872790276.jpg/600x600bb.jpg',605800394),
('tems','https://upload.wikimedia.org/wikipedia/commons/e/ec/Tems_on_NdaniTV_Sessions_-cropped.png','Photo by NdaniTV (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Tems_on_NdaniTV_Sessions_-cropped.png','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/11/d4/91/11d4914d-4d97-91e8-e9db-690e0951f11c/196871994477.jpg/600x600bb.jpg',1413909060),
('rosalia','https://thumb.wikimedia.org/wikipedia/commons/thumb/3/3e/27th_Latin_GRAMMY_Awards_-_Red_Carpet_0292_-Rosal%C3%ADa_Vila_Tobella_%28cropped%29.jpg/960px-27th_Latin_GRAMMY_Awards_-_Red_Carpet_0292_-Rosal%C3%ADa_Vila_Tobella_%28cropped%29.jpg','Photo by Jorge Jaramillo (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:27th_Latin_GRAMMY_Awards_-_Red_Carpet_0292_-Rosal%C3%ADa_Vila_Tobella_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/2c/c3/89/2cc38990-47fc-11c1-d29a-e4c56e9f5fbc/196874306376.jpg/600x600bb.jpg',313845115),
('burna','https://thumb.wikimedia.org/wikipedia/commons/thumb/c/ce/Untold_2024_-Burna_Boy_%2853926047977%29_%28cropped%29.jpg/960px-Untold_2024_-Burna_Boy_%2853926047977%29_%28cropped%29.jpg','Photo by Nuță Lucian from Cluj-Napoca, Romania (CC BY-SA 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Untold_2024_-Burna_Boy_(53926047977)_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/e4/78/2a/e4782aff-c080-8318-1bbb-45a6eeb2ad30/075679623539_cover.jpg/600x600bb.jpg',591899010),
('youssou','https://thumb.wikimedia.org/wikipedia/commons/thumb/3/33/YoussouNdour20090913.jpg/960px-YoussouNdour20090913.jpg','Photo by Kotoviski photograph by Henryk Kotowski (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:YoussouNdour20090913.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music/37/2f/35/mzi.mwvvrzdl.jpg/600x600bb.jpg',153580),
('hyukoh','https://upload.wikimedia.org/wikipedia/commons/d/df/180110_%ED%98%81%EC%98%A4%EB%B0%B4%EB%93%9C.jpg','Photo by 뉴스인스타 (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:180110_%ED%98%81%EC%98%A4%EB%B0%B4%EB%93%9C.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ac/93/8b/ac938bdf-e170-e809-e3db-087803b27042/711641160946.jpg/600x600bb.jpg',927548906),
('beyonce','https://upload.wikimedia.org/wikipedia/commons/b/b7/Beyonc%C3%A9_-_Tottenham_Hotspur_Stadium_-_1st_June_2023_%2810_of_118%29_%2852946364598%29_%28best_crop%29.jpg','Photo by Raph_PH (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Beyonc%C3%A9_-_Tottenham_Hotspur_Stadium_-_1st_June_2023_(10_of_118)_(52946364598)_(best_crop).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/fe/ba/43/feba43be-99e8-ad8c-9fad-1bfdea7a4e98/196589344267.jpg/600x600bb.jpg',1419227),
('fleetwood','https://upload.wikimedia.org/wikipedia/commons/f/fe/Fleetwood_Mac_Billboard_1977.jpg','Photo by Warner Bros. Records (Public domain) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Fleetwood_Mac_Billboard_1977.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/4d/13/ba/4d13bac3-d3d5-7581-2c74-034219eadf2b/081227970949.jpg/600x600bb.jpg',158038),
('daftpunk','https://thumb.wikimedia.org/wikipedia/commons/thumb/d/db/Daft_Punk_in_2013.jpg/960px-Daft_Punk_in_2013.jpg','Photo by Sony Music Entertainment (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Daft_Punk_in_2013.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/e8/43/5f/e8435ffa-b6b9-b171-40ab-4ff3959ab661/886443919266.jpg/600x600bb.jpg',5468295),
('jorgeben','https://upload.wikimedia.org/wikipedia/commons/5/58/Jorge_Ben_Jor_at_Live_Earth.jpg','Photo by Luan Torreira (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Jorge_Ben_Jor_at_Live_Earth.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/fe/8f/08/fe8f0815-5573-0fd9-bc5d-3d6a69841d97/07UMGIM12579.rgb.jpg/600x600bb.jpg',117436),
('tyler','https://upload.wikimedia.org/wikipedia/commons/4/4d/Tyler%2C_The_Creator_%288048745695%29_%28cropped%29.jpg','Photo by Incase from California, USA (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Tyler,_The_Creator_(8048745695)_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/0c/06/05/0c060581-6242-6a2a-a677-20170f2cf8da/886447710180.jpg/600x600bb.jpg',420368335),
('lauryn','https://thumb.wikimedia.org/wikipedia/commons/thumb/2/27/Ms._Lauryn_Hill_08.jpg/960px-Ms._Lauryn_Hill_08.jpg','Photo by Birgit Fostervold (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Ms._Lauryn_Hill_08.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/09/6b/55/096b55c4-ee8f-23bd-df8f-0ca0821f3028/886446727189.jpg/600x600bb.jpg',21434),
('arooj','https://thumb.wikimedia.org/wikipedia/commons/thumb/d/da/AroojAftab-byPhilipRomano.jpg/960px-AroojAftab-byPhilipRomano.jpg','Photo by PhilipRomanoPhoto (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:AroojAftab-byPhilipRomano.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/e7/ed/f0/e7edf00e-3cee-d8d1-d6ee-d4f11fc11831/21UM1IM51529.rgb.jpg/600x600bb.jpg',630043995),
('amy','https://thumb.wikimedia.org/wikipedia/commons/thumb/c/cf/Amy_Winehouse_f4962007_crop.jpg/960px-Amy_Winehouse_f4962007_crop.jpg','Photo by Rama (CC BY-SA 2.0 fr) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Amy_Winehouse_f4962007_crop.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/cf/3f/09/cf3f0994-980d-d8ed-088d-ae89af256b73/15UMGIM24224.rgb.jpg/600x600bb.jpg',13125609),
('davido','https://thumb.wikimedia.org/wikipedia/commons/thumb/7/77/Davido_2024_%28cropped%29.jpg/960px-Davido_2024_%28cropped%29.jpg','Photo by OLAMIPOSI DANIEL (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Davido_2024_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a8/fb/21/a8fb21ed-2106-199e-75dc-f01099c29394/196874507544.jpg/600x600bb.jpg',254654363),
('karolg','https://thumb.wikimedia.org/wikipedia/commons/thumb/5/57/2023-11-16_Gala_de_los_Latin_Grammy%2C_15_%28cropped_2%29.jpg/960px-2023-11-16_Gala_de_los_Latin_Grammy%2C_15_%28cropped_2%29.jpg','Photo by Junta de Andalucía (CC BY-SA 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:2023-11-16_Gala_de_los_Latin_Grammy,_15_(cropped_2).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/2b/66/b2/2b66b26c-ab23-faa1-c4ee-06fa2cce8f76/26UM1IM00558.rgb.jpg/600x600bb.jpg',290814601),
('ar996166916','https://upload.wikimedia.org/wikipedia/commons/4/40/Anuel_AA_in_2022_2.jpg','Photo by Tony Dandrades (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Anuel_AA_in_2022_2.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/05/b9/53/05b9530f-a9b2-37a4-3f91-fdbbac74f231/711641426653.jpg/600x600bb.jpg',996166916),
('ar957498371','https://thumb.wikimedia.org/wikipedia/commons/thumb/d/d7/YFN_Lucci_%2841636200262%29.jpg/960px-YFN_Lucci_%2841636200262%29.jpg','Photo by The Come Up Show from Canada (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:YFN_Lucci_(41636200262).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/34/e2/4f/34e24f49-2675-8572-e1a9-4f982f2b2ca1/075679546210.jpg/600x600bb.jpg',957498371),
('ar1276656483','https://upload.wikimedia.org/wikipedia/commons/e/e7/Lil_Baby_in_2020.png','Photo by Icebox (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Lil_Baby_in_2020.png','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a8/20/5c/a8205c2f-43fa-fb84-8fba-ef55db2275fd/26UM1IM31430.rgb.jpg/600x600bb.jpg',1276656483),
('ar979458609','https://thumb.wikimedia.org/wikipedia/commons/thumb/c/c0/Glasto2025-546_%28cropped_2%29.jpg/960px-Glasto2025-546_%28cropped_2%29.jpg','Photo by Raph_PH (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Glasto2025-546_(cropped_2).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1d/1b/f9/1d1bf9b1-44c6-9a6c-6ffb-c158488c06ce/26UMGIM39303.rgb.jpg/600x600bb.jpg',979458609),
('ar271256','https://upload.wikimedia.org/wikipedia/commons/2/28/Drake_July_2016.jpg','Photo by The Come Up Show (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Drake_July_2016.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/bb/45/62/bb4562a3-45a2-539c-b557-a18ea060a476/26UMGIM63616.rgb.jpg/600x600bb.jpg',271256),
('ar1662748050','https://thumb.wikimedia.org/wikipedia/commons/thumb/b/b5/Belly_Gang_Kushington_2025.png/960px-Belly_Gang_Kushington_2025.png','Photo by HOTSPOTATL (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Belly_Gang_Kushington_2025.png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ac/d0/f1/acd0f101-210b-d83e-656b-6cbcfc7d5b2a/711641116417.jpg/600x600bb.jpg',1662748050),
('ar328583953','https://upload.wikimedia.org/wikipedia/commons/2/27/Noah_Kahan_2024_01_%28cropped%29.jpg','Photo by u/no_thoughts_kurapika (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Noah_Kahan_2024_01_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f9/aa/69/f9aa6992-40ca-a756-85ca-b27c48f7c720/26UMGIM02802.rgb.jpg/600x600bb.jpg',328583953),
('ar1140623439','https://upload.wikimedia.org/wikipedia/commons/7/73/Beautiful_Mind_Tour_Pittsburgh%2C_PA_4.jpg','Photo by Michealjordan45 (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Beautiful_Mind_Tour_Pittsburgh,_PA_4.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/16/67/4d/16674d50-a339-71bf-0aea-dc93b7dd8570/196874541357.jpg/600x600bb.jpg',1140623439),
('ar2084011','https://upload.wikimedia.org/wikipedia/commons/9/9d/Vince_Guaraldi_Santa_Clara_1967_1_%28cropped%29.jpg','Photo by University of Santa Clara (Public domain) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Vince_Guaraldi_Santa_Clara_1967_1_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/69/09/b6/6909b604-c967-e6cf-6b9b-dba54e42a2f2/22CRGIM33543.rgb.jpg/600x600bb.jpg',2084011),
('ar1493554874',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/29/89/2f/29892f37-c23c-5d72-f6e2-09619149b3b3/cover_4062851942317.jpg/600x600bb.jpg',1493554874),
('ar829142092','https://thumb.wikimedia.org/wikipedia/commons/thumb/f/f8/Morgan_Wallen_performing_at_Bank_of_America_Stadium.png/960px-Morgan_Wallen_performing_at_Bank_of_America_Stadium.png','Photo by the CwE (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Morgan_Wallen_performing_at_Bank_of_America_Stadium.png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/1e/ef/26/1eef2600-29f4-5423-3052-26874afd2947/25UMGIM46050.rgb.jpg/600x600bb.jpg',829142092),
('ar993038489',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music128/v4/21/1e/77/211e77f4-beed-c073-526c-c182bbed597f/859727751685_cover.jpg/600x600bb.jpg',993038489),
('ar799597','https://thumb.wikimedia.org/wikipedia/commons/thumb/1/17/Michael_Bubl%C3%A9_%2853695559289%29_%28cropped%29.jpg/960px-Michael_Bubl%C3%A9_%2853695559289%29_%28cropped%29.jpg','Photo by Gage Skidmore from Surprise, AZ, United States of America (CC BY-SA 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Michael_Bubl%C3%A9_(53695559289)_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/b5/64/30/b56430c1-aafb-4af5-0f29-f278c02d2093/093624826903.jpg/600x600bb.jpg',799597),
('ar1482508209','https://upload.wikimedia.org/wikipedia/commons/0/09/BigXthaPlug_2026.png','Photo by MILLION DOLLAZ WORTH OF GAME (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:BigXthaPlug_2026.png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f2/30/e2/f230e2c5-8527-184a-12f7-442f85567061/711209295424.png/600x600bb.jpg',1482508209),
('ar198431322','https://thumb.wikimedia.org/wikipedia/commons/thumb/4/4f/Jhen%C3%A9_Aiko_%28cropped%29.jpg/960px-Jhen%C3%A9_Aiko_%28cropped%29.jpg','Photo by The Come Up Show from Canada (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Jhen%C3%A9_Aiko_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/5f/51/9f/5f519f49-44c1-6aeb-f289-5b14c677abb1/26UM1IM17017.rgb.jpg/600x600bb.jpg',198431322),
('ar1487253329','https://upload.wikimedia.org/wikipedia/commons/5/50/Olivia_Dean_-_Sabrina_Carpenter_at_BST_Hyde_Park_-_20250706_-_110_%28cropped%29.jpg','Photo by Raph_PH (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Olivia_Dean_-_Sabrina_Carpenter_at_BST_Hyde_Park_-_20250706_-_110_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/08/e2/21/08e22164-7c0b-1522-818f-e0e74f62dc49/25UMGIM69703.rgb.jpg/600x600bb.jpg',1487253329),
('ar1436413980','https://upload.wikimedia.org/wikipedia/commons/0/07/Zach_Bryan_performing_at_Crypto.com_Arena_on_23_Aug_2023_%28cropped%29.jpg','Photo by Katrina Paisano (Attribution) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Zach_Bryan_performing_at_Crypto.com_Arena_on_23_Aug_2023_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ea/98/f2/ea98f2b8-5131-29ae-2064-997234ef13bc/093624812647.jpg/600x600bb.jpg',1436413980),
('ar940778269',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/ab/cb/17/abcb1725-a2e0-c4bc-8666-136f5782635a/859714545211_cover.jpg/600x600bb.jpg',940778269),
('ar159260351','https://thumb.wikimedia.org/wikipedia/commons/thumb/b/b1/Taylor_Swift_at_the_2023_MTV_Video_Music_Awards_%283%29.png/960px-Taylor_Swift_at_the_2023_MTV_Video_Music_Awards_%283%29.png','Photo by iHeartRadioCA (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Taylor_Swift_at_the_2023_MTV_Video_Music_Awards_(3).png','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a0/dd/fd/a0ddfd72-ee9e-f046-6466-a5dbefc696fa/26UM1IM21436.rgb.jpg/600x600bb.jpg',159260351),
('ar1820264140',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/e1/15/42/e1154273-8ecd-5702-e6e6-597f28001681/25UMGIM82363.rgb.jpg/600x600bb.jpg',1820264140),
('ar1237012992','https://thumb.wikimedia.org/wikipedia/commons/thumb/2/2a/Don_Toliver_by_Sanchez_Productions.jpg/960px-Don_Toliver_by_Sanchez_Productions.jpg','Photo by Sanchez Productions (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Don_Toliver_by_Sanchez_Productions.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e8/e5/c6/e8e5c690-a958-622e-eb62-0dce6059300e/075679599360.jpg/600x600bb.jpg',1237012992),
('ar1712935965',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/68/09/15/68091522-1f11-e82a-8641-1190793c97f1/808391417434.jpg/600x600bb.jpg',1712935965),
('ar1384373733','https://upload.wikimedia.org/wikipedia/commons/5/56/Ella_Langley_2026_%28cropped%29.jpg','Photo by Rick Munroe (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Ella_Langley_2026_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/26/35/03/26350323-d656-4817-49e6-4d658af8363a/196874332917.jpg/600x600bb.jpg',1384373733),
('ar1733956832',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/0b/88/df/0b88df94-ec02-412b-a6bc-9ebef710142b/820233141529.jpg/600x600bb.jpg',1733956832),
('ar1450554836','https://thumb.wikimedia.org/wikipedia/commons/thumb/3/3a/Gracie_Abrams_%40_El_Rey_Theatre_03_05_2022_%2852297976064%29_%28cropped%29_%283%29.jpg/960px-Gracie_Abrams_%40_El_Rey_Theatre_03_05_2022_%2852297976064%29_%28cropped%29_%283%29.jpg','Photo by Justin Higuchi (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Gracie_Abrams_@_El_Rey_Theatre_03_05_2022_(52297976064)_(cropped)_(3).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/10/d4/d3/10d4d3c1-1832-f04c-5883-39fe81ed21fa/26UM1IM32920.rgb.jpg/600x600bb.jpg',1450554836),
('ar1210275020','https://thumb.wikimedia.org/wikipedia/commons/thumb/4/42/Steve_Lacy_at_Icebox_in_2019.jpg/960px-Steve_Lacy_at_Icebox_in_2019.jpg','Photo by Moyopoyo (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Steve_Lacy_at_Icebox_in_2019.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1c/b2/46/1cb246db-afae-a599-d377-44a7ea7267fa/196874346976.jpg/600x600bb.jpg',1210275020),
('ar412778295','https://thumb.wikimedia.org/wikipedia/commons/thumb/3/33/ArianaGrande-byPhilipRomano2.jpg/960px-ArianaGrande-byPhilipRomano2.jpg','Photo by PhilipRomano (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:ArianaGrande-byPhilipRomano2.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/7e/e6/82/7ee682bd-1b17-6adc-be63-b5af1bdff369/26UMGIM51126.rgb.jpg/600x600bb.jpg',412778295),
('ar1793284156',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/fb/a2/91/fba291db-11f2-c55d-36bd-f69fe6635771/196874914748.jpg/600x600bb.jpg',1793284156),
('ar689177365','https://thumb.wikimedia.org/wikipedia/commons/thumb/c/cb/Babyface_Ray_2022.png/960px-Babyface_Ray_2022.png','Photo by SUPPARAY (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Babyface_Ray_2022.png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/54/d6/87/54d687eb-97bc-9777-8928-db6000f590d6/199316789805_cover.jpg/600x600bb.jpg',689177365),
('ar329027198',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/f3/99/31/f399318c-3f0d-bfd5-7a69-0b78b22a90df/075679921338.jpg/600x600bb.jpg',329027198),
('ar666648192',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/45/51/6a/45516a8c-3c64-19cc-2503-d25c05bab4ee/808391285880.jpg/600x600bb.jpg',666648192),
('ar1223869670','https://upload.wikimedia.org/wikipedia/commons/3/3d/Remi_Wolf_%282022%29_%28cropped%29.jpg','Photo by Raph_PH (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Remi_Wolf_(2022)_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/9e/c6/db/9ec6db05-040b-4e63-c099-42406602a4e7/26UMGIM96852.rgb.jpg/600x600bb.jpg',1223869670),
('ar1456620250','https://upload.wikimedia.org/wikipedia/commons/0/06/Pooh_Shiesty_2025.png','Photo by MILLION DOLLAZ WORTH OF GAME (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Pooh_Shiesty_2025.png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ae/ef/dc/aeefdc76-2321-4b33-2cce-0904572cb757/075679560063.jpg/600x600bb.jpg',1456620250),
('ar128050210','https://thumb.wikimedia.org/wikipedia/commons/thumb/6/6e/Future_-_Openair_Frauenfeld_2019_05.jpg/960px-Future_-_Openair_Frauenfeld_2019_05.jpg','Photo by Frank Schwichtenberg (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Future_-_Openair_Frauenfeld_2019_05.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/c1/27/d1/c127d12a-d259-dbd9-7d02-75056e376fb6/196589131805.jpg/600x600bb.jpg',128050210),
('ar91853','https://upload.wikimedia.org/wikipedia/commons/9/94/Mariah_Carey_Library_of_Congress_2023_2_%28cropped%2902.jpg','Photo by Shawn Miller (Public domain) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Mariah_Carey_Library_of_Congress_2023_2_(cropped)02.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/1f/db/b1/1fdbb174-b7f3-2cb9-1e28-83e8137b95ae/886447958520.jpg/600x600bb.jpg',91853),
('ar1341828470','https://thumb.wikimedia.org/wikipedia/commons/thumb/9/91/Fontaines_DC_at_Loose_Ends_2019.jpg/960px-Fontaines_DC_at_Loose_Ends_2019.jpg','Photo by Gruesome Gary (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Fontaines_DC_at_Loose_Ends_2019.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/24/10/8c/24108c9c-845b-40f3-6175-9effb95e1d5c/191404167373.png/600x600bb.jpg',1341828470),
('ar1533522190',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e1/99/12/e1991268-dae1-c79f-a096-1f0465964e6f/711641361428.jpg/600x600bb.jpg',1533522190),
('ar1745678083','https://thumb.wikimedia.org/wikipedia/commons/thumb/5/56/Sienna_Spiro_2025.jpg/960px-Sienna_Spiro_2025.jpg','Photo by Danielle Ernst (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Sienna_Spiro_2025.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f4/e5/61/f4e561f5-3e73-68c7-7ca4-295ac5a063ed/26UMGIM51351.rgb.jpg/600x600bb.jpg',1745678083),
('ar446274578',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/20/2c/e5/202ce578-3c96-12e7-7f55-72618aeffd60/850113.jpg/600x600bb.jpg',446274578),
('ar27496674','https://thumb.wikimedia.org/wikipedia/commons/thumb/e/e5/James-Blunt3_%28cropped%29.jpg/960px-James-Blunt3_%28cropped%29.jpg','Photo by Noemi Núñez Jiménez (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:James-Blunt3_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/17/8e/2b/178e2b94-8f53-74b8-3642-7ef36502d5f5/1200214944070.jpg/600x600bb.jpg',27496674),
('ar78500','https://thumb.wikimedia.org/wikipedia/commons/thumb/a/ac/U2_on_Joshua_Tree_Tour_2017_Brussels_8-1-17.jpg/960px-U2_on_Joshua_Tree_Tour_2017_Brussels_8-1-17.jpg','Photo by Remy (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:U2_on_Joshua_Tree_Tour_2017_Brussels_8-1-17.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/8d/1f/4c/8d1f4cb0-fe24-5bf5-c912-764b62c9f287/26UM1IM19145.rgb.jpg/600x600bb.jpg',78500),
('ar1883403','https://upload.wikimedia.org/wikipedia/commons/e/e7/Kings_of_leon.JPG','Photo by Corentin LAMY (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Kings_of_leon.JPG','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/c2/84/79/c2847988-ab33-0de8-0dc3-ebf0c6cbd0b4/00823375343684_Cover.jpg/600x600bb.jpg',1883403),
('ar697833299','https://upload.wikimedia.org/wikipedia/commons/3/3c/BoygeniusKingstonEarly240823_%2829_of_45%29_%2853138924957%29_Cropped.jpg','Photo by Raph_PH (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:BoygeniusKingstonEarly240823_(29_of_45)_(53138924957)_Cropped.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/aa/9e/a6/aa9ea64a-bbf2-470e-b447-fa407b4645fa/66852.jpg/600x600bb.jpg',697833299),
('ar471260289','https://thumb.wikimedia.org/wikipedia/commons/thumb/b/b5/HarryStylesWembley170623_%2814_of_93%29_%2852982076132%29_%28cropped%29.jpg/960px-HarryStylesWembley170623_%2814_of_93%29_%2852982076132%29_%28cropped%29.jpg','Photo by Raph_PH (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:HarryStylesWembley170623_(14_of_93)_(52982076132)_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/07/41/6a/07416a78-38b9-2d47-7ce8-8a52a44c510f/196874010112.jpg/600x600bb.jpg',471260289),
('ar167376669','https://thumb.wikimedia.org/wikipedia/commons/thumb/8/85/Skepta_2_F.I.B._2016.jpg/960px-Skepta_2_F.I.B._2016.jpg','Photo by Batiste Safont (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Skepta_2_F.I.B._2016.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a0/27/d2/a027d2e6-89d3-4256-7961-03ff3ae50529/196874785195.jpg/600x600bb.jpg',167376669),
('ar1524860782',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/cf/91/b0/cf91b07c-aca2-4511-e61c-63d13b8d1117/075679868770.jpg/600x600bb.jpg',1524860782),
('ar13653352','https://thumb.wikimedia.org/wikipedia/commons/thumb/e/e1/Take_That_performing_in_Glasgow%2C_2017.jpg/960px-Take_That_performing_in_Glasgow%2C_2017.jpg','Photo by Marc E. (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Take_That_performing_in_Glasgow,_2017.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/9b/64/46/9b644653-2182-0b9e-57ca-d66450e9d679/26UM1IM20740.rgb.jpg/600x600bb.jpg',13653352),
('ar261686','https://upload.wikimedia.org/wikipedia/commons/1/12/Raye8888.jpg','Photo by Genesis7777777 (CC0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Raye8888.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/50/05/10/5005106d-bb8a-32db-1172-f18405cf4a46/820200038890.jpg/600x600bb.jpg',261686),
('ar56747388','https://upload.wikimedia.org/wikipedia/commons/0/08/Chipmunk_%28rapper%29_cropped.jpg','Photo by Chipmunk_(rapper).jpg: richiiebam derivative work: Off2riorob (talk) (CC BY-SA 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Chipmunk_(rapper)_cropped.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/4e/81/c5/4e81c5b2-774b-3b1e-c75e-1afba3ddb426/711641098324.jpg/600x600bb.jpg',56747388),
('ar924923478','https://upload.wikimedia.org/wikipedia/commons/4/4e/2face_Idibia.png','Photo by NdaniTV (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:2face_Idibia.png','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/85/ca/2b/85ca2bfc-1d9b-d002-0a02-eac2f1750aae/0.jpg/600x600bb.jpg',924923478),
('ar62820413','https://thumb.wikimedia.org/wikipedia/commons/thumb/0/04/Arctic_Monkeys_-_Orange_Stage_-_Roskilde_Festival_2014.jpg/960px-Arctic_Monkeys_-_Orange_Stage_-_Roskilde_Festival_2014.jpg','Photo by Bill Ebbesen (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Arctic_Monkeys_-_Orange_Stage_-_Roskilde_Festival_2014.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/69/9c/b5/699cb5d6-115c-ff73-9d26-e57ea4350d72/887828031795.png/600x600bb.jpg',62820413),
('ar456023325',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/4c/5d/31/4c5d3166-3a4b-fb3c-473e-1776ff947466/13DMGIM04437.rgb.jpg/600x600bb.jpg',456023325),
('ar284363062','https://thumb.wikimedia.org/wikipedia/commons/thumb/a/a3/Carly_Rae_Jepsen_-_Minneapolis_-_State_Theatre_%2848213991256%29_%28cropped%29.jpg/960px-Carly_Rae_Jepsen_-_Minneapolis_-_State_Theatre_%2848213991256%29_%28cropped%29.jpg','Photo by Andy Witchger (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Carly_Rae_Jepsen_-_Minneapolis_-_State_Theatre_(48213991256)_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e5/ab/59/e5ab592a-b677-d1ad-f3f2-85325b16cd38/15UMGIM32333.rgb.jpg/600x600bb.jpg',284363062),
('ar183313439','https://thumb.wikimedia.org/wikipedia/commons/thumb/c/c1/Ed_Sheeran-6886_%28cropped%29.jpg/960px-Ed_Sheeran-6886_%28cropped%29.jpg','Photo by Harald Krichel (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Ed_Sheeran-6886_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/18/3c/81/183c8163-7541-7043-2f0c-e55c23b265f5/190295851286.jpg/600x600bb.jpg',183313439),
('ar1765924916',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/5d/77/7b/5d777b87-e796-0b3e-cef6-d37d993dd8fe/26UMGIM82371.rgb.jpg/600x600bb.jpg',1765924916),
('ar115433','https://thumb.wikimedia.org/wikipedia/commons/thumb/7/71/Peter_Gabriel%2C_Denver_2023.jpg/960px-Peter_Gabriel%2C_Denver_2023.jpg','Photo by MerleEllaPatsy (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Peter_Gabriel,_Denver_2023.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/58/df/92/58df923b-ea4e-b9d6-65d4-fcaa57013812/PG24_PeterGabriel_OI_3000pxls.jpg/600x600bb.jpg',115433),
('ar867607626','https://thumb.wikimedia.org/wikipedia/commons/thumb/e/e5/Bugzy_Malone_Silver_Hayes_%28cropped_02%29.jpg/960px-Bugzy_Malone_Silver_Hayes_%28cropped_02%29.jpg','Photo by neal whitehouse piper (CC BY-SA 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Bugzy_Malone_Silver_Hayes_(cropped_02).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f8/1a/3c/f81a3cad-23b3-47aa-6ecb-fa90555c5b7a/1200220369997.jpg/600x600bb.jpg',867607626),
('ar28721078','https://thumb.wikimedia.org/wikipedia/commons/thumb/d/d0/Sia_performing_photograph_by_Kris_Krug.jpg/960px-Sia_performing_photograph_by_Kris_Krug.jpg','Photo by Kris Krug at https://www.flickr.com/photos/kk (CC BY-SA 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Sia_performing_photograph_by_Kris_Krug.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/77/c9/60/77c960a3-c5b4-5e9e-f7fc-ccebe114a37d/075679702234.jpg/600x600bb.jpg',28721078),
('ar1249595','https://thumb.wikimedia.org/wikipedia/commons/thumb/0/0b/Rolling_Stones_bow_post-show_22_May_2018_in_London_%2841437870275%29.jpg/960px-Rolling_Stones_bow_post-show_22_May_2018_in_London_%2841437870275%29.jpg','Photo by Raph_PH (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Rolling_Stones_bow_post-show_22_May_2018_in_London_(41437870275).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1c/cd/86/1ccd867e-7def-1fbe-e4d0-90b1cad7936f/26UM1IM29303.rgb.jpg/600x600bb.jpg',1249595),
('ar389401008','https://upload.wikimedia.org/wikipedia/commons/e/e2/Olamide_Live_In_Concert_%28cropped%29.jpg','Photo by Emily Nkanga (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Olamide_Live_In_Concert_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/11/b6/c5/11b6c531-93fa-5a3c-0a7c-cb027b090b32/199316822236_cover.jpg/600x600bb.jpg',389401008),
('ar1571944412',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/84/bd/07/84bd0709-6d90-1be4-4212-babf5729a85d/199316770292_cover.jpg/600x600bb.jpg',1571944412),
('ar1466080951','https://upload.wikimedia.org/wikipedia/commons/4/48/Seyi_Vibez.jpg','Photo by Seyi vibez (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Seyi_Vibez.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/b3/b9/68/b3b96832-237f-14b2-96d7-57b02edddcfd/199316742930_cover.jpg/600x600bb.jpg',1466080951),
('ar1304716885','https://upload.wikimedia.org/wikipedia/commons/a/a7/Rema_at_2019_LFW_%28cropped%29.png','Photo by Thealfe Studios (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Rema_at_2019_LFW_(cropped).png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f1/d1/4c/f1d14c12-278f-5613-f9e2-82ab14c4d837/ticket.autyeqvi.jpg/600x600bb.jpg',1304716885),
('ar1436064480','https://thumb.wikimedia.org/wikipedia/commons/thumb/7/77/Asake_performing_in_a_Toronto_concert_%282024%29_%28cropped%29.png/960px-Asake_performing_in_a_Toronto_concert_%282024%29_%28cropped%29.png','Photo by Mensah Memories (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Asake_performing_in_a_Toronto_concert_(2024)_(cropped).png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d0/51/42/d051420b-00aa-9213-c828-94223c55548f/199316686104_cover.jpg/600x600bb.jpg',1436064480),
('ar1548010465',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/df/af/a0/dfafa077-d8e1-35b0-eed6-c0beb3fb7180/0.jpg/600x600bb.jpg',1548010465),
('ar1459319359','https://thumb.wikimedia.org/wikipedia/commons/thumb/e/e9/Omah_Lay_performing_in_2023.jpg/960px-Omah_Lay_performing_in_2023.jpg','Photo by Warner Records (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Omah_Lay_performing_in_2023.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/17/71/9d/17719d17-93d7-e09e-f2db-5d674ceb90ed/823375044253_Cover.jpg/600x600bb.jpg',1459319359),
('ar1525349313',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/07/50/17/0750177d-ca0c-48ba-1e5a-c31d36d08cf8/1200220429271.jpg/600x600bb.jpg',1525349313),
('ar1663972108',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/7d/88/e7/7d88e727-5000-35f2-3874-cf0387dcdc72/823375363484_Cover.jpg/600x600bb.jpg',1663972108),
('ar1842475980',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/bf/a1/d8/bfa1d8aa-fc6c-0165-f06d-e966c8a736b2/711209712464-copy-676e68da.png/600x600bb.jpg',1842475980),
('ar1033968464','https://upload.wikimedia.org/wikipedia/commons/8/89/Blaqbonez.jpg','Photo by Plus TV Africa (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Blaqbonez.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/5e/76/9d/5e769d7d-951f-c7cb-f39f-2c1826847268/1200220155705.jpg/600x600bb.jpg',1033968464),
('ar1347142581',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/19/5f/70/195f709f-ada5-2cfd-14a0-925b548c1a84/199316032659_cover.jpg/600x600bb.jpg',1347142581),
('ar309335750','https://upload.wikimedia.org/wikipedia/commons/0/0a/Wizkid_at_Iyanya%27s_album_launch_concert%2C_2013_%28cropped%29.jpg','Photo by TCD PHOTOGRAPHY/The TCD Concept Ltd (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Wizkid_at_Iyanya%27s_album_launch_concert,_2013_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f0/d9/fb/f0d9fbd9-4fb2-0b9f-4178-97c2b865f22d/199316437584_cover.jpg/600x600bb.jpg',309335750),
('ar514017875',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/25/66/c8/2566c85e-8ddb-f649-32ff-ce29d7f1ae55/601527075306.png/600x600bb.jpg',514017875),
('ar1456464026','https://thumb.wikimedia.org/wikipedia/commons/thumb/1/19/Victony.jpg/960px-Victony.jpg','Photo by Abbasheshe (CC0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Victony.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/23/bb/78/23bb78fc-237f-793b-961b-b8234e5794b4/885288298222.jpg/600x600bb.jpg',1456464026),
('ar1680875385',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ba/21/ab/ba21ab1b-bbe7-873e-b69d-67241bab59fa/820233969222.jpg/600x600bb.jpg',1680875385),
('ar1437009453','https://upload.wikimedia.org/wikipedia/commons/f/f0/Fireboy_DML.png','Photo by Wazobia Max TV (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Fireboy_DML.png','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e6/f3/a7/e6f3a7b3-56c8-66d8-c19b-8e615f713000/199316775273_cover.jpg/600x600bb.jpg',1437009453),
('ar1718414006',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/b7/98/e3/b798e358-d205-6edf-153b-db42b12e04df/5026854226088.jpg/600x600bb.jpg',1718414006),
('ar1688474315',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a0/bc/ef/a0bcef4f-93d0-a17a-29b8-540cb9d78178/0.jpg/600x600bb.jpg',1688474315),
('ar1236267297','https://upload.wikimedia.org/wikipedia/commons/d/de/Gunna_in_2021.png','Photo by HOTSPOTATL (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Gunna_in_2021.png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/39/1e/0c/391e0c06-1536-a90f-7c49-06b9289c37e1/075679606358.jpg/600x600bb.jpg',1236267297),
('ar1528869332',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/74/78/8c/74788cc3-166c-c7b2-57c4-0197654235f7/820233984683.jpg/600x600bb.jpg',1528869332),
('ar1536429348','https://upload.wikimedia.org/wikipedia/commons/1/1e/Ayra_Starr_performing_in_2023_at_Shoke_Shoke_Festival.jpg','Photo by Capital FM Kenya (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Ayra_Starr_performing_in_2023_at_Shoke_Shoke_Festival.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/01/ac/4c/01ac4c06-014d-a251-7bb6-2c095cc17484/26UMGIM69208.rgb.jpg/600x600bb.jpg',1536429348),
('ar597214610','https://upload.wikimedia.org/wikipedia/commons/2/23/Anitta_for_Attractive_Mindset_podcast_02.jpg','Photo by Attractive Mindset (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Anitta_for_Attractive_Mindset_podcast_02.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/3a/bf/6a/3abf6a92-7a22-5cdb-209b-54f2e38cf623/26UMGIM96099.rgb.jpg/600x600bb.jpg',597214610),
('ar36270',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/21/ba/ce/21bacef9-f185-20d8-6be0-dc5becd7940d/075679545190.jpg/600x600bb.jpg',36270),
('ar1451633044',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/7c/87/ef/7c87ef00-9a81-67e0-dc0c-d783bee16db0/193872824697_cover.jpg/600x600bb.jpg',1451633044),
('ar173410059',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/d1/e1/07/d1e1078d-ee86-8ca9-4236-da4a93964fc2/1200220455881.jpg/600x600bb.jpg',173410059),
('ar1198758946','https://upload.wikimedia.org/wikipedia/commons/b/bd/J%C3%A3o_Lollapalooza_Brazil_2022_%2803%29.png','Photo by Humor Multishow (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:J%C3%A3o_Lollapalooza_Brazil_2022_(03).png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/9c/07/a7/9c07a740-a651-f8be-40d3-afee76974367/26UMGIM97503.rgb.jpg/600x600bb.jpg',1198758946),
('ar1627313242',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f0/05/5c/f0055c6d-16b0-f331-058e-703fd7b52590/1200220331840.jpg/600x600bb.jpg',1627313242),
('ar1337429178',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music123/v4/8b/99/f6/8b99f654-6dcb-f6b1-31d1-66f6b43c5e63/193872507910_cover.jpg/600x600bb.jpg',1337429178),
('ar20044','https://thumb.wikimedia.org/wikipedia/commons/thumb/7/78/MadonnaO2171023_%2897_of_133%29_%2853269593787%29_%28cropped%29.jpg/960px-MadonnaO2171023_%2897_of_133%29_%2853269593787%29_%28cropped%29.jpg','Photo by Raph_PH (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:MadonnaO2171023_(97_of_133)_(53269593787)_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1b/cd/11/1bcd1147-b559-3732-4994-18cb732c26e2/093624816508.jpg/600x600bb.jpg',20044),
('ar1458516589',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/bd/22/a8/bd22a8f9-4791-4271-4e8a-a51e58fca8c2/cover.jpg/600x600bb.jpg',1458516589),
('ar883131348','https://thumb.wikimedia.org/wikipedia/commons/thumb/7/73/BTS_during_a_White_House_press_conference_May_31%2C_2022_%28cropped%29.jpg/960px-BTS_during_a_White_House_press_conference_May_31%2C_2022_%28cropped%29.jpg','Photo by The White House (Public domain) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:BTS_during_a_White_House_press_conference_May_31,_2022_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/83/cb/bc/83cbbc49-cfad-aeaf-3292-0dd428290d81/198704942365_Cover.jpg/600x600bb.jpg',883131348),
('ar157738712',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ef/71/d5/ef71d577-9fb6-5b5f-b104-35b06eb3f809/0.jpg/600x600bb.jpg',157738712),
('ar331122',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/91/64/52/916452b3-8a70-0d6d-a1e8-46ba1b328a17/0.jpg/600x600bb.jpg',331122),
('ar464835513','https://upload.wikimedia.org/wikipedia/commons/3/3a/Tinashe_2020_Vogue_1.jpg','Photo by Tiffany Frances (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Tinashe_2020_Vogue_1.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/33/26/5a/33265a39-a36e-9455-716c-0e63a9173b29/075679570758.jpg/600x600bb.jpg',464835513),
('ar377492004','https://thumb.wikimedia.org/wikipedia/commons/thumb/0/0b/SENSACIONAL%21_2024_-_MARINA_SENA_%2854312729181%29_%28cropped%29.jpg/960px-SENSACIONAL%21_2024_-_MARINA_SENA_%2854312729181%29_%28cropped%29.jpg','Photo by Festival Sensacional (CC BY-SA 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:SENSACIONAL!_2024_-_MARINA_SENA_(54312729181)_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d9/44/9d/d9449d4c-46ea-d73d-015c-6437f281bbaa/196872989106.jpg/600x600bb.jpg',377492004),
('ar1424342162','https://thumb.wikimedia.org/wikipedia/commons/thumb/d/d3/Slayyyter_%40_The_Novo_11_11_2023_%2853426916559%29.jpg/960px-Slayyyter_%40_The_Novo_11_11_2023_%2853426916559%29.jpg','Photo by Justin Higuchi (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Slayyyter_@_The_Novo_11_11_2023_(53426916559).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/36/31/c0/3631c09b-428c-59d9-f2a0-7b93ff0d24a2/196874787007.jpg/600x600bb.jpg',1424342162),
('ar1294854589',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music123/v4/a5/6d/96/a56d9634-cdf7-7c59-d041-2c5e60b74176/193872824604_cover.jpg/600x600bb.jpg',1294854589),
('ar723844870','https://upload.wikimedia.org/wikipedia/commons/c/c7/Marilia_Mendonca_Pecuaria_de_Goiania_2018_2.jpg','Photo by Record Goiás (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Marilia_Mendonca_Pecuaria_de_Goiania_2018_2.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/da/d2/ec/dad2ecdc-12a6-af80-32ae-0319c401779e/196874977620.jpg/600x600bb.jpg',723844870),
('ar589477027',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/68/0f/fd/680ffdcb-d476-a130-f096-ef7372582a50/00602478597497_Cover.jpg/600x600bb.jpg',589477027),
('ar1494828149',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/ec/2a/d2/ec2ad2aa-dc9e-0035-b6dc-ab5b3dd87456/cover.jpg/600x600bb.jpg',1494828149),
('ar1173165419','https://upload.wikimedia.org/wikipedia/commons/3/3d/Doode_Teto_e_Matue_%28cropped%29.jpg','Photo by Arnaldo Jovem (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Doode_Teto_e_Matue_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/9c/ac/95/9cac9567-6ffa-e640-d619-46564733b11f/196874248850.jpg/600x600bb.jpg',1173165419),
('ar1444637054',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/27/a2/3c/27a23cc0-ee2c-7515-9569-8fd37b4f0621/711641359654.jpg/600x600bb.jpg',1444637054),
('ar1065981054','https://upload.wikimedia.org/wikipedia/commons/c/c7/BillieEilishO2140725-39_-_54665577407_%28cropped%29.jpg','Photo by Raph_PH (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:BillieEilishO2140725-39_-_54665577407_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/92/9f/69/929f69f1-9977-3a44-d674-11f70c852d1b/24UMGIM36186.rgb.jpg/600x600bb.jpg',1065981054),
('ar1171421960','https://upload.wikimedia.org/wikipedia/commons/c/c5/Pabllo_Vittar_-_TVZ_2024_%281%29.png','Photo by Multishow (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Pabllo_Vittar_-_TVZ_2024_(1).png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/50/76/be/5076be6d-5115-4f43-4da8-cae3c564133f/885288071498.jpg/600x600bb.jpg',1171421960),
('ar390647681','https://upload.wikimedia.org/wikipedia/commons/6/61/Sabrina_Carpenter_-_O2_Arena_2025_-_086_%28cropped_2%29.jpg','Photo by Raph_PH (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Sabrina_Carpenter_-_O2_Arena_2025_-_086_(cropped_2).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/cc/bc/ef/ccbcefb5-cf3a-1c55-0173-c37602827c7a/25UMGIM81699.rgb.jpg/600x600bb.jpg',390647681),
('ar573502408',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/73/13/27/731327eb-6eba-ca81-d3a2-fdc1d72e6252/fe454afc-d176-4879-9cb3-90bf0d2da397.jpg/600x600bb.jpg',573502408),
('ar277293880','https://upload.wikimedia.org/wikipedia/commons/f/f3/Lady_Gaga_at_Oscars_2016.jpg','Photo by Office of the Vice President of the United States (Public domain) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Lady_Gaga_at_Oscars_2016.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/c5/43/8b/c5438b81-75e8-3a0a-05ee-4f29ae0b9bb3/25UMGIM07433.rgb.jpg/600x600bb.jpg',277293880),
('ar435966642',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/92/56/b1/9256b135-a929-bfc4-607a-b37dd3ea74cc/888735957604.png/600x600bb.jpg',435966642),
('ar1091407312','https://upload.wikimedia.org/wikipedia/commons/4/42/Liniker_no_TVZ_Multishow_em_2023.jpg','Photo by Multishow (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Liniker_no_TVZ_Multishow_em_2023.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/52/a0/29/52a029fe-621c-b449-0c6a-15cfb0784e6c/8447053186220.jpg/600x600bb.jpg',1091407312),
('ar419624008','https://upload.wikimedia.org/wikipedia/commons/d/d2/SB19_Pablo_for_Round_Festival%2C_2023.png','Photo by Round Festival (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:SB19_Pablo_for_Round_Festival,_2023.png','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/fc/31/a2/fc31a272-540c-0cd4-cb7e-d7bdf934a526/cover.jpg/600x600bb.jpg',419624008),
('ar1508635562',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/49/da/93/49da9371-7b87-9b7a-98d7-1496a89a86af/8721639055101.jpg/600x600bb.jpg',1508635562),
('ar464296584','https://upload.wikimedia.org/wikipedia/commons/1/11/Lana_Del_Rey_Seattle.jpg','Photo by Mike Monaghan from Seattle, United States (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Lana_Del_Rey_Seattle.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/c5/df/dd/c5dfdd9c-24f2-de01-246c-fcc5e028f705/12UMGIM53864.rgb.jpg/600x600bb.jpg',464296584),
('ar783852351',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/96/5e/3a/965e3a91-ba29-7a28-05c1-398897eca9b8/26UM1IM43849.rgb.jpg/600x600bb.jpg',783852351),
('ar1442094707',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/94/48/46/94484633-e4b4-a4a3-e6ce-5ede9850157c/7891430505479.jpg/600x600bb.jpg',1442094707),
('ar962221033',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d9/cc/da/d9ccdae5-6251-b671-dbf3-5b0508dc52ad/26UM1IM13923.rgb.jpg/600x600bb.jpg',962221033),
('ar74456960','https://upload.wikimedia.org/wikipedia/commons/8/89/Spitzband.PNG','Photo by Suzuki.-''~ (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Spitzband.PNG','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/82/02/33/820233c2-db70-976c-3244-1c7fc1ea0e48/26UM1IM35069.rgb.jpg/600x600bb.jpg',74456960),
('ar555230743',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/63/26/3b/63263b3b-ea9a-fdde-d7c1-5b43fb67188a/4517331102175.jpg/600x600bb.jpg',555230743),
('ar1772019148','https://thumb.wikimedia.org/wikipedia/commons/thumb/7/70/Snow_Man.jpg/960px-Snow_Man.jpg','Photo by Johnny &amp; Associates, Inc. (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Snow_Man.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ab/0a/6e/ab0a6ec4-38a9-d18a-109b-f67758daf7cb/ANTCD-A0000020952.jpg/600x600bb.jpg',1772019148),
('ar1304823362','https://thumb.wikimedia.org/wikipedia/commons/thumb/5/50/Stray_Kids_at_the_40th_Golden_Disc_Awards%2C_January_10%2C_2026_%281%29.png/960px-Stray_Kids_at_the_40th_Golden_Disc_Awards%2C_January_10%2C_2026_%281%29.png','Photo by K-POPIT 케이팝잇 (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Stray_Kids_at_the_40th_Golden_Disc_Awards,_January_10,_2026_(1).png','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e9/ea/13/e9ea1310-a7c2-cc23-aa8a-7a9bfce24ee0/4547366864731.jpg/600x600bb.jpg',1304823362),
('ar1104839687','https://upload.wikimedia.org/wikipedia/commons/4/46/Chanmina_Zepp_New_Taipei_2025_%28cropped%29.jpg','Photo by De81112 (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Chanmina_Zepp_New_Taipei_2025_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/5b/21/31/5b21317e-a5d3-800e-39b5-b4d4c69af2b1/4547366860191.jpg/600x600bb.jpg',1104839687),
('ar1649344367','https://thumb.wikimedia.org/wikipedia/commons/thumb/a/a8/Travis_Japan.jpg/960px-Travis_Japan.jpg','Photo by Johnny &amp; Associates, Inc. (at that time) (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Travis_Japan.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/6b/da/d9/6bdad980-a723-2291-d36a-10c56cd30223/26UM1IM15358.rgb.jpg/600x600bb.jpg',1649344367),
('ar1579021180',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ed/f2/36/edf236d5-4773-2ad5-94ce-42f1f400b296/ANTCD-A0000020993.jpg/600x600bb.jpg',1579021180),
('ar1486113150',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/66/16/6a/66166a67-597d-5444-4983-9c7701ec6b54/25UMGIM80468.rgb.jpg/600x600bb.jpg',1486113150),
('ar923192068',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/ac/98/af/ac98af4b-cce3-6e93-9a2d-22ef17ae1302/859752980920_cover.jpg/600x600bb.jpg',923192068),
('ar1792783458',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/5b/16/2c/5b162ca7-fd06-103b-c8db-344b24fd2a80/4547366806434.jpg/600x600bb.jpg',1792783458),
('ar252239625','https://thumb.wikimedia.org/wikipedia/commons/thumb/2/23/One_Ok_Rock_in_Budapest%2C_D%C3%BCrer_Kert%2C_2019-05-19.jpg/960px-One_Ok_Rock_in_Budapest%2C_D%C3%BCrer_Kert%2C_2019-05-19.jpg','Photo by Frank Olivér (Infinite Beat) (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:One_Ok_Rock_in_Budapest,_D%C3%BCrer_Kert,_2019-05-19.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/23/14/ae/2314ae9c-8465-1664-8304-fe8afdbae994/075679550842.jpg/600x600bb.jpg',252239625),
('ar422510610',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/a2/2d/14/a22d1413-c6ae-5f20-1bff-4d7f169e7152/fix.jpg/600x600bb.jpg',422510610),
('ar1554819302',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/81/39/9b/81399bdd-73a8-2ed5-de35-2fd07e7fcc9a/4550796858249_cover.png/600x600bb.jpg',1554819302),
('ar302361237',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/47/e4/c7/47e4c7c5-e01d-8cca-d5ec-5eaf8fff0ddd/26UM1IM26511.rgb.jpg/600x600bb.jpg',302361237),
('ar1187144298',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music113/v4/9e/6f/9a/9e6f9a33-3153-7da7-9b05-a3b28c67a93e/12041200.jpg/600x600bb.jpg',1187144298),
('ar6816826384',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/b4/5a/d5/b45ad515-fb66-78ba-e7ae-36c17d55a823/26UM1IM15664.rgb.jpg/600x600bb.jpg',6816826384),
('ar530814268',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/6b/0f/0b/6b0f0b3d-e842-5ee1-83a8-1b12142a9dfd/dj.bpfbtyiy.jpg/600x600bb.jpg',530814268),
('ar1356706755',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d0/c1/3e/d0c13e26-39b8-76b3-8ba5-b4412872260f/VEATP-45880.jpg/600x600bb.jpg',1356706755),
('ar18756224','https://upload.wikimedia.org/wikipedia/commons/b/b3/Hikaru_Utada_at_Spotify_Tokyo.png','Photo by Goldnrush Podcast (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Hikaru_Utada_at_Spotify_Tokyo.png','https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/77/67/00/77670013-e2ed-437a-dc30-e9cb74056cbe/00600406427052.rgb.jpg/600x600bb.jpg',18756224),
('ar428909573','https://upload.wikimedia.org/wikipedia/commons/7/75/Misuchiru.gif','Photo by http://chilpoko.gozaru.jp (Attribution) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Misuchiru.gif','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/19/72/ec/1972ec03-1f7f-5879-8639-489f80dd6df1/TFCC-81201.jpg/600x600bb.jpg',428909573),
('ar1838696637',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/65/e7/9b/65e79b76-5634-3cbb-5563-3f40184f47cf/ANTCD-A0000021490.jpg/600x600bb.jpg',1838696637),
('ar960568308',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music113/v4/9c/7d/88/9c7d883d-4477-bf68-f56f-a726030a63a2/PCCA_04822.jpg/600x600bb.jpg',960568308),
('ar1487570516','https://upload.wikimedia.org/wikipedia/commons/d/d9/Vaundy_2025.jpg','Photo by Mister Mega (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Vaundy_2025.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/09/89/00/09890002-b2de-3637-39b2-f6c2d34d0e93/197189854859.jpg/600x600bb.jpg',1487570516),
('ar635154255',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/cc/bb/d2/ccbbd243-dd6f-4913-cb2d-ff86f7377e70/28897.jpg/600x600bb.jpg',635154255),
('ar6798112601',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/b3/1b/50/b31b50d3-c70b-3272-bfea-e370638593b3/4550752693389_cover.png/600x600bb.jpg',6798112601),
('ar1734748690',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/60/45/ad/6045ad8b-e770-4924-4fc3-99d07461bae0/4549276783560.jpg/600x600bb.jpg',1734748690),
('ar252312257','https://thumb.wikimedia.org/wikipedia/commons/thumb/d/d0/Sakanaction11.jpg/960px-Sakanaction11.jpg','Photo by カメラがいっぱい (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Sakanaction11.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/60/9b/bb/609bbb5d-96eb-ae16-f08a-81a3223deb24/VICL-63999.jpg/600x600bb.jpg',252312257),
('ar318754656',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/5b/9b/8e/5b9b8ef2-998e-1210-8454-dfebfbf6271c/BB_COVER_IMAGE_4000.jpg/600x600bb.jpg',318754656),
('ar998838184',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/12/fc/2f/12fc2f9b-d6b0-2bde-0308-6538670dde32/711641270355.jpg/600x600bb.jpg',998838184),
('ar722071359',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/02/6a/99/026a998e-835f-81a9-d5e5-f0fbf091caf7/cover-C_JAMM_NEW.jpg/600x600bb.jpg',722071359),
('ar365442996','https://thumb.wikimedia.org/wikipedia/commons/thumb/8/84/%EA%B2%80%EC%A0%95%EC%B9%98%EB%A7%88_2023%EB%85%84%EC%97%90.jpg/960px-%EA%B2%80%EC%A0%95%EC%B9%98%EB%A7%88_2023%EB%85%84%EC%97%90.jpg','Photo by 레스터기타 (CC0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:%EA%B2%80%EC%A0%95%EC%B9%98%EB%A7%88_2023%EB%85%84%EC%97%90.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/33/f1/f3/33f1f3d4-c3b9-6528-cc99-ee7215dc1d12/TEEN_TROUBLES.jpg/600x600bb.jpg',365442996),
('ar1265125493',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/27/4d/d1/274dd1bd-137b-0183-b980-fa66c918be1f/cover_KM0019916_1.jpg/600x600bb.jpg',1265125493),
('ar1587319780',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/e3/a2/92/e3a29246-0798-e5c8-50eb-96da2056b55f/888272193886_Cover.jpg/600x600bb.jpg',1587319780),
('ar1208839599',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/9a/12/b9/9a12b999-8abc-b0c2-ba6e-7729562eaab6/888735957383.png/600x600bb.jpg',1208839599),
('ar1451173894',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d4/b3/85/d4b385b3-5083-0380-25bc-495c102e96cb/8800388620355_cover.jpg/600x600bb.jpg',1451173894),
('ar1210027731',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e9/e6/b5/e9e6b5ae-0ad8-d62c-d5c5-efa6cb4879e7/8804775414299.jpg/600x600bb.jpg',1210027731),
('ar1812849650',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d6/6b/a1/d66ba1e6-7fe6-74ee-182d-5fcac2823266/8800388555442_cover.png/600x600bb.jpg',1812849650),
('ar1406242696','https://upload.wikimedia.org/wikipedia/commons/b/b3/Blackpink_Ros%C3%A9_Rimowa_1.jpg','Photo by TV10 (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Blackpink_Ros%C3%A9_Rimowa_1.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/4d/cb/54/4dcb5453-7493-cd68-81f8-fc7ae28101ce/8800287299416_cover.jpg/600x600bb.jpg',1406242696),
('ar918231350',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music114/v4/bb/47/a3/bb47a36e-57b8-9260-f9a4-d09851145c45/00602557100556.rgb.jpg/600x600bb.jpg',918231350),
('ar1635469693',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/4e/64/34/4e64344b-3ac6-c503-2c41-257a15401416/192641873096_Cover.jpg/600x600bb.jpg',1635469693),
('ar887777364',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a8/1c/4f/a81c4fab-7fde-5778-62b0-cff45e9116fc/888272189803_Cover.jpg/600x600bb.jpg',887777364),
('ar1044952521',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/14/18/42/1418424b-6f42-89e7-d504-82383bff5a4b/cover_KM0021930_1.jpg/600x600bb.jpg',1044952521),
('ar6828416071',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/12/a1/0f/12a10f2f-a3e2-f1ae-ef90-ae5feb3f05c2/859750380357_cover.jpg/600x600bb.jpg',6828416071),
('ar1477295619',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/71/b6/82/71b6820b-97a2-9968-c5a8-b659103030b1/5054197659843.jpg/600x600bb.jpg',1477295619),
('ar1585441872',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ca/82/b9/ca82b9ed-6fc1-b6d5-8bcc-859a7b0ffb9d/199999294887.png/600x600bb.jpg',1585441872),
('ar1073594183',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/c7/8e/34/c78e346b-646e-db6c-2de1-7022c5e56a69/8809704421188_Cover.jpg/600x600bb.jpg',1073594183),
('ar913944','https://upload.wikimedia.org/wikipedia/commons/7/78/Jennie_2026_GDA_1.jpg','Photo by 티비텐 TV10 (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Jennie_2026_GDA_1.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/c4/9f/f1/c49ff171-59c6-6cc3-0576-9247f9b1e58b/dj.nmzxiamh.jpg/600x600bb.jpg',913944),
('ar1831651635','https://thumb.wikimedia.org/wikipedia/commons/thumb/8/86/CORTIS_Dior_PhotoCall_1.jpg/960px-CORTIS_Dior_PhotoCall_1.jpg','Photo by TV10 (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:CORTIS_Dior_PhotoCall_1.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/99/db/df/99dbdf86-b7f8-86ce-e8da-4ddd845f1bdc/823375359456_Cover.jpg/600x600bb.jpg',1831651635),
('ar320569549','https://upload.wikimedia.org/wikipedia/commons/6/6c/P20260719DT-1213_President_Donald_J._Trump_and_First_Lady_Melania_Trump_attend_the_FIFA_World_Cup_Final_%28cropped_2%29.jpg','Photo by Daniel Torok (Public domain) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:P20260719DT-1213_President_Donald_J._Trump_and_First_Lady_Melania_Trump_attend_the_FIFA_World_Cup_Final_(cropped_2).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e0/cb/3e/e0cb3e1c-0dde-156d-d500-7943bc4ddebd/25UM1IM36272.rgb.jpg/600x600bb.jpg',320569549),
('ar1613668993',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/c8/a4/c6/c8a4c64f-89b3-9ef2-473f-4ad423a03c5b/887928030421.jpg/600x600bb.jpg',1613668993),
('ar1713474161',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a6/d8/31/a6d831af-322c-57e3-a470-5acc23dd84c1/1963625067621_cover.jpg/600x600bb.jpg',1713474161),
('ar1715073363',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/4a/cb/70/4acb70a7-1dab-7ec5-4e03-a69ffd7dd150/1200220429264.jpg/600x600bb.jpg',1715073363),
('ar1480741185','https://upload.wikimedia.org/wikipedia/commons/5/51/Nsqkk.jpg','Photo by CapitanTick3 (CC0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Nsqkk.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/98/ae/11/98ae1157-1776-fa1e-4bda-a1358383d86e/823375457275_Cover.jpg/600x600bb.jpg',1480741185),
('ar1442059565','https://thumb.wikimedia.org/wikipedia/commons/thumb/0/05/Junior_H_%40_El_Domo_Care_-_Monterrey%2C_2022.png/960px-Junior_H_%40_El_Domo_Care_-_Monterrey%2C_2022.png','Photo by SessionLive (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Junior_H_@_El_Domo_Care_-_Monterrey,_2022.png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ff/01/31/ff013190-3956-b78b-2387-4c08ff846c57/ticket.bjhwaepu.jpg/600x600bb.jpg',1442059565),
('ar1275690475','https://thumb.wikimedia.org/wikipedia/commons/thumb/f/f4/Fuerza_Regida_-_Capital_One_Arena_-_Washington_D.C..jpeg/960px-Fuerza_Regida_-_Capital_One_Arena_-_Washington_D.C..jpeg','Photo by Floppykart (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Fuerza_Regida_-_Capital_One_Arena_-_Washington_D.C..jpeg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/51/0a/a3/510aa39f-7a41-b53c-70a0-6a0df60645bb/196872995978.jpg/600x600bb.jpg',1275690475),
('ar1500139475',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e0/18/df/e018df9b-e0e8-2a69-a2d0-0dc0bb5baf01/820200237644.jpg/600x600bb.jpg',1500139475),
('ar1789644329',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/80/03/1f/80031f12-fb82-924b-48c1-2c34dda8b95e/1200214033859.jpg/600x600bb.jpg',1789644329),
('ar1370744631','https://thumb.wikimedia.org/wikipedia/commons/thumb/c/cb/Omar_Courtz_%22Goddess%22_2024.png/960px-Omar_Courtz_%22Goddess%22_2024.png','Photo by Omar Courtz (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Omar_Courtz_%22Goddess%22_2024.png','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/0b/13/d6/0b13d6d1-d5b9-03f4-a7b8-29f00faad00f/820200317964.jpg/600x600bb.jpg',1370744631),
('ar332360809','https://upload.wikimedia.org/wikipedia/commons/d/d1/Ed_Maverick_julio_de_2021.jpg','Photo by Diegoxcharly (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Ed_Maverick_julio_de_2021.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/62/ca/06/62ca06f6-1034-c932-8145-d1d288dea180/26UM1IM33914.rgb.jpg/600x600bb.jpg',332360809),
('ar1690905306','https://upload.wikimedia.org/wikipedia/commons/4/46/Tito_Double_P.jpg','Photo by LexiBoomBoom (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Tito_Double_P.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/12/7f/f3/127ff377-13e7-ef61-af15-1549dfc50efd/820233186261.jpg/600x600bb.jpg',1690905306),
('ar1686896695','https://upload.wikimedia.org/wikipedia/commons/5/5a/Net%C3%B3n_Vega%2C_performing_in_Monterrey_%282024-09-24%29.png','Photo by Villa Records México (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Net%C3%B3n_Vega,_performing_in_Monterrey_(2024-09-24).png','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/bf/b8/7b/bfb87bdf-9da6-880f-0fca-f74f22135f5b/1963622918315_cover.jpg/600x600bb.jpg',1686896695),
('ar1550107106',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e4/62/5b/e4625b86-f8db-94df-6f4a-9072ae0c62d2/823375107002_Cover.jpg/600x600bb.jpg',1550107106),
('ar336904','https://upload.wikimedia.org/wikipedia/commons/8/81/Luis_miguel_328_%28cropped%29_%282%29.jpg','Photo by camposart (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Luis_miguel_328_(cropped)_(2).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music/fa/a3/47/mzi.hiaqptsd.jpg/600x600bb.jpg',336904),
('ar1406984792','https://upload.wikimedia.org/wikipedia/commons/8/82/Cano4.jpg','Photo by https://www.youtube.com/channel/UCoHq_YXYcZGObsCqvymQpEA (EL BARBAS PRODUCTION) (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Cano4.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/b9/4f/81/b94f81a4-00f3-4cc1-3257-0fdc763cdb9e/196874661499.jpg/600x600bb.jpg',1406984792),
('ar1766532018',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/6b/12/38/6b123892-cb1d-b99b-4eb2-9bccce467a6d/823375110088_Cover.jpg/600x600bb.jpg',1766532018),
('ar1107186883','https://upload.wikimedia.org/wikipedia/commons/0/07/2023-11-16_Gala_de_los_Latin_Grammy%2C_13_%28cropped%29.jpg','Photo by Junta de Andalucía (CC BY-SA 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:2023-11-16_Gala_de_los_Latin_Grammy,_13_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ab/e8/09/abe8092d-ef44-61b9-6b50-ab7efb78ca51/196872401516.jpg/600x600bb.jpg',1107186883),
('ar1570164065',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f4/9e/1a/f49e1a9f-422b-c3df-c7d9-3a8436dc2b05/196874281321.jpg/600x600bb.jpg',1570164065),
('ar193167653','https://thumb.wikimedia.org/wikipedia/commons/thumb/a/a3/Tainy-byPhilipRomano.jpg/960px-Tainy-byPhilipRomano.jpg','Photo by PhilipRomano (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Tainy-byPhilipRomano.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/ad/da/1f/adda1f4a-f2d3-fe31-c965-e0753d2990ad/196922654572_Cover.jpg/600x600bb.jpg',193167653),
('ar1455262408',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/90/52/6e/90526e94-89c7-8387-458f-1972f7995d48/1200214495824.jpg/600x600bb.jpg',1455262408),
('ar1525011514',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/7e/18/d8/7e18d808-c164-4b88-15d6-a9c15905b97b/artwork.jpg/600x600bb.jpg',1525011514),
('ar1531646916',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/93/2d/2f/932d2fab-0679-a185-e8aa-20eba7bb76ff/198704042225_Cover.jpg/600x600bb.jpg',1531646916),
('ar7044841','https://upload.wikimedia.org/wikipedia/commons/f/f7/%C3%81lvaro_D%C3%ADaz_2023.jpg','Photo by Canela Music (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:%C3%81lvaro_D%C3%ADaz_2023.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/53/3a/bd/533abda9-b144-defd-84d8-bc203757c32a/26UMGIM52886.rgb.jpg/600x600bb.jpg',7044841),
('ar455690468','https://upload.wikimedia.org/wikipedia/commons/2/23/SDMconcert.jpg','Photo by J24N (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:SDMconcert.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ad/e4/93/ade493dc-b63b-61ec-cac2-b2fe4d9108a7/cover.jpg/600x600bb.jpg',455690468),
('ar301345693','https://thumb.wikimedia.org/wikipedia/commons/thumb/2/24/LetoConcert.jpg/960px-LetoConcert.jpg','Photo by J24N (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:LetoConcert.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/98/00/7b/98007bfa-9d53-5a1d-55e0-9c1b98fb1947/cover.jpg/600x600bb.jpg',301345693),
('ar320366644','https://thumb.wikimedia.org/wikipedia/commons/thumb/0/06/Festival_des_Vieilles_Charrues_2022_-_Ninho_-_004.jpg/960px-Festival_des_Vieilles_Charrues_2022_-_Ninho_-_004.jpg','Photo by Fab_Photo_29 (CC BY-SA 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Festival_des_Vieilles_Charrues_2022_-_Ninho_-_004.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/49/93/f1/4993f1e8-a25a-24d4-2aea-c96084ef38da/1200220348640.jpg/600x600bb.jpg',320366644),
('ar1628384979',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f3/3a/d2/f33ad271-ce6d-2aaa-39bf-57e9bc8ea761/5056556187615_cover.jpg/600x600bb.jpg',1628384979),
('ar1326906077',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/b8/f2/00/b8f2009f-6bb9-cf31-769e-655689770532/26UM1IM40473.rgb.jpg/600x600bb.jpg',1326906077),
('ar1334731593','https://thumb.wikimedia.org/wikipedia/commons/thumb/3/30/TiakolaConcert.jpg/960px-TiakolaConcert.jpg','Photo by J24N (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:TiakolaConcert.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/8d/43/1c/8d431c7d-6d86-f830-d914-0a18c497e02a/1200214616663.jpg/600x600bb.jpg',1334731593),
('ar1590123413',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/1f/76/33/1f7633e7-aa04-9d0c-3a44-c848744ee4c3/26UM1IM07939.rgb.jpg/600x600bb.jpg',1590123413),
('ar1790549673','https://thumb.wikimedia.org/wikipedia/commons/thumb/b/bd/Marine_in_2025-3.jpg/960px-Marine_in_2025-3.jpg','Photo by ManuRoquette (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Marine_in_2025-3.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/29/64/10/2964104d-5191-f339-e358-57fb6ef9524a/196874631928.jpg/600x600bb.jpg',1790549673),
('ar49056296','https://upload.wikimedia.org/wikipedia/commons/d/dd/NIRO%2C_rappeur_fran%C3%A7ais.png','Photo by Kodintd (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:NIRO,_rappeur_fran%C3%A7ais.png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/b4/02/28/b40228f4-a462-15da-a470-5b2e5ac37b6d/196874816240.jpg/600x600bb.jpg',49056296),
('ar1237131130','https://upload.wikimedia.org/wikipedia/commons/c/c9/Ad%C3%A8le_Castillon_mars_2019_%28cropped%29.jpg','Photo by APcdp (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Ad%C3%A8le_Castillon_mars_2019_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/da/60/7f/da607f40-ad90-e0bd-f402-ea42c659b18e/196874583470.jpg/600x600bb.jpg',1237131130),
('ar1641583283',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d2/a6/8e/d2a68e07-93b5-18d0-3694-685332052800/cover.jpg/600x600bb.jpg',1641583283),
('ar1699016233',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ee/92/3f/ee923fb3-6225-ff37-e01c-24abc403a8f6/artwork.jpg/600x600bb.jpg',1699016233),
('ar347191506',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/25/9e/fc/259efc42-8b83-b0d5-188e-e96fac3db474/cover.jpg/600x600bb.jpg',347191506),
('ar1042004371','https://thumb.wikimedia.org/wikipedia/commons/thumb/d/d6/Aya_Nakamura.jpg/960px-Aya_Nakamura.jpg','Photo by Mathis.aclr (CC0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Aya_Nakamura.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/4f/21/52/4f215265-175c-f38f-f6c0-eb78536b70ed/5026854227283.jpg/600x600bb.jpg',1042004371),
('ar1551454180',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/53/4c/96/534c9625-9c61-07df-ae01-1484f4e6e97d/5400863216412_cover.jpg/600x600bb.jpg',1551454180),
('ar1850450570',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/21/d7/89/21d789e9-5d12-ccd4-2a83-400b258db992/cover.jpg/600x600bb.jpg',1850450570),
('ar1880631993',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/21/0e/ba/210ebaaa-7be7-8017-2a6a-0596b70675a5/cover.jpg/600x600bb.jpg',1880631993),
('ar370571621','https://upload.wikimedia.org/wikipedia/commons/2/25/PNL_%28Peace_N%E2%80%99_Lov%C3%A9s%29_%2716_concert.jpg','Photo by HansenG (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:PNL_(Peace_N%E2%80%99_Lov%C3%A9s)_%2716_concert.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music113/v4/45/65/a9/4565a97f-670e-b093-7e84-85eb99b4f969/cover.jpg/600x600bb.jpg',370571621),
('ar1521956435',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ec/64/40/ec6440f8-2059-ec6d-2693-7c0ab2d8fce7/196874929254.jpg/600x600bb.jpg',1521956435),
('ar1087921238',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/39/c6/4f/39c64f69-b10c-544d-158d-8d11575fda3d/cover.jpg/600x600bb.jpg',1087921238),
('ar1551258720','https://thumb.wikimedia.org/wikipedia/commons/thumb/f/f7/Werenoi.jpg/960px-Werenoi.jpg','Photo by J24N (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Werenoi.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/8e/53/97/8e5397e2-ddb3-a026-2fdc-227df4ac4fc6/cover.jpg/600x600bb.jpg',1551258720),
('ar603535478','https://upload.wikimedia.org/wikipedia/commons/e/e3/Louane_Emera_Lumi%C3%A8res_2015.jpg','Photo by Georges Biard (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Louane_Emera_Lumi%C3%A8res_2015.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/88/24/e0/8824e0b1-8695-e259-62f8-efc81e80a560/26UM1IM11123.rgb.jpg/600x600bb.jpg',603535478),
('ar871234256','https://thumb.wikimedia.org/wikipedia/commons/thumb/2/2d/Vianney_%2819572339963%29.jpg/960px-Vianney_%2819572339963%29.jpg','Photo by Patrick S. from BAZIEGE, FRANCE (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Vianney_(19572339963).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1f/e8/31/1fe8311c-c3b4-69cb-7830-9319ef8c5cc1/cover.jpg/600x600bb.jpg',871234256),
('ar132793877','https://upload.wikimedia.org/wikipedia/commons/d/d3/Myl%C3%A8ne_farmer_Live_2019_%28cropped%29.jpg','Photo by Boydu90 (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Myl%C3%A8ne_farmer_Live_2019_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/09/8e/c8/098ec8e1-279c-786e-9ee4-28db2a039d1c/196874746028.jpg/600x600bb.jpg',132793877),
('ar1373339414','https://thumb.wikimedia.org/wikipedia/commons/thumb/9/97/Festival_des_Vieilles_Charrues_2018_-_Ang%C3%A8le_-_011.jpg/960px-Festival_des_Vieilles_Charrues_2018_-_Ang%C3%A8le_-_011.jpg','Photo by Thesupermat (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Festival_des_Vieilles_Charrues_2018_-_Ang%C3%A8le_-_011.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/bc/39/8c/bc398c3b-f73a-0d32-a375-58b9778af5f3/196874659786.jpg/600x600bb.jpg',1373339414),
('ar633585653',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/28/74/ae/2874aef7-579a-27ee-ab11-acfce8a5b85d/3596975202091_cover.jpg/600x600bb.jpg',633585653),
('ar26485617','https://thumb.wikimedia.org/wikipedia/commons/thumb/0/0c/Booba_15%C3%A8me_%C3%A9dition_du_FEMUA_-_05.jpg/960px-Booba_15%C3%A8me_%C3%A9dition_du_FEMUA_-_05.jpg','Photo by BorisAhonon (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Booba_15%C3%A8me_%C3%A9dition_du_FEMUA_-_05.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/03/09/0a/03090a94-fe3b-de79-3299-b5f2dfeb7002/26UM1IM31811.rgb.jpg/600x600bb.jpg',26485617),
('ar498198638','https://thumb.wikimedia.org/wikipedia/commons/thumb/d/d4/Pomme_Bourges_Autoharpe.jpg/960px-Pomme_Bourges_Autoharpe.jpg','Photo by EddyLlrg (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Pomme_Bourges_Autoharpe.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/52/b8/60/52b86012-54c9-950f-fc02-e465038aa398/cover.jpg/600x600bb.jpg',498198638),
('ar1642969481','https://thumb.wikimedia.org/wikipedia/commons/thumb/f/f0/Ino_Casablanca_en_concert_%282026%29.jpg/960px-Ino_Casablanca_en_concert_%282026%29.jpg','Photo by LISONJES (CC0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Ino_Casablanca_en_concert_(2026).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f0/05/ae/f005aefd-a3c8-0012-f0a4-6fe27ba68161/1200220202881.jpg/600x600bb.jpg',1642969481),
('ar938877810',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/d8/59/81/d8598167-b550-a530-f615-9ef4c3fd110d/859713652415_cover.tif/600x600bb.jpg',938877810),
('ar1606213832',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/db/18/85/db1885df-d7de-1b56-5d7c-e5c8468359a0/cover.jpg/600x600bb.jpg',1606213832),
('ar316583534','https://thumb.wikimedia.org/wikipedia/commons/thumb/5/57/PLK_%C3%A0_N%C3%AEmes_en_2024.jpg/960px-PLK_%C3%A0_N%C3%AEmes_en_2024.jpg','Photo by Dieegcmo (CC0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:PLK_%C3%A0_N%C3%AEmes_en_2024.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/2e/16/d8/2e16d80e-bcc5-8990-74a2-d1768ee23330/3596975053396_cover.jpg/600x600bb.jpg',316583534),
('ar250647018','https://upload.wikimedia.org/wikipedia/commons/0/08/JUL_-_Julien_Mari_2018.jpg','Photo by Tigrouas135 (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:JUL_-_Julien_Mari_2018.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/fd/f8/67/fdf867fc-41a4-9ab9-cbc4-1a5b2b7d3483/cover.jpg/600x600bb.jpg',250647018),
('ar654464861',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/ac/f4/3e/acf43eaf-2693-0795-ef7a-308e7ca575b7/cover_10220152.jpg/600x600bb.jpg',654464861),
('ar1643630538',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/8c/b7/17/8cb717db-e02c-c2cd-382c-fef7acadee59/artwork.jpg/600x600bb.jpg',1643630538),
('ar1021730955',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/cd/ac/a9/cdaca99b-6440-ed32-7a10-ce4104612350/196875022060.jpg/600x600bb.jpg',1021730955),
('ar1693489739',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/15/24/4b/15244bda-436c-bd59-cd98-b7826b0093d9/artwork.jpg/600x600bb.jpg',1693489739),
('ar1287413348',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a9/09/ab/a909ab34-5dea-628f-c313-ec5fd75a853d/196874987407.jpg/600x600bb.jpg',1287413348),
('ar1475354228',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/41/e8/83/41e883b5-719b-445a-2a1e-98228a3799e8/766214704881.jpg/600x600bb.jpg',1475354228),
('ar1364913180','https://thumb.wikimedia.org/wikipedia/commons/thumb/9/92/Khuba2021.jpg/960px-Khuba2021.jpg','Photo by Sanelerhoo (CC0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Khuba2021.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/50/e3/ac/50e3ac15-d63a-a97e-cd52-b2f72a592a24/26UM1IM48251.rgb.jpg/600x600bb.jpg',1364913180),
('ar1668449775',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a0/3d/af/a03dafd5-ad5f-f98c-2cfe-2dbab1baab1d/712132272346_cover.jpg/600x600bb.jpg',1668449775),
('ar312866508',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/12/2f/c7/122fc78b-54b7-f182-393e-7b3f285f9040/60041232810038_Cover.jpg/600x600bb.jpg',312866508),
('ar1708453224',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/0e/0a/de/0e0ade2c-93e4-4fcb-b670-39ba3993b166/1200220421039.jpg/600x600bb.jpg',1708453224),
('ar1303479456',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/5f/32/0e/5f320e32-8962-ba84-2f6e-0a4b6cc483c2/artwork.jpg/600x600bb.jpg',1303479456),
('ar1836589404',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/17/5a/25/175a2576-aad1-ae79-a7d9-7a55d8b987a5/artwork.jpg/600x600bb.jpg',1836589404),
('ar1305671349',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f1/59/3a/f1593a54-a1cc-fa94-2eed-f4a9e6536f7b/6009553476731_Cover.jpg/600x600bb.jpg',1305671349),
('ar213619033',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/2d/d1/95/2dd195af-41e8-4507-d3db-ce42661b3727/ticket.twsgpxjy.jpg/600x600bb.jpg',213619033),
('ar82051343',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/8b/2b/7b/8b2b7b20-092f-5764-35c2-7ec019829b30/6009888659991_Cover.jpg/600x600bb.jpg',82051343),
('ar1445744979','https://upload.wikimedia.org/wikipedia/commons/b/b7/Blxckie.jpg','Photo by myDMs Podcast (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Blxckie.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/34/5b/79/345b7969-8e99-bfc1-b99b-bc0e4946ad89/199316781885_cover.jpg/600x600bb.jpg',1445744979),
('ar459710289',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/42/4b/08/424b084b-8779-45f7-7cad-602926bbdb82/859743823069_cover.jpg/600x600bb.jpg',459710289),
('ar1628855274',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/88/57/5a/88575acf-f12a-85dc-b29d-bfd54777c403/5059449467986.png/600x600bb.jpg',1628855274),
('ar674220249',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/d3/12/3a/d3123acb-e017-181d-d7dd-cae0852bd908/artwork.jpg/600x600bb.jpg',674220249),
('ar1688549495',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a7/d0/3d/a7d03dbf-d758-2ea2-8cd6-1172ced152fc/1200220551200.jpg/600x600bb.jpg',1688549495),
('ar956074379',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/e4/a8/8f/e4a88f03-ea50-7d43-ffbf-73ac6b270fb6/196874993231.jpg/600x600bb.jpg',956074379),
('ar1516057436',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/48/a1/26/48a12607-ea29-9374-97d9-4db83461aebc/artwork.jpg/600x600bb.jpg',1516057436),
('ar1470506647',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/04/d2/14/04d2145b-1982-bf90-7774-5bd9eba23f1a/712132272278_cover.jpg/600x600bb.jpg',1470506647),
('ar1552925732','https://upload.wikimedia.org/wikipedia/commons/5/55/Guests_at_the_2026_Met_Gala_384_%28Tyla_facecrop%29.jpg','Photo by SWinxy (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Guests_at_the_2026_Met_Gala_384_(Tyla_facecrop).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f8/09/38/f8093848-393b-f23c-4ced-02679d75403f/196874296929.jpg/600x600bb.jpg',1552925732),
('ar891968156','https://thumb.wikimedia.org/wikipedia/commons/thumb/5/56/Snoh_Aalegra_April_2016_%28cropped_portrait%29.jpg/960px-Snoh_Aalegra_April_2016_%28cropped_portrait%29.jpg','Photo (CC BY-SA 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Snoh_Aalegra_April_2016_(cropped_portrait).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/11/17/75/11177586-6ecd-6183-ef18-11252eb229ca/193436490245_LLAlbumCover.jpg/600x600bb.jpg',891968156),
('ar1499341089',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/98/67/a3/9867a34e-61a3-51df-44d4-d11e1e353c8c/0.jpg/600x600bb.jpg',1499341089),
('ar1438113649',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/7f/66/47/7f664715-8231-e0fa-013c-a915f58df559/0885014238959.png/600x600bb.jpg',1438113649),
('ar73705833','https://thumb.wikimedia.org/wikipedia/commons/thumb/6/69/HOTSPOTATL_-_21_Savage_%26_J.Cole_Light_Birthday_Bash_ATL_2023_On_FIRE_%28xu6HKf40MX0_-_2m38s%29_%28cropped%29.jpg/960px-HOTSPOTATL_-_21_Savage_%26_J.Cole_Light_Birthday_Bash_ATL_2023_On_FIRE_%28xu6HKf40MX0_-_2m38s%29_%28cropped%29.jpg','Photo by HOTSPOTATL (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:HOTSPOTATL_-_21_Savage_%26_J.Cole_Light_Birthday_Bash_ATL_2023_On_FIRE_(xu6HKf40MX0_-_2m38s)_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/4a/8a/7c/4a8a7caa-73de-7343-092e-0ac2e97f4b2d/26UMGIM15402.rgb.jpg/600x600bb.jpg',73705833),
('ar1350008791',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/0a/84/20/0a8420c7-a3a3-71b2-ca8b-a34f81567be4/ticket.vaeralql.jpg/600x600bb.jpg',1350008791),
('ar1406309020',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/bc/ca/b9/bccab9de-694e-4649-ee84-104135af927e/757572942947.jpg/600x600bb.jpg',1406309020),
('ar1858805881',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ab/49/f2/ab49f21e-c61d-9f3b-ffa5-8f3ec41a54ee/artwork.jpg/600x600bb.jpg',1858805881),
('ar760860454',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f5/52/df/f552dfaa-2404-93ee-0432-ebc46c3328a1/859751616158_cover.jpg/600x600bb.jpg',760860454),
('ar1587312513',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/bd/48/0a/bd480aec-bc3f-22e5-666b-2c3638a0af82/711641216247.jpg/600x600bb.jpg',1587312513),
('ar1483468827',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ca/df/ea/cadfeae3-6213-8e97-328e-9e6e00643c54/196874420164.jpg/600x600bb.jpg',1483468827),
('ar1562043337',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/91/a4/ac/91a4ac87-9452-07f1-db87-86c41e30ff4e/1200220378289.jpg/600x600bb.jpg',1562043337),
('ar841365189',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/eb/91/e6/eb91e63b-f714-3d26-ce17-090c4d9ec0d6/artwork.jpg/600x600bb.jpg',841365189),
('ar569184847',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/47/61/88/476188e2-5cd5-2320-8f0b-f9cd978560fd/885288695823.jpg/600x600bb.jpg',569184847),
('ar827484156','https://thumb.wikimedia.org/wikipedia/commons/thumb/0/02/Sushin_Shyam.jpg/960px-Sushin_Shyam.jpg','Photo by Sai K shanmugam (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Sushin_Shyam.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/00/1b/aa/001baa17-a536-88d8-4701-75f59672415f/196874970492.jpg/600x600bb.jpg',827484156),
('ar1652280551',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ad/e4/2e/ade42ef5-8100-8374-c231-482176d534d4/1200220535811.jpg/600x600bb.jpg',1652280551),
('ar1206967804',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/dc/dc/a4/dcdca4bf-0e75-d88b-d211-c8c3eca5bfb9/8903431190581_cover.jpg/600x600bb.jpg',1206967804),
('ar6790094254',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/47/20/98/472098ba-3557-4af7-42c2-55df4e874fe6/8902633457058.jpg/600x600bb.jpg',6790094254),
('ar914892130',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/06/bd/e1/06bde161-335b-87fa-650a-f0d04bd9f55d/5021732889621.jpg/600x600bb.jpg',914892130),
('ar480976476',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/55/25/b4/5525b4ec-5854-7526-a2c9-df9d78fc89ec/885288108606.jpg/600x600bb.jpg',480976476),
('ar3249567','https://upload.wikimedia.org/wikipedia/commons/f/f7/AR_Rahman_At_The_%E2%80%98Marvel_Anthem%E2%80%99_Launch.jpg','Photo by Dani Charles Silverscreen Media Inc. (https://silverscreen.in) (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:AR_Rahman_At_The_%E2%80%98Marvel_Anthem%E2%80%99_Launch.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/41/db/60/41db6064-cb62-134e-dbac-1a6efa6748ed/8902894363013_cover.jpg/600x600bb.jpg',3249567),
('ar1705976897',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/73/50/d6/7350d69a-46c6-a863-20c8-6e0b89d22d59/885288865097.jpg/600x600bb.jpg',1705976897),
('ar266194090',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/39/55/ce/3955ce23-fcb2-b409-e3da-ac3e7de1ea99/196874692820.jpg/600x600bb.jpg',266194090),
('ar862626825',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/56/ab/3b/56ab3b25-37c6-3da4-6547-4dd19b71657c/885288654424.jpg/600x600bb.jpg',862626825),
('ar1259082689',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/f6/70/84/f6708434-0123-ff36-0ac3-7401e8cf0f94/8902894360807_cover.jpg/600x600bb.jpg',1259082689),
('ar1417482282',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/dc/ae/b7/dcaeb77a-0d81-2ca6-941a-f6a9ac7b1197/26UMGIM64188.rgb.jpg/600x600bb.jpg',1417482282),
('ar117755361',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/26/db/dc/26dbdcb2-5e78-06d3-42aa-58ec79e083e1/196875039907.jpg/600x600bb.jpg',117755361),
('ar366286202',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e2/cc/28/e2cc28f1-64dd-bf47-7b04-7ac0d1570c08/8903431210869_cover.jpg/600x600bb.jpg',366286202),
('ar1478949528',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/50/36/85/503685dc-4af5-503a-8a5c-aafbf82be115/823375498544_Cover.jpg/600x600bb.jpg',1478949528),
('ar479756766','https://thumb.wikimedia.org/wikipedia/commons/thumb/a/a0/The_Weeknd_Portrait_by_Brian_Ziff.jpg/960px-The_Weeknd_Portrait_by_Brian_Ziff.jpg','Photo by Brian Ziff (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:The_Weeknd_Portrait_by_Brian_Ziff.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/6f/bc/e6/6fbce6c4-c38c-72d8-4fd0-66cfff32f679/20UMGIM12176.rgb.jpg/600x600bb.jpg',479756766),
('ar213157068',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/43/3c/7a/433c7a84-116b-4001-115e-c8e34d57ebd0/886446235608.jpg/600x600bb.jpg',213157068),
('ar423087540','https://upload.wikimedia.org/wikipedia/commons/6/65/Diljit_Dosanjh_grace_the_media_meet_of_Phillauri_4_%28cropped%29.jpg','Photo by Bollywood Hungama (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Diljit_Dosanjh_grace_the_media_meet_of_Phillauri_4_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/8a/89/e4/8a89e445-d2c6-f8ac-a828-27818b0c1afe/859749638209_cover.jpg/600x600bb.jpg',423087540),
('ar1189926963',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f6/bb/3a/f6bb3a69-218f-4d3c-c099-5030ec68384d/1200214506148.jpg/600x600bb.jpg',1189926963),
('ar993446875',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/fc/50/b3/fc50b3ca-c94b-58eb-a10c-80287d82eba3/8903431981196_cover.jpg/600x600bb.jpg',993446875),
('ar1671322917',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ea/84/d0/ea84d056-f0dc-d573-e9d9-69bda64ff1a4/885288237689.jpg/600x600bb.jpg',1671322917),
('ar1090453929',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/18/09/59/18095965-918b-7b56-b033-5d65e294ee23/26UM1IM11924.rgb.jpg/600x600bb.jpg',1090453929),
('ar1065583569','https://upload.wikimedia.org/wikipedia/commons/5/5e/Parmish_Verma_snapped_promoting_Kanneda.jpg','Photo by Bollywood Hungama (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Parmish_Verma_snapped_promoting_Kanneda.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a9/3b/d4/a93bd4a7-2127-92c9-2462-8fb6f6222927/cover.jpg/600x600bb.jpg',1065583569),
('ar1485783998','https://upload.wikimedia.org/wikipedia/commons/2/2d/Hariharan_2007_-_still_27184.jpg','Photo by Bollywood Hungama (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Hariharan_2007_-_still_27184.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music123/v4/95/d3/10/95d31003-8561-e592-6f49-9d85c012c9cf/8902894665636_cover.jpg/600x600bb.jpg',1485783998),
('ar1426451834',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/4e/ee/c1/4eeec1af-3c5a-320d-40b2-00b9f04cc51b/8905285314991.jpg/600x600bb.jpg',1426451834),
('ar1595118244',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1b/ca/0d/1bca0dcb-fa2d-df63-46c5-5accb98d45b3/1200220209156.jpg/600x600bb.jpg',1595118244),
('ar1588276787',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/2a/1d/1b/2a1d1b93-f591-7a68-ab5e-55dbb4fedecb/1200214973834.jpg/600x600bb.jpg',1588276787),
('ar156075489',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/7c/20/cb/7c20cb3d-bc04-11d8-7279-bdbd64f65c9b/1200220406135.jpg/600x600bb.jpg',156075489),
('ar27384332','https://upload.wikimedia.org/wikipedia/commons/3/30/Estopa.jpg','Photo by Miguelamacias (Public domain) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Estopa.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/14/a0/15/14a0159b-3a20-1781-08f5-7f3d2cbd392c/196874576571.jpg/600x600bb.jpg',27384332),
('ar1455258609',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a7/28/fa/a728faa3-8460-91ca-806d-03296303f289/885288770957.jpg/600x600bb.jpg',1455258609),
('ar1466505110','https://thumb.wikimedia.org/wikipedia/commons/thumb/7/73/Arde_Bogot%C3%A1_Toro1.jpg/960px-Arde_Bogot%C3%A1_Toro1.jpg','Photo by Goldorak (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Arde_Bogot%C3%A1_Toro1.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/6a/2b/32/6a2b32b8-e8c9-a8a4-be4d-fdfec8de8c17/196874547014.jpg/600x600bb.jpg',1466505110),
('ar377761784','https://thumb.wikimedia.org/wikipedia/commons/thumb/a/af/Quevedo2023hh.jpg/960px-Quevedo2023hh.jpg','Photo by Helly (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Quevedo2023hh.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/56/e5/bf/56e5bfea-2071-1224-1c62-f6119195a949/8718521173821.jpg/600x600bb.jpg',377761784),
('ar95906480','https://upload.wikimedia.org/wikipedia/commons/0/0a/Sfdk.jpg','Photo by No machine-readable author provided. Steve-o~commonswiki assumed (based on copyright claims). (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Sfdk.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/07/f9/0b/07f90b48-56f9-f13b-d1c3-56c66fbcb719/885288237221.jpg/600x600bb.jpg',95906480),
('ar1302824608','https://upload.wikimedia.org/wikipedia/commons/e/e3/173794_aitana-estrena-dark-red-hair-40-music-awards-2023.jpg','Photo by Usermatiaz (CC0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:173794_aitana-estrena-dark-red-hair-40-music-awards-2023.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/43/08/06/430806b8-3b40-649f-37e9-37ff2ab702df/25UMGIM52016.rgb.jpg/600x600bb.jpg',1302824608),
('ar1438242777','https://upload.wikimedia.org/wikipedia/commons/b/bd/Goyas_2023_-_Sin_nombre_027_%28cropped%29.jpg','Photo by Pedro J Pacheco (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Goyas_2023_-_Sin_nombre_027_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/97/79/2e/97792e51-4107-bf59-6260-33fd8c7d28f7/196873008608.jpg/600x600bb.jpg',1438242777),
('ar104112776','https://thumb.wikimedia.org/wikipedia/commons/thumb/6/67/El_Barrio%2C_cantante.jpg/960px-El_Barrio%2C_cantante.jpg','Photo by La Cultura a Escena (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:El_Barrio,_cantante.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/94/a0/4c/94a04c8c-507e-28e3-d59a-a26d1be52697/8445775410098.png/600x600bb.jpg',104112776),
('ar1575261425',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/37/b9/82/37b9825a-1214-93ee-87f9-fae7f0311f89/26UM1IM22413.rgb.jpg/600x600bb.jpg',1575261425),
('ar1674937423',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/9d/f4/4e/9df44ed8-2e05-2da4-a4c4-e93be35104dc/1200220208883.jpg/600x600bb.jpg',1674937423),
('ar264654132',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ae/45/08/ae4508b8-d799-2ef5-8d01-7d2fe1b40145/26UM1IM31227.rgb.jpg/600x600bb.jpg',264654132),
('ar1454521713',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/35/c1/bc/35c1bc7b-60f3-c86e-36b1-0696452468c1/musica_para_dormir.jpg/600x600bb.jpg',1454521713),
('ar1715924692',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/44/c3/dd/44c3dde2-bb36-c622-315f-9683dfacb708/711641095316.jpg/600x600bb.jpg',1715924692),
('ar1204327935','https://thumb.wikimedia.org/wikipedia/commons/thumb/b/be/Ra%C3%BCl_Fern%C3%A1ndez%2C_Refree%2C_XII_Premis_Gaud%C3%AD_%282020%29.jpg/960px-Ra%C3%BCl_Fern%C3%A1ndez%2C_Refree%2C_XII_Premis_Gaud%C3%AD_%282020%29.jpg','Photo by GuillemMedina (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Ra%C3%BCl_Fern%C3%A1ndez,_Refree,_XII_Premis_Gaud%C3%AD_(2020).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/24/35/95/24359506-ddb9-f74f-2ab9-445e58d5976f/780163706123.jpg/600x600bb.jpg',1204327935),
('ar15889103',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/5c/18/bf/5c18bf4e-32a5-f084-2835-7dadb4ddf78d/26UM1IM20274.rgb.jpg/600x600bb.jpg',15889103),
('ar1174817313','https://thumb.wikimedia.org/wikipedia/commons/thumb/7/72/Premios_Goya_2026_-_Bad_Gyal-2_%28cropped%29.jpg/960px-Premios_Goya_2026_-_Bad_Gyal-2_%28cropped%29.jpg','Photo by Pedro J Pacheco (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Premios_Goya_2026_-_Bad_Gyal-2_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/99/aa/ba/99aaba84-e57c-6fbe-dd03-8bbb83f4ee08/26UMGIM11786.rgb.jpg/600x600bb.jpg',1174817313),
('ar164376380','https://upload.wikimedia.org/wikipedia/commons/6/62/Jay_Wheeler_2022.jpg','Photo by Tony Dandrades (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Jay_Wheeler_2022.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/71/98/7a/71987aa4-557e-61fd-66c8-a5536d21d31c/ticket.snrwquok.jpg/600x600bb.jpg',164376380),
('ar1607830552',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/fd/82/bd/fd82bdfb-e77c-01c8-0091-d4b2746c98c3/196589559944.jpg/600x600bb.jpg',1607830552),
('ar434832774',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/60/66/a9/6066a9a2-b1e8-d171-d8b3-7d044c040b94/196873751887.jpg/600x600bb.jpg',434832774),
('ar1603999441','https://thumb.wikimedia.org/wikipedia/commons/thumb/f/ff/Chiara_Oliver.png/960px-Chiara_Oliver.png','Photo by Chiaraoli88 (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Chiara_Oliver.png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/dc/6a/f1/dc6af1e3-3727-9097-b453-80f16d659f96/26UM1IM11132.rgb.jpg/600x600bb.jpg',1603999441),
('ar1186116587','https://upload.wikimedia.org/wikipedia/commons/f/f0/Manuel_Turizo_%28Dec_2024%29.png','Photo by PelucheEn ElEstuche (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Manuel_Turizo_(Dec_2024).png','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/15/48/eb/1548eb40-689d-e8b9-c15f-07e96286ccfc/196874823736.jpg/600x600bb.jpg',1186116587),
('ar1151805030',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/db/87/b6/db87b6b1-08bc-dcc1-0550-e398e6d15ba2/8033772855662.jpg/600x600bb.jpg',1151805030),
('ar1458516434',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/37/d9/12/37d91213-6d23-39ed-69c7-489212343be7/1200220455379.jpg/600x600bb.jpg',1458516434),
('ar1629220171',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/e8/de/8f/e8de8f78-db4f-8f88-974b-a17436f07dd8/cover.jpg/600x600bb.jpg',1629220171),
('ar408527217','https://upload.wikimedia.org/wikipedia/commons/9/98/Duko_concierto.jpg','Photo by Municipalidad de Mendoza (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Duko_concierto.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/cc/bf/6e/ccbf6ea0-00c9-462c-c091-81c844a6f9aa/711641152781.jpg/600x600bb.jpg',408527217),
('ar40787335',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music128/v4/bd/37/20/bd372029-a336-1436-70f3-b82c94cc7152/780381000522.jpg/600x600bb.jpg',40787335),
('ar194502100','https://thumb.wikimedia.org/wikipedia/commons/thumb/4/45/Feid%2C_Castigo_music_video%3B_Mar_2022.jpg/960px-Feid%2C_Castigo_music_video%3B_Mar_2022.jpg','Photo by Tribal Wiki Writer (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Feid,_Castigo_music_video;_Mar_2022.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/8f/d6/4c/8fd64cc6-e58c-2edc-1615-238b433a1170/26UM1IM12670.rgb.jpg/600x600bb.jpg',194502100),
('ar1505405328',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a9/28/51/a9285157-691c-f02d-0d4f-3adc2a7dad1c/73a9b2d8-f02f-4a65-9023-132a83426b4a.jpg/600x600bb.jpg',1505405328),
('ar640083120',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/c4/7e/5c/c47e5c39-e91b-17ab-d29f-fa1cec8885c8/194491704261.png/600x600bb.jpg',640083120),
('ar1470139605',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/8b/95/6b/8b956b63-4f21-899a-f912-f1c8a9f5d9f5/196873015750.jpg/600x600bb.jpg',1470139605),
('ar594279149',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/fc/b9/5e/fcb95e94-7e2a-16d2-9ce4-cd85db296abc/1200220269273.jpg/600x600bb.jpg',594279149),
('ar1457386767','https://upload.wikimedia.org/wikipedia/commons/8/80/Camilo_in_2019.jpg','Photo by Camilo (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Camilo_in_2019.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/5d/8d/ac/5d8dac18-ff61-feed-320c-b538f94e95cb/196874719695.jpg/600x600bb.jpg',1457386767),
('ar1481245915','https://upload.wikimedia.org/wikipedia/commons/f/f7/Blessd_en_Premios_Nuestra_Tierra_2022.jpg','Photo by Roberto Carlos García flores Maritza Ariza Periodista (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Blessd_en_Premios_Nuestra_Tierra_2022.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/33/a1/e5/33a1e588-73c9-9bf1-54eb-91275332dde2/1200214359645.jpg/600x600bb.jpg',1481245915),
('ar131870730',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music/8e/0c/36/mzi.nyflzqwg.jpg/600x600bb.jpg',131870730),
('ar1597598951',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f5/a6/33/f5a63325-8bd8-7e36-8850-878e2522169e/196873615486.jpg/600x600bb.jpg',1597598951),
('ar199869221',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/43/1f/fd/431ffd34-9299-3570-23a7-d486b023c81a/829410648561.png/600x600bb.jpg',199869221),
('ar1263552447','https://thumb.wikimedia.org/wikipedia/commons/thumb/7/7e/Ryan_Castro.jpg/960px-Ryan_Castro.jpg','Photo by Andrelovanegas (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Ryan_Castro.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/8b/bb/06/8bbb0602-9d85-c28b-6de1-558f89f38bfa/196873157443.jpg/600x600bb.jpg',1263552447),
('ar1573761238',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/58/ad/40/58ad40ef-6190-e466-47c7-cb8ba1b413b6/196873288499.jpg/600x600bb.jpg',1573761238),
('ar283578837','https://upload.wikimedia.org/wikipedia/commons/9/9d/Ozuna-2019.jpg','Photo by Sony Music Entertainment Sweden via Mynewsdesk (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Ozuna-2019.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/df/7c/1b/df7c1b32-0fca-94f0-866b-ba89e420ca04/697691884103.jpg/600x600bb.jpg',283578837),
('ar1557784234',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/2f/56/47/2f564714-7494-bc02-495d-cdea5eafb43e/885288859911.jpg/600x600bb.jpg',1557784234),
('ar1210225867','https://upload.wikimedia.org/wikipedia/commons/b/b3/Myke_Towers_in_interview_-_Tony_Dandrades_-_2021.png','Photo by Tony Dandrades (CC BY 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Myke_Towers_in_interview_-_Tony_Dandrades_-_2021.png','https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/76/63/86/76638602-1e1a-5656-20de-442dfb6e2b6f/194491908096.jpg/600x600bb.jpg',1210225867),
('ar1275242928',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/37/78/fd/3778fd46-790c-5ab0-cc98-25f17843148c/23UM1IM55597.rgb.jpg/600x600bb.jpg',1275242928),
('ar42264594','https://thumb.wikimedia.org/wikipedia/commons/thumb/6/6c/Sido_-_2020170220237_2020-06-18_Sido_-_Sven_-_1D_X_MK_II_-_0193_-_B70I4096.jpg/960px-Sido_-_2020170220237_2020-06-18_Sido_-_Sven_-_1D_X_MK_II_-_0193_-_B70I4096.jpg','Photo by Sven Mandel (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Sido_-_2020170220237_2020-06-18_Sido_-_Sven_-_1D_X_MK_II_-_0193_-_B70I4096.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d3/e4/d9/d3e4d9c4-5a97-bf68-89e1-3e617a4b1d5e/26UM1IM27856.rgb.jpg/600x600bb.jpg',42264594),
('ar397732566',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/ba/21/de/ba21de7d-ccc1-8feb-0591-6ba230506728/cover.jpg/600x600bb.jpg',397732566),
('ar825559',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/32/d5/2b/32d52b75-40c7-ce7c-1b20-cadca95089ad/4032989306732_3000.jpg/600x600bb.jpg',825559),
('ar289622519',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/d7/43/74/d743742a-b545-da8c-b433-ec5d6242eb6c/12UMGIM46482.rgb.jpg/600x600bb.jpg',289622519),
('ar80204262',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/20/72/ad/2072ad2a-ca61-b326-374e-fd290159a984/886447389782.jpg/600x600bb.jpg',80204262),
('ar1044990457',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/75/da/33/75da33c7-d27f-8929-ed6f-9f6bef9ed6c4/26UM1IM28052.rgb.jpg/600x600bb.jpg',1044990457),
('ar13432258','https://thumb.wikimedia.org/wikipedia/commons/thumb/3/35/Rea_Garvey_-_2019102193911_2019-04-12_Radio_Regenbogen_Award_2019_-_Sven_-_1D_X_MK_II_-_0990_-_AK8I0160.jpg/960px-Rea_Garvey_-_2019102193911_2019-04-12_Radio_Regenbogen_Award_2019_-_Sven_-_1D_X_MK_II_-_0990_-_AK8I0160.jpg','Photo by Sven Mandel (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Rea_Garvey_-_2019102193911_2019-04-12_Radio_Regenbogen_Award_2019_-_Sven_-_1D_X_MK_II_-_0990_-_AK8I0160.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/b9/34/f1/b934f111-bd13-569e-2ce7-33ad612fb2bd/26UM1IM26189.rgb.jpg/600x600bb.jpg',13432258),
('ar1579561486',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/21/36/ff/2136ff40-3248-ab9b-79c1-c13e9ae290ff/26UM1IM44636.rgb.jpg/600x600bb.jpg',1579561486),
('ar408932','https://thumb.wikimedia.org/wikipedia/commons/thumb/4/41/Rammstein_at_Wacken_Open_Air_2013_06.jpg/960px-Rammstein_at_Wacken_Open_Air_2013_06.jpg','Photo by Jonas Rogowski (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Rammstein_at_Wacken_Open_Air_2013_06.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/8c/f8/13/8cf8138c-ec87-c486-9920-cf3ca5fd1592/26UM1IM19631.rgb.jpg/600x600bb.jpg',408932),
('ar120785706','https://upload.wikimedia.org/wikipedia/commons/e/ef/Helene_Fischer_2016.jpg','Photo by Lemmes16 (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Helene_Fischer_2016.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a2/06/cb/a206cbe6-dc24-51d8-cee1-595e1404e0c6/26UM1IM36082.rgb.jpg/600x600bb.jpg',120785706),
('ar254258781',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music111/v4/af/ef/a6/afefa65c-84fc-f316-6400-469aaa453cf1/4251234325193_1448.jpg/600x600bb.jpg',254258781),
('ar971154213','https://thumb.wikimedia.org/wikipedia/commons/thumb/f/f7/Wincent_Weiss-4351.jpg/960px-Wincent_Weiss-4351.jpg','Photo by Harald Krichel (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Wincent_Weiss-4351.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/1d/81/23/1d812329-02c2-ef08-4303-e7300ef5b81b/24UMGIM93077.rgb.jpg/600x600bb.jpg',971154213),
('ar1177984235',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/93/97/d3/9397d3a5-4d94-e495-585a-d788266cb4e2/26UMGIM80769.rgb.jpg/600x600bb.jpg',1177984235),
('ar882054',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music114/v4/29/f2/40/29f24064-00b3-cf9d-4fa7-146df2bf264f/cover.jpg/600x600bb.jpg',882054),
('ar13498146',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/5d/b3/0e/5db30e9e-61e4-d77f-e1f9-f1979a10064a/26UM1IM35405.rgb.jpg/600x600bb.jpg',13498146),
('ar17316752','https://thumb.wikimedia.org/wikipedia/commons/thumb/9/99/Joy_Denalane_%28ZMF_2018%29_jm79978.jpg/960px-Joy_Denalane_%28ZMF_2018%29_jm79978.jpg','Photo by Joergens.mi (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Joy_Denalane_(ZMF_2018)_jm79978.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/7c/38/aa/7c38aa70-3ddb-af49-b613-b748540e417f/1200220170944.jpg/600x600bb.jpg',17316752),
('ar31187844','https://upload.wikimedia.org/wikipedia/commons/5/5d/Morten_Harket_Kongsberg_Jazzfestival_2018_%28221359%29.jpg','Photo by Tore Sætre (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Morten_Harket_Kongsberg_Jazzfestival_2018_(221359).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/d9/0e/c7/d90ec7f9-c5a9-6009-00fc-85ae4e5bcfc4/1200214945619.jpg/600x600bb.jpg',31187844),
('ar1215385364',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/16/3d/1a/163d1a54-deb1-b3e8-5270-022ddc938826/26UM1IM48753.rgb.jpg/600x600bb.jpg',1215385364),
('ar48987815',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/a9/51/9f/a9519f0e-b9a9-1bff-2dff-2adfce1ac937/886443265257.jpg/600x600bb.jpg',48987815),
('ar465342017','https://thumb.wikimedia.org/wikipedia/commons/thumb/2/24/Sasha.JPG/960px-Sasha.JPG','Photo by Alexander Blum (User Orator on de.wikipedia) (CC BY-SA 2.0 de) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Sasha.JPG','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/dc/9a/a3/dc9aa33b-8ca0-5cc5-460b-1f14a23de5fa/cover.jpg/600x600bb.jpg',465342017),
('ar530800076','https://thumb.wikimedia.org/wikipedia/commons/thumb/0/05/Vainstream2015_Antilopen_Gang-11.jpg/960px-Vainstream2015_Antilopen_Gang-11.jpg','Photo by Chris W. Braunschweiger (talk) (CC BY-SA 3.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Vainstream2015_Antilopen_Gang-11.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f8/c9/ac/f8c9acda-c9cc-7f3f-ac10-d7cab1a63ce3/8718521339647.jpg/600x600bb.jpg',530800076),
('ar1750778695',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/cc/bb/b4/ccbbb4ae-f7fd-99a5-1428-662af2849c48/198595032251.jpg/600x600bb.jpg',1750778695),
('ar5237267','https://thumb.wikimedia.org/wikipedia/commons/thumb/8/89/Nolting_SARAH_CONNOR_GWO-%2815_of_47%29.jpg/960px-Nolting_SARAH_CONNOR_GWO-%2815_of_47%29.jpg','Photo by Jacqueline Nolting (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Nolting_SARAH_CONNOR_GWO-(15_of_47).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/08/06/17/080617ce-ea30-6ce0-cfdc-8cc167f67907/22UMGIM82233.rgb.jpg/600x600bb.jpg',5237267),
('ar17973','https://thumb.wikimedia.org/wikipedia/commons/thumb/d/d9/Robbie_Williams_at_the_2024_Toronto_International_Film_Festival_%28cropped%29.jpg/960px-Robbie_Williams_at_the_2024_Toronto_International_Film_Festival_%28cropped%29.jpg','Photo by Kevin Payravi (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Robbie_Williams_at_the_2024_Toronto_International_Film_Festival_(cropped).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music114/v4/d1/73/c9/d173c945-4b56-2e17-5da5-874b9a8c609c/886448887188.jpg/600x600bb.jpg',17973),
('ar13478930','https://upload.wikimedia.org/wikipedia/commons/8/8f/Shakin%27_Stevens.jpg','Photo by Simon James from Darlington, UK (CC BY-SA 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Shakin%27_Stevens.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music/1a/fc/7f/mzi.znxgldzx.jpg/600x600bb.jpg',13478930),
('ar894337','https://thumb.wikimedia.org/wikipedia/commons/thumb/f/f2/George_Michael.jpeg/960px-George_Michael.jpeg','Photo by University of Houston Digital Library (Public domain) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:George_Michael.jpeg','https://is1-ssl.mzstatic.com/image/thumb/Music/v4/f9/4a/f6/f94af6b3-cdbc-1d81-ab8e-f39df8f77fec/884977918854.jpg/600x600bb.jpg',894337),
('ar1689012716',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/7c/29/b4/7c29b45f-15fb-98aa-e625-813caaf837b7/196874737187.jpg/600x600bb.jpg',1689012716),
('ar1633245914',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a6/9b/d0/a69bd0ba-76af-bedd-9857-a6e2cb3087e0/cover.jpg/600x600bb.jpg',1633245914),
('ar148662','https://thumb.wikimedia.org/wikipedia/commons/thumb/d/d8/Linkin_Park_-_From_Zero_Lead_Press_Photo_-_James_Minchin_III.jpg/960px-Linkin_Park_-_From_Zero_Lead_Press_Photo_-_James_Minchin_III.jpg','Photo by James Minchin III (rights holder), CeriRoberts (Warner Records representative) (CC BY-SA 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Linkin_Park_-_From_Zero_Lead_Press_Photo_-_James_Minchin_III.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/0e/5a/da/0e5ada8d-046b-2685-3a81-8160eaa54f5f/093624831402.jpg/600x600bb.jpg',148662),
('ar151566958',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/52/8b/54/528b5446-2141-7c39-ecb3-a3c236e97662/5059460107069.jpg/600x600bb.jpg',151566958),
('ar1446365464','https://upload.wikimedia.org/wikipedia/commons/9/9f/Tate_McRae_in_Manila_01_%28cropped%29_2.jpg','Photo by Patrick Cristiano (CC BY 4.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Tate_McRae_in_Manila_01_(cropped)_2.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e9/4d/17/e94d17d9-5745-b1cb-00a2-107b7091a0b7/196873763132.jpg/600x600bb.jpg',1446365464),
('ar535066',null,null,null,'https://is1-ssl.mzstatic.com/image/thumb/Music69/v4/59/e5/6f/59e56f9c-645c-02c2-1020-1e96f5506d2b/dj.vwmzfxdz.jpg/600x600bb.jpg',535066),
('ar466047278','https://thumb.wikimedia.org/wikipedia/commons/thumb/3/30/Pentatonix_2015.jpg/960px-Pentatonix_2015.jpg','Photo by Ralph Arvesen (CC BY 2.0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Pentatonix_2015.jpg','https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/b8/46/7d/b8467deb-c828-1ce9-6573-2e1303608a26/886447949801.jpg/600x600bb.jpg',466047278),
('ar2715720','https://thumb.wikimedia.org/wikipedia/commons/thumb/5/5c/Kanye_West_at_the_2009_Tribeca_Film_Festival_%28crop_2%29.jpg/960px-Kanye_West_at_the_2009_Tribeca_Film_Festival_%28crop_2%29.jpg','Photo by David Shankbone (Public domain) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Kanye_West_at_the_2009_Tribeca_Film_Festival_(crop_2).jpg','https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/2f/db/2c/2fdb2c9d-171c-c6dc-57ee-4bae2b4bb11a/07UMGIM12671.rgb.jpg/600x600bb.jpg',2715720),
('ar2357209','https://thumb.wikimedia.org/wikipedia/commons/thumb/6/65/Boney_M_in_Haarlem%2C_1991_-_01.jpg/960px-Boney_M_in_Haarlem%2C_1991_-_01.jpg','Photo by Fotopersbureau De Boer (CC0) via Wikimedia Commons','https://commons.wikimedia.org/wiki/File:Boney_M_in_Haarlem,_1991_-_01.jpg','https://is1-ssl.mzstatic.com/image/thumb/Features124/v4/93/b7/af/93b7afdb-a6a2-4931-5358-1d239941cf47/dj.cugcxfpi.jpg/600x600bb.jpg',2357209)
) v(id, img, credit, src, art, aid) where a.id = v.id;

-- Albums and podcasts from Apple's current charts
insert into public.catalog_items (id,type,title,artist_id,artist_name,year,cc,genre,source,apple_id,artwork_url,apple_url,release_date)
select v.id, v.type, v.title, coalesce((select x.id from public.artists x where x.apple_id = v.artist_aid::bigint), (select x.id from public.artists x where x.id = v.artist_id)),
  v.artist_name, v.year::int, '', v.genre, 'apple', v.aid::bigint, v.art, v.url, v.rd::date from (values
('am6837496123','album','Grand Theft Auto VI: The Album (Deluxe Edition)','ar36270',36270,'Vários intérpretes',2026,null,6837496123,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/21/ba/ce/21bacef9-f185-20d8-6be0-dc5becd7940d/075679545190.jpg/600x600bb.jpg','https://music.apple.com/br/album/grand-theft-auto-vi-the-album-deluxe-edition/6837496123','2026-11-23'),
('am1889992111','album','you seem pretty sad for a girl so in love','ar979458609',979458609,'Olivia Rodrigo',2026,'pop',1889992111,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1d/1b/f9/1d1bf9b1-44c6-9a6c-6ffb-c158488c06ce/26UMGIM39303.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/you-seem-pretty-sad-for-a-girl-so-in-love/1889992111','2026-06-12'),
('am1895420989','album','petal','ar412778295',412778295,'Ariana Grande',2026,'pop',1895420989,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/7e/e6/82/7ee682bd-1b17-6adc-be63-b5af1bdff369/26UMGIM51126.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/petal/1895420989','2026-07-31'),
('am6769568449','album','ICEMAN','ar271256',271256,'Drake',2026,'hiphop',6769568449,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/35/b9/06/35b90629-a873-14f8-4789-ffc324960038/26UMGIM63614.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/iceman/6769568449','2026-05-15'),
('am1817609404','album','The Art of Loving','ar1487253329',1487253329,'Olivia Dean',2025,'pop',1817609404,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/08/e2/21/08e22164-7c0b-1522-818f-e0e74f62dc49/25UMGIM69703.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/the-art-of-loving/1817609404','2025-09-26'),
('am6827357170','album','Daughter from Hell (Deluxe)','ar1450554836',1450554836,'Gracie Abrams',2026,'pop',6827357170,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/10/d4/d3/10d4d3c1-1832-f04c-5883-39fe81ed21fa/26UM1IM32920.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/daughter-from-hell-deluxe/6827357170','2026-11-20'),
('am6833589758','album','Carnaval De Luz (Deluxe Edition)','ar78500',78500,'U2',2026,'indie',6833589758,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/8d/1f/4c/8d1f4cb0-fe24-5bf5-c912-764b62c9f287/26UM1IM19145.rgb.jpg/600x600bb.jpg','https://music.apple.com/gb/album/carnaval-de-luz-deluxe-edition/6833589758','2026-11-12'),
('am6839341139','album','Real Hasta La Muerte II','ar996166916',996166916,'Anuel AA',2026,'latin',6839341139,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/05/b9/53/05b9530f-a9b2-37a4-3f91-fdbbac74f231/711641426653.jpg/600x600bb.jpg','https://music.apple.com/us/album/real-hasta-la-muerte-ii/6839341139','2026-11-26'),
('am1894997820','album','The Great Divide: The Last Of The Bugs','ar328583953',328583953,'Noah Kahan',2026,'indie',1894997820,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f9/aa/69/f9aa6992-40ca-a756-85ca-b27c48f7c720/26UMGIM02802.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/the-great-divide-the-last-of-the-bugs/1894997820','2026-04-25'),
('am1831874210','album','Christmas (Deluxe 10th Anniversary Edition)','ar799597',799597,'Michael Bublé',2024,null,1831874210,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/b5/64/30/b56430c1-aafb-4af5-0f29-f278c02d2093/093624826903.jpg/600x600bb.jpg','https://music.apple.com/us/album/christmas-deluxe-10th-anniversary-edition/1831874210','2024-12-05'),
('am6814997249','album','The Life of a Showgirl: The Encore','ar159260351',159260351,'Taylor Swift',2026,'pop',6814997249,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a0/dd/fd/a0ddfd72-ee9e-f046-6466-a5dbefc696fa/26UM1IM21436.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/the-life-of-a-showgirl-the-encore/6814997249','2026-09-24'),
('am6818209777','album','HABIBTI (FOMO)','ar271256',271256,'Drake',2026,'rnb',6818209777,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/bb/45/62/bb4562a3-45a2-539c-b557-a18ea060a476/26UMGIM63616.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/habibti-fomo/6818209777','2026-10-02'),
('am1820264137','album','KPop Demon Hunters (Soundtrack from the Netflix Film)','ar1820264140',1820264140,'KPop Demon Hunters Cast, HUNTR/X & Saja Boys',2025,'kpop',1820264137,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/e1/15/42/e1154273-8ecd-5702-e6e6-597f28001681/25UMGIM82363.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/kpop-demon-hunters-soundtrack-from-the-netflix-film/1820264137','2025-06-20'),
('am6796864741','album','NO ME ARREPIENTO DE SENTIR TANTO','karolg',290814601,'KAROL G',2026,'latin',6796864741,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/2b/66/b2/2b66b26c-ab23-faa1-c4ee-06fa2cce8f76/26UM1IM00558.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/no-me-arrepiento-de-sentir-tanto/6796864741','2026-08-07'),
('am1480780245','album','Merry Christmas (Deluxe Anniversary Edition)','ar91853',91853,'Mariah Carey',1994,'rnb',1480780245,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/1f/db/b1/1fdbb174-b7f3-2cb9-1e28-83e8137b95ae/886447958520.jpg/600x600bb.jpg','https://music.apple.com/us/album/merry-christmas-deluxe-anniversary-edition/1480780245','1994-10-28'),
('am1870984032','album','Kiss All The Time. Disco, Occasionally.','ar471260289',471260289,'Harry Styles',2026,'pop',1870984032,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/07/41/6a/07416a78-38b9-2d47-7ce8-8a52a44c510f/196874010112.jpg/600x600bb.jpg','https://music.apple.com/gb/album/kiss-all-the-time-disco-occasionally/1870984032','2026-03-06'),
('am6792883860','album','PRIMA','ar1765924916',1765924916,'ADÉLA',2026,'pop',6792883860,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/5d/77/7b/5d777b87-e796-0b3e-cef6-d37d993dd8fe/26UMGIM82371.rgb.jpg/600x600bb.jpg','https://music.apple.com/gb/album/prima/6792883860','2026-09-04'),
('am6820456312','album','Foreign Tongues, Loose Lips','ar1249595',1249595,'The Rolling Stones',2026,'rock',6820456312,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1c/cd/86/1ccd867e-7def-1fbe-e4d0-90b1cad7936f/26UM1IM29303.rgb.jpg/600x600bb.jpg','https://music.apple.com/gb/album/foreign-tongues-loose-lips/6820456312','2026-11-27'),
('am1417709876','album','Brown Noise: Loops for Relaxation, Deep Sleep, Meditation, And Babies','ar993038489',993038489,'SleepTherapy',2018,null,1417709876,'https://is1-ssl.mzstatic.com/image/thumb/Music128/v4/21/1e/77/211e77f4-beed-c073-526c-c182bbed597f/859727751685_cover.jpg/600x600bb.jpg','https://music.apple.com/us/album/brown-noise-loops-for-relaxation-deep-sleep-meditation/1417709876','2018-07-17'),
('am1440642493','album','Take Care (Deluxe Version)','ar271256',271256,'Drake',2011,'hiphop',1440642493,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/74/fb/d3/74fbd365-bd52-23b4-604b-7f164407b0a9/00602527899107.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/take-care-deluxe-version/1440642493','2011-11-15'),
('am6822944288','album','Young Manhood and Other Donatable Organs','ar1436413980',1436413980,'Zach Bryan',2026,'country',6822944288,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ea/98/f2/ea98f2b8-5131-29ae-2064-997234ef13bc/093624812647.jpg/600x600bb.jpg','https://music.apple.com/us/album/young-manhood-and-other-donatable-organs/6822944288','2026-10-16'),
('am1065946325','album','Baby Lullaby: Relaxing Piano Lullabies and Natural Sleep Aid for Baby Sleep Music','ar940778269',940778269,'Baby Lullaby Academy',2015,null,1065946325,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/ab/cb/17/abcb1725-a2e0-c4bc-8666-136f5782635a/859714545211_cover.jpg/600x600bb.jpg','https://music.apple.com/us/album/baby-lullaby-relaxing-piano-lullabies-and-natural/1065946325','2015-11-24'),
('am1871258329','album','OCTANE','ar1237012992',1237012992,'Don Toliver',2026,'hiphop',1871258329,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e8/e5/c6/e8e5c690-a958-622e-eb62-0dce6059300e/075679599360.jpg/600x600bb.jpg','https://music.apple.com/us/album/octane/1871258329','2026-01-30'),
('am1895159736','album','Dandelion','ar1384373733',1384373733,'Ella Langley',2026,'country',1895159736,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/26/35/03/26350323-d656-4817-49e6-4d658af8363a/196874332917.jpg/600x600bb.jpg','https://music.apple.com/us/album/dandelion/1895159736','2026-04-10'),
('am6792048044','album','I''m So Happy','ar1733956832',1733956832,'Ms. Rachel',2026,null,6792048044,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/0b/88/df/0b88df94-ec02-412b-a6bc-9ebef710142b/820233141529.jpg/600x600bb.jpg','https://music.apple.com/us/album/im-so-happy/6792048044','2026-09-25'),
('am1728501020','album','Stick Season (Forever)','ar328583953',328583953,'Noah Kahan',2024,'indie',1728501020,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/45/d1/c9/45d1c98b-8753-4e02-ba23-80e0d9bd43cc/24UMGIM07395.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/stick-season-forever/1728501020','2024-02-09'),
('am1582274783','album','SOUR (Video Version)','ar979458609',979458609,'Olivia Rodrigo',2021,'pop',1582274783,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/ce/63/06/ce6306bb-5830-af8f-8ebd-4eb7d3c14e1e/21UMGIM26092.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/sour-video-version/1582274783','2021-05-21'),
('am6792085051','album','Dopamine Chamber','ar1341828470',1341828470,'Fontaines D.C.',2026,'indie',6792085051,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/24/10/8c/24108c9c-845b-40f3-6175-9effb95e1d5c/191404167373.png/600x600bb.jpg','https://music.apple.com/gb/album/dopamine-chamber/6792085051','2026-10-16'),
('am6838298907','album','Area 51','ar1533522190',1533522190,'Cheema Y & Gur Sidhu',2026,null,6838298907,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e1/99/12/e1991268-dae1-c79f-a096-1f0465964e6f/711641361428.jpg/600x600bb.jpg','https://music.apple.com/gb/album/area-51/6838298907','2026-11-27'),
('am1660338864','album','Everyday Is Christmas (Snowman Deluxe Edition)','ar28721078',28721078,'Sia',2022,'pop',1660338864,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/77/c9/60/77c960a3-c5b4-5e9e-f7fc-ccebe114a37d/075679702234.jpg/600x600bb.jpg','https://music.apple.com/gb/album/everyday-is-christmas-snowman-deluxe-edition/1660338864','2022-12-30'),
('am1868862375','album','ARIRANG','ar883131348',883131348,'BTS',2026,'pop',1868862375,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/83/cb/bc/83cbbc49-cfad-aeaf-3292-0dd428290d81/198704942365_Cover.jpg/600x600bb.jpg','https://music.apple.com/br/album/arirang/1868862375','2026-03-20'),
('am1877481995','album','POR SI MAÑANA NO ESTOY','ar1370744631',1370744631,'Omar Courtz',2026,'latin',1877481995,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/0b/13/d6/0b13d6d1-d5b9-03f4-a7b8-29f00faad00f/820200317964.jpg/600x600bb.jpg','https://music.apple.com/mx/album/por-si-ma%C3%B1ana-no-estoy/1877481995','2026-02-19'),
('am1500776322','album','YHLQMDLG','badbunny',1126808565,'Bad Bunny',2020,'latin',1500776322,'https://is1-ssl.mzstatic.com/image/thumb/Music114/v4/8c/0f/81/8c0f81f2-9f10-5e3d-b9de-5961a73e8e52/195081078724.jpg/600x600bb.jpg','https://music.apple.com/mx/album/yhlqmdlg/1500776322','2020-02-29'),
('am1760193416','album','PRIMERA MUSA','ar1370744631',1370744631,'Omar Courtz',2024,'latin',1760193416,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/30/0f/48/300f48fd-f560-8aaf-17c1-00a4531ad61a/198588847695.jpg/600x600bb.jpg','https://music.apple.com/mx/album/primera-musa/1760193416','2024-09-20'),
('am1710982865','album','nadie sabe lo que va a pasar mañana','badbunny',1126808565,'Bad Bunny',2023,'latin',1710982865,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/00/e0/31/00e0311e-9dab-fd0c-fc37-ee3d36aafbf3/197190137897.jpg/600x600bb.jpg','https://music.apple.com/mx/album/nadie-sabe-lo-que-va-a-pasar-ma%C3%B1ana/1710982865','2023-10-13'),
('am1532787631','album','Música para Dormir Bebés - Sonidos de la Naturaleza','ar1525011514',1525011514,'Música Infantil TV',2020,null,1532787631,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/7e/18/d8/7e18d808-c164-4b88-15d6-a9c15905b97b/artwork.jpg/600x600bb.jpg','https://music.apple.com/mx/album/m%C3%BAsica-para-dormir-beb%C3%A9s-sonidos-de-la-naturaleza/1532787631','2020-09-21'),
('am1542102907','album','EL ÚLTIMO TOUR DEL MUNDO','badbunny',1126808565,'Bad Bunny',2020,'latin',1542102907,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/64/70/1c/64701cff-71ed-912f-ce62-71d409f5e6ad/195497640560.jpg/600x600bb.jpg','https://music.apple.com/mx/album/el-%C3%BAltimo-tour-del-mundo/1542102907','2020-11-27'),
('am6832737653','album','FRESH (Bonus Track)','ar1276656483',1276656483,'Lil Baby',2026,'hiphop',6832737653,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a8/20/5c/a8205c2f-43fa-fb84-8fba-ef55db2275fd/26UM1IM31430.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/fresh-bonus-track/6832737653','2026-11-10'),
('am1650319526','album','A Charlie Brown Christmas (Original 1965 TV Soundtrack) [2022 Mix]','ar2084011',2084011,'Vince Guaraldi Trio',1965,'soundtrack',1650319526,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/69/09/b6/6909b604-c967-e6cf-6b9b-dba54e42a2f2/22CRGIM33543.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/a-charlie-brown-christmas-original-1965-tv/1650319526','1965-12-09'),
('am1802103958','album','I’m The Problem','ar829142092',829142092,'Morgan Wallen',2025,'country',1802103958,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/1e/ef/26/1eef2600-29f4-5423-3052-26874afd2947/25UMGIM46050.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/im-the-problem/1802103958','2025-05-16'),
('am6810715695','album','Westside Whimsy','ar198431322',198431322,'Jhené Aiko',2026,'rnb',6810715695,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/5f/51/9f/5f519f49-44c1-6aeb-f289-5b14c677abb1/26UM1IM17017.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/westside-whimsy/6810715695','2026-09-11'),
('am6773775032','album','Oh yeah?','ar1210275020',1210275020,'Steve Lacy',2026,'indie',6773775032,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1c/b2/46/1cb246db-afae-a599-d377-44a7ea7267fa/196874346976.jpg/600x600bb.jpg','https://music.apple.com/us/album/oh-yeah/6773775032','2026-07-17'),
('am1025210938','album','Hamilton: An American Musical (Original Broadway Cast Recording)','ar329027198',329027198,'Lin-Manuel Miranda, Leslie Odom, Jr., Phillipa Soo, Daveed Diggs & Christopher Jackson',2015,'soundtrack',1025210938,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/f3/99/31/f399318c-3f0d-bfd5-7a69-0b78b22a90df/075679921338.jpg/600x600bb.jpg','https://music.apple.com/us/album/hamilton-an-american-musical-original-broadway-cast/1025210938','2015-09-25'),
('am6800467151','album','Mud','ar1223869670',1223869670,'Remi Wolf',2026,'pop',6800467151,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/9e/c6/db/9ec6db05-040b-4e63-c099-42406602a4e7/26UMGIM96852.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/mud/6800467151','2026-10-09'),
('am1818423949','album','One Thing At A Time','ar829142092',829142092,'Morgan Wallen',2023,'country',1818423949,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/82/eb/b3/82ebb3c6-2bd4-31fd-0eb9-57667f3590e1/00602455239419_Cover.jpg/600x600bb.jpg','https://music.apple.com/us/album/one-thing-at-a-time/1818423949','2023-03-03'),
('am1440841363','album','Views','ar271256',271256,'Drake',2016,'hiphop',1440841363,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/f2/0d/8b/f20d8bff-a927-ae98-6784-20a1f51cb23e/16UMGIM27642.rgb.jpg/600x600bb.jpg','https://music.apple.com/us/album/views/1440841363','2016-04-29'),
('am6769552402','album','Visitor (Deluxe)','ar1745678083',1745678083,'SIENNA SPIRO',2026,'pop',6769552402,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f4/e5/61/f4e561f5-3e73-68c7-7ca4-295ac5a063ed/26UMGIM51351.rgb.jpg/600x600bb.jpg','https://music.apple.com/gb/album/visitor-deluxe/6769552402','2026-07-03'),
('am6802901441','album','O My Beloved','ar1883403',1883403,'Kings of Leon',2026,'indie',6802901441,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/c2/84/79/c2847988-ab33-0de8-0dc3-ebf0c6cbd0b4/00823375343684_Cover.jpg/600x600bb.jpg','https://music.apple.com/gb/album/o-my-beloved/6802901441','2026-11-06'),
('am6781051268','album','Lost Weekend','ar697833299',697833299,'Phoebe Bridgers',2026,'indie',6781051268,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/aa/9e/a6/aa9ea64a-bbf2-470e-b447-fa407b4645fa/66852.jpg/600x600bb.jpg','https://music.apple.com/gb/album/lost-weekend/6781051268','2026-08-14'),
('am6832381363','album','Oldest Young Man','ar924923478',924923478,'2Baba',2026,null,6832381363,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/85/ca/2b/85ca2bfc-1d9b-d002-0a02-eac2f1750aae/0.jpg/600x600bb.jpg','https://music.apple.com/gb/album/oldest-young-man/6832381363','2026-11-27'),
('am6818148729','album','o\i','ar115433',115433,'Peter Gabriel',2026,'rock',6818148729,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/58/df/92/58df923b-ea4e-b9d6-65d4-fcaa57013812/PG24_PeterGabriel_OI_3000pxls.jpg/600x600bb.jpg','https://music.apple.com/gb/album/o-i/6818148729','2026-11-27'),
('am1742057774','album','THE TORTURED POETS DEPARTMENT: THE ANTHOLOGY','ar159260351',159260351,'Taylor Swift',2024,'pop',1742057774,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a4/86/59/a486593a-53c9-1c2a-5122-8f25339f7359/24UMGIM44778.rgb.jpg/600x600bb.jpg','https://music.apple.com/br/album/the-tortured-poets-department-the-anthology/1742057774','2024-04-19'),
('am6835781570','album','Unspecial - The 4th Album','ar435966642',435966642,'TAEYEON',2026,'kpop',6835781570,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/92/56/b1/9256b135-a929-bfc4-607a-b37dd3ea74cc/888735957604.png/600x600bb.jpg','https://music.apple.com/br/album/unspecial-the-4th-album/6835781570','2026-11-30'),
('am1848167516','album','LUX','rosalia',313845115,'ROSALÍA',2025,'latin',1848167516,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/95/ae/80/95ae8046-a6b9-e493-0def-5ae33d63f43a/196873722672.jpg/600x600bb.jpg','https://music.apple.com/br/album/lux/1848167516','2025-11-07'),
('am1709355600','album','$AD BOYZ 4 LIFE II','ar1442059565',1442059565,'Junior H',2023,'latin',1709355600,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/d3/13/2c/d3132c40-fb9c-e02e-50d8-cd66c24f4020/5054197834332.jpg/600x600bb.jpg','https://music.apple.com/mx/album/%24ad-boyz-4-life-ii/1709355600','2023-10-05'),
('am1804142476','album','111XPANTIA','ar1275690475',1275690475,'Fuerza Regida',2025,'latin',1804142476,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/51/0a/a3/510aa39f-7a41-b53c-70a0-6a0df60645bb/196872995978.jpg/600x600bb.jpg','https://music.apple.com/mx/album/111xpantia/1804142476','2025-05-02'),
('am1775462846','album','Cosa Nuestra','ar1107186883',1107186883,'Rauw Alejandro',2024,'latin',1775462846,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ab/e8/09/abe8092d-ef44-61b9-6b50-ab7efb78ca51/196872401516.jpg/600x600bb.jpg','https://music.apple.com/mx/album/cosa-nuestra/1775462846','2024-11-15'),
('am1712362875','album','Pa las Baby''s Y Belikeada','ar1275690475',1275690475,'Fuerza Regida',2023,'latin',1712362875,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/21/e3/b7/21e3b74f-571b-07ce-567b-a2aa8274c7b2/196871548922.jpg/600x600bb.jpg','https://music.apple.com/mx/album/pa-las-babys-y-belikeada/1712362875','2023-10-20'),
('am1709197767','album','DATA','ar193167653',193167653,'Tainy',2023,'latin',1709197767,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/ad/da/1f/adda1f4a-f2d3-fe31-c965-e0753d2990ad/196922654572_Cover.jpg/600x600bb.jpg','https://music.apple.com/mx/album/data/1709197767','2023-06-29'),
('am6771082594','album','OMAKASE','ar7044841',7044841,'Álvaro Díaz',2026,'latin',6771082594,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/53/3a/bd/533abda9-b144-defd-84d8-bc203757c32a/26UMGIM52886.rgb.jpg/600x600bb.jpg','https://music.apple.com/mx/album/omakase/6771082594','2026-05-22'),
('am1447554595','album','X 100PRE','badbunny',1126808565,'Bad Bunny',2018,'latin',1447554595,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/cf/3a/db/cf3adbe6-8ea1-f60f-60fd-713eefda3962/193483317984.jpg/600x600bb.jpg','https://music.apple.com/mx/album/x-100pre/1447554595','2018-12-24'),
('am6817338538','album','SORDO DE UN PIE','ar1595118244',1595118244,'Lucho RK',2026,'latin',6817338538,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1b/ca/0d/1bca0dcb-fa2d-df63-46c5-5accb98d45b3/1200220209156.jpg/600x600bb.jpg','https://music.apple.com/es/album/sordo-de-un-pie/6817338538','2026-10-09'),
('am996208894','album','Música para Dormir Profundamente: Duermes Bien con Sonidos Relajantes de la Naturaleza','ar1454521713',1454521713,'Linda Beldad',2015,null,996208894,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/35/c1/bc/35c1bc7b-60f3-c86e-36b1-0696452468c1/musica_para_dormir.jpg/600x600bb.jpg','https://music.apple.com/es/album/m%C3%BAsica-para-dormir-profundamente-duermes-bien-con-sonidos/996208894','2015-05-18'),
('am1716746078','album','Lluvia Para Dormir','ar1629220171',1629220171,'Música Ambiente',2023,'electronic',1716746078,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/e8/de/8f/e8de8f78-db4f-8f88-974b-a17436f07dd8/cover.jpg/600x600bb.jpg','https://music.apple.com/es/album/lluvia-para-dormir/1716746078','2023-02-27'),
('am6834596383','album','everything i said i am. / everything she said she is.','ar957498371',957498371,'YFN Lucci',2026,'hiphop',6834596383,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/34/e2/4f/34e24f49-2675-8572-e1a9-4f982f2b2ca1/075679546210.jpg/600x600bb.jpg','https://music.apple.com/us/album/everything-i-said-i-am-everything-she-said-she-is/6834596383','2026-11-20'),
('am6829222417','album','GOOD DOPE SELL ITSELF','ar1662748050',1662748050,'Belly Gang Kushington',2026,'hiphop',6829222417,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ac/d0/f1/acd0f101-210b-d83e-656b-6cbcfc7d5b2a/711641116417.jpg/600x600bb.jpg','https://music.apple.com/us/album/good-dope-sell-itself/6829222417','2026-11-13'),
('am6781873059','album','Don''t Look Down','ar1140623439',1140623439,'Rod Wave',2026,'hiphop',6781873059,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/16/67/4d/16674d50-a339-71bf-0aea-dc93b7dd8570/196874541357.jpg/600x600bb.jpg','https://music.apple.com/us/album/dont-look-down/6781873059','2026-08-28'),
('am1542331034','album','Rain Sounds For Sleep','ar1493554874',1493554874,'Silent Chills',2020,null,1542331034,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/29/89/2f/29892f37-c23c-5d72-f6e2-09619149b3b3/cover_4062851942317.jpg/600x600bb.jpg','https://music.apple.com/us/album/rain-sounds-for-sleep/1542331034','2020-12-11'),
('am6827763091','album','BETTER OVER TIME','ar1482508209',1482508209,'BigXthaPlug',2026,'hiphop',6827763091,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f2/30/e2/f230e2c5-8527-184a-12f7-442f85567061/711209295424.png/600x600bb.jpg','https://music.apple.com/us/album/better-over-time/6827763091','2026-11-02'),
('am6836507853','album','B4 Robert (archive tape)','ar1712935965',1712935965,'Raq baby',2026,'hiphop',6836507853,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/68/09/15/68091522-1f11-e82a-8641-1190793c97f1/808391417434.jpg/600x600bb.jpg','https://music.apple.com/us/album/b4-robert-archive-tape/6836507853','2026-11-27'),
('am6825883834','album','Dying In This House','ar1793284156',1793284156,'Mack Geiger',2026,'country',6825883834,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/fb/a2/91/fba291db-11f2-c55d-36bd-f69fe6635771/196874914748.jpg/600x600bb.jpg','https://music.apple.com/us/album/dying-in-this-house/6825883834','2026-11-06'),
('am6830426421','album','Unfuckwitable 2','ar689177365',689177365,'Babyface Ray',2026,'hiphop',6830426421,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/54/d6/87/54d687eb-97bc-9777-8928-db6000f590d6/199316789805_cover.jpg/600x600bb.jpg','https://music.apple.com/us/album/unfuckwitable-2/6830426421','2026-11-13'),
('am6814095592','album','$ome $exy $ongs 4 U','ar666648192',666648192,'PARTYNEXTDOOR & Drake',2025,'rnb',6814095592,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/45/51/6a/45516a8c-3c64-19cc-2503-d25c05bab4ee/808391285880.jpg/600x600bb.jpg','https://music.apple.com/us/album/%24ome-%24exy-%24ongs-4-u/6814095592','2025-02-14'),
('am1628387909','album','Ctrl (Deluxe)','sza',605800394,'SZA',2017,'rnb',1628387909,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/0f/62/05/0f620515-5166-410e-64ae-5c209e7f6609/196589231000.jpg/600x600bb.jpg','https://music.apple.com/us/album/ctrl-deluxe/1628387909','2017-06-09'),
('am6803703672','album','All Eyes on Shiest','ar1456620250',1456620250,'Pooh Shiesty',2026,'hiphop',6803703672,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ae/ef/dc/aeefdc76-2321-4b33-2cce-0904572cb757/075679560063.jpg/600x600bb.jpg','https://music.apple.com/us/album/all-eyes-on-shiest/6803703672','2026-08-21'),
('am1794644675','album','SOS Deluxe: LANA','sza',605800394,'SZA',2024,'rnb',1794644675,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/73/05/7d/73057d8f-846c-01b8-2760-6d3c3071c48a/196872790276.jpg/600x600bb.jpg','https://music.apple.com/us/album/sos-deluxe-lana/1794644675','2024-12-20'),
('am1621803882','album','I NEVER LIKED YOU','ar128050210',128050210,'Future',2022,'hiphop',1621803882,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/c1/27/d1/c127d12a-d259-dbd9-7d02-75056e376fb6/196589131805.jpg/600x600bb.jpg','https://music.apple.com/us/album/i-never-liked-you/1621803882','2022-04-29'),
('am1831729178','album','To Fall Asleep To','ar446274578',446274578,'Rain Sounds',2022,'afro',1831729178,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/20/2c/e5/202ce578-3c96-12e7-7f55-72618aeffd60/850113.jpg/600x600bb.jpg','https://music.apple.com/gb/album/to-fall-asleep-to/1831729178','2022-04-02'),
('am6805055407','album','Airplane Mode','ar27496674',27496674,'James Blunt',2026,'pop',6805055407,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/17/8e/2b/178e2b94-8f53-74b8-3642-7ef36502d5f5/1200214944070.jpg/600x600bb.jpg','https://music.apple.com/gb/album/airplane-mode/6805055407','2026-11-06'),
('am6817874931','album','The Fork and Knife','ar167376669',167376669,'Skepta',2026,'hiphop',6817874931,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a0/27/d2/a027d2e6-89d3-4256-7961-03ff3ae50529/196874785195.jpg/600x600bb.jpg','https://music.apple.com/gb/album/the-fork-and-knife/6817874931','2026-11-06'),
('am1436091603','album','The Greatest Showman (Original Motion Picture Soundtrack) [Sing-A-Long Edition]','ar1524860782',1524860782,'Benj Pasek & Justin Paul, Hugh Jackman',2017,'soundtrack',1436091603,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/cf/91/b0/cf91b07c-aca2-4511-e61c-63d13b8d1117/075679868770.jpg/600x600bb.jpg','https://music.apple.com/gb/album/the-greatest-showman-original-motion-picture/1436091603','2017-12-08'),
('am6835661423','album','Dreamers (Deluxe)','ar13653352',13653352,'Take That',2027,'pop',6835661423,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/9b/64/46/9b644653-2182-0b9e-57ca-d66450e9d679/26UM1IM20740.rgb.jpg/600x600bb.jpg','https://music.apple.com/gb/album/dreamers-deluxe/6835661423','2027-02-05'),
('am1803604510','album','Romance (Deluxe Edition)','ar1341828470',1341828470,'Fontaines D.C.',2024,'indie',1803604510,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/93/d5/3e/93d53e93-6873-58fb-4e86-7d9042a665b2/191404153574.png/600x600bb.jpg','https://music.apple.com/gb/album/romance-deluxe-edition/1803604510','2024-08-23'),
('am1871085677','album','THIS MUSIC MAY CONTAIN HOPE.','ar261686',261686,'RAYE',2026,'pop',1871085677,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/50/05/10/5005106d-bb8a-32db-1172-f18405cf4a46/820200038890.jpg/600x600bb.jpg','https://music.apple.com/gb/album/this-music-may-contain-hope/1871085677','2026-03-27'),
('am6828171547','album','Cannon','ar56747388',56747388,'Chip',2026,'hiphop',6828171547,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/4e/81/c5/4e81c5b2-774b-3b1e-c75e-1afba3ddb426/711641098324.jpg/600x600bb.jpg','https://music.apple.com/gb/album/cannon/6828171547','2026-11-27'),
('am663097964','album','AM','ar62820413',62820413,'Arctic Monkeys',2013,'indie',663097964,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/69/9c/b5/699cb5d6-115c-ff73-9d26-e57ea4350d72/887828031795.png/600x600bb.jpg','https://music.apple.com/gb/album/am/663097964','2013-09-09'),
('am1440618177','album','Frozen (Original Motion Picture Soundtrack)','ar456023325',456023325,'Kristen Anderson-Lopez & Robert Lopez, Idina Menzel, Kristen Bell & Christophe Beck',2013,'soundtrack',1440618177,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/4c/5d/31/4c5d3166-3a4b-fb3c-473e-1776ff947466/13DMGIM04437.rgb.jpg/600x600bb.jpg','https://music.apple.com/gb/album/frozen-original-motion-picture-soundtrack/1440618177','2013-11-25'),
('am1442396574','album','E•MO•TION (Deluxe)','ar284363062',284363062,'Carly Rae Jepsen',2015,'pop',1442396574,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e5/ab/59/e5ab592a-b677-d1ad-f3f2-85325b16cd38/15UMGIM32333.rgb.jpg/600x600bb.jpg','https://music.apple.com/gb/album/e-mo-tion-deluxe/1442396574','2015-09-25'),
('am1193682944','album','÷ (Deluxe)','ar183313439',183313439,'Ed Sheeran',2017,'pop',1193682944,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/18/3c/81/183c8163-7541-7043-2f0c-e55c23b265f5/190295851286.jpg/600x600bb.jpg','https://music.apple.com/gb/album/deluxe/1193682944','2017-03-03'),
('am6826297512','album','Make It Maintain It, Pt. 1 (Deluxe)','ar867607626',867607626,'Bugzy Malone',2026,'hiphop',6826297512,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f8/1a/3c/f81a3cad-23b3-47aa-6ecb-fa90555c5b7a/1200220369997.jpg/600x600bb.jpg','https://music.apple.com/gb/album/make-it-maintain-it-pt-1-deluxe/6826297512','2026-11-02'),
('am6823312075','album','Time and Space','ar389401008',389401008,'Olamide',2026,'afro',6823312075,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/11/b6/c5/11b6c531-93fa-5a3c-0a7c-cb027b090b32/199316822236_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/time-and-space/6823312075','2026-11-16'),
('am6810267024','album','9','ar1571944412',1571944412,'FOLA',2026,'afro',6810267024,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/84/bd/07/84bd0709-6d90-1be4-4212-babf5729a85d/199316770292_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/9/6810267024','2026-10-08'),
('am6803950183','album','SWAGUU','ar1466080951',1466080951,'Seyi Vibez',2026,'afro',6803950183,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/b3/b9/68/b3b96832-237f-14b2-96d7-57b02edddcfd/199316742930_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/swaguu/6803950183','2026-09-17'),
('am6831560084','album','E-Mortal Boy','ar1304716885',1304716885,'Rema',2026,'afro',6831560084,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f1/d1/4c/f1d14c12-278f-5613-f9e2-82ab14c4d837/ticket.autyeqvi.jpg/600x600bb.jpg','https://music.apple.com/ng/album/e-mortal-boy/6831560084','2026-11-20'),
('am1891869190','album','M$NEY','ar1436064480',1436064480,'Asake',2026,'afro',1891869190,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/31/e4/eb/31e4ebf4-97bd-c193-59c7-1b72ed7ab53a/ticket.wlorjbae.jpg/600x600bb.jpg','https://music.apple.com/ng/album/m%24ney/1891869190','2026-04-30'),
('am6793294871','album','M$NEY Live in London (Spotify Live)','ar1436064480',1436064480,'Asake',2026,'afro',6793294871,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d0/51/42/d051420b-00aa-9213-c828-94223c55548f/199316686104_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/m%24ney-live-in-london-spotify-live/6793294871','2026-07-23'),
('am6833566401','album','Lagos Boy','ar1548010465',1548010465,'BhadBoi OML',2026,'afro',6833566401,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/df/af/a0/dfafa077-d8e1-35b0-eed6-c0beb3fb7180/0.jpg/600x600bb.jpg','https://music.apple.com/ng/album/lagos-boy/6833566401','2026-11-27'),
('am1882878438','album','CLARITY OF MIND','ar1459319359',1459319359,'OMAH LAY',2026,'afro',1882878438,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/17/71/9d/17719d17-93d7-e09e-f2db-5d674ceb90ed/823375044253_Cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/clarity-of-mind/1882878438','2026-04-03'),
('am6830228683','album','The Blueprint','ar1525349313',1525349313,'T.I BLAZE',2026,'afro',6830228683,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/07/50/17/0750177d-ca0c-48ba-1e5a-c31d36d08cf8/1200220429271.jpg/600x600bb.jpg','https://music.apple.com/ng/album/the-blueprint/6830228683','2026-11-13'),
('am6799992313','album','A Street Kid''s Diary (Disk 2)','ar1663972108',1663972108,'Tml Vibez',2026,'afro',6799992313,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/7d/88/e7/7d88e727-5000-35f2-3874-cf0387dcdc72/823375363484_Cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/a-street-kids-diary-disk-2/6799992313','2026-10-02'),
('am6837024219','album','GLACIER BOY','ar1842475980',1842475980,'scottyolorin',2026,'afro',6837024219,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/bf/a1/d8/bfa1d8aa-fc6c-0165-f06d-e966c8a736b2/711209712464-copy-676e68da.png/600x600bb.jpg','https://music.apple.com/ng/album/glacier-boy/6837024219','2026-11-20'),
('am1688641478','album','Work Of Art','ar1436064480',1436064480,'Asake',2023,'afro',1688641478,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/cc/23/83/cc2383d9-eecc-f974-5f5b-d445c583acdb/197342233958_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/work-of-art/1688641478','2023-06-16'),
('am6812851658','album','NOMADINHO: 4TH PRIME','ar1033968464',1033968464,'Blaqbonez',2026,'afro',6812851658,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/5e/76/9d/5e769d7d-951f-c7cb-f39f-2c1826847268/1200220155705.jpg/600x600bb.jpg','https://music.apple.com/ng/album/nomadinho-4th-prime/6812851658','2026-10-16'),
('am6784220944','album','Oriadé','davido',254654363,'Davido',2026,'afro',6784220944,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a8/fb/21/a8fb21ed-2106-199e-75dc-f01099c29394/196874507544.jpg/600x600bb.jpg','https://music.apple.com/ng/album/oriade/6784220944','2026-07-31'),
('am1760853689','album','Lungu Boy','ar1436064480',1436064480,'Asake',2024,'afro',1760853689,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/38/34/59/383459da-ba6a-4bee-67df-7de269764383/197342707992_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/lungu-boy/1760853689','2024-08-09'),
('am1817243687','album','CAPTAIN','ar1347142581',1347142581,'BNXN',2025,'afro',1817243687,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/19/5f/70/195f709f-ada5-2cfd-14a0-925b548c1a84/199316032659_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/captain/1817243687','2025-07-03'),
('am1581002994','album','Made In Lagos: Deluxe Edition','ar309335750',309335750,'Wizkid',2020,'afro',1581002994,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/52/bf/2a/52bf2ad2-877b-de71-9078-a103230956c4/886449403936.jpg/600x600bb.jpg','https://music.apple.com/ng/album/made-in-lagos-deluxe-edition/1581002994','2020-10-29'),
('am1636748658','album','Mr. Money With The Vibe','ar1436064480',1436064480,'Asake',2022,'afro',1636748658,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/5e/4f/66/5e4f6644-a234-d037-609d-7ed53fd6c7f9/194690909856_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/mr-money-with-the-vibe/1636748658','2022-09-08'),
('am1780459822','album','Morayo','ar309335750',309335750,'Wizkid',2024,'afro',1780459822,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ad/12/b9/ad12b9d8-e896-5e36-6ef9-cec448a586e0/196872578911.jpg/600x600bb.jpg','https://music.apple.com/ng/album/morayo/1780459822','2024-11-22'),
('am6824321784','album','Let That Sink in (Ltsi)','ar514017875',514017875,'Phyno',2026,'afro',6824321784,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/25/66/c8/2566c85e-8ddb-f649-32ff-ce29d7f1ae55/601527075306.png/600x600bb.jpg','https://music.apple.com/ng/album/let-that-sink-in-ltsi/6824321784','2026-10-29'),
('am1831623489','album','catharsis','ar1571944412',1571944412,'FOLA',2025,'afro',1831623489,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/59/b8/63/59b86391-e066-1f75-3302-b8b568667bd7/199316218947_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/catharsis/1831623489','2025-09-05'),
('am1699527807','album','I Told Them...','burna',591899010,'Burna Boy',2023,'afro',1699527807,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d4/6c/7d/d46c7d28-6d59-4328-5ad8-6e14ce6f20c2/197342299190_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/i-told-them/1699527807','2023-08-25'),
('am6801696576','album','STARLIFE','ar1456464026',1456464026,'Victony',2026,'afro',6801696576,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/23/bb/78/23bb78fc-237f-793b-961b-b8234e5794b4/885288298222.jpg/600x600bb.jpg','https://music.apple.com/ng/album/starlife/6801696576','2026-08-21'),
('am1710231871','album','Thy Kingdom Come','ar1466080951',1466080951,'Seyi Vibez',2023,'afro',1710231871,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/0d/fc/0d/0dfc0d4f-78de-a7a3-1454-cd7918d0c451/0766214740162_Cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/thy-kingdom-come/1710231871','2023-06-23'),
('am6787949544','album','Business','ar1680875385',1680875385,'Mavo',2026,'afro',6787949544,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ba/21/ab/ba21ab1b-bbe7-873e-b69d-67241bab59fa/820233969222.jpg/600x600bb.jpg','https://music.apple.com/ng/album/business/6787949544','2026-07-24'),
('am1815616144','album','No Sign Of Weakness','burna',591899010,'Burna Boy',2025,'afro',1815616144,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/e4/78/2a/e4782aff-c080-8318-1bbb-45a6eeb2ad30/075679623539_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/no-sign-of-weakness/1815616144','2025-07-11'),
('am6811251407','album','ZUKO!','ar1437009453',1437009453,'Fireboy DML',2026,'afro',6811251407,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e6/f3/a7/e6f3a7b3-56c8-66d8-c19b-8e615f713000/199316775273_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/zuko/6811251407','2026-10-15'),
('am1847762551','album','FUJI MOTO','ar1466080951',1466080951,'Seyi Vibez',2025,'afro',1847762551,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/06/b5/8c/06b58c80-1956-1523-f5ef-025c8c432807/199316326895_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/fuji-moto/1847762551','2025-11-14'),
('am1703820043','album','Sincerely, Benson','ar1347142581',1347142581,'BNXN',2023,'afro',1703820043,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/29/55/b7/2955b7f3-0b1a-2909-b062-24282b2611b6/197342321792_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/sincerely-benson/1703820043','2023-10-05'),
('am1748003741','album','Boy Alone (Deluxe Edition)','ar1459319359',1459319359,'OMAH LAY',2023,'afro',1748003741,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/27/e1/08/27e1086b-9ee9-aafa-03ca-e3cd4844f8a2/196922974755_Cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/boy-alone-deluxe-edition/1748003741','2023-06-15'),
('am1852032258','album','then 1t g0t crazy (Deluxe)','ar1718414006',1718414006,'Zaylevelten',2025,'hiphop',1852032258,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/b7/98/e3/b798e358-d205-6edf-153b-db42b12e04df/5026854226088.jpg/600x600bb.jpg','https://music.apple.com/ng/album/then-1t-g0t-crazy-deluxe/1852032258','2025-11-28'),
('am1651723071','album','More Love, Less Ego','ar309335750',309335750,'Wizkid',2022,'afro',1651723071,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/a9/3f/f5/a93ff5e8-5c00-607a-4851-3aae9b356a64/196589495877.jpg/600x600bb.jpg','https://music.apple.com/ng/album/more-love-less-ego/1651723071','2022-11-10'),
('am1623663179','album','Love, Damini','burna',591899010,'Burna Boy',2022,'afro',1623663179,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f7/99/15/f799151f-f3d3-ed8d-042a-92026cb8880e/194690848742_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/love-damini/1623663179','2022-07-08'),
('am1614063395','album','Rave & Roses','ar1304716885',1304716885,'Rema',2022,'afro',1614063395,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/b2/b4/7c/b2b47cf9-d8e2-53f6-5c62-c974d665c95b/22UMGIM08994.rgb.jpg/600x600bb.jpg','https://music.apple.com/ng/album/rave-roses/1614063395','2022-03-25'),
('am1627794779','album','Superstar','ar309335750',309335750,'Wizkid',2011,'afro',1627794779,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/73/bd/59/73bd5950-72b7-8758-e91f-b2a16d558c57/0.jpg/600x600bb.jpg','https://music.apple.com/ng/album/superstar/1627794779','2011-06-12'),
('am1867908237','album','REAL, Vol. 1','ar309335750',309335750,'Wizkid & Asake',2026,'afro',1867908237,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f0/d9/fb/f0d9fbd9-4fb2-0b9f-4178-97c2b865f22d/199316437584_cover.jpg/600x600bb.jpg','https://music.apple.com/ng/album/real-vol-1/1867908237','2026-01-22'),
('am1534199325','album','A Better Time','davido',254654363,'Davido',2020,'afro',1534199325,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/63/ab/23/63ab2393-5151-4d11-a94d-3b5663180583/886448807254.jpg/600x600bb.jpg','https://music.apple.com/ng/album/a-better-time/1534199325','2020-11-13'),
('am6830819248','album','Emi L''okan','ar1688474315',1688474315,'Boy Muller',2026,'afro',6830819248,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a0/bc/ef/a0bcef4f-93d0-a17a-29b8-540cb9d78178/0.jpg/600x600bb.jpg','https://music.apple.com/ng/album/emi-lokan/6830819248','2026-11-20'),
('am1744458034','album','One of Wun','ar1236267297',1236267297,'Gunna',2024,'hiphop',1744458034,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/42/4e/45/424e4521-37b7-6f49-293a-98a1285ed7c5/075679660336.jpg/600x600bb.jpg','https://music.apple.com/ng/album/one-of-wun/1744458034','2024-05-10'),
('am1830597627','album','The Last Wun','ar1236267297',1236267297,'Gunna',2025,'hiphop',1830597627,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/39/1e/0c/391e0c06-1536-a90f-7c49-06b9289c37e1/075679606358.jpg/600x600bb.jpg','https://music.apple.com/ng/album/the-last-wun/1830597627','2025-08-08'),
('am6793461188','album','Flames Of A Wildfire','ar1528869332',1528869332,'Greatman Takit',2026,null,6793461188,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/74/78/8c/74788cc3-166c-c7b2-57c4-0197654235f7/820233984683.jpg/600x600bb.jpg','https://music.apple.com/ng/album/flames-of-a-wildfire/6793461188','2026-07-24'),
('am6796539188','album','Starrgirl','ar1536429348',1536429348,'Ayra Starr',2026,'afro',6796539188,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/01/ac/4c/01ac4c06-014d-a251-7bb6-2c095cc17484/26UMGIM69208.rgb.jpg/600x600bb.jpg','https://music.apple.com/ng/album/starrgirl/6796539188','2026-08-14'),
('am6793770395','album','EQUILIBRIVM II','ar597214610',597214610,'Anitta',2026,'latin',6793770395,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/3a/bf/6a/3abf6a92-7a22-5cdb-209b-54f2e38cf623/26UMGIM96099.rgb.jpg/600x600bb.jpg','https://music.apple.com/br/album/equilibrivm-ii/6793770395','2026-07-23'),
('am1488622190','album','Chuva e Trovoadas','ar1451633044',1451633044,'Som De Chuva e Trovoadas',2019,null,1488622190,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/7c/87/ef/7c87ef00-9a81-67e0-dc0c-d783bee16db0/193872824697_cover.jpg/600x600bb.jpg','https://music.apple.com/br/album/chuva-e-trovoadas/1488622190','2019-11-19'),
('am6831860219','album','ZAZA','ar173410059',173410059,'IZA',2026,'pop',6831860219,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/d1/e1/07/d1e1078d-ee86-8ca9-4236-da4a93964fc2/1200220455881.jpg/600x600bb.jpg','https://music.apple.com/br/album/zaza/6831860219','2026-11-20'),
('am6793667697','album','Memórias Póstumas','ar1198758946',1198758946,'Jão',2026,'pop',6793667697,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/9c/07/a7/9c07a740-a651-f8be-40d3-afee76974367/26UMGIM97503.rgb.jpg/600x600bb.jpg','https://music.apple.com/br/album/mem%C3%B3rias-p%C3%B3stumas/6793667697','2026-07-26'),
('am6823799186','album','No Sentimento em Brasília Vol. 1 (Ao Vivo)','ar1627313242',1627313242,'Felipe e Rodrigo',2026,'brazil',6823799186,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f0/05/5c/f0055c6d-16b0-f331-058e-703fd7b52590/1200220331840.jpg/600x600bb.jpg','https://music.apple.com/br/album/no-sentimento-em-bras%C3%ADlia-vol-1-ao-vivo/6823799186','2026-11-05'),
('am1486266519','album','Dormir: Barulho de Chuva','ar1337429178',1337429178,'Barulho De Chuva',2019,null,1486266519,'https://is1-ssl.mzstatic.com/image/thumb/Music123/v4/8b/99/f6/8b99f654-6dcb-f6b1-31d1-66f6b43c5e63/193872507910_cover.jpg/600x600bb.jpg','https://music.apple.com/br/album/dormir-barulho-de-chuva/1486266519','2019-03-24'),
('am6789326154','album','CONFESSIONS II: Afterhours Edition','ar20044',20044,'Madonna',2026,'pop',6789326154,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1b/cd/11/1bcd1147-b559-3732-4994-18cb732c26e2/093624816508.jpg/600x600bb.jpg','https://music.apple.com/br/album/confessions-ii-afterhours-edition/6789326154','2026-07-10'),
('am1807134863','album','Dominguinho','ar1458516589',1458516589,'João Gomes, Mestrinho & Jota.pê',2025,'brazil',1807134863,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/bd/22/a8/bd22a8f9-4791-4271-4e8a-a51e58fca8c2/cover.jpg/600x600bb.jpg','https://music.apple.com/br/album/dominguinho/1807134863','2025-04-18'),
('am6837004086','album','Para Todas do Job, Vol. 2','ar157738712',157738712,'Orochi & Mc GP',2026,'hiphop',6837004086,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ef/71/d5/ef71d577-9fb6-5b5f-b104-35b06eb3f809/0.jpg/600x600bb.jpg','https://music.apple.com/br/album/para-todas-do-job-vol-2/6837004086','2026-11-24'),
('am6826276665','album','Sambas de Enredo Rio Carnaval 2027','ar331122',331122,'Vários intérpretes',2026,'brazil',6826276665,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/91/64/52/916452b3-8a70-0d6d-a1e8-46ba1b328a17/0.jpg/600x600bb.jpg','https://music.apple.com/br/album/sambas-de-enredo-rio-carnaval-2027/6826276665','2026-10-29'),
('am6789739137','album','Popstar','ar464835513',464835513,'Tinashe',2026,'pop',6789739137,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/33/26/5a/33265a39-a36e-9455-716c-0e63a9173b29/075679570758.jpg/600x600bb.jpg','https://music.apple.com/br/album/popstar/6789739137','2026-09-25'),
('am1803241760','album','Coisas Naturais','ar377492004',377492004,'Marina Sena',2025,'pop',1803241760,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d9/44/9d/d9449d4c-46ea-d73d-015c-6437f281bbaa/196872989106.jpg/600x600bb.jpg','https://music.apple.com/br/album/coisas-naturais/1803241760','2025-03-31'),
('am6818244685','album','WOR$T GIRL IN AMERICA / wor$t man in america','ar1424342162',1424342162,'Slayyyter',2026,'pop',6818244685,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/36/31/c0/3631c09b-428c-59d9-f2a0-7b93ff0d24a2/196874787007.jpg/600x600bb.jpg','https://music.apple.com/br/album/wor%24t-girl-in-america-wor%24t-man-in-america/6818244685','2026-12-04'),
('am1488620968','album','Sons de Chuva Para Dormir','ar1294854589',1294854589,'Chuva Para Dormir',2019,null,1488620968,'https://is1-ssl.mzstatic.com/image/thumb/Music123/v4/a5/6d/96/a56d9634-cdf7-7c59-d041-2c5e60b74176/193872824604_cover.jpg/600x600bb.jpg','https://music.apple.com/br/album/sons-de-chuva-para-dormir/1488620968','2019-11-19'),
('am6832598390','album','Manuscritos, Capítulo II','ar723844870',723844870,'Marília Mendonça',2026,'brazil',6832598390,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/da/d2/ec/dad2ecdc-12a6-af80-32ae-0319c401779e/196874977620.jpg/600x600bb.jpg','https://music.apple.com/br/album/manuscritos-cap%C3%ADtulo-ii/6832598390','2026-11-19'),
('am1881634308','album','Manifesto Musical 2 (Ao Vivo)','ar589477027',589477027,'Henrique & Juliano',2025,'brazil',1881634308,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/68/0f/fd/680ffdcb-d476-a130-f096-ef7372582a50/00602478597497_Cover.jpg/600x600bb.jpg','https://music.apple.com/br/album/manifesto-musical-2-ao-vivo/1881634308','2025-06-27'),
('am1640531421','album','Som De Chuva - Sons da Chuva para Meditar, Relaxar e Dormir','ar1494828149',1494828149,'Som De Chuva E Tempestades',2022,'electronic',1640531421,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/ec/2a/d2/ec2ad2aa-dc9e-0035-b6dc-ab5b3dd87456/cover.jpg/600x600bb.jpg','https://music.apple.com/br/album/som-de-chuva-sons-da-chuva-para-meditar-relaxar-e-dormir/1640531421','2022-08-19'),
('am1888592730','album','333','ar1173165419',1173165419,'Matuê',2024,'hiphop',1888592730,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/9c/ac/95/9cac9567-6ffa-e640-d619-46564733b11f/196874248850.jpg/600x600bb.jpg','https://music.apple.com/br/album/333/1888592730','2024-09-09'),
('am1087546611','album','Marília Mendonça (Ao Vivo)','ar723844870',723844870,'Marília Mendonça',2016,'brazil',1087546611,'https://is1-ssl.mzstatic.com/image/thumb/Music114/v4/1e/68/40/1e684061-025d-60a4-28d6-16cb4e0b37b7/7891430399023.jpg/600x600bb.jpg','https://music.apple.com/br/album/mar%C3%ADlia-mendon%C3%A7a-ao-vivo/1087546611','2016-03-04'),
('am6837033768','album','Balaio 2 (Ao Vivo) [feat. Panda & Nattan]','ar1444637054',1444637054,'Ícaro e Gilmar, Xand Avião, Humberto & Ronaldo & Zé Vaqueiro',2026,null,6837033768,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/27/a2/3c/27a23cc0-ee2c-7515-9569-8fd37b4f0621/711641359654.jpg/600x600bb.jpg','https://music.apple.com/br/album/balaio-2-ao-vivo-feat-panda-nattan/6837033768','2026-11-19'),
('am1739659134','album','HIT ME HARD AND SOFT','ar1065981054',1065981054,'Billie Eilish',2024,'indie',1739659134,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/92/9f/69/929f69f1-9977-3a44-d674-11f70c852d1b/24UMGIM36186.rgb.jpg/600x600bb.jpg','https://music.apple.com/br/album/hit-me-hard-and-soft/1739659134','2024-05-17'),
('am6792857927','album','LOST IN LUST','ar1171421960',1171421960,'Pabllo Vittar',2026,'pop',6792857927,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/50/76/be/5076be6d-5115-4f43-4da8-cae3c564133f/885288071498.jpg/600x600bb.jpg','https://music.apple.com/br/album/lost-in-lust/6792857927','2026-10-01'),
('am1819861154','album','Man’s Best Friend','ar390647681',390647681,'Sabrina Carpenter',2025,'pop',1819861154,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/cc/bc/ef/ccbcefb5-cf3a-1c55-0173-c37602827c7a/25UMGIM81699.rgb.jpg/600x600bb.jpg','https://music.apple.com/br/album/mans-best-friend/1819861154','2025-08-29'),
('am6774745611','album','Music, Fashion, Film','charli',432942256,'Charli xcx',2026,'pop',6774745611,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/34/bd/5c/34bd5c11-fc93-a067-f495-12293a4bb9c1/075679573865.jpg/600x600bb.jpg','https://music.apple.com/br/album/music-fashion-film/6774745611','2026-07-24'),
('am6796031979','album','ECO','ar573502408',573502408,'PRISCILLA',2026,'pop',6796031979,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/73/13/27/731327eb-6eba-ca81-d3a2-fdc1d72e6252/fe454afc-d176-4879-9cb3-90bf0d2da397.jpg/600x600bb.jpg','https://music.apple.com/br/album/eco/6796031979','2026-08-13'),
('am1837310866','album','MAYHEM','ar277293880',277293880,'Lady Gaga',2025,'pop',1837310866,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/c5/43/8b/c5438b81-75e8-3a0a-05ee-4f29ae0b9bb3/25UMGIM07433.rgb.jpg/600x600bb.jpg','https://music.apple.com/br/album/mayhem/1837310866','2025-09-01'),
('am1762095810','album','CAJU','ar1091407312',1091407312,'Liniker',2024,'brazil',1762095810,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/52/a0/29/52a029fe-621c-b449-0c6a-15cfb0784e6c/8447053186220.jpg/600x600bb.jpg','https://music.apple.com/br/album/caju/1762095810','2024-08-19'),
('am6817392198','album','Balaio (feat. Zé Vaqueiro, Humberto & Ronaldo, MJ Records & Acertei) [Ao Vivo]','ar1444637054',1444637054,'Ícaro e Gilmar, Nattan, Panda & Xand Avião',2026,'brazil',6817392198,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/51/df/fa/51dffa75-f4f8-7ad8-73e3-717d53d95581/cover.jpg/600x600bb.jpg','https://music.apple.com/br/album/balaio-feat-z%C3%A9-vaqueiro-humberto-ronaldo-mj-records/6817392198','2026-10-07'),
('am1714995716','album','Pablo 20 ANOS, Pt. 1 (Ao Vivo)','ar419624008',419624008,'Pablo',2023,null,1714995716,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/fc/31/a2/fc31a272-540c-0cd4-cb7e-d7bdf934a526/cover.jpg/600x600bb.jpg','https://music.apple.com/br/album/pablo-20-anos-pt-1-ao-vivo/1714995716','2023-11-17'),
('am1800579610','album','eternal sunshine deluxe: brighter days ahead','ar412778295',412778295,'Ariana Grande',2025,'pop',1800579610,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/14/2a/2d/142a2d3e-fb3a-e818-8c7b-6eeb92990084/25UMGIM42095.rgb.jpg/600x600bb.jpg','https://music.apple.com/br/album/eternal-sunshine-deluxe-brighter-days-ahead/1800579610','2025-03-28'),
('am6815839465','album','Na Favela - Ao Vivo no Complexo do Alemão/RJ (Ao Vivo)','ar1508635562',1508635562,'Natanzinho Lima',2026,null,6815839465,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/49/da/93/49da9371-7b87-9b7a-98d7-1496a89a86af/8721639055101.jpg/600x600bb.jpg','https://music.apple.com/br/album/na-favela-ao-vivo-no-complexo-do-alem%C3%A3o-rj-ao-vivo/6815839465','2026-09-10'),
('am1442452465','album','Born to Die – Paradise Edition (Special Version)','ar464296584',464296584,'Lana Del Rey',2012,'pop',1442452465,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/c5/df/dd/c5dfdd9c-24f2-de01-246c-fcc5e028f705/12UMGIM53864.rgb.jpg/600x600bb.jpg','https://music.apple.com/br/album/born-to-die-paradise-edition-special-version/1442452465','2012-01-01'),
('am6833131438','album','De Ponta A Ponta Em Barretos (Ao Vivo / Vol.1)','ar783852351',783852351,'Felipe Araújo',2026,'brazil',6833131438,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/96/5e/3a/965e3a91-ba29-7a28-05c1-398897eca9b8/26UM1IM43849.rgb.jpg/600x600bb.jpg','https://music.apple.com/br/album/de-ponta-a-ponta-em-barretos-ao-vivo-vol-1/6833131438','2026-11-27'),
('am1537830330','album','Churrasquinho Menos É Mais (feat. Di Propósito & Vou Zuar) [Ao Vivo]','ar1442094707',1442094707,'Grupo Menos É Mais',2020,null,1537830330,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/94/48/46/94484633-e4b4-a4a3-e6ce-5ede9850157c/7891430505479.jpg/600x600bb.jpg','https://music.apple.com/br/album/churrasquinho-menos-%C3%A9-mais-feat-di-prop%C3%B3sito-vou-zuar/1537830330','2020-04-23'),
('am6808172946','album','POPS','ar962221033',962221033,'Mrs. GREEN APPLE',2026,'rock',6808172946,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d9/cc/da/d9ccdae5-6251-b671-dbf3-5b0508dc52ad/26UM1IM13923.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/pops/6808172946','2026-09-30'),
('am6826973471','album','kettle','ar74456960',74456960,'スピッツ',2026,'rock',6826973471,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/82/02/33/820233c2-db70-976c-3244-1c7fc1ea0e48/26UM1IM35069.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/kettle/6826973471','2026-11-25'),
('am6823080117','album','Juliet','ar555230743',555230743,'Hey! Say! JUMP',2026,'jpop',6823080117,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/63/26/3b/63263b3b-ea9a-fdde-d7c1-5b43fb67188a/4517331102175.jpg/600x600bb.jpg','https://music.apple.com/jp/album/juliet/6823080117','2026-11-10'),
('am6802879262','album','AMENITY','ar1772019148',1772019148,'Snow Man',2026,'jpop',6802879262,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ab/0a/6e/ab0a6ec4-38a9-d18a-109b-f67758daf7cb/ANTCD-A0000020952.jpg/600x600bb.jpg','https://music.apple.com/jp/album/amenity/6802879262','2026-08-24'),
('am6829772542','album','SUIATSU','ar1304823362',1304823362,'Stray Kids',2026,'kpop',6829772542,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e9/ea/13/e9ea1310-a7c2-cc23-aa8a-7a9bfce24ee0/4547366864731.jpg/600x600bb.jpg','https://music.apple.com/jp/album/suiatsu/6829772542','2026-11-25'),
('am6827473825','album','LEGEND','ar1104839687',1104839687,'ちゃんみな',2026,'jpop',6827473825,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/5b/21/31/5b21317e-a5d3-800e-39b5-b4d4c69af2b1/4547366860191.jpg/600x600bb.jpg','https://music.apple.com/jp/album/legend/6827473825','2026-11-11'),
('am6819134538','album','Jewelry Basket','ar1649344367',1649344367,'Travis Japan',2026,'jpop',6819134538,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/6b/da/d9/6bdad980-a723-2291-d36a-10c56cd30223/26UM1IM15358.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/jewelry-basket/6819134538','2026-11-18'),
('am6817729828','album','BE:4U','ar1579021180',1579021180,'BE:FIRST',2026,'jpop',6817729828,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ed/f2/36/edf236d5-4773-2ad5-94ce-42f1f400b296/ANTCD-A0000020993.jpg/600x600bb.jpg','https://music.apple.com/jp/album/be-4u/6817729828','2026-11-03'),
('am1819419299','album','Prema','ar1486113150',1486113150,'藤井 風',2025,'pop',1819419299,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/66/16/6a/66166a67-597d-5444-4983-9c7701ec6b54/25UMGIM80468.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/prema/1819419299','2025-09-05'),
('am1054914398','album','ぐっすり眠れるα波 ~ ディズニー プレミアム・オルゴール・ベスト','ar923192068',923192068,'Relax α Wave',2015,null,1054914398,'https://is1-ssl.mzstatic.com/image/thumb/Music113/v4/18/fb/1f/18fb1fc8-8263-0b1f-7c69-acd922c1b54a/859752652087_cover.jpg/600x600bb.jpg','https://music.apple.com/jp/album/%E3%81%90%E3%81%A3%E3%81%99%E3%82%8A%E7%9C%A0%E3%82%8C%E3%82%8B%CE%B1%E6%B3%A2-%E3%83%87%E3%82%A3%E3%82%BA%E3%83%8B%E3%83%BC-%E3%83%97%E3%83%AC%E3%83%9F%E3%82%A2%E3%83%A0-%E3%82%AA%E3%83%AB%E3%82%B4%E3%83%BC%E3%83%AB-%E3%83%99%E3%82%B9%E3%83%88/1054914398','2015-11-03'),
('am1126901507','album','すやすや赤ちゃんα波 ぐっすりおやすみオルゴール プレミアムベスト','ar923192068',923192068,'Relax α Wave',2016,'soundtrack',1126901507,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/ac/98/af/ac98af4b-cce3-6e93-9a2d-22ef17ae1302/859752980920_cover.jpg/600x600bb.jpg','https://music.apple.com/jp/album/%E3%81%99%E3%82%84%E3%81%99%E3%82%84%E8%B5%A4%E3%81%A1%E3%82%83%E3%82%93%CE%B1%E6%B3%A2-%E3%81%90%E3%81%A3%E3%81%99%E3%82%8A%E3%81%8A%E3%82%84%E3%81%99%E3%81%BF%E3%82%AA%E3%83%AB%E3%82%B4%E3%83%BC%E3%83%AB-%E3%83%97%E3%83%AC%E3%83%9F%E3%82%A2%E3%83%A0%E3%83%99%E3%82%B9%E3%83%88/1126901507','2016-07-08'),
('am1874511603','album','HANA','ar1792783458',1792783458,'HANA',2026,'jpop',1874511603,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/5b/16/2c/5b162ca7-fd06-103b-c8db-344b24fd2a80/4547366806434.jpg/600x600bb.jpg','https://music.apple.com/jp/album/hana/1874511603','2026-02-23'),
('am6824719544','album','Unreleased Collection - Japan Exclusive','ar252239625',252239625,'ONE OK ROCK',2026,'rock',6824719544,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/23/14/ae/2314ae9c-8465-1664-8304-fe8afdbae994/075679550842.jpg/600x600bb.jpg','https://music.apple.com/jp/album/unreleased-collection-japan-exclusive/6824719544','2026-10-30'),
('am1869053670','album','ARIRANG','ar883131348',883131348,'BTS',2026,'pop',1869053670,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/8e/16/73/8e1673a3-5e13-ef95-131f-483903947fed/26UMGIM03003.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/arirang/1869053670','2026-03-20'),
('am1505498769','album','HELP EVER HURT NEVER','ar1486113150',1486113150,'藤井 風',2020,'jpop',1505498769,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/96/4e/5b/964e5b6e-4766-63ba-7e50-9f8a5bd0569e/20UMGIM17280.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/help-ever-hurt-never/1505498769','2020-05-20'),
('am562108798','album','眠れるジブリ・オルゴール','ar422510610',422510610,'RELAX WORLD',2012,null,562108798,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/a2/2d/14/a22d1413-c6ae-5f20-1bff-4d7f169e7152/fix.jpg/600x600bb.jpg','https://music.apple.com/jp/album/%E7%9C%A0%E3%82%8C%E3%82%8B%E3%82%B8%E3%83%96%E3%83%AA-%E3%82%AA%E3%83%AB%E3%82%B4%E3%83%BC%E3%83%AB/562108798','2012-09-19'),
('am1611482396','album','LOVE ALL SERVE ALL','ar1486113150',1486113150,'藤井 風',2022,'jpop',1611482396,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/85/2e/2b/852e2b6c-93ec-806a-95b2-8f5eda2f775c/22UMGIM18886.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/love-all-serve-all/1611482396','2022-03-23'),
('am6837190839','album','Regalia','ar1554819302',1554819302,'Yvng Patra',2026,'hiphop',6837190839,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/81/39/9b/81399bdd-73a8-2ed5-de35-2fd07e7fcc9a/4550796858249_cover.png/600x600bb.jpg','https://music.apple.com/jp/album/regalia/6837190839','2026-11-25'),
('am1451570468','album','スーパースター','ar302361237',302361237,'back number',2011,'jpop',1451570468,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/26/b6/e7/26b6e7e2-1cbb-4dde-edfb-e44e1f881cbd/00602577303739.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/super-star/1451570468','2011-10-26'),
('am6817232832','album','back number "Grateful Yesterdays Tour 2026" Live at NISSAN STADIUM','ar302361237',302361237,'back number',2026,'jpop',6817232832,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/47/e4/c7/47e4c7c5-e01d-8cca-d5ec-5eaf8fff0ddd/26UM1IM26511.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/back-number-grateful-yesterdays-tour-2026-live-at-nissan/6817232832','2026-10-03'),
('am1480811650','album','眠れるディズニーオルゴール MUSIC BOX BEST COLLECTION','ar1187144298',1187144298,'α Healing',2019,'soundtrack',1480811650,'https://is1-ssl.mzstatic.com/image/thumb/Music113/v4/9e/6f/9a/9e6f9a33-3153-7da7-9b05-a3b28c67a93e/12041200.jpg/600x600bb.jpg','https://music.apple.com/jp/album/%E7%9C%A0%E3%82%8C%E3%82%8B%E3%83%87%E3%82%A3%E3%82%BA%E3%83%8B%E3%83%BC%E3%82%AA%E3%83%AB%E3%82%B4%E3%83%BC%E3%83%AB-music-box-best-collection/1480811650','2019-09-27'),
('am1456062834','album','MAGIC','ar302361237',302361237,'back number',2019,'jpop',1456062834,'https://is1-ssl.mzstatic.com/image/thumb/Music123/v4/38/22/2e/38222e54-54dd-aa06-0e39-e0a0c0719752/00602577530418.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/magic/1456062834','2019-03-27'),
('am1451567957','album','ラブストーリー','ar302361237',302361237,'back number',2014,'jpop',1451567957,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/ad/35/1f/ad351f01-3b1e-e723-77db-3a7d88221e5e/00602577303753.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/love-story/1451567957','2014-03-26'),
('am1691229798','album','ANTENNA','ar962221033',962221033,'Mrs. GREEN APPLE',2023,'rock',1691229798,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/a4/ad/58/a4ad5816-0612-60d0-3ea2-917bea2e9c8e/23UMGIM61979.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/antenna/1691229798','2023-07-04'),
('am6827027098','album','SALT BOY','ar6816826384',6816826384,'KAITO',2026,'jpop',6827027098,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/b4/5a/d5/b45ad515-fb66-78ba-e7ae-36c17d55a823/26UM1IM15664.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/salt-boy/6827027098','2026-11-25'),
('am1538265733','album','STRAY SHEEP','ar530814268',530814268,'米津玄師',2020,'jpop',1538265733,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/6b/0f/0b/6b0f0b3d-e842-5ee1-83a8-1b12142a9dfd/dj.bpfbtyiy.jpg/600x600bb.jpg','https://music.apple.com/jp/album/stray-sheep/1538265733','2020-08-05'),
('am6803798492','album','LOVE ENG!NE','ar1356706755',1356706755,'M!LK',2026,'jpop',6803798492,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d0/c1/3e/d0c13e26-39b8-76b3-8ba5-b4412872260f/VEATP-45880.jpg/600x600bb.jpg','https://music.apple.com/jp/album/love-eng-ne/6803798492','2026-09-16'),
('am1606368929','album','Attitude (Expanded Edition)','ar962221033',962221033,'Mrs. GREEN APPLE',2019,'rock',1606368929,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/2a/41/8b/2a418bf1-65d4-c9ac-07ee-e885d16f7a1b/21UM1IM54529.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/attitude-expanded-edition/1606368929','2019-10-02'),
('am1440763349','album','First Love (2014 Remastered Album)','ar18756224',18756224,'宇多田ヒカル',1999,'jpop',1440763349,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/77/67/00/77670013-e2ed-437a-dc30-e9cb74056cbe/00600406427052.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/first-love-remastered-2014/1440763349','1999-03-10'),
('am1878294255','album','産声','ar428909573',428909573,'Mr.Children',2026,'jpop',1878294255,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/19/72/ec/1972ec03-1f7f-5879-8639-489f80dd6df1/TFCC-81201.jpg/600x600bb.jpg','https://music.apple.com/jp/album/ubugoe/1878294255','2026-03-25'),
('am6825761902','album','Aurora','ar1838696637',1838696637,'STARGLOW',2026,'jpop',6825761902,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/65/e7/9b/65e79b76-5634-3cbb-5563-3f40184f47cf/ANTCD-A0000021490.jpg/600x600bb.jpg','https://music.apple.com/jp/album/aurora/6825761902','2026-11-16'),
('am1479397582','album','Traveler','ar960568308',960568308,'Official髭男dism',2019,'jpop',1479397582,'https://is1-ssl.mzstatic.com/image/thumb/Music113/v4/9c/7d/88/9c7d883d-4477-bf68-f56f-a726030a63a2/PCCA_04822.jpg/600x600bb.jpg','https://music.apple.com/jp/album/traveler/1479397582','2019-10-09'),
('am1706831732','album','strobo','ar1487570516',1487570516,'Vaundy',2020,'rock',1706831732,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/09/89/00/09890002-b2de-3637-39b2-f6c2d34d0e93/197189854859.jpg/600x600bb.jpg','https://music.apple.com/jp/album/strobo/1706831732','2020-05-27'),
('am1653123045','album','ユーモア','ar302361237',302361237,'back number',2023,'jpop',1653123045,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/98/2c/26/982c2609-db22-e5eb-5955-fa02d20f9a50/22UM1IM29730.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/humor/1653123045','2023-01-17'),
('am6813318544','album','最後に熱い日々を狂わしき想いで','ar635154255',635154255,'aiko',2026,'jpop',6813318544,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/cc/bb/d2/ccbbd243-dd6f-4913-cb2d-ff86f7377e70/28897.jpg/600x600bb.jpg','https://music.apple.com/jp/album/%E6%9C%80%E5%BE%8C%E3%81%AB%E7%86%B1%E3%81%84%E6%97%A5%E3%80%85%E3%82%92%E7%8B%82%E3%82%8F%E3%81%97%E3%81%8D%E6%83%B3%E3%81%84%E3%81%A7/6813318544','2026-10-21'),
('am1451577721','album','アンコール','ar302361237',302361237,'back number',2016,'jpop',1451577721,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/f6/4c/e7/f64ce745-cb2a-c64c-2a18-6089665897ac/00602577303777.rgb.jpg/600x600bb.jpg','https://music.apple.com/jp/album/encore/1451577721','2016-12-28'),
('am1869843536','album','超かぐや姫!','ar6798112601',6798112601,'超かぐや姫!',2026,'jpop',1869843536,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/b3/1b/50/b31b50d3-c70b-3272-bfea-e370638593b3/4550752693389_cover.png/600x600bb.jpg','https://music.apple.com/jp/album/cosmic-princess-kaguya/1869843536','2026-01-23'),
('am1538275115','album','BOOTLEG','ar530814268',530814268,'米津玄師',2017,'jpop',1538275115,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/1b/7a/5e/1b7a5e77-b0c4-6e32-f3ee-c09c70f8378e/jacket_SRCL09571B00Z_550.jpg/600x600bb.jpg','https://music.apple.com/jp/album/bootleg/1538275115','2017-11-01'),
('am6820124792','album','赤ちゃんが泣きやんで安眠する胎内音 ディズニーセレクション','ar1734748690',1734748690,'ピカブー',2020,null,6820124792,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/60/45/ad/6045ad8b-e770-4924-4fc3-99d07461bae0/4549276783560.jpg/600x600bb.jpg','https://music.apple.com/jp/album/sounds-in-the-womb-that-make-your-baby-stop-crying-and/6820124792','2020-06-03'),
('am604748196','album','sakanaction','ar252312257',252312257,'サカナクション',2013,'rock',604748196,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/60/9b/bb/609bbb5d-96eb-ae16-f08a-81a3223deb24/VICL-63999.jpg/600x600bb.jpg','https://music.apple.com/jp/album/sakanaction/604748196','2013-03-13'),
('am940054966','album','THE BEST OF BIGBANG 2006-2014','ar318754656',318754656,'BIGBANG',2014,'pop',940054966,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/27/7c/6f/277c6f11-970b-9984-f447-d2964c89ee9c/dj.npuvapqi.jpg/600x600bb.jpg','https://music.apple.com/jp/album/the-best-of-bigbang-2006-2014/940054966','2014-11-26'),
('am6830586251','album','33','hyukoh',927548906,'혁오',2026,'indie',6830586251,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ac/93/8b/ac938bdf-e170-e809-e3db-087803b27042/711641160946.jpg/600x600bb.jpg','https://music.apple.com/kr/album/33/6830586251','2026-11-25'),
('am6838642919','album','MAINSTREAM 2','ar998838184',998838184,'키드밀리 & OKASHII',2026,'hiphop',6838642919,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/12/fc/2f/12fc2f9b-d6b0-2bde-0308-6538670dde32/711641270355.jpg/600x600bb.jpg','https://music.apple.com/kr/album/mainstream-2/6838642919','2026-11-27'),
('am1463936919','album','킁','ar722071359',722071359,'씨잼',2019,'hiphop',1463936919,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/02/6a/99/026a998e-835f-81a9-d5e5-f0fbf091caf7/cover-C_JAMM_NEW.jpg/600x600bb.jpg','https://music.apple.com/kr/album/keung/1463936919','2019-05-16'),
('am1242154383','album','TEAM BABY','ar365442996',365442996,'검정치마',2017,'indie',1242154383,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/be/ce/5c/bece5cff-2caf-6d8a-9c21-3035537d2a4d/Album_cover_1400X1400.jpg/600x600bb.jpg','https://music.apple.com/kr/album/team-baby/1242154383','2017-05-30'),
('am1573192793','album','오보에','ar1265125493',1265125493,'양홍원',2021,'kpop',1573192793,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/1d/91/d0/1d91d04e-e509-2d85-72f7-dcffe5359d13/cover-_0601.jpg/600x600bb.jpg','https://music.apple.com/kr/album/3-steps-forward-2-steps-back/1573192793','2021-06-19'),
('am6839447898','album','그 마음은 곧, 평화','ar1587319780',1587319780,'오월오일',2026,'rock',6839447898,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/e3/a2/92/e3a29246-0798-e5c8-50eb-96da2056b55f/888272193886_Cover.jpg/600x600bb.jpg','https://music.apple.com/kr/album/peace-isnt-it/6839447898','2026-11-27'),
('am6827483714','album','DREAM AFTER DREAM','ar1208839599',1208839599,'NCT DREAM',2026,'kpop',6827483714,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/9a/12/b9/9a12b999-8abc-b0c2-ba6e-7729562eaab6/888735957383.png/600x600bb.jpg','https://music.apple.com/kr/album/dream-after-dream/6827483714','2026-11-09'),
('am6811808019','album','새천년','ar1451173894',1451173894,'Unofficialboyy',2026,'hiphop',6811808019,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d4/b3/85/d4b385b3-5083-0380-25bc-495c102e96cb/8800388620355_cover.jpg/600x600bb.jpg','https://music.apple.com/kr/album/saecheonnyeon/6811808019','2026-09-19'),
('am1644821406','album','TEEN TROUBLES','ar365442996',365442996,'검정치마',2022,'rock',1644821406,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/33/f1/f3/33f1f3d4-c3b9-6528-cc99-ee7215dc1d12/TEEN_TROUBLES.jpg/600x600bb.jpg','https://music.apple.com/kr/album/teen-troubles/1644821406','2022-09-15'),
('am6837044761','album','WAVY BABY','ar1210027731',1210027731,'Colde',2026,'kpop',6837044761,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e9/e6/b5/e9e6b5ae-0ad8-d62c-d5c5-efa6cb4879e7/8804775414299.jpg/600x600bb.jpg','https://music.apple.com/kr/album/wavy-baby/6837044761','2026-11-26'),
('am6786626161','album','SS-POP 3','ar1812849650',1812849650,'SYSTEM SEOUL',2026,'hiphop',6786626161,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d6/6b/a1/d66ba1e6-7fe6-74ee-182d-5fcac2823266/8800388555442_cover.png/600x600bb.jpg','https://music.apple.com/kr/album/ss-pop-3/6786626161','2026-07-15'),
('am1783280221','album','rosie','ar1406242696',1406242696,'로제',2024,'kpop',1783280221,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/4d/cb/54/4dcb5453-7493-cd68-81f8-fc7ae28101ce/8800287299416_cover.jpg/600x600bb.jpg','https://music.apple.com/kr/album/rosie/1783280221','2024-12-06'),
('am1558959940','album','THIRSTY','ar365442996',365442996,'검정치마',2019,'kpop',1558959940,'https://is1-ssl.mzstatic.com/image/thumb/Music114/v4/f6/b2/8a/f6b28a81-b90d-9ff0-0aba-c8f953cd5503/99.jpg/600x600bb.jpg','https://music.apple.com/kr/album/thirsty/1558959940','2019-02-12'),
('am1440863506','album','La La Land (Original Motion Picture Soundtrack)','ar918231350',918231350,'저스틴 허위츠, 벤지 파섹, 저스틴 노블 폴, 엠마 스톤 & 라이언 고슬링',2016,null,1440863506,'https://is1-ssl.mzstatic.com/image/thumb/Music114/v4/bb/47/a3/bb47a36e-57b8-9260-f9a4-d09851145c45/00602557100556.rgb.jpg/600x600bb.jpg','https://music.apple.com/kr/album/la-la-land-original-motion-picture-soundtrack/1440863506','2016-12-09'),
('am1313175579','album','MADE','ar318754656',318754656,'BIGBANG',2016,'kpop',1313175579,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/5b/9b/8e/5b9b8ef2-998e-1210-8454-dfebfbf6271c/BB_COVER_IMAGE_4000.jpg/600x600bb.jpg','https://music.apple.com/kr/album/made/1313175579','2016-12-13'),
('am1635469682','album','NewJeans 1st EP ''New Jeans''','ar1635469693',1635469693,'뉴진스',2022,'kpop',1635469682,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/4e/64/34/4e64344b-3ac6-c503-2c41-257a15401416/192641873096_Cover.jpg/600x600bb.jpg','https://music.apple.com/kr/album/newjeans-1st-ep-new-jeans/1635469682','2022-08-01'),
('am6817677768','album','MONOLITH','ar887777364',887777364,'창모',2026,'hiphop',6817677768,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a8/1c/4f/a81c4fab-7fde-5778-62b0-cff45e9116fc/888272189803_Cover.jpg/600x600bb.jpg','https://music.apple.com/kr/album/monolith/6817677768','2026-10-01'),
('am1802528260','album','K-FLIP+','ar1044952521',1044952521,'식케이 & 릴 모쉬핏',2025,'hiphop',1802528260,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/14/18/42/1418424b-6f42-89e7-d504-82383bff5a4b/cover_KM0021930_1.jpg/600x600bb.jpg','https://music.apple.com/kr/album/k-flip/1802528260','2025-03-17'),
('am6831053751','album','Red Bottom','ar6828416071',6828416071,'Riggy',2026,'hiphop',6831053751,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/12/a1/0f/12a10f2f-a3e2-f1ae-ef90-ae5feb3f05c2/859750380357_cover.jpg/600x600bb.jpg','https://music.apple.com/kr/album/red-bottom/6831053751','2026-11-17'),
('am1453379457','album','Stranger','ar1265125493',1265125493,'양홍원',2019,'hiphop',1453379457,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/31/fb/ea/31fbea99-3de5-5acd-f869-b125ff1d6509/cover-_NEW.jpg/600x600bb.jpg','https://music.apple.com/kr/album/stranger/1453379457','2019-02-16'),
('am1770274106','album','0.1 flaws and all.','ar1477295619',1477295619,'wave to earth',2023,'indie',1770274106,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/71/b6/82/71b6820b-97a2-9968-c5a8-b659103030b1/5054197659843.jpg/600x600bb.jpg','https://music.apple.com/kr/album/0-1-flaws-and-all/1770274106','2023-04-20'),
('am1821536820','album','지브리 OST 피아노','ar1585441872',1585441872,'플로우뮤직',2025,null,1821536820,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ca/82/b9/ca82b9ed-6fc1-b6d5-8bcc-859a7b0ffb9d/199999294887.png/600x600bb.jpg','https://music.apple.com/kr/album/ghibli-ost-piano/1821536820','2025-06-18'),
('am1609042844','album','Lifes Like','ar1073594183',1073594183,'재지팩트',2010,'hiphop',1609042844,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/c7/8e/34/c78e346b-646e-db6c-2de1-7022c5e56a69/8809704421188_Cover.jpg/600x600bb.jpg','https://music.apple.com/kr/album/lifes-like/1609042844','2010-10-26'),
('am1800387392','album','Ruby','ar913944',913944,'제니',2025,'kpop',1800387392,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/c4/9f/f1/c49ff171-59c6-6cc3-0576-9247f9b1e58b/dj.nmzxiamh.jpg/600x600bb.jpg','https://music.apple.com/kr/album/ruby/1800387392','2025-03-07'),
('am6801189433','album','GREENGREEN_playextended','ar1831651635',1831651635,'코르티스',2026,'kpop',6801189433,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/99/db/df/99dbdf86-b7f8-86ce-e8da-4ddd845f1bdc/823375359456_Cover.jpg/600x600bb.jpg','https://music.apple.com/kr/album/greengreen-playextended/6801189433','2026-08-23'),
('am1747854567','album','SLOWMO','ar1265125493',1265125493,'양홍원',2024,'kpop',1747854567,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/27/4d/d1/274dd1bd-137b-0183-b980-fa66c918be1f/cover_KM0019916_1.jpg/600x600bb.jpg','https://music.apple.com/kr/album/slowmo/1747854567','2024-05-24'),
('am1837867200','album','SWAG II','ar320569549',320569549,'Justin Bieber',2025,'pop',1837867200,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e0/cb/3e/e0cb3e1c-0dde-156d-d500-7943bc4ddebd/25UM1IM36272.rgb.jpg/600x600bb.jpg','https://music.apple.com/kr/album/swag-ii/1837867200','2025-09-05'),
('am1828393588','album','자몽살구클럽','ar1613668993',1613668993,'한로로',2025,'rock',1828393588,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/c8/a4/c6/c8a4c64f-89b3-9ef2-473f-4ad423a03c5b/887928030421.jpg/600x600bb.jpg','https://music.apple.com/kr/album/jamong-salgu-club/1828393588','2025-08-04'),
('am6818554554','album','No Hay Ángeles Aquí','ar1713474161',1713474161,'Victor Mendivil',2026,'latin',6818554554,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a6/d8/31/a6d831af-322c-57e3-a470-5acc23dd84c1/1963625067621_cover.jpg/600x600bb.jpg','https://music.apple.com/mx/album/no-hay-%C3%A1ngeles-aqu%C3%AD/6818554554','2026-10-22'),
('am6830348828','album','ATRAVESAO','ar1715073363',1715073363,'Rey Quinto',2026,'latin',6830348828,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/4a/cb/70/4acb70a7-1dab-7ec5-4e03-a69ffd7dd150/1200220429264.jpg/600x600bb.jpg','https://music.apple.com/mx/album/atravesao/6830348828','2026-11-19'),
('am6813620396','album','mosca','ar1480741185',1480741185,'Nsqk',2026,'latin',6813620396,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/98/ae/11/98ae1157-1776-fa1e-4bda-a1358383d86e/823375457275_Cover.jpg/600x600bb.jpg','https://music.apple.com/mx/album/mosca/6813620396','2026-10-15'),
('am1825941770','album','Tutankamon','ar1713474161',1713474161,'Victor Mendivil',2025,'latin',1825941770,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/58/e6/ba/58e6ba6c-b71f-18eb-ff54-2379de166970/1963623506573_cover.png/600x600bb.jpg','https://music.apple.com/mx/album/tutankamon/1825941770','2025-07-24'),
('am1879902711','album','DINASTÍA (DELUXE)','ar1500139475',1500139475,'Peso Pluma & Tito Double P',2026,'latin',1879902711,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e0/18/df/e018df9b-e0e8-2a69-a2d0-0dc0bb5baf01/820200237644.jpg/600x600bb.jpg','https://music.apple.com/mx/album/dinast%C3%ADa-deluxe/1879902711','2026-02-26'),
('am6770709820','album','Nunca Voy a Morir','ar1789644329',1789644329,'Omar Camacho',2026,'latin',6770709820,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/80/03/1f/80031f12-fb82-924b-48c1-2c34dda8b95e/1200214033859.jpg/600x600bb.jpg','https://music.apple.com/mx/album/nunca-voy-a-morir/6770709820','2026-05-28'),
('am1876715320','album','DEPR</3$$ED MFKZ','ar1442059565',1442059565,'Junior H & Gael Valenzuela',2026,'latin',1876715320,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ff/01/31/ff013190-3956-b78b-2387-4c08ff846c57/ticket.bjhwaepu.jpg/600x600bb.jpg','https://music.apple.com/mx/album/depr-3%24%24ed-mfkz/1876715320','2026-02-12'),
('am6837373563','album','Sin Agua Es Ruta Yerma (Vol. II)','ar332360809',332360809,'Ed Maverick',2026,'latin',6837373563,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/62/ca/06/62ca06f6-1034-c932-8145-d1d288dea180/26UM1IM33914.rgb.jpg/600x600bb.jpg','https://music.apple.com/mx/album/sin-agua-es-ruta-yerma-vol-ii/6837373563','2026-11-27'),
('am1748015447','album','ÉXODO','ar1500139475',1500139475,'Peso Pluma',2024,'latin',1748015447,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/3d/e9/65/3de9651e-fe11-0525-7eee-762861af1152/198391808319.jpg/600x600bb.jpg','https://music.apple.com/mx/album/%C3%A9xodo/1748015447','2024-06-20'),
('am6835677072','album','Sin Agua Es Ruta Yerma (Vol. I)','ar332360809',332360809,'Ed Maverick',2026,'latin',6835677072,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/e2/7c/1a/e27c1a17-3777-4ccd-b1a0-95f7bcd11c96/26UM1IM33828.rgb.jpg/600x600bb.jpg','https://music.apple.com/mx/album/sin-agua-es-ruta-yerma-vol-i/6835677072','2026-11-26'),
('am1761411580','album','INCÓMODO','ar1690905306',1690905306,'Tito Double P',2024,'latin',1761411580,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/d6/b1/c5/d6b1c5e2-104d-c427-465e-fea8dfe663d4/198588874653.jpg/600x600bb.jpg','https://music.apple.com/mx/album/inc%C3%B3modo/1761411580','2024-08-22'),
('am1793946413','album','Mi Vida Mi Muerte','ar1686896695',1686896695,'Neton Vega',2025,'latin',1793946413,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/bf/b8/7b/bfb87bdf-9da6-880f-0fca-f74f22135f5b/1963622918315_cover.jpg/600x600bb.jpg','https://music.apple.com/mx/album/mi-vida-mi-muerte/1793946413','2025-02-14'),
('am1694412585','album','GÉNESIS','ar1500139475',1500139475,'Peso Pluma',2023,'latin',1694412585,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/a7/72/77/a77277f4-9b2e-0890-4707-31c1ac394c66/197189111396.jpg/600x600bb.jpg','https://music.apple.com/mx/album/g%C3%A9nesis/1694412585','2023-06-22'),
('am1891769892','album','ETERNO','ar1550107106',1550107106,'Calle 24',2026,'latin',1891769892,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e4/62/5b/e4625b86-f8db-94df-6f4a-9072ae0c62d2/823375107002_Cover.jpg/600x600bb.jpg','https://music.apple.com/mx/album/eterno/1891769892','2026-04-09'),
('am203907978','album','Navidades Luis Miguel','ar336904',336904,'Luis Miguel',2006,'pop',203907978,'https://is1-ssl.mzstatic.com/image/thumb/Music/fa/a3/47/mzi.hiaqptsd.jpg/600x600bb.jpg','https://music.apple.com/mx/album/navidades-luis-miguel/203907978','2006-11-06'),
('am6797945945','album','Natanael Cano, Vol.1','ar1406984792',1406984792,'Natanael Cano',2026,'latin',6797945945,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/b9/4f/81/b94f81a4-00f3-4cc1-3257-0fdc763cdb9e/196874661499.jpg/600x600bb.jpg','https://music.apple.com/mx/album/natanael-cano-vol-1/6797945945','2026-08-28'),
('am1892533803','album','Los Locos Nunca Mueren','ar1766532018',1766532018,'Chuyin',2026,'latin',1892533803,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/6b/12/38/6b123892-cb1d-b99b-4eb2-9bccce467a6d/823375110088_Cover.jpg/600x600bb.jpg','https://music.apple.com/mx/album/los-locos-nunca-mueren/1892533803','2026-05-07'),
('am1891845604','album','STAR','ar1570164065',1570164065,'Tombochio',2026,'latin',1891845604,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f4/9e/1a/f49e1a9f-422b-c3df-c7d9-3a8436dc2b05/196874281321.jpg/600x600bb.jpg','https://music.apple.com/mx/album/star/1891845604','2026-04-30'),
('am6796842304','album','9 months & 50 hours','ar1455262408',1455262408,'Fred again.. & LATIN MAFIA',2026,'electronic',6796842304,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/90/52/6e/90526e94-89c7-8387-458f-1972f7995d48/1200214495824.jpg/600x600bb.jpg','https://music.apple.com/mx/album/9-months-50-hours/6796842304','2026-07-31'),
('am1694995448','album','Nata Montana','ar1406984792',1406984792,'Natanael Cano',2023,'latin',1694995448,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/15/a6/ac/15a6ac39-7d03-d487-a20f-97c7edaeba08/5054197720758.jpg/600x600bb.jpg','https://music.apple.com/mx/album/nata-montana/1694995448','2023-06-30'),
('am1754234421','album','MIRADA (Apple Music Edition)','ar1531646916',1531646916,'Ivan Cornejo',2024,'latin',1754234421,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/93/2d/2f/932d2fab-0679-a185-e8aa-20eba7bb76ff/198704042225_Cover.jpg/600x600bb.jpg','https://music.apple.com/mx/album/mirada-apple-music-edition/1754234421','2024-07-19'),
('am1616671655','album','NataKong','ar1406984792',1406984792,'Natanael Cano',2022,'latin',1616671655,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/3c/26/32/3c26323f-a8e8-844d-eccb-aa15186a461d/5054197142550.jpg/600x600bb.jpg','https://music.apple.com/mx/album/natakong/1616671655','2022-04-08'),
('am6769567568','album','ACOMODO','ar1690905306',1690905306,'Tito Double P',2026,'latin',6769567568,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/12/7f/f3/127ff377-13e7-ef61-af15-1549dfc50efd/820233186261.jpg/600x600bb.jpg','https://music.apple.com/mx/album/acomodo/6769567568','2026-05-28'),
('am42017898','album','Romance','ar336904',336904,'Luis Miguel',1991,'latin',42017898,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/c9/13/be/c913befa-6bd5-e076-e85f-f88d894d16ff/s06.fdrmwjrx.jpg/600x600bb.jpg','https://music.apple.com/mx/album/romance/42017898','1991-11-19'),
('am1822615159','album','Porque La Demora','ar1406984792',1406984792,'Natanael Cano',2025,'latin',1822615159,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/9f/76/67/9f7667e0-4211-fc4e-3803-143acec11283/5021732853547.jpg/600x600bb.jpg','https://music.apple.com/mx/album/porque-la-demora/1822615159','2025-07-01'),
('am1759045282','album','PERO NO TE ENAMORES','ar1275690475',1275690475,'Fuerza Regida',2024,'electronic',1759045282,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/24/95/0f/24950f19-f5dd-696b-8295-df4f780a0d9a/196872326017.jpg/600x600bb.jpg','https://music.apple.com/mx/album/pero-no-te-enamores/1759045282','2024-07-25'),
('am1655179511','album','Contingente','ar1442059565',1442059565,'Junior H',2022,'latin',1655179511,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/cc/01/a6/cc01a661-c7c1-418e-afed-285112e58a42/5054197462276.jpg/600x600bb.jpg','https://music.apple.com/mx/album/contingente/1655179511','2022-11-23'),
('am1596868386','album','VICE VERSA','ar1107186883',1107186883,'Rauw Alejandro',2021,'latin',1596868386,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/58/13/c3/5813c326-a7fa-f792-77e1-8310d9c80742/886449738724.jpg/600x600bb.jpg','https://music.apple.com/mx/album/vice-versa/1596868386','2021-06-25'),
('am6816215989','album','IN INFINITUM','ar455690468',455690468,'SDM',2026,'hiphop',6816215989,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ad/e4/93/ade493dc-b63b-61ec-cac2-b2fe4d9108a7/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/in-infinitum/6816215989','2026-11-13'),
('am6826162177','album','Rue André Bréchet','ar301345693',301345693,'Leto',2026,'hiphop',6826162177,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/98/00/7b/98007bfa-9d53-5a1d-55e0-9c1b98fb1947/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/rue-andr%C3%A9-br%C3%A9chet/6826162177','2026-11-27'),
('am6830737440','album','M.I.L.S 4 (Deluxe Edition)','ar320366644',320366644,'Ninho',2026,'hiphop',6830737440,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/49/93/f1/4993f1e8-a25a-24d4-2aea-c96084ef38da/1200220348640.jpg/600x600bb.jpg','https://music.apple.com/fr/album/m-i-l-s-4-deluxe-edition/6830737440','2026-11-19'),
('am6822698796','album','Après Minuit','ar1628384979',1628384979,'RnBoi',2026,'rnb',6822698796,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f3/3a/d2/f33ad271-ce6d-2aaa-39bf-57e9bc8ea761/5056556187615_cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/apr%C3%A8s-minuit/6822698796','2026-11-27'),
('am6829004154','album','FAST LIFE','ar1326906077',1326906077,'L2B',2026,'hiphop',6829004154,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/b8/f2/00/b8f2009f-6bb9-cf31-769e-655689770532/26UM1IM40473.rgb.jpg/600x600bb.jpg','https://music.apple.com/fr/album/fast-life/6829004154','2026-11-06'),
('am6809754889','album','WpointM','ar1334731593',1334731593,'Tiakola',2026,'hiphop',6809754889,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/8d/43/1c/8d431c7d-6d86-f830-d914-0a18c497e02a/1200214616663.jpg/600x600bb.jpg','https://music.apple.com/fr/album/wpointm/6809754889','2026-09-24'),
('am6812268278','album','L''undertaker, Pt.2 (Deluxe)','ar1590123413',1590123413,'Mauvais Djo',2026,'hiphop',6812268278,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/1f/76/33/1f7633e7-aa04-9d0c-3a44-c848744ee4c3/26UM1IM07939.rgb.jpg/600x600bb.jpg','https://music.apple.com/fr/album/lundertaker-pt-2-deluxe/6812268278','2026-09-04'),
('am6819754748','album','Le feu, le brasier, le magma','ar1790549673',1790549673,'Marine',2026,null,6819754748,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/29/64/10/2964104d-5191-f339-e358-57fb6ef9524a/196874631928.jpg/600x600bb.jpg','https://music.apple.com/fr/album/le-feu-le-brasier-le-magma/6819754748','2026-11-27'),
('am6832504062','album','Mentalité','ar49056296',49056296,'Niro',2026,'hiphop',6832504062,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/b4/02/28/b40228f4-a462-15da-a470-5b2e5ac37b6d/196874816240.jpg/600x600bb.jpg','https://music.apple.com/fr/album/mentalit%C3%A9/6832504062','2026-11-13'),
('am6820122684','album','(Re)belle','ar1237131130',1237131130,'Adèle Castillon',2026,'pop',6820122684,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/da/60/7f/da607f40-ad90-e0bd-f402-ea42c659b18e/196874583470.jpg/600x600bb.jpg','https://music.apple.com/fr/album/re-belle/6820122684','2026-11-20'),
('am6828008046','album','NEPHILIM','ar1641583283',1641583283,'Zed',2026,'hiphop',6828008046,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d2/a6/8e/d2a68e07-93b5-18d0-3694-685332052800/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/nephilim/6828008046','2026-11-27'),
('am1885120906','album','404 (feat. Kokosvoice, MC YOSHI & Mauvais Djo)','ar1699016233',1699016233,'TRIANGLE DES BERMUDES',2026,null,1885120906,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ee/92/3f/ee923fb3-6225-ff37-e01c-24abc403a8f6/artwork.jpg/600x600bb.jpg','https://music.apple.com/fr/album/404-feat-kokosvoice-mc-yoshi-mauvais-djo/1885120906','2026-04-03'),
('am1850775422','album','Et si j''échoue ??','ar347191506',347191506,'Bouss',2025,'hiphop',1850775422,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/25/9e/fc/259efc42-8b83-b0d5-188e-e96fac3db474/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/et-si-j%C3%A9choue/1850775422','2025-05-30'),
('am1852566197','album','Destinée','ar1042004371',1042004371,'Aya Nakamura',2025,null,1852566197,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/4f/21/52/4f215265-175c-f38f-f6c0-eb78536b70ed/5026854227283.jpg/600x600bb.jpg','https://music.apple.com/fr/album/destin%C3%A9e/1852566197','2025-11-20'),
('am1453399177','album','Destin','ar320366644',320366644,'Ninho',2019,'hiphop',1453399177,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/ab/c5/ea/abc5eab6-1a33-3910-6f96-3954d76c5815/190295460259.jpg/600x600bb.jpg','https://music.apple.com/fr/album/destin/1453399177','2019-03-22'),
('am6792798830','album','Fan Service','ar1551454180',1551454180,'Caballero',2026,'hiphop',6792798830,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/53/4c/96/534c9625-9c61-07df-ae01-1484f4e6e97d/5400863216412_cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/fan-service/6792798830','2026-11-27'),
('am6791165361','album','En Croix','ar1850450570',1850450570,'Lagui',2026,'hiphop',6791165361,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/21/d7/89/21d789e9-5d12-ccd4-2a83-400b258db992/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/en-croix/6791165361','2026-07-23'),
('am1597121321','album','Jefe','ar320366644',320366644,'Ninho',2021,'hiphop',1597121321,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/5d/b4/53/5db45349-6035-32c8-1faf-0c7e47d62d22/190296368370.jpg/600x600bb.jpg','https://music.apple.com/fr/album/jefe/1597121321','2021-12-03'),
('am6810726342','album','Le Plus Beau','ar1880631993',1880631993,'TeddyBear',2026,'pop',6810726342,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/21/0e/ba/210ebaaa-7be7-8017-2a6a-0596b70675a5/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/le-plus-beau/6810726342','2026-10-30'),
('am1663913990','album','Deux frères','ar370571621',370571621,'PNL',2019,'hiphop',1663913990,'https://is1-ssl.mzstatic.com/image/thumb/Music113/v4/45/65/a9/4565a97f-670e-b093-7e84-85eb99b4f969/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/deux-fr%C3%A8res/1663913990','2019-10-25'),
('am6832446143','album','Les clés de la casa','ar1521956435',1521956435,'Moha MMZ',2026,'hiphop',6832446143,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ec/64/40/ec6440f8-2059-ec6d-2693-7c0ab2d8fce7/196874929254.jpg/600x600bb.jpg','https://music.apple.com/fr/album/les-cl%C3%A9s-de-la-casa/6832446143','2026-11-27'),
('am6828030112','album','Matière Noire','ar1087921238',1087921238,'Djadja & Dinaz',2026,'hiphop',6828030112,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/39/c6/4f/39c64f69-b10c-544d-158d-8d11575fda3d/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/mati%C3%A8re-noire/6828030112','2026-09-16'),
('am1810779084','album','Diamant Noir','ar1551258720',1551258720,'Werenoi',2025,'hiphop',1810779084,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/8e/53/97/8e5397e2-ddb3-a026-2fdc-227df4ac4fc6/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/diamant-noir/1810779084','2025-04-11'),
('am6809460863','album','watch out','ar603535478',603535478,'Louane',2026,null,6809460863,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/88/24/e0/8824e0b1-8695-e259-62f8-efc81e80a560/26UM1IM11123.rgb.jpg/600x600bb.jpg','https://music.apple.com/fr/album/watch-out/6809460863','2026-11-27'),
('am6812473165','album','Les évadés','ar871234256',871234256,'Vianney',2026,null,6812473165,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1f/e8/31/1fe8311c-c3b4-69cb-7830-9319ef8c5cc1/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/les-%C3%A9vad%C3%A9s/6812473165','2026-11-06'),
('am6807920212','album','ÉGRÉGORE','ar132793877',132793877,'Mylène Farmer',2026,null,6807920212,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/09/8e/c8/098ec8e1-279c-786e-9ee4-28db2a039d1c/196874746028.jpg/600x600bb.jpg','https://music.apple.com/fr/album/%C3%A9gr%C3%A9gore/6807920212','2026-10-30'),
('am1536443638','album','M.I.L.S 3 (Réédition)','ar320366644',320366644,'Ninho',2020,'hiphop',1536443638,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/e0/01/67/e00167b9-7fc5-ee1a-e62f-10725af34aec/190295127442.jpg/600x600bb.jpg','https://music.apple.com/fr/album/m-i-l-s-3-r%C3%A9%C3%A9dition/1536443638','2020-10-30'),
('am6804661401','album','Instinct','ar1373339414',1373339414,'Angèle',2026,'pop',6804661401,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/bc/39/8c/bc398c3b-f73a-0d32-a375-58b9778af5f3/196874659786.jpg/600x600bb.jpg','https://music.apple.com/fr/album/instinct/6804661401','2026-10-16'),
('am6821033923','album','Alba, l''heure bleue','ar633585653',633585653,'Bekar',2026,'hiphop',6821033923,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/28/74/ae/2874aef7-579a-27ee-ab11-acfce8a5b85d/3596975202091_cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/alba-lheure-bleue/6821033923','2026-11-20'),
('am1663880916','album','Dans la légende','ar370571621',370571621,'PNL',2016,'hiphop',1663880916,'https://is1-ssl.mzstatic.com/image/thumb/Music113/v4/49/69/4d/49694dd1-bea5-e484-01da-45475b44ab60/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/dans-la-l%C3%A9gende/1663880916','2016-09-16'),
('am1302387092','album','Comme prévu','ar320366644',320366644,'Ninho',2017,'hiphop',1302387092,'https://is1-ssl.mzstatic.com/image/thumb/Music118/v4/6c/c7/3b/6cc73bbb-563b-2dc9-4c9b-5880eac6bf73/190295820558.jpg/600x600bb.jpg','https://music.apple.com/fr/album/comme-pr%C3%A9vu/1302387092','2017-09-08'),
('am6822884191','album','BLANCO NEMESIS','ar26485617',26485617,'Booba',2026,'hiphop',6822884191,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/03/09/0a/03090a94-fe3b-de79-3299-b5f2dfeb7002/26UM1IM31811.rgb.jpg/600x600bb.jpg','https://music.apple.com/fr/album/blanco-nemesis/6822884191','2026-10-16'),
('am1363232719','album','M.I.L.S 2.0','ar320366644',320366644,'Ninho',2018,'hiphop',1363232719,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/5c/b2/07/5cb2071c-cd33-db0c-9228-2add489c24b1/190295644376.jpg/600x600bb.jpg','https://music.apple.com/fr/album/m-i-l-s-2-0/1363232719','2018-03-30'),
('am1757802855','album','A LA VIE A LA MORT','ar455690468',455690468,'SDM',2024,'hiphop',1757802855,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/64/46/95/64469515-0230-b26c-69cf-5db61f5ea879/24UMGIM72197.rgb.jpg/600x600bb.jpg','https://music.apple.com/fr/album/a-la-vie-a-la-mort/1757802855','2024-09-27'),
('am6810186748','album','la forteresse','ar498198638',498198638,'Pomme',2026,null,6810186748,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/52/b8/60/52b86012-54c9-950f-fc02-e465038aa398/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/la-forteresse/6810186748','2026-11-20'),
('am6819388487','album','EXTASIAAAAA','ar1642969481',1642969481,'Ino Casablanca',2026,'hiphop',6819388487,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f0/05/ae/f005aefd-a3c8-0012-f0a4-6fe27ba68161/1200220202881.jpg/600x600bb.jpg','https://music.apple.com/fr/album/extasiaaaaa/6819388487','2026-10-23'),
('am938877772','album','Comptines et chansons pour enfants','ar938877810',938877810,'La superstar des comptines rondes et berceuses',2014,null,938877772,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/d8/59/81/d8598167-b550-a530-f615-9ef4c3fd110d/859713652415_cover.tif/600x600bb.jpg','https://music.apple.com/fr/album/comptines-et-chansons-pour-enfants/938877772','2014-11-07'),
('am1157195356','album','M.I.L.S','ar320366644',320366644,'Ninho',2016,'hiphop',1157195356,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/2e/31/63/2e316368-53ec-7021-fa5f-719cc36de925/190295937270.jpg/600x600bb.jpg','https://music.apple.com/fr/album/m-i-l-s/1157195356','2016-10-21'),
('am1677620113','album','Carré','ar1551258720',1551258720,'Werenoi',2023,'hiphop',1677620113,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/11/9b/68/119b6873-ea4b-4b0d-29ee-a6451c800da7/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/carr%C3%A9/1677620113','2023-03-10'),
('am6818124802','album','Casus Belli','ar1606213832',1606213832,'Le Crime',2026,'hiphop',6818124802,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/db/18/85/db1885df-d7de-1b56-5d7c-e5c8468359a0/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/casus-belli/6818124802','2026-10-08'),
('am1455962586','album','Le monde chico','ar370571621',370571621,'PNL',2015,'hiphop',1455962586,'https://is1-ssl.mzstatic.com/image/thumb/Music123/v4/22/41/48/224148e9-ce34-a594-aa79-109e9f1f8ed8/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/le-monde-chico/1455962586','2015-10-30'),
('am1879523679','album','Grand Garçon','ar316583534',316583534,'PLK',2026,'hiphop',1879523679,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/2e/16/d8/2e16d80e-bcc5-8990-74a2-d1768ee23330/3596975053396_cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/grand-gar%C3%A7on/1879523679','2026-03-13'),
('am1797709263','album','Pyramide 2','ar1551258720',1551258720,'Werenoi',2024,'hiphop',1797709263,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/5c/bf/09/5cbf094e-b227-f4fb-3b4f-82b3857f7196/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/pyramide-2/1797709263','2024-02-16'),
('am1896449871','album','Oubliez-moi','ar250647018',250647018,'Jul',2026,'hiphop',1896449871,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/fd/f8/67/fdf867fc-41a4-9ab9-cbc4-1a5b2b7d3483/cover.jpg/600x600bb.jpg','https://music.apple.com/fr/album/oubliez-moi/1896449871','2026-05-15'),
('am1055685497','album','My World','ar250647018',250647018,'Jul',2015,'hiphop',1055685497,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/fc/22/fd/fc22fdbd-7b8b-6b7b-406d-f8208aae79f5/mzm.lqykuemz.png/600x600bb.jpg','https://music.apple.com/fr/album/my-world/1055685497','2015-12-04'),
('am1615425035','album','Bruit Blanc','ar654464861',654464861,'Bruit Blanc & Bruit Blanc Calme',2022,null,1615425035,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/ac/f4/3e/acf43eaf-2693-0795-ef7a-308e7ca575b7/cover_10220152.jpg/600x600bb.jpg','https://music.apple.com/fr/album/bruit-blanc/1615425035','2022-04-05'),
('am6838184210','album','FIRST YEAR BEING RICH','ar1643630538',1643630538,'K1llbrady',2026,'hiphop',6838184210,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/8c/b7/17/8cb717db-e02c-c2cd-382c-fef7acadee59/artwork.jpg/600x600bb.jpg','https://music.apple.com/za/album/first-year-being-rich/6838184210','2026-11-30'),
('am1883062006','album','Tutu','ar1021730955',1021730955,'Kabza De Small',2026,'electronic',1883062006,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a0/c2/75/a0c275da-ae36-e8e9-4b1c-475f7064bd52/196874184431.jpg/600x600bb.jpg','https://music.apple.com/za/album/tutu/1883062006','2026-11-26'),
('am6837352388','album','Tutu (Deluxe Version)','ar1021730955',1021730955,'Kabza De Small',2026,'electronic',6837352388,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/cd/ac/a9/cdaca99b-6440-ed32-7a10-ce4104612350/196875022060.jpg/600x600bb.jpg','https://music.apple.com/za/album/tutu-deluxe-version/6837352388','2026-11-27'),
('am6839521047','album','Aura','ar1693489739',1693489739,'Rhuza De Prod',2026,'afro',6839521047,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/15/24/4b/15244bda-436c-bd59-cd98-b7826b0093d9/artwork.jpg/600x600bb.jpg','https://music.apple.com/za/album/aura/6839521047','2026-11-30'),
('am6834430007','album','2 Sides Of My Story','ar1287413348',1287413348,'MDU aka TRP',2026,'electronic',6834430007,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a9/09/ab/a909ab34-5dea-628f-c313-ec5fd75a853d/196874987407.jpg/600x600bb.jpg','https://music.apple.com/za/album/2-sides-of-my-story/6834430007','2026-11-18'),
('am6806253735','album','Ground 2 Glory','ar1475354228',1475354228,'Loatinover Pounds',2026,'hiphop',6806253735,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/41/e8/83/41e883b5-719b-445a-2a1e-98228a3799e8/766214704881.jpg/600x600bb.jpg','https://music.apple.com/za/album/ground-2-glory/6806253735','2026-09-25'),
('am6835446768','album','ISIHLANGU SOMNUMZANE','ar1364913180',1364913180,'Khuzani',2026,'afro',6835446768,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/50/e3/ac/50e3ac15-d63a-a97e-cd52-b2f72a592a24/26UM1IM48251.rgb.jpg/600x600bb.jpg','https://music.apple.com/za/album/isihlangu-somnumzane/6835446768','2026-11-20'),
('am6833520109','album','Tai Lung','ar1668449775',1668449775,'Usimamane',2026,'hiphop',6833520109,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a0/3d/af/a03dafd5-ad5f-f98c-2cfe-2dbab1baab1d/712132272346_cover.jpg/600x600bb.jpg','https://music.apple.com/za/album/tai-lung/6833520109','2026-11-20'),
('am6836943018','album','Buyelekhaya','ar312866508',312866508,'Nathi',2015,'afro',6836943018,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/12/2f/c7/122fc78b-54b7-f182-393e-7b3f285f9040/60041232810038_Cover.jpg/600x600bb.jpg','https://music.apple.com/za/album/buyelekhaya/6836943018','2015-03-10'),
('am6829804968','album','Destiny','ar1708453224',1708453224,'Stixx',2026,'afro',6829804968,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/0e/0a/de/0e0ade2c-93e4-4fcb-b670-39ba3993b166/1200220421039.jpg/600x600bb.jpg','https://music.apple.com/za/album/destiny/6829804968','2026-11-05'),
('am6829764789','album','HOW DO YOU LOVE ME NOW ?','ar1303479456',1303479456,'Dj Clen & A-Reece',2026,'hiphop',6829764789,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/5f/32/0e/5f320e32-8962-ba84-2f6e-0a4b6cc483c2/artwork.jpg/600x600bb.jpg','https://music.apple.com/za/album/how-do-you-love-me-now/6829764789','2026-11-13'),
('am6840349150','album','Ezulwini','ar1836589404',1836589404,'Nkeshemba',2026,'folk',6840349150,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/17/5a/25/175a2576-aad1-ae79-a7d9-7a55d8b987a5/artwork.jpg/600x600bb.jpg','https://music.apple.com/za/album/ezulwini/6840349150','2026-11-28'),
('am6822654209','album','Ember','ar1305671349',1305671349,'Dlala Thukzin',2026,'electronic',6822654209,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f1/59/3a/f1593a54-a1cc-fa94-2eed-f4a9e6536f7b/6009553476731_Cover.jpg/600x600bb.jpg','https://music.apple.com/za/album/ember/6822654209','2026-10-30'),
('am6814529239','album','Busisiwe','ar213619033',213619033,'Young Stunna',2026,'electronic',6814529239,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/2d/d1/95/2dd195af-41e8-4507-d3db-ce42661b3727/ticket.twsgpxjy.jpg/600x600bb.jpg','https://music.apple.com/za/album/busisiwe/6814529239','2026-10-21'),
('am6838312595','album','Catalogue*','ar1021730955',1021730955,'Kabza De Small',2026,'afro',6838312595,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/6d/41/ce/6d41ce49-875f-6e1b-20de-c55f60e23cb6/196875025566.jpg/600x600bb.jpg','https://music.apple.com/za/album/catalogue/6838312595','2026-11-25'),
('am6822654963','album','Spirit Of Praise 12 (Live)','ar82051343',82051343,'Spirit of Praise',2026,'gospel',6822654963,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/8b/2b/7b/8b2b7b20-092f-5764-35c2-7ec019829b30/6009888659991_Cover.jpg/600x600bb.jpg','https://music.apple.com/za/album/spirit-of-praise-12-live/6822654963','2026-11-13'),
('am6813267292','album','YENA','ar1445744979',1445744979,'Blxckie',2026,'hiphop',6813267292,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/34/5b/79/345b7969-8e99-bfc1-b99b-bc0e4946ad89/199316781885_cover.jpg/600x600bb.jpg','https://music.apple.com/za/album/yena/6813267292','2026-10-30'),
('am6799813734','album','Gentlewoman','ar459710289',459710289,'Cleo Sol',2026,'rnb',6799813734,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/42/4b/08/424b084b-8779-45f7-7cad-602926bbdb82/859743823069_cover.jpg/600x600bb.jpg','https://music.apple.com/za/album/gentlewoman/6799813734','2026-08-20'),
('am6822266286','album','Ipasi (Deluxe)','ar1628855274',1628855274,'Jabulile Majola',2026,'indie',6822266286,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/88/57/5a/88575acf-f12a-85dc-b29d-bfd54777c403/5059449467986.png/600x600bb.jpg','https://music.apple.com/za/album/ipasi-deluxe/6822266286','2026-11-06'),
('am6837143262','album','Nkanyamba','ar674220249',674220249,'Benny Mayengani',2026,'afro',6837143262,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/d3/12/3a/d3123acb-e017-181d-d7dd-cae0852bd908/artwork.jpg/600x600bb.jpg','https://music.apple.com/za/album/nkanyamba/6837143262','2026-11-21'),
('am6839593514','album','Big 30 Finale / Seanamarena','ar1688549495',1688549495,'Makhadzi Entertainment',2026,'electronic',6839593514,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a7/d0/3d/a7d03dbf-d758-2ea2-8cd6-1172ced152fc/1200220551200.jpg/600x600bb.jpg','https://music.apple.com/za/album/big-30-finale-seanamarena/6839593514','2026-11-27'),
('am6833867011','album','The Lawd''s Selection Vol -1','ar956074379',956074379,'DJ Maphorisa & Xduppy',2026,'afro',6833867011,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/e4/a8/8f/e4a88f03-ea50-7d43-ffbf-73ac6b270fb6/196874993231.jpg/600x600bb.jpg','https://music.apple.com/za/album/the-lawds-selection-vol-1/6833867011','2026-11-13'),
('am6838535578','album','Social Media','ar1516057436',1516057436,'Mr Post',2026,'afro',6838535578,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/48/a1/26/48a12607-ea29-9374-97d9-4db83461aebc/artwork.jpg/600x600bb.jpg','https://music.apple.com/za/album/social-media/6838535578','2026-11-27'),
('am6831636949','album','Fever','ar1470506647',1470506647,'Ndu Browns',2026,'electronic',6831636949,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/04/d2/14/04d2145b-1982-bf90-7774-5bd9eba23f1a/712132272278_cover.jpg/600x600bb.jpg','https://music.apple.com/za/album/fever/6831636949','2026-11-30'),
('am1894330586','album','A*POP','ar1552925732',1552925732,'Tyla',2026,'pop',1894330586,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f8/09/38/f8093848-393b-f23c-4ced-02679d75403f/196874296929.jpg/600x600bb.jpg','https://music.apple.com/za/album/a-pop/1894330586','2026-07-24'),
('am6819862096','album','Legendary Love','ar891968156',891968156,'Snoh Aalegra',2026,'rnb',6819862096,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/11/17/75/11177586-6ecd-6183-ef18-11252eb229ca/193436490245_LLAlbumCover.jpg/600x600bb.jpg','https://music.apple.com/za/album/legendary-love/6819862096','2026-11-13'),
('am1823042064','album','Bab''Motha','ar1021730955',1021730955,'Kabza De Small',2025,'electronic',1823042064,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/56/68/86/56688681-7586-f2f7-7420-4e50e6f279a5/196873366234.jpg/600x600bb.jpg','https://music.apple.com/za/album/babmotha/1823042064','2025-07-18'),
('am6824944691','album','Coolest in the City','ar1499341089',1499341089,'Mr JazziQ',2026,'afro',6824944691,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/98/67/a3/9867a34e-61a3-51df-44d4-d11e1e353c8c/0.jpg/600x600bb.jpg','https://music.apple.com/za/album/coolest-in-the-city/6824944691','2026-11-03'),
('am1456106159','album','Rain Sounds','ar1438113649',1438113649,'Rain Sounds Lab & Rain',2019,null,1456106159,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/7f/66/47/7f664715-8231-e0fa-013c-a915f58df559/0885014238959.png/600x600bb.jpg','https://music.apple.com/za/album/rain-sounds/1456106159','2019-03-10'),
('am1875080726','album','The Fall-Off','ar73705833',73705833,'J. Cole',2026,'hiphop',1875080726,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/4a/8a/7c/4a8a7caa-73de-7343-092e-0ac2e97f4b2d/26UMGIM15402.rgb.jpg/600x600bb.jpg','https://music.apple.com/za/album/the-fall-off/1875080726','2026-02-06'),
('am1435044178','album','Emakhaya','ar1350008791',1350008791,'Mlindo The Vocalist',2018,'rnb',1435044178,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/53/41/a5/5341a519-a714-3c80-6717-7674b1d22ecd/886447288016.jpg/600x600bb.jpg','https://music.apple.com/za/album/emakhaya/1435044178','2018-09-21'),
('am1817503001','album','Amukelani','ar1406309020',1406309020,'Kelvin Momo',2022,'electronic',1817503001,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/bc/ca/b9/bccab9de-694e-4649-ee84-104135af927e/757572942947.jpg/600x600bb.jpg','https://music.apple.com/za/album/amukelani/1817503001','2022-12-09'),
('am6838640091','album','Evolution of dhem scott','ar1858805881',1858805881,'Dhem scott',2026,'indie',6838640091,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ab/49/f2/ab49f21e-c61d-9f3b-ffa5-8f3ec41a54ee/artwork.jpg/600x600bb.jpg','https://music.apple.com/za/album/evolution-of-dhem-scott/6838640091','2026-11-27'),
('am6837598615','album','In2Deep, Vol. 10','ar760860454',760860454,'EnoSoul',2026,'electronic',6837598615,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f5/52/df/f552dfaa-2404-93ee-0432-ebc46c3328a1/859751616158_cover.jpg/600x600bb.jpg','https://music.apple.com/za/album/in2deep-vol-10/6837598615','2026-11-27'),
('am6832552085','album','ONE OF US SERIES','ar1587312513',1587312513,'Djy Ma''Ten',2026,'afro',6832552085,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/bd/48/0a/bd480aec-bc3f-22e5-666b-2c3638a0af82/711641216247.jpg/600x600bb.jpg','https://music.apple.com/za/album/one-of-us-series/6832552085','2026-11-30'),
('am6811206685','album','INHLAWULO','ar1350008791',1350008791,'Mlindo The Vocalist',2026,'afro',6811206685,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/0a/84/20/0a8420c7-a3a3-71b2-ca8b-a34f81567be4/ticket.vaeralql.jpg/600x600bb.jpg','https://music.apple.com/za/album/inhlawulo/6811206685','2026-11-13'),
('am6771270415','album','MIDNIGHT IN DIEPKLOOF ZONE 2','ar1483468827',1483468827,'Tman Xpress & Mellow & Sleazy',2026,'afro',6771270415,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/ca/df/ea/cadfeae3-6213-8e97-328e-9e6e00643c54/196874420164.jpg/600x600bb.jpg','https://music.apple.com/za/album/midnight-in-diepkloof-zone-2/6771270415','2026-05-22'),
('am1440872495','album','Nothing Was The Same (Deluxe)','ar271256',271256,'Drake',2013,'hiphop',1440872495,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/14/df/2c/14df2ca7-0056-3c7f-724d-75ee42345728/13UAAIM79861.rgb.jpg/600x600bb.jpg','https://music.apple.com/za/album/nothing-was-the-same-deluxe/1440872495','2013-01-01'),
('am6827159685','album','Lulama','ar1562043337',1562043337,'Mick Man',2026,'afro',6827159685,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/91/a4/ac/91a4ac87-9452-07f1-db87-86c41e30ff4e/1200220378289.jpg/600x600bb.jpg','https://music.apple.com/za/album/lulama/6827159685','2026-11-13'),
('am6838689353','album','Izinyane lengezengeze','ar841365189',841365189,'Imfez''emnyama',2026,'afro',6838689353,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/eb/91/e6/eb91e63b-f714-3d26-ce17-090c4d9ec0d6/artwork.jpg/600x600bb.jpg','https://music.apple.com/za/album/izinyane-lengezengeze/6838689353','2026-11-27'),
('am6817733404','album','Jailer 2 (Original Motion Picture Soundtrack)','ar569184847',569184847,'Vignesh Shivan, Thamizh Aadhavan, Anirudh Ravichander, Ritesh G Rao, Arunraja Kamaraj, Super Subu & HEISENBERG',2026,'indian',6817733404,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/47/61/88/476188e2-5cd5-2320-8f0b-f9cd978560fd/885288695823.jpg/600x600bb.jpg','https://music.apple.com/in/album/jailer-2-original-motion-picture-soundtrack/6817733404','2026-09-30'),
('am6831048832','album','Scene (Original Motion Picture Soundtrack)','ar827484156',827484156,'Sushin Shyam',2026,'indian',6831048832,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/00/1b/aa/001baa17-a536-88d8-4701-75f59672415f/196874970492.jpg/600x600bb.jpg','https://music.apple.com/in/album/scene-original-motion-picture-soundtrack/6831048832','2026-11-05'),
('am6838218688','album','O.M: Operation Mole (Original Motion Picture Soundtrack)','ar1652280551',1652280551,'Sai Abhyankkar',2026,'indian',6838218688,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ad/e4/2e/ade42ef5-8100-8374-c231-482176d534d4/1200220535811.jpg/600x600bb.jpg','https://music.apple.com/in/album/o-m-operation-mole-original-motion-picture-soundtrack/6838218688','2026-11-23'),
('am1887523860','album','Dhurandhar The Revenge (Original Motion Picture Soundtrack)','ar1206967804',1206967804,'Shashwat Sachdev & Irshad Kamil',2026,'indian',1887523860,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/dc/dc/a4/dcdca4bf-0e75-d88b-d211-c8c3eca5bfb9/8903431190581_cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/dhurandhar-the-revenge-original-motion-picture/1887523860','2026-03-17'),
('am6790094079','album','Hanuman Ansh (Original Motion Picture Soundtrack)','ar6790094254',6790094254,'Shreyas Dharmadhikari, Sadhu Tiwari, Dhirendra Mulkalwar, Rishi Pathak, Suneel Lodhi, Shantanu Sudame, Guru Goraksh Nath, Sant Kavi Samarth Ramdas & Vishal Chaturvedi',2026,'indian',6790094079,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/47/20/98/472098ba-3557-4af7-42c2-55df4e874fe6/8902633457058.jpg/600x600bb.jpg','https://music.apple.com/in/album/hanuman-ansh-original-motion-picture-soundtrack/6790094079','2026-07-11'),
('am1829591921','album','P-POP CULTURE','ar914892130',914892130,'Karan Aujla & Ikky',2025,'pop',1829591921,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/06/bd/e1/06bde161-335b-87fa-650a-f0d04bd9f55d/5021732889621.jpg/600x600bb.jpg','https://music.apple.com/in/album/p-pop-culture/1829591921','2025-08-22'),
('am6794258483','album','DC (Original Motion Picture Soundtrack)','ar480976476',480976476,'Anirudh Ravichander, Heisenberg, Vedan & Ashwin Krishna',2026,'indian',6794258483,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/55/25/b4/5525b4ec-5854-7526-a2c9-df9d78fc89ec/885288108606.jpg/600x600bb.jpg','https://music.apple.com/in/album/dc-original-motion-picture-soundtrack/6794258483','2026-07-24'),
('am6769093931','album','Bermuda Triangle','ar1533522190',1533522190,'Cheema Y & Gur Sidhu',2026,'hiphop',6769093931,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/71/fa/df/71fadf2f-5ead-cca4-157e-91d324e39e2d/cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/bermuda-triangle/6769093931','2026-05-21'),
('am1123241840','album','Rockstar (Original Motion Picture Soundtrack)','ar3249567',3249567,'A.R. Rahman',2011,'indian',1123241840,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/56/ac/41/56ac41f7-99f3-3eae-3b07-443167292c4e/8902894697408_cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/rockstar-original-motion-picture-soundtrack/1123241840','2011-09-30'),
('am1796165811','album','Young G.O.A.T','ar1533522190',1533522190,'Cheema Y & Gur Sidhu',2025,'hiphop',1796165811,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/00/8c/3b/008c3b31-94b5-8a76-9c0e-52fb6cd35d80/cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/young-g-o-a-t/1796165811','2025-02-19'),
('am6822181956','album','Jailer 2 (Original Motion Picture Soundtrack)','ar1705976897',1705976897,'Rambabu Gosala, Srinivasa Mouli, Super Subu, Krishna Kanth, Asura, Heisenberg, Anirudh Ravichander & Bhaskara Bhatla',2026,'indian',6822181956,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/73/50/d6/7350d69a-46c6-a863-20c8-6e0b89d22d59/885288865097.jpg/600x600bb.jpg','https://music.apple.com/in/album/jailer-2-original-motion-picture-soundtrack/6822181956','2026-10-13'),
('am6825357149','album','Ramayana (Original Motion Picture Soundtrack) - Hindi','ar3249567',3249567,'A.R. Rahman & Kumar Vishwas',2026,'indian',6825357149,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/41/db/60/41db6064-cb62-134e-dbac-1a6efa6748ed/8902894363013_cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/ramayana-original-motion-picture-soundtrack-hindi/6825357149','2026-10-21'),
('am1073359412','album','Aashiqui 2 (Original Motion Picture Soundtrack)','ar266194090',266194090,'Mithoon, Ankit Tiwari & Jeet Gannguli',2013,'indian',1073359412,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/bb/23/ee/bb23eeed-0c35-4f1d-2b11-485622777ae4/8902894353007_cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/aashiqui-2-original-motion-picture-soundtrack/1073359412','2013-04-03'),
('am6773013206','album','Karuppu (Original Motion Picture Soundtrack)','ar1652280551',1652280551,'Sai Abhyankkar',2026,'indian',6773013206,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/d4/c4/38/d4c43885-7866-3ac4-e323-b9ca6a7621ec/cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/karuppu-original-motion-picture-soundtrack/6773013206','2026-05-25'),
('am6815521455','album','Known Unknowns','ar862626825',862626825,'Gur Sidhu & Kaptaan',2026,'indian',6815521455,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/56/ab/3b/56ab3b25-37c6-3da4-6547-4dd19b71657c/885288654424.jpg/600x600bb.jpg','https://music.apple.com/in/album/known-unknowns/6815521455','2026-10-16'),
('am1468448737','album','Kabir Singh (Original Motion Picture Soundtrack)','ar1259082689',1259082689,'Sachet-Parampara, Vishal Mishra, Mithoon, Akhil Sachdeva & Amaal Mallik',2019,'indian',1468448737,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/f6/70/84/f6708434-0123-ff36-0ac3-7401e8cf0f94/8902894360807_cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/kabir-singh-original-motion-picture-soundtrack/1468448737','2019-06-14'),
('am6818555484','album','Baththa (Original Motion Picture Soundtrack)','ar1652280551',1652280551,'Sai Abhyankkar, Karthik Netha, KK Nagar Gana Jeeva & Thamizh Aadhavan',2026,'indian',6818555484,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/41/fe/64/41fe6481-258a-3415-0267-460e522d78a7/cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/baththa-original-motion-picture-soundtrack/6818555484','2026-10-02'),
('am6770745505','album','Bipolar','ar1417482282',1417482282,'Navaan Sandhu',2026,'pop',6770745505,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/dc/ae/b7/dcaeb77a-0d81-2ca6-941a-f6a9ac7b1197/26UMGIM64188.rgb.jpg/600x600bb.jpg','https://music.apple.com/in/album/bipolar/6770745505','2026-06-12'),
('am1697533643','album','Making Memories','ar914892130',914892130,'Karan Aujla & Ikky',2023,'indian',1697533643,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/d3/08/bc/d308bc6a-20e1-6532-d933-35d1b429210e/5054197755538.jpg/600x600bb.jpg','https://music.apple.com/in/album/making-memories/1697533643','2023-08-18'),
('am1844842108','album','The Simpsons','ar1533522190',1533522190,'Cheema Y & Gur Sidhu',2025,'hiphop',1844842108,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ea/47/75/ea47751c-bc49-356b-045b-9e602f498621/cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/the-simpsons/1844842108','2025-10-12'),
('am6839622578','album','Party Time Hits Tamil','ar117755361',117755361,'Yuvan Shankar Raja, Anirudh Ravichander, Devi Sri Prasad, Vijay Antony, A.R. Rahman & Harris Jayaraj',2026,'indian',6839622578,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/26/db/dc/26dbdcb2-5e78-06d3-42aa-58ec79e083e1/196875039907.jpg/600x600bb.jpg','https://music.apple.com/in/album/party-time-hits-tamil/6839622578','2026-11-28'),
('am1667216912','album','ANYWAY','ar1533522190',1533522190,'Cheema Y & Gur Sidhu',2023,'indian',1667216912,'https://is1-ssl.mzstatic.com/image/thumb/Music123/v4/0c/7b/78/0c7b7857-e443-ecdb-fa86-b3ec43968863/cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/anyway/1667216912','2023-01-30'),
('am6837899977','album','Aakasamlo Oka Tara (Original Motion Picture Soundtrack)','ar366286202',366286202,'G.V. Prakash Kumar & Sreemani',2026,'indian',6837899977,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e2/cc/28/e2cc28f1-64dd-bf47-7b04-7ac0d1570c08/8903431210869_cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/aakasamlo-oka-tara-original-motion-picture-soundtrack/6837899977','2026-11-21'),
('am6817850231','album','Xyz','ar1478949528',1478949528,'Real Boss',2026,'pop',6817850231,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/50/36/85/503685dc-4af5-503a-8a5c-aafbf82be115/823375498544_Cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/xyz/6817850231','2026-10-05'),
('am1440871397','album','Starboy','ar479756766',479756766,'The Weeknd',2016,'electronic',1440871397,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/e2/61/f8/e261f8c1-73db-9a7a-c89e-1068f19970e0/16UMGIM67863.rgb.jpg/600x600bb.jpg','https://music.apple.com/in/album/starboy/1440871397','2016-11-25'),
('am1174924228','album','Ae Dil Hai Mushkil (Deluxe Edition) [Original Motion Picture Soundtrack]','ar213157068',213157068,'Pritam',2016,'indian',1174924228,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/43/3c/7a/433c7a84-116b-4001-115e-c8e34d57ebd0/886446235608.jpg/600x600bb.jpg','https://music.apple.com/in/album/ae-dil-hai-mushkil-deluxe-edition-original-motion-picture/1174924228','2016-11-12'),
('am1070912669','album','Yeh Jawaani Hai Deewani (Original Motion Picture Soundtrack)','ar213157068',213157068,'Pritam',2013,'indian',1070912669,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/62/d6/74/62d67432-0670-631f-db6a-d4bac3adae4b/8902894353328_cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/yeh-jawaani-hai-deewani-original-motion-picture-soundtrack/1070912669','2013-03-30'),
('am1581006360','album','MoonChild Era','ar423087540',423087540,'Diljit Dosanjh',2021,'indian',1581006360,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/8a/89/e4/8a89e445-d2c6-f8ac-a828-27818b0c1afe/859749638209_cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/moonchild-era/1581006360','2021-08-22'),
('am6788414470','album','God’s Favorite','ar1189926963',1189926963,'Jordan Sandhu',2026,'hiphop',6788414470,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f6/bb/3a/f6bb3a69-218f-4d3c-c099-5030ec68384d/1200214506148.jpg/600x600bb.jpg','https://music.apple.com/in/album/gods-favorite/6788414470','2026-07-12'),
('am1839416070','album','House Navior','ar1417482282',1417482282,'Navaan Sandhu',2025,'indian',1839416070,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/4e/0c/d2/4e0cd29d-f2c3-0d41-c33e-9ab5c9acf396/25UM1IM43859.rgb.jpg/600x600bb.jpg','https://music.apple.com/in/album/house-navior/1839416070','2025-09-19'),
('am1727144163','album','ANIMAL (Deluxe Edition Album)','ar993446875',993446875,'Manan Bhardwaj, Vishal Mishra, Pritam, Shreyas Puranik, Harshavardhan Rameshwar, Jaani, Ashim Kemson, A.R. Rahman, Bhupinder Babbal, Siddharth-Garima, Manoj Muntashir, Raj Shekhar & Traditional',2024,'indian',1727144163,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/fc/50/b3/fc50b3ca-c94b-58eb-a10c-80287d82eba3/8903431981196_cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/animal-deluxe-edition-album/1727144163','2024-01-23'),
('am6797860000','album','Inferno','ar1671322917',1671322917,'Jxggi',2026,'hiphop',6797860000,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ea/84/d0/ea84d056-f0dc-d573-e9d9-69bda64ff1a4/885288237689.jpg/600x600bb.jpg','https://music.apple.com/in/album/inferno/6797860000','2026-08-20'),
('am6806832702','album','Mirzapur The Movie (Original Motion Picture Soundtrack)','ar1090453929',1090453929,'Anand Bhaskar, Parry G, Junaid Kumar, Ray, Dhanda Nyoliwala, Ginny Diwan, Kumaar, Nusrat Fateh Ali Khan & Tejpal',2026,'indian',6806832702,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/18/09/59/18095965-918b-7b56-b033-5d65e294ee23/26UM1IM11924.rgb.jpg/600x600bb.jpg','https://music.apple.com/in/album/mirzapur-the-movie-original-motion-picture-soundtrack/6806832702','2026-08-31'),
('am6787140362','album','Victory Lap','ar1065583569',1065583569,'Parmish Verma',2026,'indian',6787140362,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a9/3b/d4/a93bd4a7-2127-92c9-2462-8fb6f6222927/cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/victory-lap/6787140362','2026-07-15'),
('am1499378108','album','After Hours','ar479756766',479756766,'The Weeknd',2020,null,1499378108,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/6f/bc/e6/6fbce6c4-c38c-72d8-4fd0-66cfff32f679/20UMGIM12176.rgb.jpg/600x600bb.jpg','https://music.apple.com/in/album/after-hours/1499378108','2020-03-20'),
('am6800224968','album','Awarapan 2 (Original Motion Picture Soundtrack)','ar266194090',266194090,'Mithoon, Akhil Sachdeva, Sachin Urmtosh, Wasif Ahmad, Sayeed Quadri, Pritam, Mustafa Zahid, Jeet Gannguli, Amaal Mallik & Rashmi Virag',2026,'indian',6800224968,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/39/55/ce/3955ce23-fcb2-b409-e3da-ac3e7de1ea99/196874692820.jpg/600x600bb.jpg','https://music.apple.com/in/album/awarapan-2-original-motion-picture-soundtrack/6800224968','2026-08-11'),
('am1848715390','album','Dude (Original Motion Picture Soundtrack)','ar1652280551',1652280551,'Sai Abhyankkar',2025,'indian',1848715390,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/76/57/c3/7657c308-e37a-1925-8be2-186a479f90e9/cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/dude-original-motion-picture-soundtrack/1848715390','2025-10-26'),
('am1464508434','album','Shree Hanuman Chalisa (Hanuman Ashtak)','ar1485783998',1485783998,'Hariharan',2002,null,1464508434,'https://is1-ssl.mzstatic.com/image/thumb/Music123/v4/95/d3/10/95d31003-8561-e592-6f49-9d85c012c9cf/8902894665636_cover.jpg/600x600bb.jpg','https://music.apple.com/in/album/shree-hanuman-chalisa-hanuman-ashtak/1464508434','2002-01-31'),
('am6771755371','album','Enigma','ar1426451834',1426451834,'Arjan Dhillon & MXRCI',2026,'rock',6771755371,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/4e/ee/c1/4eeec1af-3c5a-320d-40b2-00b9f04cc51b/8905285314991.jpg/600x600bb.jpg','https://music.apple.com/in/album/enigma/6771755371','2026-05-22'),
('am6812744463','album','LAPSUS','ar1588276787',1588276787,'Ultraligera',2026,'rock',6812744463,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/2a/1d/1b/2a1d1b93-f591-7a68-ab5e-55dbb4fedecb/1200214973834.jpg/600x600bb.jpg','https://music.apple.com/es/album/lapsus/6812744463','2026-11-26'),
('am6830310676','album','FILIPENSES','ar156075489',156075489,'La Pantera',2026,'hiphop',6830310676,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/7c/20/cb/7c20cb3d-bc04-11d8-7279-bdbd64f65c9b/1200220406135.jpg/600x600bb.jpg','https://music.apple.com/es/album/filipenses/6830310676','2026-11-05'),
('am6819148825','album','LA MAKETA','ar27384332',27384332,'Estopa',2026,'latin',6819148825,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/14/a0/15/14a0159b-3a20-1781-08f5-7f3d2cbd392c/196874576571.jpg/600x600bb.jpg','https://music.apple.com/es/album/la-maketa/6819148825','2026-11-20'),
('am6823147956','album','Ángel Mercado','ar1455258609',1455258609,'Diego 900',2026,null,6823147956,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a7/28/fa/a728faa3-8460-91ca-806d-03296303f289/885288770957.jpg/600x600bb.jpg','https://music.apple.com/es/album/%C3%A1ngel-mercado/6823147956','2026-11-24'),
('am6803932365','album','Manufacturas del Club de la Gente Sola (MCGS)','ar1466505110',1466505110,'Arde Bogotá',2026,'latin',6803932365,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/6a/2b/32/6a2b32b8-e8c9-a8a4-be4d-fdfec8de8c17/196874547014.jpg/600x600bb.jpg','https://music.apple.com/es/album/manufacturas-del-club-de-la-gente-sola-mcgs/6803932365','2026-10-02'),
('am1894271358','album','EL BAIFO','ar377761784',377761784,'Quevedo',2026,'latin',1894271358,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/56/e5/bf/56e5bfea-2071-1224-1c62-f6119195a949/8718521173821.jpg/600x600bb.jpg','https://music.apple.com/es/album/el-baifo/1894271358','2026-04-23'),
('am6819241814','album','Salto de Fé','ar95906480',95906480,'SFDK',2026,'hiphop',6819241814,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/07/f9/0b/07f90b48-56f9-f13b-d1c3-56c66fbcb719/885288237221.jpg/600x600bb.jpg','https://music.apple.com/es/album/salto-de-f%C3%A9/6819241814','2026-11-13'),
('am1814146266','album','CUARTO AZUL','ar1302824608',1302824608,'Aitana',2025,'latin',1814146266,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/43/08/06/430806b8-3b40-649f-37e9-37ff2ab702df/25UMGIM52016.rgb.jpg/600x600bb.jpg','https://music.apple.com/es/album/cuarto-azul/1814146266','2025-05-29'),
('am1804329771','album','Spanish Leather','ar1438242777',1438242777,'Guitarricadelafuente',2025,'latin',1804329771,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/97/79/2e/97792e51-4107-bf59-6260-33fd8c7d28f7/196873008608.jpg/600x600bb.jpg','https://music.apple.com/es/album/spanish-leather/1804329771','2025-05-16'),
('am6815044985','album','Relicario','ar104112776',104112776,'El Barrio',2026,'pop',6815044985,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/94/a0/4c/94a04c8c-507e-28e3-d59a-a26d1be52697/8445775410098.png/600x600bb.jpg','https://music.apple.com/es/album/relicario/6815044985','2026-10-23'),
('am6823386442','album','FORTUNA KID','ar1575261425',1575261425,'Barry B',2026,'latin',6823386442,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/37/b9/82/37b9825a-1214-93ee-87f9-fae7f0311f89/26UM1IM22413.rgb.jpg/600x600bb.jpg','https://music.apple.com/es/album/fortuna-kid/6823386442','2026-11-05'),
('am6816297798','album','NO PASA NADA HOMBRE','ar1674937423',1674937423,'Clarent',2026,'latin',6816297798,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/9d/f4/4e/9df44ed8-2e05-2da4-a4c4-e93be35104dc/1200220208883.jpg/600x600bb.jpg','https://music.apple.com/es/album/no-pasa-nada-hombre/6816297798','2026-10-01'),
('am6821968869','album','LA ORDEN','ar264654132',264654132,'Metrika',2026,'latin',6821968869,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/ae/45/08/ae4508b8-d799-2ef5-8d01-7d2fe1b40145/26UM1IM31227.rgb.jpg/600x600bb.jpg','https://music.apple.com/es/album/la-orden/6821968869','2026-10-29'),
('am1893474283','album','LUX (Complete Works)','rosalia',313845115,'ROSALÍA',2026,'latin',1893474283,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/2c/c3/89/2cc38990-47fc-11c1-d29a-e4c56e9f5fbc/196874306376.jpg/600x600bb.jpg','https://music.apple.com/es/album/lux-complete-works/1893474283','2026-04-16'),
('am6828634126','album','Si El Mundo Fuera Perfecto','ar1715924692',1715924692,'Guxo',2026,'pop',6828634126,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/44/c3/dd/44c3dde2-bb36-c622-315f-9683dfacb708/711641095316.jpg/600x600bb.jpg','https://music.apple.com/es/album/si-el-mundo-fuera-perfecto/6828634126','2026-11-12'),
('am6834160393','album','La Bola Negra: Deluxe Edition (Original Motion Picture Soundtrack)','ar1204327935',1204327935,'Raül Refree',2026,null,6834160393,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/24/35/95/24359506-ddb9-f74f-2ab9-445e58d5976f/780163706123.jpg/600x600bb.jpg','https://music.apple.com/es/album/la-bola-negra-deluxe-edition-original-motion-picture/6834160393','2026-11-13'),
('am6814495737','album','El Último De La Fila Directo 2026','ar15889103',15889103,'El Último de la Fila',2026,'latin',6814495737,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/5c/18/bf/5c18bf4e-32a5-f084-2835-7dadb4ddf78d/26UM1IM20274.rgb.jpg/600x600bb.jpg','https://music.apple.com/es/album/el-%C3%BAltimo-de-la-fila-directo-2026/6814495737','2026-11-19'),
('am1780125571','album','BUENAS NOCHES','ar377761784',377761784,'Quevedo',2024,'latin',1780125571,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/21/6c/d6/216cd611-56e0-07bf-fdf6-5322796f7ccb/198846802275.jpg/600x600bb.jpg','https://music.apple.com/es/album/buenas-noches/1780125571','2024-11-22'),
('am1876382588','album','Más Cara','ar1174817313',1174817313,'Bad Gyal',2026,'latin',1876382588,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/99/aa/ba/99aaba84-e57c-6fbe-dd03-8bbb83f4ee08/26UMGIM11786.rgb.jpg/600x600bb.jpg','https://music.apple.com/es/album/m%C3%A1s-cara/1876382588','2026-03-05'),
('am6770654729','album','La Voz Favorita','ar164376380',164376380,'Jay Wheeler',2026,'latin',6770654729,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/71/98/7a/71987aa4-557e-61fd-66c8-a5536d21d31c/ticket.snrwquok.jpg/600x600bb.jpg','https://music.apple.com/es/album/la-voz-favorita/6770654729','2026-05-28'),
('am1650199604','album','Villancicos Navideños','ar1607830552',1607830552,'Los Villancicos',2022,'latin',1650199604,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/fd/82/bd/fd82bdfb-e77c-01c8-0091-d4b2746c98c3/196589559944.jpg/600x600bb.jpg','https://music.apple.com/es/album/villancicos-navide%C3%B1os/1650199604','2022-10-28'),
('am1848960616','album','Better Late Than Never','ar434832774',434832774,'Romeo Santos & Prince Royce',2025,'pop',1848960616,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/60/66/a9/6066a9a2-b1e8-d171-d8b3-7d044c040b94/196873751887.jpg/600x600bb.jpg','https://music.apple.com/es/album/better-late-than-never/1848960616','2025-11-28'),
('am6828637329','album','(no) fue real [Deluxe]','ar1603999441',1603999441,'Chiara Oliver',2026,'latin',6828637329,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/dc/6a/f1/dc6af1e3-3727-9097-b453-80f16d659f96/26UM1IM11132.rgb.jpg/600x600bb.jpg','https://music.apple.com/es/album/no-fue-real-deluxe/6828637329','2026-11-19'),
('am6820603530','album','Apambichao, Vol. 2','ar1186116587',1186116587,'Manuel Turizo',2026,'latin',6820603530,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/15/48/eb/1548eb40-689d-e8b9-c15f-07e96286ccfc/196874823736.jpg/600x600bb.jpg','https://music.apple.com/es/album/apambichao-vol-2/6820603530','2026-11-05'),
('am1854447776','album','TA FÁCIL','ar1595118244',1595118244,'Lucho RK & La Pantera',2025,'latin',1854447776,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f5/b8/0c/f5b80ca1-3c54-cedd-cc22-5fdb7e0bc95e/5026854260457.jpg/600x600bb.jpg','https://music.apple.com/es/album/ta-f%C3%A1cil/1854447776','2025-11-27'),
('am1208503466','album','Relajante - Calmar Estres Ansiedad y Dolor de Cabeza','ar1151805030',1151805030,'Ananda Calma',2017,null,1208503466,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/db/87/b6/db87b6b1-08bc-dcc1-0550-e398e6d15ba2/8033772855662.jpg/600x600bb.jpg','https://music.apple.com/es/album/relajante-calmar-estres-ansiedad-y-dolor-de-cabeza/1208503466','2017-02-22'),
('am6832984902','album','Jannah','ar1458516434',1458516434,'Al Safir',2026,'hiphop',6832984902,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/37/d9/12/37d91213-6d23-39ed-69c7-489212343be7/1200220455379.jpg/600x600bb.jpg','https://music.apple.com/es/album/jannah/6832984902','2026-11-28'),
('am6830187889','album','A Veces Solo Me Divierto','ar408527217',408527217,'Duki',2026,'latin',6830187889,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/cc/bf/6e/ccbf6ea0-00c9-462c-c091-81c844a6f9aa/711641152781.jpg/600x600bb.jpg','https://music.apple.com/es/album/a-veces-solo-me-divierto/6830187889','2026-11-05'),
('am1441921144','album','20 Villancicos Tradicionales','ar40787335',40787335,'Los Niños Cantores de Navidad',2012,null,1441921144,'https://is1-ssl.mzstatic.com/image/thumb/Music128/v4/bd/37/20/bd372029-a336-1436-70f3-b82c94cc7152/780381000522.jpg/600x600bb.jpg','https://music.apple.com/co/album/20-villancicos-tradicionales/1441921144','2012-06-15'),
('am6812011280','album','EL GREEN PRINT: La Saga (Disc 2) - EL CLUB DE LAS 19 FLORES','ar194502100',194502100,'Feid',2026,'latin',6812011280,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/8f/d6/4c/8fd64cc6-e58c-2edc-1615-238b433a1170/26UM1IM12670.rgb.jpg/600x600bb.jpg','https://music.apple.com/co/album/el-green-print-la-saga-disc-2-el-club-de-las-19-flores/6812011280','2026-09-18'),
('am1819544141','album','Tropicoqueta','karolg',290814601,'KAROL G',2025,'latin',1819544141,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/1e/39/f5/1e39f58c-e5c1-6431-d6ed-d6c32e29d63f/25UMGIM79234.rgb.jpg/600x600bb.jpg','https://music.apple.com/co/album/tropicoqueta/1819544141','2025-06-20'),
('am6837261518','album','AURA','ar1505405328',1505405328,'Hector Nazza',2026,'latin',6837261518,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a9/28/51/a9285157-691c-f02d-0d4f-3adc2a7dad1c/73a9b2d8-f02f-4a65-9023-132a83426b4a.jpg/600x600bb.jpg','https://music.apple.com/co/album/aura/6837261518','2026-11-23'),
('am1711829724','album','Música de Diciembre','ar640083120',640083120,'Varios Artistas',2019,'latin',1711829724,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/c4/7e/5c/c47e5c39-e91b-17ab-d29f-fa1cec8885c8/194491704261.png/600x600bb.jpg','https://music.apple.com/co/album/m%C3%BAsica-de-diciembre/1711829724','2019-12-13'),
('am1812536829','album','BORONDO','ar1470139605',1470139605,'Beéle',2025,'latin',1812536829,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/8b/95/6b/8b956b63-4f21-899a-f912-f1c8a9f5d9f5/196873015750.jpg/600x600bb.jpg','https://music.apple.com/co/album/borondo/1812536829','2025-05-15'),
('am6820256399','album','ETDK 2','ar594279149',594279149,'Kris R.',2026,'latin',6820256399,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/fc/b9/5e/fcb95e94-7e2a-16d2-9ce4-cd85db296abc/1200220269273.jpg/600x600bb.jpg','https://music.apple.com/co/album/etdk-2/6820256399','2026-10-15'),
('am6805150378','album','Para Cuando Sean Mayores','ar1457386767',1457386767,'Camilo',2026,'latin',6805150378,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/5d/8d/ac/5d8dac18-ff61-feed-320c-b538f94e95cb/196874719695.jpg/600x600bb.jpg','https://music.apple.com/co/album/para-cuando-sean-mayores/6805150378','2026-09-09'),
('am1615549560','album','Lo Mejor del reggaetón Viejo','ar36270',36270,'Varios Artistas',2022,'latin',1615549560,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/a3/27/4a/a3274ae3-fee1-84d2-d6a4-4fdbaf34257d/21UM1IM45564.rgb.jpg/600x600bb.jpg','https://music.apple.com/co/album/lo-mejor-del-reggaet%C3%B3n-viejo/1615549560','2022-03-29'),
('am6779825180','album','EL PEOR HOMBRE DEL MUNDO','ar1481245915',1481245915,'Blessd',2026,'latin',6779825180,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/33/a1/e5/33a1e588-73c9-9bf1-54eb-91275332dde2/1200214359645.jpg/600x600bb.jpg','https://music.apple.com/co/album/el-peor-hombre-del-mundo/6779825180','2026-06-18'),
('am131870725','album','Sus Más Grandes Éxitos','ar131870730',131870730,'Pastor López',2006,'latin',131870725,'https://is1-ssl.mzstatic.com/image/thumb/Music/8e/0c/36/mzi.nyflzqwg.jpg/600x600bb.jpg','https://music.apple.com/co/album/sus-m%C3%A1s-grandes-%C3%A9xitos/131870725','2006-01-01'),
('am1839970139','album','La Vida Era Más Corta','ar1597598951',1597598951,'Milo j',2025,'latin',1839970139,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/f5/a6/33/f5a63325-8bd8-7e36-8850-878e2522169e/196873615486.jpg/600x600bb.jpg','https://music.apple.com/co/album/la-vida-era-m%C3%A1s-corta/1839970139','2025-09-25'),
('am1711885396','album','30 Mejores: Binomio de Oro de América','ar199869221',199869221,'Binomio de Oro de América',2005,'latin',1711885396,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/43/1f/fd/431ffd34-9299-3570-23a7-d486b023c81a/829410648561.png/600x600bb.jpg','https://music.apple.com/co/album/30-mejores-binomio-de-oro-de-am%C3%A9rica/1711885396','2005-03-05'),
('am1814163356','album','SENDÉ','ar1263552447',1263552447,'Ryan Castro',2025,'latin',1814163356,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/8b/bb/06/8bbb0602-9d85-c28b-6de1-558f89f38bfa/196873157443.jpg/600x600bb.jpg','https://music.apple.com/co/album/send%C3%A9/1814163356','2025-05-29'),
('am1719169996','album','FERXXOCALIPSIS','ar194502100',194502100,'Feid',2023,'latin',1719169996,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/7c/54/aa/7c54aa94-9ae3-4b80-7b23-8b23955dc3a2/23UM1IM60703.rgb.jpg/600x600bb.jpg','https://music.apple.com/co/album/ferxxocalipsis/1719169996','2023-12-01'),
('am1821064917','album','POR SI ALGUIEN NOS ESCUCHA','ar1573761238',1573761238,'Kapo',2025,'latin',1821064917,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/58/ad/40/58ad40ef-6190-e466-47c7-cb8ba1b413b6/196873288499.jpg/600x600bb.jpg','https://music.apple.com/co/album/por-si-alguien-nos-escucha/1821064917','2025-07-03'),
('am1269285897','album','Odisea','ar283578837',283578837,'Ozuna',2017,'latin',1269285897,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/df/7c/1b/df7c1b32-0fca-94f0-866b-ba89e420ca04/697691884103.jpg/600x600bb.jpg','https://music.apple.com/co/album/odisea/1269285897','2017-08-25'),
('am1710468050','album','MOR, No Le Temas a La Oscuridad','ar194502100',194502100,'Feid',2023,'latin',1710468050,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/ec/a4/03/eca40343-6eb4-157c-f98b-3984bb2acded/23UMGIM96645.rgb.jpg/600x600bb.jpg','https://music.apple.com/co/album/mor-no-le-temas-a-la-oscuridad/1710468050','2023-09-29'),
('am1817729931','album','TRINIDAD BENDITA','ar1481245915',1481245915,'Blessd',2025,'latin',1817729931,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f6/8c/2f/f68c2fe6-8d21-ae3c-63ab-37c7dbe5d453/5021732824530.jpg/600x600bb.jpg','https://music.apple.com/co/album/trinidad-bendita/1817729931','2025-06-02'),
('am6822874289','album','+ B******T','ar1557784234',1557784234,'Topboy TGR',2026,'latin',6822874289,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/2f/56/47/2f564714-7494-bc02-495d-cdea5eafb43e/885288859911.jpg/600x600bb.jpg','https://music.apple.com/co/album/b-t/6822874289','2026-10-16'),
('am1645032132','album','FELIZ CUMPLEAÑOS FERXXO TE PIRATEAMOS EL ÁLBUM','ar194502100',194502100,'Feid',2022,'latin',1645032132,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/54/90/df/5490dfaf-d6a4-579c-f6e4-81fd59f6ae3f/22UM1IM04831.rgb.jpg/600x600bb.jpg','https://music.apple.com/co/album/feliz-cumplea%C3%B1os-ferxxo-te-pirateamos-el-%C3%A1lbum/1645032132','2022-09-14'),
('am1495894612','album','Easy Money Baby','ar1210225867',1210225867,'Myke Towers',2020,'latin',1495894612,'https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/76/63/86/76638602-1e1a-5656-20de-442dfb6e2b6f/194491908096.jpg/600x600bb.jpg','https://music.apple.com/co/album/easy-money-baby/1495894612','2020-01-24'),
('am1761909009','album','Le Clique: Vida Rockstar (X)','ar1275242928',1275242928,'JHAYCO',2024,'latin',1761909009,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/37/78/fd/3778fd46-790c-5ab0-cc98-25f17843148c/23UM1IM55597.rgb.jpg/600x600bb.jpg','https://music.apple.com/co/album/le-clique-vida-rockstar-x/1761909009','2024-09-06'),
('am6818133439','album','FRIEDEN','ar42264594',42264594,'Sido',2026,'hiphop',6818133439,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/d3/e4/d9/d3e4d9c4-5a97-bf68-89e1-3e617a4b1d5e/26UM1IM27856.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/frieden/6818133439','2026-11-26'),
('am478521044','album','Die 30 besten Weihnachts- Und Winterlieder','ar397732566',397732566,'Simone Sommerland, Karsten Glück & Die Kita-Frösche',2011,null,478521044,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/ba/21/de/ba21de7d-ccc1-8feb-0591-6ba230506728/cover.jpg/600x600bb.jpg','https://music.apple.com/de/album/die-30-besten-weihnachts-und-winterlieder/478521044','2011-11-04'),
('am1536562316','album','Die 40 schönsten Weihnachtslieder für Kinder, Vol. 1','ar825559',825559,'Verschiedene Interpret:innen',2020,null,1536562316,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/32/d5/2b/32d52b75-40c7-ce7c-1b20-cadca95089ad/4032989306732_3000.jpg/600x600bb.jpg','https://music.apple.com/de/album/die-40-sch%C3%B6nsten-weihnachtslieder-f%C3%BCr-kinder-vol-1/1536562316','2020-10-30'),
('am1440797256','album','Winterkinder ...auf der Suche nach Weihnachten','ar289622519',289622519,'Rolf Zuckowski und seine Freunde',1987,null,1440797256,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/65/c3/d5/65c3d592-0a18-f3d8-3377-d5b43231a423/10UMGIM33127.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/winterkinder-auf-der-suche-nach-weihnachten/1440797256','1987-01-01'),
('am1652322947','album','In der Weihnachtsbäckerei','ar289622519',289622519,'Rolf Zuckowski und seine Freunde',2011,'folk',1652322947,'https://is1-ssl.mzstatic.com/image/thumb/Music112/v4/d7/43/74/d743742a-b545-da8c-b433-ec5d6242eb6c/12UMGIM46482.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/in-der-weihnachtsb%C3%A4ckerei/1652322947','2011-09-12'),
('am1439640317','album','Christmas Hits','ar80204262',80204262,'Verschiedene Interpret:innen',2019,null,1439640317,'https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/20/72/ad/2072ad2a-ca61-b326-374e-fd290159a984/886447389782.jpg/600x600bb.jpg','https://music.apple.com/de/album/christmas-hits/1439640317','2019-12-13'),
('am6817852976','album','DIKKE WEIHNACHTEN','ar1044990457',1044990457,'DIKKA',2026,null,6817852976,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/75/da/33/75da33c7-d27f-8929-ed6f-9f6bef9ed6c4/26UM1IM28052.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/dikke-weihnachten/6817852976','2026-11-13'),
('am6822034882','album','Christmas Calling','ar13432258',13432258,'Rea Garvey',2026,null,6822034882,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/b9/34/f1/b934f111-bd13-569e-2ce7-33ad612fb2bd/26UM1IM26189.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/christmas-calling/6822034882','2026-11-27'),
('am6832555088','album','BRUCE PAIN','ar1579561486',1579561486,'Pajel',2026,'hiphop',6832555088,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/21/36/ff/2136ff40-3248-ab9b-79c1-c13e9ae290ff/26UM1IM44636.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/bruce-pain/6832555088','2026-11-26'),
('am1440922105','album','Dezemberträume','ar289622519',289622519,'Rolf Zuckowski und seine Freunde',1993,'folk',1440922105,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/ea/48/41/ea4841f2-73fc-0a13-ecce-5ac334b4162e/06UMGIM31200.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/dezembertr%C3%A4ume/1440922105','1993-11-05'),
('am6813114279','album','Live in Mexico City','ar408932',408932,'Rammstein',2026,'rock',6813114279,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/8c/f8/13/8cf8138c-ec87-c486-9920-cf3ca5fd1592/26UM1IM19631.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/live-in-mexico-city/6813114279','2026-11-20'),
('am6824513570','album','WIR','ar120785706',120785706,'Helene Fischer',2026,null,6824513570,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/a2/06/cb/a206cbe6-dc24-51d8-cee1-595e1404e0c6/26UM1IM36082.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/wir/6824513570','2026-12-03'),
('am1214811782','album','Regen - Regengeräusche','ar254258781',254258781,'Torsten Abrolat & Regen Macher',2017,null,1214811782,'https://is1-ssl.mzstatic.com/image/thumb/Music111/v4/af/ef/a6/afefa65c-84fc-f316-6400-469aaa453cf1/4251234325193_1448.jpg/600x600bb.jpg','https://music.apple.com/de/album/regen-regenger%C3%A4usche/1214811782','2017-03-03'),
('am1441545546','album','Weihnachten','ar120785706',120785706,'Helene Fischer',2015,'rock',1441545546,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/9b/ef/0b/9bef0bb7-cc74-3344-062e-4d7d87a84bfb/18UMGIM75325.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/weihnachten/1441545546','2015-11-13'),
('am1772688935','album','Wincents Weisse Weihnachten','ar971154213',971154213,'Wincent Weiss',2024,'pop',1772688935,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/1d/81/23/1d812329-02c2-ef08-4303-e7300ef5b81b/24UMGIM93077.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/wincents-weisse-weihnachten/1772688935','2024-11-28'),
('am1772920082','album','Rock Christmas (The Very Best Of)','ar36270',36270,'Verschiedene Interpret:innen',2024,null,1772920082,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/dc/0b/3f/dc0b3fad-67e1-30f2-a415-607c920a50f1/24UMGIM90025.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/rock-christmas-the-very-best-of/1772920082','2024-10-25'),
('am6786168471','album','Berlin lebt 3','ar1177984235',1177984235,'Capital Bra & Samra',2027,'hiphop',6786168471,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/93/97/d3/9397d3a5-4d94-e495-585a-d788266cb4e2/26UMGIM80769.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/berlin-lebt-3/6786168471','2027-01-15'),
('am575836891','album','Die 30 besten Schlaflieder für Kinder','ar882054',882054,'Verschiedene Interpreten',2012,null,575836891,'https://is1-ssl.mzstatic.com/image/thumb/Music114/v4/29/f2/40/29f24064-00b3-cf9d-4fa7-146df2bf264f/cover.jpg/600x600bb.jpg','https://music.apple.com/de/album/die-30-besten-schlaflieder-f%C3%BCr-kinder/575836891','2012-11-05'),
('am6823663042','album','Weihnachten und Winter mit Rolf Zuckowski','ar13498146',13498146,'Rolf Zuckowski & Rolf Zuckowski und seine Freunde',2026,null,6823663042,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/5d/b3/0e/5db30e9e-61e4-d77f-e1f9-f1979a10064a/26UM1IM35405.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/weihnachten-und-winter-mit-rolf-zuckowski/6823663042','2026-10-30'),
('am6814519998','album','A Joyful Christmas','ar17316752',17316752,'Joy Denalane',2026,'pop',6814519998,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/7c/38/aa/7c38aa70-3ddb-af49-b613-b748540e417f/1200220170944.jpg/600x600bb.jpg','https://music.apple.com/de/album/a-joyful-christmas/6814519998','2026-11-20'),
('am6810761923','album','Human Grace','ar31187844',31187844,'Morten Harket',2026,'pop',6810761923,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/d9/0e/c7/d90ec7f9-c5a9-6009-00fc-85ae4e5bcfc4/1200214945619.jpg/600x600bb.jpg','https://music.apple.com/de/album/human-grace/6810761923','2026-11-27'),
('am6838821541','album','alles gut','ar1215385364',1215385364,'BHZ',2026,'hiphop',6838821541,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/16/3d/1a/163d1a54-deb1-b3e8-5270-022ddc938826/26UM1IM48753.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/alles-gut/6838821541','2026-11-27'),
('am585175421','album','Weihnachten in Familie (Jubiläums-Edition)','ar48987815',48987815,'Frank Schöbel, Aurora Lacasa, Odette & Dominique',1994,'pop',585175421,'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/a9/51/9f/a9519f0e-b9a9-1bff-2dff-2adfce1ac937/886443265257.jpg/600x600bb.jpg','https://music.apple.com/de/album/weihnachten-in-familie-jubil%C3%A4ums-edition/585175421','1994-10-10'),
('am6826164318','album','Comin'' Home for Christmas','ar465342017',465342017,'Dick Brave',2026,'rock',6826164318,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/dc/9a/a3/dc9aa33b-8ca0-5cc5-460b-1f14a23de5fa/cover.jpg/600x600bb.jpg','https://music.apple.com/de/album/comin-home-for-christmas/6826164318','2026-11-27'),
('am6769774642','album','Keine Angst','ar530800076',530800076,'Danger Dan',2026,'pop',6769774642,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/f8/c9/ac/f8c9acda-c9cc-7f3f-ac10-d7cab1a63ce3/8718521339647.jpg/600x600bb.jpg','https://music.apple.com/de/album/keine-angst/6769774642','2026-10-02'),
('am1750779653','album','Sanfte Schlafmusik für Kinder: Beruhigende Melodien für eine gute Nacht','ar1750778695',1750778695,'Schlaflieder für Kinder',2024,null,1750779653,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/cc/bb/b4/ccbbb4ae-f7fd-99a5-1428-662af2849c48/198595032251.jpg/600x600bb.jpg','https://music.apple.com/de/album/sanfte-schlafmusik-f%C3%BCr-kinder-beruhigende-melodien/1750779653','2024-07-15'),
('am1648314889','album','Not So Silent Night','ar5237267',5237267,'Sarah Connor',2022,'pop',1648314889,'https://is1-ssl.mzstatic.com/image/thumb/Music122/v4/08/06/17/080617ce-ea30-6ce0-cfdc-8cc167f67907/22UMGIM82233.rgb.jpg/600x600bb.jpg','https://music.apple.com/de/album/not-so-silent-night/1648314889','2022-11-18'),
('am1539183426','album','The Christmas Present (Deluxe)','ar17973',17973,'Robbie Williams',2020,'pop',1539183426,'https://is1-ssl.mzstatic.com/image/thumb/Music114/v4/d1/73/c9/d173c945-4b56-2e17-5da5-874b9a8c609c/886448887188.jpg/600x600bb.jpg','https://music.apple.com/de/album/the-christmas-present-deluxe/1539183426','2020-11-20'),
('am347010666','album','Merry Christmas Everyone','ar13478930',13478930,'Shakin'' Stevens',1991,'pop',347010666,'https://is1-ssl.mzstatic.com/image/thumb/Music/1a/fc/7f/mzi.znxgldzx.jpg/600x600bb.jpg','https://music.apple.com/de/album/merry-christmas-everyone/347010666','1991'),
('am521839586','album','Twenty Five','ar894337',894337,'George Michael',2006,'pop',521839586,'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/f9/4a/f6/f94af6b3-cdbc-1d81-ab8e-f39df8f77fec/884977918854.jpg/600x600bb.jpg','https://music.apple.com/de/album/twenty-five/521839586','2006'),
('am6810427954','album','BONN NUIT','ar1689012716',1689012716,'PaulK',2026,'hiphop',6810427954,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/7c/29/b4/7c29b45f-15fb-98aa-e625-813caaf837b7/196874737187.jpg/600x600bb.jpg','https://music.apple.com/de/album/bonn-nuit/6810427954','2026-11-27'),
('am6773420726','album','KAYIP PERSONA','ar1633245914',1633245914,'BLOK3',2026,'hiphop',6773420726,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a6/9b/d0/a69bd0ba-76af-bedd-9857-a6e2cb3087e0/cover.jpg/600x600bb.jpg','https://music.apple.com/de/album/kayip-persona/6773420726','2026-06-05'),
('am1801842323','album','From Zero (Deluxe Edition)','ar148662',148662,'LINKIN PARK',2024,'rock',1801842323,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/0e/5a/da/0e5ada8d-046b-2685-3a81-8160eaa54f5f/093624831402.jpg/600x600bb.jpg','https://music.apple.com/de/album/from-zero-deluxe-edition/1801842323','2024-11-15'),
('am1594161880','album','Weihnachts Klassiker','ar151566958',151566958,'Verschiedene Interpret:innen',2021,null,1594161880,'https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/52/8b/54/528b5446-2141-7c39-ecb3-a3c236e97662/5059460107069.jpg/600x600bb.jpg','https://music.apple.com/de/album/weihnachts-klassiker/1594161880','2021-11-12'),
('am1668484895','album','Meteora (20th Anniversary Edition)','ar148662',148662,'LINKIN PARK',2003,'rock',1668484895,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/fb/08/42/fb0842b6-da12-f856-2bc7-fe8029dc80c2/093624856634.jpg/600x600bb.jpg','https://music.apple.com/de/album/meteora-20th-anniversary-edition/1668484895','2003-03-25'),
('am1440640693','album','Under The Mistletoe (Deluxe Edition)','ar320569549',320569549,'Justin Bieber',2011,null,1440640693,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/71/b9/49/71b9493c-57d3-c2dc-0ef0-d38417d7e937/11UMGIM34123.rgb.jpg/600x600bb.jpg','https://music.apple.com/ca/album/under-the-mistletoe-deluxe-edition/1440640693','2011-11-01'),
('am1853104433','album','SO CLOSE TO WHAT??? (deluxe)','ar1446365464',1446365464,'Tate McRae',2025,'pop',1853104433,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/e9/4d/17/e94d17d9-5745-b1cb-00a2-107b7091a0b7/196873763132.jpg/600x600bb.jpg','https://music.apple.com/ca/album/so-close-to-what-deluxe/1853104433','2025-11-21'),
('am1528112358','album','folklore (deluxe version)','ar159260351',159260351,'Taylor Swift',2020,'indie',1528112358,'https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/b5/80/dc/b580dca0-349d-036b-e09b-bd849f6affd8/20UMGIM64216.rgb.jpg/600x600bb.jpg','https://music.apple.com/ca/album/folklore-deluxe-version/1528112358','2020-07-24'),
('am258611459','album','Once Upon a Christmas','ar535066',535066,'Dolly Parton & Kenny Rogers',1984,'country',258611459,'https://is1-ssl.mzstatic.com/image/thumb/Music69/v4/59/e5/6f/59e56f9c-645c-02c2-1020-1e96f5506d2b/dj.vwmzfxdz.jpg/600x600bb.jpg','https://music.apple.com/ca/album/once-upon-a-christmas/258611459','1984-10-29'),
('am1484130985','album','The Best Of Pentatonix Christmas','ar466047278',466047278,'Pentatonix',2019,'rock',1484130985,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/b8/46/7d/b8467deb-c828-1ce9-6573-2e1303608a26/886447949801.jpg/600x600bb.jpg','https://music.apple.com/ca/album/the-best-of-pentatonix-christmas/1484130985','2019-11-20'),
('am1451901307','album','Graduation','ar2715720',2715720,'Kanye West',2007,'hiphop',1451901307,'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/2f/db/2c/2fdb2c9d-171c-c6dc-57ee-4bae2b4bb11a/07UMGIM12671.rgb.jpg/600x600bb.jpg','https://music.apple.com/ca/album/graduation/1451901307','2007-09-11'),
('am267711269','album','Christmas with Boney M.','ar2357209',2357209,'Boney M.',2007,'rnb',267711269,'https://is1-ssl.mzstatic.com/image/thumb/Features124/v4/93/b7/af/93b7afdb-a6a2-4931-5358-1d239941cf47/dj.cugcxfpi.jpg/600x600bb.jpg','https://music.apple.com/ca/album/christmas-with-boney-m/267711269','2007-11-16'),
('am1818409982','album','Dangerous: The Double Album','ar829142092',829142092,'Morgan Wallen',2021,'country',1818409982,'https://is1-ssl.mzstatic.com/image/thumb/Music221/v4/54/3a/37/543a372b-ae7b-cca9-2a2b-16c5a6650d15/00602435458939_Cover.jpg/600x600bb.jpg','https://music.apple.com/ca/album/dangerous-the-double-album/1818409982','2021-01-08'),
('am1736994915','album','GUTS (spilled)','ar979458609',979458609,'Olivia Rodrigo',2023,'pop',1736994915,'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/5a/4c/6a/5a4c6aac-318a-b5a6-a481-15141d65fddc/24UMGIM30484.rgb.jpg/600x600bb.jpg','https://music.apple.com/ca/album/guts-spilled/1736994915','2023-09-08'),
('pc1200361736','show','The Daily',null,null,'The New York Times',null,'podcasts',1200361736,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/ab/64/66/ab6466a9-9a7d-e20e-7a3d-bc5be37d29ce/mza_15084852813176276273.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-daily/id1200361736',null),
('pc1322200189','show','Crime Junkie',null,null,'Audiochuck',null,'podcasts',1322200189,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts126/v4/8c/35/04/8c350430-2fbf-98d0-0a25-00b76550ffeb/mza_13445204151221888086.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/crime-junkie/id1322200189',null),
('pc1222114325','show','Up First from NPR',null,null,'NPR',null,'podcasts',1222114325,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/0e/35/25/0e352569-e694-81d9-ea55-5f935981c15a/mza_1788275989855583986.png/600x600bb.jpg','https://podcasts.apple.com/us/podcast/up-first-from-npr/id1222114325',null),
('pc360084272','show','The Joe Rogan Experience',null,null,'Joe Rogan',null,'podcasts',360084272,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/d8/97/bf/d897bfdd-73ea-6a4e-5c3e-02ab30707f2b/mza_8607972238001778397.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-joe-rogan-experience/id360084272',null),
('pc1089022756','show','Pardon My Take',null,null,'Barstool Sports',null,'podcasts',1089022756,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/35/74/6a/35746a0c-7687-7dde-ff04-338d93e78303/mza_10377078556009223546.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/pardon-my-take/id1089022756',null),
('pc1379959217','show','Morbid',null,null,'Ash Kelley & Alaina Urquhart',null,'podcasts',1379959217,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/78/e9/0e/78e90ee0-567d-1ad8-17a0-17d7c988c4bd/mza_8425901783365617933.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/morbid/id1379959217',null),
('pc1464919521','show','Dateline NBC',null,null,'NBC News',null,'podcasts',1464919521,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts115/v4/8c/00/7a/8c007a42-e550-0214-d4cb-b59cd7edf194/mza_5305664083935674472.jpeg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/dateline-nbc/id1464919521',null),
('pc1043699613','show','The Bill Simmons Podcast',null,null,'The Ringer',null,'podcasts',1043699613,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/cc/80/7a/cc807ada-eefc-d962-fb19-514a729249ce/mza_4622982796810028676.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-bill-simmons-podcast/id1043699613',null),
('pc201671138','show','This American Life',null,null,'This American Life',null,'podcasts',201671138,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/fa/16/7d/fa167dfc-d04d-5676-fc83-ea4c2bc00e23/mza_16461113657293104053.png/600x600bb.jpg','https://podcasts.apple.com/us/podcast/this-american-life/id201671138',null),
('pc965818306','show','48 Hours',null,null,'48 Hours',null,'podcasts',965818306,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/c8/4f/8f/c84f8fa2-074d-6023-7f31-9c781b80dedc/mza_7616553513239265555.jpeg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/48-hours/id965818306',null),
('pc987967575','show','20/20',null,null,'ABC News',null,'podcasts',987967575,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/81/6c/5d/816c5d57-7c3f-3df9-1557-08e17469dfe4/mza_1433648970787567135.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/20-20/id987967575',null),
('pc1537788786','show','The Rest Is History',null,null,'Goalhanger',null,'podcasts',1537788786,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/12/e4/4e/12e44e6e-f250-0621-75c4-668fda6c48a3/mza_9347628783012573828.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-rest-is-history/id1537788786',null),
('pc1521578868','show','SmartLess',null,null,'Jason Bateman, Sean Hayes, Will Arnett',null,'podcasts',1521578868,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/b1/93/5f/b1935f9f-35be-9144-e813-626bd8dabfb4/mza_4132654708551836825.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/smartless/id1521578868',null),
('pc1345682353','show','Armchair Expert with Dax Shepard',null,null,'Armchair Umbrella',null,'podcasts',1345682353,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/f0/13/8f/f0138f4b-8bc3-0a64-2c11-ef566840f60f/mza_3062409012210474882.jpeg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/armchair-expert-with-dax-shepard/id1345682353',null),
('pc1192761536','show','Pod Save America',null,null,'Pod Save America',null,'podcasts',1192761536,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/44/dc/61/44dc6141-25e9-5bb3-e19e-a2337233d19e/mza_5506771870755587769.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/pod-save-america/id1192761536',null),
('pc1539568321','show','The Bible in a Year (with Fr. Mike Schmitz)',null,null,'Ascension',null,'podcasts',1539568321,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts116/v4/ca/87/e0/ca87e07d-9d97-a433-1dc9-55dcfbd54f17/mza_9875864189557480350.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-bible-in-a-year-with-fr-mike-schmitz/id1539568321',null),
('pc1074507850','show','My Favorite Murder with Karen Kilgariff and Georgia Hardstark',null,null,'Exactly Right and iHeartPodcasts',null,'podcasts',1074507850,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/1b/80/b1/1b80b146-8608-f76f-97e7-7a2317549c35/mza_14115126871478479568.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/my-favorite-murder-with-karen-kilgariff-and/id1074507850',null),
('pc1492492083','show','The Shawn Ryan Show',null,null,'Shawn Ryan',null,'podcasts',1492492083,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts112/v4/d0/b3/2d/d0b32d7f-ab2d-5791-83b0-854f698a9184/mza_13561258173056659752.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-shawn-ryan-show/id1492492083',null),
('pc1608813794','show','MrBallen Podcast: Strange, Dark & Mysterious Stories',null,null,'Ballen Studios',null,'podcasts',1608813794,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/a5/9c/8a/a59c8a0a-0cb2-9862-e0d6-7b5ee4e9e157/mza_12554888833857337425.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/mrballen-podcast-strange-dark-mysterious-stories/id1608813794',null),
('pc278981407','show','Stuff You Should Know',null,null,'iHeartPodcasts',null,'podcasts',278981407,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/aa/82/91/aa82912f-23ee-6f6a-583c-a4e993164d0e/mza_12111158076643383507.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/stuff-you-should-know/id278981407',null),
('pc121493675','show','NPR News Now',null,null,'NPR',null,'podcasts',121493675,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/27/a0/ab/27a0abb7-817f-d80c-4fed-6fd04d424333/mza_16804553558295235422.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/npr-news-now/id121493675',null),
('pc1519456164','show','Serialously with Annie Elise',null,null,'Annie Elise',null,'podcasts',1519456164,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/f1/d8/a0/f1d8a014-b61b-35be-f589-d4e22569365d/mza_16834012970608786189.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/serialously-with-annie-elise/id1519456164',null),
('pc1646101002','show','The Mel Robbins Podcast',null,null,'Mel Robbins',null,'podcasts',1646101002,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/ab/66/a5/ab66a5f5-b52b-c70a-227b-0721bd9dc660/mza_13546984924981879479.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-mel-robbins-podcast/id1646101002',null),
('pc1510240831','show','The MeidasTouch Podcast',null,null,'MeidasTouch Network',null,'podcasts',1510240831,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts122/v4/73/32/80/733280d2-330a-2f24-c600-bc1088f9f899/mza_17833502176263457882.jpeg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-meidastouch-podcast/id1510240831',null),
('pc1536352412','show','Giggly Squad',null,null,'Hannah Berner & Paige DeSorbo',null,'podcasts',1536352412,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/e8/09/a6/e809a65d-03c3-82ce-383b-5586f49acc5b/mza_10887220202918113929.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/giggly-squad/id1536352412',null),
('pc77001367','show','The Ramsey Show',null,null,'Ramsey Network',null,'podcasts',77001367,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/52/5a/58/525a5881-56d7-af3a-b134-5917b08d6d0f/mza_1355546972903263890.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-ramsey-show/id77001367',null),
('pc1438054347','show','Conan O’Brien Needs A Friend',null,null,'Team Coco & Earwolf',null,'podcasts',1438054347,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/c6/02/8a/c6028ab7-bffd-db83-53e4-34a4ea9bef21/mza_16944101310108746053.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/conan-obrien-needs-a-friend/id1438054347',null),
('pc1145089790','show','Snapped: Women Who Murder',null,null,'Oxygen',null,'podcasts',1145089790,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts125/v4/d4/ef/ff/d4efff91-8a69-ba8a-b5a8-634c029af6ff/mza_14265882527940743554.jpeg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/snapped-women-who-murder/id1145089790',null),
('pc1795483480','show','Good Hang with Amy Poehler',null,null,'The Ringer',null,'podcasts',1795483480,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/2b/94/bb/2b94bb6e-44f1-9d57-7748-b7456072806d/mza_1064202164981856225.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/good-hang-with-amy-poehler/id1795483480',null),
('pc1615637724','show','Betrayal Season 6',null,null,'iHeartPodcasts | Glass Podcasts',null,'podcasts',1615637724,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/45/c0/ce/45c0cec7-f08f-a48c-505f-0796c7f75401/mza_6343213902657514244.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/betrayal-season-6/id1615637724',null),
('pc1368081567','show','The Toast',null,null,'Dear Media',null,'podcasts',1368081567,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/4e/3d/5e/4e3d5eb1-5b47-8723-f3c0-8ecf7e25d198/mza_14233415616171199300.jpeg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-toast/id1368081567',null),
('pc1291423644','show','The Diary Of A CEO with Steven Bartlett',null,null,'DOAC',null,'podcasts',1291423644,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/69/af/0d/69af0ddd-1e0f-7ae3-c84b-88f18e31ad0c/mza_14445920128472365296.png/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-diary-of-a-ceo-with-steven-bartlett/id1291423644',null),
('pc1761444284','show','IHIP News',null,null,'Jennifer Welch & Angie Sullivan',null,'podcasts',1761444284,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/d2/03/97/d20397e5-d81c-5c77-af62-d28b4788d5d8/mza_17145417274727436068.jpeg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/ihip-news/id1761444284',null),
('pc790487079','show','Sword and Scale',null,null,'Sword and Scale',null,'podcasts',790487079,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/74/c8/f5/74c8f527-4c7a-5d27-f35e-046689927206/mza_7811618468750544222.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/sword-and-scale/id790487079',null),
('pc1532976305','show','The Megyn Kelly Show',null,null,'SiriusXM',null,'podcasts',1532976305,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/3e/9f/c1/3e9fc13c-8030-b57e-f29e-0f14dc8db10d/mza_602213930944272333.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-megyn-kelly-show/id1532976305',null),
('pc934820588','show','The Dan Le Batard Show',null,null,'Dan Le Batard',null,'podcasts',934820588,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/57/d7/d9/57d7d9e0-cf27-7928-0650-578623e80c29/mza_14930160221470262963.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-dan-le-batard-show/id934820588',null),
('pc121493804','show','Wait Wait... Don''t Tell Me!',null,null,'NPR',null,'podcasts',121493804,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/e9/94/fe/e994fed6-50a1-6519-9b84-b0beaa205242/mza_2290751556169099993.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/wait-wait-dont-tell-me/id121493804',null),
('pc1535809341','show','The Joe Budden Podcast',null,null,'The Joe Budden Network',null,'podcasts',1535809341,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts113/v4/f2/21/fa/f221fabd-017f-5125-633b-f1fe4f39802a/mza_182995249085044287.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-joe-budden-podcast/id1535809341',null),
('pc1496265971','show','Bad Friends',null,null,'7EQUIS & Wave',null,'podcasts',1496265971,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/73/6d/d9/736dd994-139f-1118-85f2-a52003b41d69/mza_4097342999433758946.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/bad-friends/id1496265971',null),
('pc1135137367','show','The Tim Dillon Show',null,null,'The Tim Dillon Show',null,'podcasts',1135137367,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/b2/64/34/b264343a-cd58-e5d0-a77d-9d802d4e156a/mza_8004434530174910890.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-tim-dillon-show/id1135137367',null),
('pc1669321198','show','Live Free with Josh Howerton',null,null,'Lakepointe Church',null,'podcasts',1669321198,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/03/c8/84/03c8844c-bbd6-2c29-5045-25eac434eaef/mza_16269028133219747046.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/live-free-with-josh-howerton/id1669321198',null),
('pc1576594336','show','Morning Wire',null,null,'The Daily Wire',null,'podcasts',1576594336,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/c1/d1/84/c1d184f0-ee90-a43c-f5f7-88f21e8eeccf/mza_14163782799458392314.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/morning-wire/id1576594336',null),
('pc1190981360','show','This Past Weekend w/ Theo Von',null,null,'Theo Von',null,'podcasts',1190981360,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/9c/f6/5a/9cf65abb-f8db-fb7b-984f-b4276a1e8c85/mza_2107148709996282347.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/this-past-weekend-w-theo-von/id1190981360',null),
('pc1794450472','show','Bulwark Takes',null,null,'The Bulwark',null,'podcasts',1794450472,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/3c/45/d3/3c45d370-be2e-2324-9c77-ffab1b7d6a8c/mza_5731835704910824301.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/bulwark-takes/id1794450472',null),
('pc1440833267','show','The Bible Recap',null,null,'Tara-Leigh Cobble',null,'podcasts',1440833267,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts116/v4/a9/39/6e/a9396eee-5799-ca86-3338-c425ac92d5f8/mza_4094078393490984677.png/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-bible-recap/id1440833267',null),
('pc998568017','show','Casefile True Crime',null,null,'Casefile Presents',null,'podcasts',998568017,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/32/81/a3/3281a345-6fa5-1d0d-b0bc-f02b0850a0ae/mza_17562537467118278179.jpeg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/casefile-true-crime/id998568017',null),
('pc1758855019','show','The Headlines',null,null,'The New York Times',null,'podcasts',1758855019,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/fc/8a/52/fc8a527d-8979-adf2-977b-06304a816969/mza_684749869280596722.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/the-headlines/id1758855019',null),
('pc1545953110','show','Huberman Lab',null,null,'Scicomm Media',null,'podcasts',1545953110,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/9a/d3/19/9ad31912-0b5a-a16e-2d7c-9fd074698b9c/mza_8994222203629500925.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/huberman-lab/id1545953110',null),
('pc1028908750','show','Hidden Brain',null,null,'Hidden Brain, Shankar Vedantam',null,'podcasts',1028908750,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/e2/18/b8/e218b838-b790-3a33-441f-c3772d9abbbf/mza_6896085647855199484.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/hidden-brain/id1028908750',null),
('pc437299706','show','Last Podcast On The Left',null,null,'The Last Podcast Network',null,'podcasts',437299706,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/25/c9/7f/25c97f36-41e7-38a9-7e95-4f87997024f4/mza_430481307357513215.jpg/600x600bb.jpg','https://podcasts.apple.com/us/podcast/last-podcast-on-the-left/id437299706',null),
('pc1640878689','show','The News Agents',null,null,'Global',null,'podcasts',1640878689,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/15/c9/9a/15c99a23-093f-ec33-11c7-1d0868ba0d2f/mza_11260062413365049894.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-news-agents/id1640878689',null),
('pc1838594107','show','The Romesh Ranganathan Show',null,null,'Ranga Bee',null,'podcasts',1838594107,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/cf/34/af/cf34afc1-3b2b-bbdd-3192-4c03b01cc6dc/mza_15559108033933444873.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-romesh-ranganathan-show/id1838594107',null),
('pc1611374685','show','The Rest Is Politics',null,null,'Goalhanger',null,'podcasts',1611374685,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/d0/a7/d6/d0a7d6a3-e1d3-52ba-60fd-d788ceb7d559/mza_17193364103373697567.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-rest-is-politics/id1611374685',null),
('pc1510251497','show','Parenting Hell with Rob Beckett and Josh Widdicombe',null,null,'Keep It Light Media / Spotify Studios',null,'podcasts',1510251497,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/60/76/56/6076560a-85b4-b7bd-1f45-c5e90ef1a841/mza_12185581846085221031.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/parenting-hell-with-rob-beckett-and-josh-widdicombe/id1510251497',null),
('pc840986946','show','No Such Thing As A Fish',null,null,'No Such Thing As A Fish',null,'podcasts',840986946,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/6f/9b/4c/6f9b4c39-3c1a-d7c7-9264-b0ed14579e08/mza_7947053701740283670.png/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/no-such-thing-as-a-fish/id840986946',null),
('pc1701022490','show','The Rest Is Football',null,null,'Goalhanger',null,'podcasts',1701022490,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/a6/35/aa/a635aa3c-4660-a910-81e5-48e07145cf76/mza_5775495299079354227.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-rest-is-football/id1701022490',null),
('pc1665265193','show','The Rest Is Politics: Leading',null,null,'Goalhanger',null,'podcasts',1665265193,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/72/6d/f7/726df7e6-c256-1718-9473-13417e9c05c0/mza_11940907649896003028.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-rest-is-politics-leading/id1665265193',null),
('pc1197440162','show','Rugby Union Weekly',null,null,'BBC Radio 5 Live',null,'podcasts',1197440162,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/44/7a/1a/447a1abe-9a87-14e5-4957-ccee3bc7cc69/mza_16775180736331211078.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/rugby-union-weekly/id1197440162',null),
('pc1250599915','show','RedHanded',null,null,'RedHanded',null,'podcasts',1250599915,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/37/38/73/373873c6-ff52-d2de-945c-3a1aab729c6d/mza_18348784528713052513.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/redhanded/id1250599915',null),
('pc1718287198','show','The Rest Is Entertainment',null,null,'Goalhanger',null,'podcasts',1718287198,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/bc/26/ff/bc26ff82-e67c-cb0a-203b-654a9c72d19d/mza_3952332343334175509.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-rest-is-entertainment/id1718287198',null),
('pc1496019465','show','LuAnna: The Podcast',null,null,'Global',null,'podcasts',1496019465,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/6b/5e/d4/6b5ed42e-333d-3631-aae7-2df9d71669b6/mza_12211986478951138816.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/luanna-the-podcast/id1496019465',null),
('pc1234185718','show','Newscast',null,null,'BBC News',null,'podcasts',1234185718,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/69/3d/77/693d775a-d8d8-d735-a66f-072b8ae54106/mza_14077127562991224684.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/newscast/id1234185718',null),
('pc1451489585','show','Sh**ged Married Annoyed',null,null,'Chris & Rosie Ramsey',null,'podcasts',1451489585,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/be/b7/5c/beb75c86-9128-5709-5541-80b6c3cc6ed9/mza_18366239786920109178.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/sh-ged-married-annoyed/id1451489585',null),
('pc1442950743','show','Off Menu with Ed Gamble and James Acaster',null,null,'Plosive',null,'podcasts',1442950743,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts116/v4/c4/dc/de/c4dcdec7-fbea-749e-7a03-bbe27db17137/mza_4311127974403693339.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/off-menu-with-ed-gamble-and-james-acaster/id1442950743',null),
('pc1790458615','show','Fin vs History',null,null,'Fin Taylor & Horatio Gould',null,'podcasts',1790458615,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/40/f8/0c/40f80c7c-1f0a-f19f-8540-55ec044fcda4/mza_1056870818338259022.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/fin-vs-history/id1790458615',null),
('pc1780384916','show','The Rest Is Classified',null,null,'Goalhanger',null,'podcasts',1780384916,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/f4/09/a7/f409a749-1c83-ddb6-26ca-3edb6deee0f9/mza_6566356699697291626.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-rest-is-classified/id1780384916',null),
('pc1560176558','show','My Therapist Ghosted Me',null,null,'Global',null,'podcasts',1560176558,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/0a/1e/bf/0a1ebffd-4c87-09f6-0bf5-d76b0753348e/mza_16449583591087722250.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/my-therapist-ghosted-me/id1560176558',null),
('pc1725833532','show','The Louis Theroux Podcast',null,null,'Spotify Studios',null,'podcasts',1725833532,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts122/v4/1e/20/d1/1e20d177-1e41-10cf-1e2d-3b895ad3df8e/mza_10878364100163359946.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-louis-theroux-podcast/id1725833532',null),
('pc188674007','show','Football Weekly',null,null,'The Guardian',null,'podcasts',188674007,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/13/3b/31/133b319e-f63e-e834-14c0-365b5b5b164f/mza_1139718417983416843.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/football-weekly/id188674007',null),
('pc1440133626','show','Today in Focus',null,null,'The Guardian',null,'podcasts',1440133626,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts126/v4/f1/13/71/f113715f-56e4-f542-a08c-b5890c0841bc/mza_18228009703397905678.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/today-in-focus/id1440133626',null),
('pc1743030473','show','The Rest Is Politics: US',null,null,'Goalhanger',null,'podcasts',1743030473,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/9d/85/db/9d85db44-9306-6f5b-38b1-04a0c58a1b6c/mza_7487309417513137934.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-rest-is-politics-us/id1743030473',null),
('pc1540826523','show','Wolf & Owl with Romesh Ranganathan and Tom Davis',null,null,'Ranga Bee & Platform Media',null,'podcasts',1540826523,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/d6/61/05/d66105ec-27da-f023-684b-585c462bf938/mza_13555541829995193084.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/wolf-owl-with-romesh-ranganathan-and-tom-davis/id1540826523',null),
('pc582614834','show','The Gary Neville Podcast',null,null,'Sky Sports',null,'podcasts',582614834,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/2a/90/b1/2a90b1d9-ebeb-1682-f83a-8afdd0504414/mza_7965769006707497755.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-gary-neville-podcast/id582614834',null),
('pc1853007888','show','The Rest Is Science',null,null,'Goalhanger',null,'podcasts',1853007888,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/b5/7d/0c/b57d0c08-17e6-0ec9-484a-491f759d48b7/mza_3391787018699283273.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-rest-is-science/id1853007888',null),
('pc1267958765','show','The Totally Football Show with James Richardson',null,null,'The Athletic',null,'podcasts',1267958765,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/1e/0e/e4/1e0ee4fc-fb75-1591-e0e1-13ee2d0c2565/mza_5247925660383712595.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-totally-football-show-with-james-richardson/id1267958765',null),
('pc1465290044','show','Elis James and John Robins',null,null,'Significant Productions',null,'podcasts',1465290044,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/9e/74/87/9e748733-bf14-47ef-9000-aa64fa709a3e/mza_9331812427600364864.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/elis-james-and-john-robins/id1465290044',null),
('pc1704806594','show','Rosebud with Gyles Brandreth',null,null,'Gyles Brandreth / Plain Jaine Media',null,'podcasts',1704806594,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts112/v4/ce/1d/c6/ce1dc6d1-1323-d07d-3a56-f1e6c259a845/mza_7854963181346373100.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/rosebud-with-gyles-brandreth/id1704806594',null),
('pc265970428','show','The Archers',null,null,'BBC Radio 4',null,'podcasts',265970428,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/6a/2a/8f/6a2a8f84-6162-96ab-179b-96da48335ca2/mza_1826618043707488600.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-archers/id265970428',null),
('pc1765126946','show','We Need To Talk with Paul C. Brunson',null,null,'WNTT',null,'podcasts',1765126946,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/6f/59/ae/6f59ae2a-afec-dfa0-38c1-2b88a48c1a1a/mza_16605880432833834071.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/we-need-to-talk-with-paul-c-brunson/id1765126946',null),
('pc1040481893','show','THE ADAM BUXTON PODCAST',null,null,'ADAM BUXTON',null,'podcasts',1040481893,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/f8/1f/be/f81fbe23-978c-2286-1845-41922cd2fd47/mza_1975226391249932221.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-adam-buxton-podcast/id1040481893',null),
('pc1639561921','show','Empire: World History',null,null,'Goalhanger',null,'podcasts',1639561921,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/4e/14/2a/4e142a60-af0d-3f39-8cd3-5bf1ae485c77/mza_2027185649371574312.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/empire-world-history/id1639561921',null),
('pc342735925','show','Desert Island Discs',null,null,'BBC Radio 4',null,'podcasts',342735925,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/ea/9d/1e/ea9d1ea0-3fb7-eccb-a679-3e3bcbc4c7b3/mza_7452413238920854236.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/desert-island-discs/id342735925',null),
('pc1579040306','show','Short History Of...',null,null,'NOISER',null,'podcasts',1579040306,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts112/v4/57/9e/e8/579ee81e-be15-4b29-1d13-26abd9296e88/mza_9274260941010613844.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/short-history-of/id1579040306',null),
('pc1651140064','show','Staying Relevant',null,null,'Staying Relevant Productions',null,'podcasts',1651140064,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/c4/54/85/c4548569-cc84-7b5b-ea42-286a669719a8/mza_4172108790335932728.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/staying-relevant/id1651140064',null),
('pc1042631089','show','Dan Snow''s History Hit',null,null,'History Hit',null,'podcasts',1042631089,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/0c/d7/01/0cd701da-de4f-9a76-b8bc-eaf886cacb51/mza_5440014230451480464.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/dan-snows-history-hit/id1042631089',null),
('pc1706536336','show','Political Currency',null,null,'Persephonica',null,'podcasts',1706536336,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/93/14/f0/9314f072-744e-2974-6410-b777eaeaac4a/mza_8301395751693881753.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/political-currency/id1706536336',null),
('pc1457552694','show','WW2 Pod: We Have Ways of Making You Talk',null,null,'Goalhanger',null,'podcasts',1457552694,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/d2/a0/24/d2a024f2-d360-ad52-275b-51f03688860f/mza_4208230494186931393.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/ww2-pod-we-have-ways-of-making-you-talk/id1457552694',null),
('pc1438449989','show','FT News Briefing',null,null,'Financial Times',null,'podcasts',1438449989,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/60/fd/0c/60fd0c79-808e-cc79-e121-27527becbdc6/mza_1413179331890984538.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/ft-news-briefing/id1438449989',null),
('pc1357127065','show','Help I Sexted My Boss',null,null,'Audio Always',null,'podcasts',1357127065,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/33/51/a0/3351a035-aa38-a483-6324-3eb3efe72355/mza_7037053055252179817.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/help-i-sexted-my-boss/id1357127065',null),
('pc1626354833','show','Dish',null,null,'Cold Glass Productions',null,'podcasts',1626354833,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/61/84/88/6184889e-826a-dcaf-0e9d-76e6c6d05f9f/mza_2601383526890745965.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/dish/id1626354833',null),
('pc135067274','show','Global News Podcast',null,null,'BBC World Service',null,'podcasts',135067274,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/f1/4f/d1/f14fd1cf-7b5c-0bb7-683d-325c83bb089e/mza_17540730169954302156.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/global-news-podcast/id135067274',null),
('pc1501716010','show','The Story',null,null,'The Times',null,'podcasts',1501716010,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/cd/a8/a9/cda8a9ab-3880-fe2f-00bf-aa366b073e79/mza_2126528412175777456.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/the-story/id1501716010',null),
('pc1773104705','show','Begin Again with Davina McCall',null,null,'Begin Again',null,'podcasts',1773104705,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/1a/25/f3/1a25f39f-a4c3-7a03-f256-d0c86663f203/mza_16084548294158924584.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/begin-again-with-davina-mccall/id1773104705',null),
('pc1648663774','show','Off Air with Jane & Fi',null,null,'The Times',null,'podcasts',1648663774,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/8b/46/c5/8b46c572-7ac6-5765-a68d-44f527db2294/mza_5546825376674359615.jpeg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/off-air-with-jane-fi/id1648663774',null),
('pc1765600990','show','What Did You Do Yesterday? with Max Rushden & David O''Doherty',null,null,'Keep It Light Media',null,'podcasts',1765600990,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/c3/d6/77/c3d67730-90d6-fde6-0fd0-07ec2c14ae10/mza_11857501999836974976.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/what-did-you-do-yesterday-with-max-rushden-david-odoherty/id1765600990',null),
('pc1821737353','show','Wanging On with Graham Norton and Maria McErlane',null,null,'Platform Media',null,'podcasts',1821737353,'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/ae/7b/1e/ae7b1e8f-00aa-c36b-6ec0-d6c8c0d7876a/mza_11431609987091646857.jpg/600x600bb.jpg','https://podcasts.apple.com/gb/podcast/wanging-on-with-graham-norton-and-maria-mcerlane/id1821737353',null)
) v(id, type, title, artist_id, artist_aid, artist_name, year, genre, aid, art, url, rd)
where not exists (select 1 from public.catalog_items x where x.apple_id = v.aid::bigint and x.id <> v.id)
on conflict (id) do update set artwork_url = coalesce(public.catalog_items.artwork_url, excluded.artwork_url), apple_url = coalesce(public.catalog_items.apple_url, excluded.apple_url);

insert into public.wiki_pages (key,body,rev) values
('g:hiphop','Hip-hop grew out of block parties in the Bronx in the 1970s, built on DJs looping breaks and MCs rhyming over them. It is now the most-streamed genre in the United States and has local scenes on every continent.

Useful starting points on Melo: concept albums, regional sounds, and the producer-rapper duos that defined eras.',1),
('g:rnb','Rhythm and blues runs from 1940s jump blues through soul and funk to the alternative R&B of the 2010s. Modern R&B leans on mood, vocal texture and production as much as on the song.',1),
('g:pop','Pop is the music built to be heard by the most people at once. On Melo it also covers the club, hyperpop and art-pop records that pull the mainstream somewhere new.',1),
('g:afro','Two related sounds. Afrobeat (singular) is the 1970s fusion of highlife, jazz and funk led by Fela Kuti in Lagos, usually long, horn-heavy and political. Afrobeats (plural) is the broader West African pop that rose in the 2000s and 2010s and now fills stadiums worldwide.

Post which one you mean. People here care.',1),
('g:latin','Reggaetón, Latin trap, salsa, cumbia, bachata and Latin pop. Puerto Rico, Colombia and Mexico lead the streaming numbers, but the scene is wider than any one country.',1),
('g:rock','Guitar music in all its forms, plus the alternative records that walked away from guitars and kept the attitude.',1),
('g:electronic','House, techno, French touch, ambient and everything made mostly with machines. Club history and bedroom producers both belong here.',1),
('g:citypop','Polished Japanese pop from the late 1970s and 1980s, shaped by AOR, funk and jazz fusion and the optimism of the bubble economy. Online it found a second, global audience decades later.',1),
('g:brazil','Samba, bossa nova, Tropicália, MPB and baile funk. A country with more genres than most continents.',1),
('g:mbalax','Senegalese popular music built on sabar drumming and Wolof singing, made internationally famous by Youssou N''Dour and Super Étoile de Dakar.',1),
('g:indie','Records made outside the major-label system or in its spirit. On Melo this includes indie rock, bedroom pop and the Seoul, Tokyo and Lagos indie scenes.',1),
('g:jazz','Jazz and the music around it: spiritual jazz, fusion, ghazal-inflected records and anything where improvisation leads.',1),
('g:kpop','Popular music from South Korea, built around trained idol groups, sharp choreography and fandoms that organize across borders. BTS and BLACKPINK took it to stadiums worldwide in the late 2010s, and a new generation of groups keeps it on charts everywhere.',1),
('g:jpop','Japanese popular music, from idol groups and anime theme songs to bands and bedroom producers. City pop, its glossy 1980s cousin, has its own room on Melo.',1),
('g:country','Country grew out of the folk, blues and gospel of the rural American South, with Nashville as its industry home. In the 2020s country records regularly top the overall charts, and the line between country, rock and pop keeps moving.',1),
('g:reggae','Jamaican music from ska and rocksteady through roots reggae, dub and dancehall. It shaped hip-hop, sound-system culture and much of modern pop, and Kingston remains one of the most influential music cities on earth.',1),
('g:blues','Born in the African American communities of the Deep South, the blues gave rock, R&B, jazz and soul their vocabulary. Delta, Chicago, Texas and the modern revival each have their own sound.',1),
('g:folk','Songs built around a voice, a guitar or piano, and words that matter. From the folk revival to bedroom confessionals, this is where lyrics get the closest listen.',1),
('g:gospel','Sacred music from the Black church tradition to contemporary Christian and worship, plus the choirs and soloists whose sound runs through soul, R&B and pop.',1),
('g:classical','Western art music from the medieval era to living composers: symphonies, opera, chamber music and solo works. On Melo the conversation is about recordings as much as pieces: which conductor, which pianist, which decade.',1),
('g:indian','Film music from Hindi, Tamil, Telugu and other Indian cinemas, plus Punjabi pop and independent artists. Bollywood soundtracks are among the most-streamed records in the world, and playback singers can be as famous as the stars on screen.',1),
('g:soundtrack','Music written for film, television, games and the stage, including original cast recordings. Some of the most-played records of any year come from here.',1),
('g:podcasts','Shows about music: interviews, song breakdowns, history and arguments. Episodes on Melo get timestamped comments, so you can talk about the exact minute.',1),
('r:kendrick','Rapper and songwriter from Compton, California. Known for dense, character-driven albums including good kid, m.A.A.d city (2012) and To Pimp a Butterfly (2015). DAMN. (2017) won the 2018 Pulitzer Prize for Music, a first for a non-classical, non-jazz work.',1),
('r:charli','English singer and songwriter whose work moves between mainstream pop and club and hyperpop production. BRAT (2024) became one of the most talked-about records of that year.',1),
('r:frank','Singer and songwriter raised in New Orleans. channel ORANGE (2012) and Blonde (2016) made him one of the most influential R&B artists of his generation, and his long gaps between releases are a topic of their own.',1),
('r:madvillain','The duo of rapper MF DOOM and producer Madlib. Their one album, Madvillainy (2004), is a touchstone for abstract hip-hop: short songs, dusty samples and endlessly quotable verses.',1),
('r:fela','Nigerian bandleader, multi-instrumentalist and activist who pioneered Afrobeat with his bands Africa 70 and later Egypt 80. His songs were long, hypnotic and openly critical of military rule, and he was repeatedly targeted by the Nigerian state.',1),
('r:badbunny','Puerto Rican rapper and singer who became one of the most-streamed artists in the world while recording almost entirely in Spanish. His records mix reggaetón and Latin trap with rock, dembow and traditional Puerto Rican styles.',1),
('r:radiohead','Band from Abingdon, Oxfordshire. After the guitar records The Bends (1995) and OK Computer (1997) they turned toward electronic textures with Kid A (2000) and kept experimenting with release formats, including the pay-what-you-want In Rainbows (2007).',1),
('r:mariya','Japanese singer-songwriter. Her 1984 song "Plastic Love," from the album Variety, became an online phenomenon in the late 2010s and helped carry city pop to a global audience.',1),
('r:sza','Singer and songwriter from New Jersey. Ctrl (2017) and SOS (2022) made her a defining voice in modern R&B, known for diaristic, conversational lyrics.',1),
('r:tems','Nigerian singer, songwriter and producer from Lagos. A run of standout features and singles made her a global name before her debut album, Born in the Wild (2024).',1),
('r:rosalia','Spanish singer from near Barcelona who trained in flamenco. El Mal Querer (2018) reworked flamenco through modern production; MOTOMAMI (2022) pulled in reggaetón, noise and minimal club sounds.',1),
('r:burna','Nigerian singer and songwriter from Port Harcourt who calls his sound Afro-fusion, mixing Afrobeats with dancehall, reggae and R&B. Twice as Tall (2020) won the Grammy for Best Global Music Album.',1),
('r:youssou','Senegalese singer, composer and bandleader, the best-known voice of mbalax. With Super Étoile de Dakar he took Senegalese music to international audiences from the 1980s onward.',1),
('r:hyukoh','Indie rock band from Seoul, fronted by Oh Hyuk. Their loose, guitar-led songs found an audience well beyond the Korean indie scene.',1),
('r:beyonce','Singer, songwriter and performer from Houston. Her visual album Lemonade (2016) and the Renaissance (2022) and Cowboy Carter (2024) projects each reframed a genre and its history.',1),
('r:fleetwood','British-American band formed in London in 1967, first as a blues group. The lineup with Lindsey Buckingham and Stevie Nicks made Rumours (1977), one of the best-selling albums ever recorded.',1),
('r:daftpunk','French electronic duo of Thomas Bangalter and Guy-Manuel de Homem-Christo, central to the French house sound. Known for their robot personas, Discovery (2001) and Random Access Memories (2013). They split in 2021.',1),
('r:jorgeben','Brazilian singer, guitarist and songwriter whose blend of samba, funk, soul and rock shaped Brazilian popular music. África Brasil (1976) is one of his most celebrated records.',1),
('r:tyler','Rapper, producer and designer from Los Angeles who rose with the Odd Future collective. IGOR (2019) and CHROMAKOPIA (2024) show how far he moved from his early shock-rap.',1),
('r:lauryn','Singer, rapper and songwriter from New Jersey, first known as a member of the Fugees. The Miseducation of Lauryn Hill (1998) is her only solo studio album and won Album of the Year at the Grammys.',1),
('r:arooj','Pakistani composer and singer based in New York. Her slow, luminous records draw on ghazal, jazz and minimalism. "Mohabbat," from Vulture Prince (2021), won a Grammy for Best Global Music Performance.',1),
('r:amy','English singer and songwriter from London whose retro-soul album Back to Black (2006) won five Grammys. She died in 2011 at 27.',1),
('r:davido','Nigerian-American singer and one of the leading figures of Afrobeats since the early 2010s. Timeless (2023) was one of his biggest releases.',1),
('r:karolg','Colombian singer from Medellín, one of the most-streamed women in Latin music. Mañana Será Bonito (2023) topped the Billboard 200.',1),
('a:gnx','Released without warning in November 2024.',1),
('a:tpab','Jazz, funk and spoken word around a story of fame, guilt and Black America.',1),
('a:damn','Winner of the 2018 Pulitzer Prize for Music.',1),
('a:brat','The club-pop record whose lime-green cover ran a whole summer.',1),
('a:blonde','Sparse, warm and still debated a decade later.',1),
('a:madvillainy','Twenty-two tracks in about 46 minutes.',1),
('a:zombie','A satire of military obedience set to a groove that will not quit.',1),
('a:dtmf','A love letter to Puerto Rico built on plena, salsa and bomba.',1),
('a:kida','Where the guitars went quiet and the arguments got loud.',1),
('a:inrainbows','First released online with a pay-what-you-want price.',1),
('a:variety','Home of "Plastic Love."',1),
('a:elmal','A concept album structured around a medieval Occitan novel.',1),
('a:tall','Grammy winner for Best Global Music Album.',1),
('a:immigres','A good door into mbalax.',1),
('a:lemonade','Released alongside a full-length film.',1),
('a:renaissance','A tribute to Black and queer dance music history.',1),
('a:ram','Won Album of the Year at the Grammys.',1),
('a:miseducation','Won Album of the Year at the Grammys.',1),
('a:songexploder','Artists take apart one of their songs, piece by piece.',1),
('a:switchedonpop','The musicology of pop hits, explained in plain language.',1),
('a:popcast','Weekly conversation about pop music news and ideas.',1),
('a:dissect','Long-form, song-by-song analysis of a single album per season.',1),
('a:brokenrecord','Long interviews with musicians about how they make what they make.',1)
on conflict (key) do nothing;

insert into public.forecasts (id,question,detail,closes_on,target_type,target_id,created_by) values
('wrapped2026','Will Spotify name a non-US artist its most-streamed artist worldwide in Wrapped 2026?','Resolves YES if Spotify''s official 2026 Wrapped announcement lists a non-US artist as the top global artist. Resolves NO if the top artist is from the US.','2026-12-01',null,null,null),
('hot100lang2027','Will a song mostly in a language other than English hit #1 on the Billboard Hot 100 during 2027?','Resolves YES if any Billboard Hot 100 chart dated in 2027 has a song sung mostly in a language other than English at #1.','2027-12-31','genre','latin',null),
('badbunny2027','Will Bad Bunny release a new studio album before July 1, 2027?','A full-length studio album under his own name, released on streaming services before July 1, 2027. EPs, singles and deluxe editions do not count.','2027-06-30','artist','badbunny',null),
('frank2027','Will Frank Ocean release a new studio album before the end of 2027?','A full-length studio album released on major streaming services by December 31, 2027.','2027-12-31','artist','frank',null),
('afrofest2027','Will an Afrobeats act headline a night at Coachella, Lollapalooza or Governors Ball in 2027?','Resolves YES if a Nigerian or Ghanaian Afrobeats artist is billed as a headliner for any single night of those festivals'' 2027 editions.','2027-08-31','genre','afro',null),
('kpop200','Will a K-pop act top the Billboard 200 at least once in 2027?','Resolves YES if any Billboard 200 chart dated in 2027 has a K-pop group or soloist at #1.','2027-12-31',null,null,null)
on conflict (id) do nothing;
