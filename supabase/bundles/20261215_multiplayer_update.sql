-- Combined multiplayer update. Requires foundation, shared feed, and interactions migrations already applied.

-- Source: 20261212000000_shared_players.sql
-- Profiles, follows, and two-person private conversations within one shared world.
create table if not exists public.kazahstagram_shared_follows (
  world_id uuid not null,
  follower_id uuid not null,
  target_id uuid not null,
  created_at timestamptz not null default now(),
  primary key(world_id,follower_id,target_id),
  foreign key(world_id,follower_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
  foreign key(world_id,target_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
  check(follower_id <> target_id)
);
create table if not exists public.kazahstagram_shared_messages (
  id uuid primary key default gen_random_uuid(),
  world_id uuid not null,
  sender_id uuid not null,
  recipient_id uuid not null,
  client_id uuid not null,
  body text not null check(char_length(body) between 1 and 2000),
  created_at timestamptz not null default now(),
  foreign key(world_id,sender_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
  foreign key(world_id,recipient_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
  unique(world_id,sender_id,client_id),
  check(sender_id <> recipient_id)
);
create index if not exists kazahstagram_messages_pair on public.kazahstagram_shared_messages(world_id,sender_id,recipient_id,created_at desc,id desc);
alter table public.kazahstagram_shared_follows enable row level security;
alter table public.kazahstagram_shared_messages enable row level security;
revoke all on public.kazahstagram_shared_follows,public.kazahstagram_shared_messages from public,anon,authenticated;

create or replace function public.kazahstagram_shared_players(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('name',m.name,'username',m.username,'description',m.description,'is_mine',m.user_id=uid,
    'following',exists(select 1 from public.kazahstagram_shared_follows f where f.world_id=p_world_id and f.follower_id=uid and f.target_id=m.user_id),
    'follows_me',exists(select 1 from public.kazahstagram_shared_follows f where f.world_id=p_world_id and f.follower_id=m.user_id and f.target_id=uid),
    'followers',(select count(*) from public.kazahstagram_shared_follows f where f.world_id=p_world_id and f.target_id=m.user_id)) order by m.joined_at,m.username),'[]'::jsonb) into result
  from public.kazahstagram_shared_members m where m.world_id=p_world_id;
  return result;
end $$;

create or replace function public.kazahstagram_shared_follow(p_world_id uuid,p_username text,p_following boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); target uuid;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select user_id into target from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(p_username);
  if target is null or target=uid or p_following is null then return jsonb_build_object('error','Персонаж недоступен.'); end if;
  if p_following then insert into public.kazahstagram_shared_follows(world_id,follower_id,target_id) values(p_world_id,uid,target) on conflict do nothing;
  else delete from public.kazahstagram_shared_follows where world_id=p_world_id and follower_id=uid and target_id=target; end if;
  return jsonb_build_object('following',p_following);
end $$;

create or replace function public.kazahstagram_shared_conversation(p_world_id uuid,p_username text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); target uuid; result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select user_id into target from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(p_username);
  if target is null or target=uid then return jsonb_build_object('error','Персонаж недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'text',m.body,'is_mine',m.sender_id=uid,'created_at',m.created_at) order by m.created_at,m.id),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_messages where world_id=p_world_id and ((sender_id=uid and recipient_id=target) or (sender_id=target and recipient_id=uid)) order by created_at desc,id desc limit 100) m;
  return result;
end $$;

create or replace function public.kazahstagram_shared_send_message(p_world_id uuid,p_username text,p_client_id uuid,p_text text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); target uuid; saved_target uuid; msg_id uuid; saved_text text; clean_text text:=btrim(p_text);
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select user_id into target from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(p_username);
  if target is null or target=uid then return jsonb_build_object('error','Персонаж недоступен.'); end if;
  if p_client_id is null or clean_text is null or char_length(clean_text) not between 1 and 2000 then return jsonb_build_object('error','Напиши сообщение длиной до 2000 символов.'); end if;
  insert into public.kazahstagram_shared_messages(world_id,sender_id,recipient_id,client_id,body) values(p_world_id,uid,target,p_client_id,clean_text) on conflict(world_id,sender_id,client_id) do nothing;
  select id,body,recipient_id into msg_id,saved_text,saved_target from public.kazahstagram_shared_messages where world_id=p_world_id and sender_id=uid and client_id=p_client_id;
  if saved_text<>clean_text or saved_target<>target then return jsonb_build_object('error','Этот запрос уже использован для другого сообщения.'); end if;
  return jsonb_build_object('id',msg_id);
end $$;
revoke all on function public.kazahstagram_shared_players(uuid),public.kazahstagram_shared_follow(uuid,text,boolean),public.kazahstagram_shared_conversation(uuid,text),public.kazahstagram_shared_send_message(uuid,text,uuid,text) from public,anon;
grant execute on function public.kazahstagram_shared_players(uuid),public.kazahstagram_shared_follow(uuid,text,boolean),public.kazahstagram_shared_conversation(uuid,text),public.kazahstagram_shared_send_message(uuid,text,uuid,text) to authenticated;

-- Source: 20261213000000_shared_ai.sql
-- AI batches are written only by the authenticated Edge Function's service role.
alter table public.kazahstagram_shared_posts add column if not exists bot_name text;
alter table public.kazahstagram_shared_posts add column if not exists bot_username text;
create table if not exists public.kazahstagram_shared_ai_batches (
  world_id uuid not null,
  actor_id uuid not null,
  client_id uuid not null,
  attempt_id uuid not null default gen_random_uuid(),
  state text not null check(state in ('processing','done','failed')),
  updated_at timestamptz not null default now(),
  primary key(world_id,actor_id,client_id),
  foreign key(world_id,actor_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_ai_batches enable row level security;
revoke all on public.kazahstagram_shared_ai_batches from public,anon,authenticated;

-- Serialize membership and AI authorship so a new player cannot adopt a bot handle.
create or replace function public.kazahstagram_shared_check_member_handle()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
  perform 1 from public.kazahstagram_shared_worlds where id=new.world_id for update;
  if exists(select 1 from public.kazahstagram_shared_posts where world_id=new.world_id and lower(bot_username)=lower(new.username)) then
    raise unique_violation using message='Этот юзернейм уже занят в мире.';
  end if;
  return new;
end $$;
drop trigger if exists kazahstagram_shared_check_member_handle on public.kazahstagram_shared_members;
create trigger kazahstagram_shared_check_member_handle before insert or update of username on public.kazahstagram_shared_members for each row execute function public.kazahstagram_shared_check_member_handle();
revoke all on function public.kazahstagram_shared_check_member_handle() from public,anon,authenticated;

create or replace function public.kazahstagram_shared_ai_context(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select jsonb_build_object('name',m.name,'username',m.username,'bio',m.description,'world',w.title,'scenario',w.scenario,
    'own_action',coalesce((select p.body from public.kazahstagram_shared_posts p where p.world_id=p_world_id and p.author_id=uid and p.bot_name is null order by p.created_at desc,p.id desc limit 1),''),
    'recent',coalesce((select jsonb_agg(jsonb_build_object('name',coalesce(p.bot_name,a.name),'text',p.body) order by p.created_at desc,p.id desc) from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 6) p join public.kazahstagram_shared_members a on a.world_id=p.world_id and a.user_id=p.author_id),'[]'::jsonb),
    'accounts',coalesce((select jsonb_agg(jsonb_build_object('name',x.name,'username',x.username,'bio',x.description)) from public.kazahstagram_shared_members x where x.world_id=p_world_id),'[]'::jsonb)) into result
  from public.kazahstagram_shared_worlds w join public.kazahstagram_shared_members m on m.world_id=w.id and m.user_id=uid where w.id=p_world_id;
  return result;
end $$;

create or replace function public.kazahstagram_shared_ai_claim(p_world_id uuid,p_actor_id uuid,p_client_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare batch public.kazahstagram_shared_ai_batches%rowtype; inserted integer;
begin
  if p_client_id is null or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) then return jsonb_build_object('error','Мир недоступен.'); end if;
  insert into public.kazahstagram_shared_ai_batches(world_id,actor_id,client_id,state) values(p_world_id,p_actor_id,p_client_id,'processing') on conflict do nothing;
  get diagnostics inserted = row_count;
  select * into batch from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id for update;
  if batch.state='done' then return jsonb_build_object('status','done'); end if;
  if inserted=1 then return jsonb_build_object('status','claimed','attempt_id',batch.attempt_id); end if;
  if batch.state='failed' or batch.updated_at < now()-interval '90 seconds' then
    update public.kazahstagram_shared_ai_batches set state='processing',attempt_id=gen_random_uuid(),updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id returning * into batch;
    return jsonb_build_object('status','claimed','attempt_id',batch.attempt_id);
  end if;
  return jsonb_build_object('status','processing');
end $$;

create or replace function public.kazahstagram_shared_ai_finish(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid,p_posts jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare batch public.kazahstagram_shared_ai_batches%rowtype; item jsonb; n text; u text; t text; written integer:=0;
begin
  select * into batch from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id for update;
  if not found then return jsonb_build_object('error','Запрос не найден.'); end if;
  if batch.state='done' then return jsonb_build_object('status','done'); end if;
  if batch.state<>'processing' or batch.attempt_id<>p_attempt_id then return jsonb_build_object('error','Запрос уже повторяется.'); end if;
  perform 1 from public.kazahstagram_shared_worlds where id=p_world_id for update;
  if jsonb_typeof(p_posts) is distinct from 'array' then return jsonb_build_object('error','Неверные данные нейросети.'); end if;
  if jsonb_array_length(p_posts)>15 then return jsonb_build_object('error','Неверные данные нейросети.'); end if;
  for item in select * from jsonb_array_elements(p_posts) loop
    n:=btrim(item->>'name'); u:=regexp_replace(btrim(item->>'username'),'^@+',''); t:=btrim(item->>'text');
    if n is null or char_length(n) not between 1 and 60 or u is null or char_length(u) not between 1 and 40 or u !~ '^[[:alnum:]_]+$' or t is null or char_length(t) not between 1 and 1200 then continue; end if;
    if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) then continue; end if;
    insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body,bot_name,bot_username) values(p_world_id,p_actor_id,gen_random_uuid(),t,n,u);
    written:=written+1;
  end loop;
  if written=0 then update public.kazahstagram_shared_ai_batches set state='failed',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;return jsonb_build_object('error','Нейросеть не создала подходящих постов.'); end if;
  update public.kazahstagram_shared_ai_batches set state='done',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;
  return jsonb_build_object('status','done','count',written);
end $$;

create or replace function public.kazahstagram_shared_ai_fail(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid)
returns void language sql security definer set search_path=pg_catalog,public as $$
 update public.kazahstagram_shared_ai_batches set state='failed',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id and state='processing' and attempt_id=p_attempt_id;
$$;

create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'is_mine',p.bot_name is null and p.author_id=uid,'is_ai',p.bot_name is not null,
    'likes',(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),
    'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),
    'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id)) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;
revoke all on function public.kazahstagram_shared_ai_context(uuid),public.kazahstagram_shared_feed(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_ai_context(uuid),public.kazahstagram_shared_feed(uuid) to authenticated;
revoke all on function public.kazahstagram_shared_ai_claim(uuid,uuid,uuid),public.kazahstagram_shared_ai_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_ai_fail(uuid,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_ai_claim(uuid,uuid,uuid),public.kazahstagram_shared_ai_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_ai_fail(uuid,uuid,uuid,uuid) to service_role;

-- Source: 20261214000000_shared_events.sql
-- Personal events never leave their owner unless the owner chooses publication.
create table if not exists public.kazahstagram_shared_private_events (
  id uuid primary key default gen_random_uuid(),
  world_id uuid not null,
  user_id uuid not null,
  client_id uuid not null,
  title text not null check(char_length(title) between 1 and 100),
  description text not null check(char_length(description) between 1 and 1000),
  answer text,
  published boolean,
  created_at timestamptz not null default now(),
  foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
  unique(world_id,user_id,client_id)
);
alter table public.kazahstagram_shared_private_events enable row level security;
revoke all on public.kazahstagram_shared_private_events from public,anon,authenticated;
create index if not exists kazahstagram_private_events_owner on public.kazahstagram_shared_private_events(world_id,user_id,created_at desc,id desc);

create or replace function public.kazahstagram_shared_events(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'description',e.description,'answer',e.answer,'published',e.published) order by e.created_at desc,e.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_private_events where world_id=p_world_id and user_id=uid order by created_at desc,id desc limit 20) e;
  return result;
end $$;

create or replace function public.kazahstagram_shared_event_save(p_world_id uuid,p_client_id uuid,p_title text,p_description text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); event_id uuid; previous_title text; previous_description text; title text:=btrim(p_title); description text:=btrim(p_description);
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  if p_client_id is null or title is null or char_length(title) not between 1 and 100 or description is null or char_length(description) not between 1 and 1000 then return jsonb_build_object('error','Неверное событие.'); end if;
  insert into public.kazahstagram_shared_private_events(world_id,user_id,client_id,title,description) values(p_world_id,uid,p_client_id,title,description) on conflict(world_id,user_id,client_id) do nothing;
  select e.id,e.title,e.description into event_id,previous_title,previous_description from public.kazahstagram_shared_private_events e where e.world_id=p_world_id and e.user_id=uid and e.client_id=p_client_id;
  if previous_title<>title or previous_description<>description then return jsonb_build_object('error','Этот запрос уже использован для другого события.'); end if;
  return jsonb_build_object('id',event_id);
end $$;

create or replace function public.kazahstagram_shared_event_answer(p_world_id uuid,p_event_id uuid,p_answer text,p_publish boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); e public.kazahstagram_shared_private_events%rowtype; clean text:=btrim(p_answer); existing text;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select * into e from public.kazahstagram_shared_private_events where world_id=p_world_id and user_id=uid and id=p_event_id for update;
  if not found then return jsonb_build_object('error','Событие недоступно.'); end if;
  if clean is null or char_length(clean) not between 1 and 1800 or p_publish is null then return jsonb_build_object('error','Напиши ответ длиной до 1800 символов.'); end if;
  if e.answer is not null then
    if e.answer=clean and e.published=p_publish then return jsonb_build_object('status','done'); end if;
    return jsonb_build_object('error','Ответ на событие уже сохранён.');
  end if;
  if p_publish then
    -- Client id is the private event id; publication and answer commit together.
    insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body) values(p_world_id,uid,e.id,clean) on conflict(world_id,author_id,client_id) do nothing;
    select body into existing from public.kazahstagram_shared_posts where world_id=p_world_id and author_id=uid and client_id=e.id;
    if existing is distinct from clean then return jsonb_build_object('error','Не удалось опубликовать ответ.'); end if;
  end if;
  update public.kazahstagram_shared_private_events set answer=clean,published=p_publish where id=e.id;
  return jsonb_build_object('status','done');
end $$;
revoke all on function public.kazahstagram_shared_events(uuid),public.kazahstagram_shared_event_save(uuid,uuid,text,text),public.kazahstagram_shared_event_answer(uuid,uuid,text,boolean) from public,anon;
grant execute on function public.kazahstagram_shared_events(uuid),public.kazahstagram_shared_event_save(uuid,uuid,text,text),public.kazahstagram_shared_event_answer(uuid,uuid,text,boolean) to authenticated;

-- Source: 20261215000000_shared_ai_chats.sql
-- Private AI characters and chat turns belong to one world member only.
create table if not exists public.kazahstagram_shared_ai_characters (
  id uuid primary key default gen_random_uuid(),
  world_id uuid not null,
  user_id uuid not null,
  name text not null check(char_length(name) between 1 and 60),
  username text not null check(char_length(username) between 1 and 40),
  description text not null check(char_length(description) between 1 and 350),
  personality text not null check(char_length(personality) between 1 and 250),
  relationship integer not null default 0 check(relationship between -100 and 100),
  created_at timestamptz not null default now(),
  foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
  unique(world_id,user_id,username)
);
create table if not exists public.kazahstagram_shared_ai_turns (
  id uuid primary key default gen_random_uuid(),
  character_id uuid not null references public.kazahstagram_shared_ai_characters(id) on delete cascade,
  client_id uuid not null,
  player_text text not null check(char_length(player_text) between 1 and 2000),
  reply text check(reply is null or char_length(reply) between 1 and 1200),
  created_at timestamptz not null default now(),
  unique(character_id,client_id)
);
create index if not exists kazahstagram_shared_ai_turns_order on public.kazahstagram_shared_ai_turns(character_id,created_at desc,id desc);
alter table public.kazahstagram_shared_ai_characters enable row level security;
alter table public.kazahstagram_shared_ai_turns enable row level security;
revoke all on public.kazahstagram_shared_ai_characters,public.kazahstagram_shared_ai_turns from public,anon,authenticated;

create or replace function public.kazahstagram_shared_ai_characters_list(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'username',c.username,'description',c.description,'personality',c.personality,'relationship',c.relationship) order by c.created_at,c.id),'[]'::jsonb) into result from public.kazahstagram_shared_ai_characters c where c.world_id=p_world_id and c.user_id=uid;
  return result;
end $$;

create or replace function public.kazahstagram_shared_ai_character_add(p_world_id uuid,p_name text,p_username text,p_description text,p_personality text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); n text:=btrim(p_name); u text:=btrim(p_username); d text:=btrim(p_description); p text:=btrim(p_personality); new_id uuid;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  perform 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid for update;
  if not found then return jsonb_build_object('error','Мир недоступен.'); end if;
  if n is null or char_length(n) not between 1 and 60 or u is null or u !~ '^[[:alnum:]_]{1,40}$' or d is null or char_length(d) not between 1 and 350 or p is null or char_length(p) not between 1 and 250 then return jsonb_build_object('error','Проверь данные персонажа.'); end if;
  -- Shared-world goals are not implemented yet; do not grant extra slots early.
  if exists(select 1 from public.kazahstagram_shared_ai_characters where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Пока доступен один личный AI-персонаж. Дополнительные появятся после добавления целей.'); end if;
  if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) then return jsonb_build_object('error','Этот юзернейм уже принадлежит игроку.'); end if;
  insert into public.kazahstagram_shared_ai_characters(world_id,user_id,name,username,description,personality) values(p_world_id,uid,n,u,d,p) returning id into new_id;
  return jsonb_build_object('id',new_id);
end $$;

create or replace function public.kazahstagram_shared_ai_chat(p_world_id uuid,p_character_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Персонаж недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('client_id',t.client_id,'text',t.player_text,'reply',t.reply) order by t.created_at,t.id),'[]'::jsonb) into result from (select * from public.kazahstagram_shared_ai_turns where character_id=p_character_id order by created_at desc,id desc limit 50) t;
  return result;
end $$;

create or replace function public.kazahstagram_shared_ai_chat_begin(p_world_id uuid,p_character_id uuid,p_client_id uuid,p_text text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); turn public.kazahstagram_shared_ai_turns%rowtype; clean text:=btrim(p_text);
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  perform 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and user_id=uid for update;
  if not found then return jsonb_build_object('error','Персонаж недоступен.'); end if;
  if p_client_id is null or clean is null or char_length(clean) not between 1 and 2000 then return jsonb_build_object('error','Напиши сообщение длиной до 2000 символов.'); end if;
  select * into turn from public.kazahstagram_shared_ai_turns where character_id=p_character_id and client_id=p_client_id;
  if found then
    if turn.player_text<>clean then return jsonb_build_object('error','Этот запрос уже использован для другого сообщения.'); end if;
    return jsonb_build_object('status',case when turn.reply is null then 'pending' else 'done' end);
  end if;
  if exists(select 1 from public.kazahstagram_shared_ai_turns where character_id=p_character_id and reply is null) then return jsonb_build_object('error','Сначала дождись или повтори ответ на предыдущее сообщение.'); end if;
  insert into public.kazahstagram_shared_ai_turns(character_id,client_id,player_text) values(p_character_id,p_client_id,clean);
  return jsonb_build_object('status','pending');
end $$;

create or replace function public.kazahstagram_shared_ai_chat_finish(p_world_id uuid,p_character_id uuid,p_client_id uuid,p_reply text,p_delta integer)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); turn public.kazahstagram_shared_ai_turns%rowtype; clean text:=btrim(p_reply);
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  perform 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and user_id=uid for update;
  if not found then return jsonb_build_object('error','Персонаж недоступен.'); end if;
  select * into turn from public.kazahstagram_shared_ai_turns where character_id=p_character_id and client_id=p_client_id for update;
  if not found then return jsonb_build_object('error','Сообщение не найдено.'); end if;
  if turn.reply is not null then return jsonb_build_object('status','done','reply',turn.reply); end if;
  if clean is null or char_length(clean) not between 1 and 1200 or p_delta is null or p_delta not between -5 and 5 then return jsonb_build_object('error','Неверный ответ персонажа.'); end if;
  update public.kazahstagram_shared_ai_turns set reply=clean where id=turn.id;
  update public.kazahstagram_shared_ai_characters set relationship=greatest(-100,least(100,relationship+p_delta)) where id=p_character_id;
  return jsonb_build_object('status','done','reply',clean);
end $$;
revoke all on function public.kazahstagram_shared_ai_characters_list(uuid),public.kazahstagram_shared_ai_character_add(uuid,text,text,text,text),public.kazahstagram_shared_ai_chat(uuid,uuid),public.kazahstagram_shared_ai_chat_begin(uuid,uuid,uuid,text),public.kazahstagram_shared_ai_chat_finish(uuid,uuid,uuid,text,integer) from public,anon;
grant execute on function public.kazahstagram_shared_ai_characters_list(uuid),public.kazahstagram_shared_ai_character_add(uuid,text,text,text,text),public.kazahstagram_shared_ai_chat(uuid,uuid),public.kazahstagram_shared_ai_chat_begin(uuid,uuid,uuid,text),public.kazahstagram_shared_ai_chat_finish(uuid,uuid,uuid,text,integer) to authenticated;
