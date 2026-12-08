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
