-- Forwards contain a server-built snapshot of an existing shared post or comment.
alter table public.kazahstagram_shared_messages add column if not exists forward_data jsonb;
alter table public.kazahstagram_shared_messages drop constraint if exists kazahstagram_shared_messages_body_check;
alter table public.kazahstagram_shared_messages drop constraint if exists kazahstagram_shared_messages_body_or_forward_check;
alter table public.kazahstagram_shared_messages add constraint kazahstagram_shared_messages_body_or_forward_check check(char_length(body)<=2000 and (char_length(body)>0 or forward_data is not null));

create or replace function public.kazahstagram_shared_send_forward(p_world_id uuid,p_username text,p_client_id uuid,p_kind text,p_source_id uuid,p_text text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();target uuid; old public.kazahstagram_shared_messages%rowtype; clean text:=btrim(coalesce(p_text,'')); snapshot jsonb; message_id uuid;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select user_id into target from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(p_username);
 if target is null or target=uid then return jsonb_build_object('error','Получатель недоступен.');end if;
 if p_client_id is null or p_source_id is null or p_kind is null or p_kind not in ('post','comment') or char_length(clean)>1500 then return jsonb_build_object('error','Неверные данные пересылки.');end if;
 if p_kind='post' then
  select jsonb_build_object('kind','post','id',p.id,'post_id',p.id,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'text',p.body) into snapshot
  from public.kazahstagram_shared_posts p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where p.world_id=p_world_id and p.id=p_source_id;
 else
  select jsonb_build_object('kind','comment','id',c.id,'post_id',c.post_id,'name',coalesce(c.bot_name,m.name),'username',coalesce(c.bot_username,m.username),'text',c.body) into snapshot
  from public.kazahstagram_shared_comments c join public.kazahstagram_shared_members m on m.world_id=c.world_id and m.user_id=c.author_id where c.world_id=p_world_id and c.id=p_source_id;
 end if;
 if snapshot is null then return jsonb_build_object('error','Публикация недоступна.');end if;
 insert into public.kazahstagram_shared_messages(world_id,sender_id,recipient_id,client_id,body,forward_data) values(p_world_id,uid,target,p_client_id,clean,snapshot) on conflict(world_id,sender_id,client_id) do nothing;
 select * into old from public.kazahstagram_shared_messages where world_id=p_world_id and sender_id=uid and client_id=p_client_id;
 if old.recipient_id<>target or old.body<>clean or old.forward_data->>'kind' is distinct from p_kind or old.forward_data->>'id' is distinct from p_source_id::text then return jsonb_build_object('error','Этот запрос уже использован для другого сообщения.');end if;
 return jsonb_build_object('id',old.id);
end $$;
create or replace function public.kazahstagram_shared_conversation(p_world_id uuid,p_username text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();target uuid;result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select user_id into target from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(p_username);
 if target is null or target=uid then return jsonb_build_object('error','Персонаж недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'text',m.body,'forward',m.forward_data,'is_mine',m.sender_id=uid,'created_at',m.created_at) order by m.created_at,m.id),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_messages where world_id=p_world_id and ((sender_id=uid and recipient_id=target) or (sender_id=target and recipient_id=uid)) order by created_at desc,id desc limit 100) m;
 return result;
end $$;
-- A normal text retry must not accidentally resolve to a forward with the same id.
create or replace function public.kazahstagram_shared_send_message(p_world_id uuid,p_username text,p_client_id uuid,p_text text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();target uuid;old public.kazahstagram_shared_messages%rowtype;clean text:=btrim(p_text);
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select user_id into target from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(p_username);
 if target is null or target=uid then return jsonb_build_object('error','Персонаж недоступен.');end if;
 if p_client_id is null or clean is null or char_length(clean) not between 1 and 2000 then return jsonb_build_object('error','Напиши сообщение длиной до 2000 символов.');end if;
 insert into public.kazahstagram_shared_messages(world_id,sender_id,recipient_id,client_id,body) values(p_world_id,uid,target,p_client_id,clean) on conflict(world_id,sender_id,client_id) do nothing;
 select * into old from public.kazahstagram_shared_messages where world_id=p_world_id and sender_id=uid and client_id=p_client_id;
 if old.body<>clean or old.recipient_id<>target or old.forward_data is not null then return jsonb_build_object('error','Этот запрос уже использован для другого сообщения.');end if;
 return jsonb_build_object('id',old.id);
end $$;
revoke all on function public.kazahstagram_shared_send_forward(uuid,text,uuid,text,uuid,text),public.kazahstagram_shared_conversation(uuid,text),public.kazahstagram_shared_send_message(uuid,text,uuid,text) from public,anon;
grant execute on function public.kazahstagram_shared_send_forward(uuid,text,uuid,text,uuid,text),public.kazahstagram_shared_conversation(uuid,text),public.kazahstagram_shared_send_message(uuid,text,uuid,text) to authenticated;

-- A personal AI character may receive the same shared item. Its pending turn
-- is private and uses the existing recoverable AI-chat pipeline.
alter table public.kazahstagram_shared_ai_turns add column if not exists forward_data jsonb;
alter table public.kazahstagram_shared_ai_turns add column if not exists forward_note text;
create or replace function public.kazahstagram_shared_ai_forward_begin(p_world_id uuid,p_character_id uuid,p_client_id uuid,p_kind text,p_source_id uuid,p_note text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();turn public.kazahstagram_shared_ai_turns%rowtype;note text:=btrim(coalesce(p_note,''));snapshot jsonb;message text;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 perform 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and user_id=uid for update;
 if not found then return jsonb_build_object('error','Персонаж недоступен.');end if;
 if p_client_id is null or p_source_id is null or p_kind is null or p_kind not in ('post','comment') or char_length(note)>800 then return jsonb_build_object('error','Неверные данные пересылки.');end if;
 if p_kind='post' then
  select jsonb_build_object('kind','post','id',p.id,'post_id',p.id,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'text',p.body) into snapshot from public.kazahstagram_shared_posts p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where p.world_id=p_world_id and p.id=p_source_id;
 else
  select jsonb_build_object('kind','comment','id',c.id,'post_id',c.post_id,'name',coalesce(c.bot_name,m.name),'username',coalesce(c.bot_username,m.username),'text',c.body) into snapshot from public.kazahstagram_shared_comments c join public.kazahstagram_shared_members m on m.world_id=c.world_id and m.user_id=c.author_id where c.world_id=p_world_id and c.id=p_source_id;
 end if;
 if snapshot is null then return jsonb_build_object('error','Публикация недоступна.');end if;
 select * into turn from public.kazahstagram_shared_ai_turns where character_id=p_character_id and client_id=p_client_id;
 if found then
  if turn.forward_data->>'kind' is distinct from p_kind or turn.forward_data->>'id' is distinct from p_source_id::text or turn.forward_note is distinct from note then return jsonb_build_object('error','Этот запрос уже использован для другого сообщения.');end if;
  return jsonb_build_object('status',case when turn.reply is null then 'pending' else 'done' end);
 end if;
 if exists(select 1 from public.kazahstagram_shared_ai_turns where character_id=p_character_id and reply is null) then return jsonb_build_object('error','Сначала дождись ответа на предыдущее сообщение.');end if;
 message:=left('Переслано от @'||(snapshot->>'username')||': '||left(snapshot->>'text',1000)||case when note<>'' then E'\nМой комментарий: '||note else '' end,2000);
 insert into public.kazahstagram_shared_ai_turns(character_id,client_id,player_text,forward_data,forward_note) values(p_character_id,p_client_id,message,snapshot,note);
 return jsonb_build_object('status','pending');
end $$;
create or replace function public.kazahstagram_shared_ai_chat(p_world_id uuid,p_character_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Персонаж недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('client_id',t.client_id,'text',t.player_text,'reply',t.reply,'forward',t.forward_data,'note',t.forward_note) order by t.created_at,t.id),'[]'::jsonb) into result from (select * from public.kazahstagram_shared_ai_turns where character_id=p_character_id order by created_at desc,id desc limit 50) t;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_ai_forward_begin(uuid,uuid,uuid,text,uuid,text),public.kazahstagram_shared_ai_chat(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_ai_forward_begin(uuid,uuid,uuid,text,uuid,text),public.kazahstagram_shared_ai_chat(uuid,uuid) to authenticated;
