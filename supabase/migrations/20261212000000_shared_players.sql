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
