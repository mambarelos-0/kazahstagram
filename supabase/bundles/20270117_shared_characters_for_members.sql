-- Each dialogue and relationship belongs to a world member, not the character creator.
alter table public.kazahstagram_shared_ai_turns add column if not exists player_id uuid references auth.users(id) on delete cascade;
update public.kazahstagram_shared_ai_turns t set player_id=c.user_id from public.kazahstagram_shared_ai_characters c where c.id=t.character_id and t.player_id is null;
alter table public.kazahstagram_shared_ai_turns alter column player_id set not null;
alter table public.kazahstagram_shared_ai_turns drop constraint if exists kazahstagram_shared_ai_turns_character_id_client_id_key;
create unique index if not exists shared_ai_turn_player_client on public.kazahstagram_shared_ai_turns(character_id,player_id,client_id);
create table if not exists public.kazahstagram_shared_ai_relationships (character_id uuid not null references public.kazahstagram_shared_ai_characters(id) on delete cascade, player_id uuid not null references auth.users(id) on delete cascade, relationship integer not null default 0 check(relationship between -100 and 100),primary key(character_id,player_id));
alter table public.kazahstagram_shared_ai_relationships enable row level security;
revoke all on public.kazahstagram_shared_ai_relationships from public,anon,authenticated;
insert into public.kazahstagram_shared_ai_relationships(character_id,player_id,relationship) select id,user_id,relationship from public.kazahstagram_shared_ai_characters on conflict do nothing;
create or replace function public.kazahstagram_shared_ai_characters_list(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'username',c.username,'description',c.description,'personality',c.personality,'relationship',coalesce(r.relationship,0),'created_by_me',c.user_id=uid,'followers',c.followers) order by c.created_at,c.id),'[]'::jsonb) into result from public.kazahstagram_shared_ai_characters c left join public.kazahstagram_shared_ai_relationships r on r.character_id=c.id and r.player_id=uid where c.world_id=p_world_id;
  return result;
end $$;
create or replace function public.kazahstagram_shared_ai_chat_begin(p_world_id uuid,p_character_id uuid,p_client_id uuid,p_text text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); turn public.kazahstagram_shared_ai_turns%rowtype; clean text:=btrim(p_text);
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  perform 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and exists(select 1 from public.kazahstagram_shared_members m where m.world_id=p_world_id and m.user_id=uid) for update;
  if not found then return jsonb_build_object('error','Персонаж недоступен.'); end if;
  if p_client_id is null or clean is null or char_length(clean) not between 1 and 2000 then return jsonb_build_object('error','Напиши сообщение длиной до 2000 символов.'); end if;
  select * into turn from public.kazahstagram_shared_ai_turns where character_id=p_character_id and player_id=uid and client_id=p_client_id;
  if found then
    if turn.player_text<>clean then return jsonb_build_object('error','Этот запрос уже использован для другого сообщения.'); end if;
    return jsonb_build_object('status',case when turn.reply is null then 'pending' else 'done' end);
  end if;
  if exists(select 1 from public.kazahstagram_shared_ai_turns where character_id=p_character_id and player_id=uid and reply is null) then return jsonb_build_object('error','Сначала дождись или повтори ответ на предыдущее сообщение.'); end if;
  insert into public.kazahstagram_shared_ai_turns(character_id,player_id,client_id,player_text) values(p_character_id,uid,p_client_id,clean);
  return jsonb_build_object('status','pending');
end $$;
create or replace function public.kazahstagram_shared_ai_chat_finish(p_world_id uuid,p_character_id uuid,p_client_id uuid,p_reply text,p_delta integer)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); turn public.kazahstagram_shared_ai_turns%rowtype; clean text:=btrim(p_reply);
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  perform 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and exists(select 1 from public.kazahstagram_shared_members m where m.world_id=p_world_id and m.user_id=uid) for update;
  if not found then return jsonb_build_object('error','Персонаж недоступен.'); end if;
  select * into turn from public.kazahstagram_shared_ai_turns where character_id=p_character_id and player_id=uid and client_id=p_client_id for update;
  if not found then return jsonb_build_object('error','Сообщение не найдено.'); end if;
  if turn.reply is not null then return jsonb_build_object('status','done','reply',turn.reply); end if;
  if clean is null or char_length(clean) not between 1 and 1200 or p_delta is null or p_delta not between -5 and 5 then return jsonb_build_object('error','Неверный ответ персонажа.'); end if;
  update public.kazahstagram_shared_ai_turns set reply=clean where id=turn.id;
  insert into public.kazahstagram_shared_ai_relationships(character_id,player_id,relationship) values(p_character_id,uid,p_delta) on conflict(character_id,player_id) do update set relationship=greatest(-100,least(100,public.kazahstagram_shared_ai_relationships.relationship+p_delta));
  return jsonb_build_object('status','done','reply',clean);
end $$;
create or replace function public.kazahstagram_shared_ai_forward_begin(p_world_id uuid,p_character_id uuid,p_client_id uuid,p_kind text,p_source_id uuid,p_note text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();turn public.kazahstagram_shared_ai_turns%rowtype;note text:=btrim(coalesce(p_note,''));snapshot jsonb;message text;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 perform 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and exists(select 1 from public.kazahstagram_shared_members m where m.world_id=p_world_id and m.user_id=uid) for update;
 if not found then return jsonb_build_object('error','Персонаж недоступен.');end if;
 if p_client_id is null or p_source_id is null or p_kind is null or p_kind not in ('post','comment') or char_length(note)>800 then return jsonb_build_object('error','Неверные данные пересылки.');end if;
 if p_kind='post' then
  select jsonb_build_object('kind','post','id',p.id,'post_id',p.id,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'text',p.body) into snapshot from public.kazahstagram_shared_posts p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where p.world_id=p_world_id and p.id=p_source_id;
 else
  select jsonb_build_object('kind','comment','id',c.id,'post_id',c.post_id,'name',coalesce(c.bot_name,m.name),'username',coalesce(c.bot_username,m.username),'text',c.body) into snapshot from public.kazahstagram_shared_comments c join public.kazahstagram_shared_members m on m.world_id=c.world_id and m.user_id=c.author_id where c.world_id=p_world_id and c.id=p_source_id;
 end if;
 if snapshot is null then return jsonb_build_object('error','Публикация недоступна.');end if;
 select * into turn from public.kazahstagram_shared_ai_turns where character_id=p_character_id and player_id=uid and client_id=p_client_id;
 if found then
  if turn.forward_data->>'kind' is distinct from p_kind or turn.forward_data->>'id' is distinct from p_source_id::text or turn.forward_note is distinct from note then return jsonb_build_object('error','Этот запрос уже использован для другого сообщения.');end if;
  return jsonb_build_object('status',case when turn.reply is null then 'pending' else 'done' end);
 end if;
 if exists(select 1 from public.kazahstagram_shared_ai_turns where character_id=p_character_id and player_id=uid and reply is null) then return jsonb_build_object('error','Сначала дождись ответа на предыдущее сообщение.');end if;
 message:=left('Переслано от @'||(snapshot->>'username')||': '||left(snapshot->>'text',1000)||case when note<>'' then E'\nМой комментарий: '||note else '' end,2000);
 insert into public.kazahstagram_shared_ai_turns(character_id,player_id,client_id,player_text,forward_data,forward_note) values(p_character_id,uid,p_client_id,message,snapshot,note);
 return jsonb_build_object('status','pending');
end $$;
create or replace function public.kazahstagram_shared_ai_chat_finish_followup(p_world_id uuid,p_character_id uuid,p_client_id uuid,p_reply text,p_delta integer,p_follow_up text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();turn public.kazahstagram_shared_ai_turns%rowtype;result jsonb;clean text:=btrim(coalesce(p_follow_up,''));
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 perform 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and exists(select 1 from public.kazahstagram_shared_members m where m.world_id=p_world_id and m.user_id=uid) for update;
 if not found then return jsonb_build_object('error','Персонаж недоступен.');end if;
 select * into turn from public.kazahstagram_shared_ai_turns where character_id=p_character_id and player_id=uid and client_id=p_client_id for update;
 if not found then return jsonb_build_object('error','Сообщение не найдено.');end if;
 if turn.reply is not null then return jsonb_build_object('status','done','reply',turn.reply);end if;
 if char_length(clean)>1000 then return jsonb_build_object('error','Слишком длинное дополнительное сообщение.');end if;
 result:=public.kazahstagram_shared_ai_chat_finish(p_world_id,p_character_id,p_client_id,p_reply,p_delta);
 if result->>'status'='done' and clean<>'' then update public.kazahstagram_shared_ai_turns set follow_up=clean,follow_up_due=now()+interval '30 seconds' where id=turn.id;end if;
 return result;
end $$;
create or replace function public.kazahstagram_shared_ai_chat(p_world_id uuid,p_character_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and exists(select 1 from public.kazahstagram_shared_members m where m.world_id=p_world_id and m.user_id=uid)) then return jsonb_build_object('error','Персонаж недоступен.');end if;
 select coalesce(jsonb_agg(x.data order by x.created_at,x.id),'[]'::jsonb) into result from (
  select * from (
   select t.id,t.created_at,jsonb_build_object('client_id',t.client_id,'text',t.player_text,'reply',t.reply,'forward',t.forward_data,'note',t.forward_note,'follow_up',case when t.follow_up_due<=now() then t.follow_up else null end) as data from public.kazahstagram_shared_ai_turns t where t.character_id=p_character_id and t.player_id=uid
   union all
   select i.id,i.created_at,jsonb_build_object('client_id',i.client_id,'text',null,'reply',i.body,'initiative',true) from public.kazahstagram_shared_ai_initiatives i where i.world_id=p_world_id and i.user_id=uid and i.character_id=p_character_id and i.created_at<=now()-interval '30 seconds'
  ) q order by q.created_at desc,q.id desc limit 50
 ) x;
 return result;
end $$;
create or replace function public.kazahstagram_shared_ai_initiative_read(p_world_id uuid,p_character_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and exists(select 1 from public.kazahstagram_shared_members m where m.world_id=p_world_id and m.user_id=uid)) then return jsonb_build_object('error','Персонаж недоступен.');end if;
 update public.kazahstagram_shared_ai_initiatives set read_at=now() where world_id=p_world_id and user_id=uid and character_id=p_character_id and read_at is null and created_at<=now()-interval '30 seconds';
 return jsonb_build_object('status','done');
end $$;
create or replace function public.kazahstagram_shared_feed_finish_with_relationships(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid,p_posts jsonb,p_virality numeric,p_award boolean,p_goal_updates jsonb,p_follower_name text,p_changes jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare r jsonb;state_before text;item jsonb;u text;delta integer;seen text[]:='{}';
begin
 select state into state_before from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id for update;
 if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_array_length(p_changes)>21 then raise exception 'Неверные изменения отношений.';end if;
 r:=public.kazahstagram_shared_feed_finish_progress(p_world_id,p_actor_id,p_client_id,p_attempt_id,p_posts,p_virality,p_award,p_goal_updates,p_follower_name);
 if r->>'status' is distinct from 'done' then raise exception 'Не удалось сохранить реакции.';end if;
 if state_before='processing' and p_award then
  for item in select * from jsonb_array_elements(p_changes) loop
   u:=lower(btrim(item->>'username'));if u is null or u=any(seen) or coalesce(item->>'delta','') !~ '^(-?[0-5])$' then continue;end if;
   seen:=array_append(seen,u);delta:=(item->>'delta')::integer;
   insert into public.kazahstagram_shared_ai_relationships(character_id,player_id,relationship) select id,p_actor_id,delta from public.kazahstagram_shared_ai_characters where world_id=p_world_id and lower(username)=u on conflict(character_id,player_id) do update set relationship=greatest(-100,least(100,public.kazahstagram_shared_ai_relationships.relationship+delta));
  end loop;
 end if;
 return r;
end $$;
create or replace function public.kazahstagram_shared_event_relationship_finish(p_world_id uuid,p_event_id uuid,p_actor_id uuid,p_attempt_id uuid,p_changes jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare j public.kazahstagram_shared_event_relationship_jobs%rowtype;item jsonb;u text;delta integer;seen text[]:='{}';
begin
 select * into j from public.kazahstagram_shared_event_relationship_jobs where world_id=p_world_id and event_id=p_event_id and actor_id=p_actor_id for update;
 if not found then return jsonb_build_object('error','Запрос не найден.');end if;
 if j.state='done' then return jsonb_build_object('status','done');end if;
 if j.state<>'processing' or j.attempt_id is distinct from p_attempt_id then return jsonb_build_object('error','Запрос уже повторяется.');end if;
 if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_array_length(p_changes)>21 then return jsonb_build_object('error','Неверные изменения.');end if;
 for item in select * from jsonb_array_elements(p_changes) loop
  u:=lower(btrim(item->>'username'));if u is null or u=any(seen) or coalesce(item->>'delta','') !~ '^(-?[0-5])$' then continue;end if;seen:=array_append(seen,u);delta:=(item->>'delta')::integer;
  insert into public.kazahstagram_shared_ai_relationships(character_id,player_id,relationship) select id,p_actor_id,delta from public.kazahstagram_shared_ai_characters where world_id=p_world_id and lower(username)=u on conflict(character_id,player_id) do update set relationship=greatest(-100,least(100,public.kazahstagram_shared_ai_relationships.relationship+delta));
 end loop;
 update public.kazahstagram_shared_event_relationship_jobs set state='done',updated_at=now() where event_id=p_event_id;
 return jsonb_build_object('status','done');
end $$;
create or replace function public.kazahstagram_shared_feed_finish_with_initiative(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid,p_posts jsonb,p_virality numeric,p_award boolean,p_goal_updates jsonb,p_follower_name text,p_changes jsonb,p_message jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare result jsonb;state_before text;c uuid;u text;body_text text;
begin
 select state into state_before from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id for update;
 result:=public.kazahstagram_shared_feed_finish_with_relationships(p_world_id,p_actor_id,p_client_id,p_attempt_id,p_posts,p_virality,p_award,p_goal_updates,p_follower_name,p_changes);
 if result->>'status' is distinct from 'done' then raise exception 'Не удалось сохранить реакции.';end if;
 if state_before='processing' and p_award and jsonb_typeof(p_message)='object' then
  u:=lower(btrim(coalesce(p_message->>'username','')));body_text:=btrim(coalesce(p_message->>'text',''));
  if char_length(body_text) between 1 and 1000 then
   perform pg_advisory_xact_lock(hashtextextended('initiative:'||p_world_id::text||':'||p_actor_id::text,0));
   select id into c from public.kazahstagram_shared_ai_characters where world_id=p_world_id and lower(username)=u order by created_at,id limit 1;
   if c is not null then
    insert into public.kazahstagram_shared_ai_initiatives(world_id,user_id,character_id,client_id,body) values(p_world_id,p_actor_id,c,p_client_id,body_text) on conflict(world_id,user_id,client_id) do nothing;
   end if;
  end if;
 end if;
 return result;
end $$;
create or replace function public.kazahstagram_shared_avatars(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('username',a.username,'avatar_id',a.avatar_id)),'[]'::jsonb) into result from public.kazahstagram_shared_bot_avatars a
 where a.world_id=p_world_id and a.avatar_id is not null
 and not exists(select 1 from public.kazahstagram_shared_members m where m.world_id=p_world_id and lower(m.username)=a.username)
 and not exists(select 1 from public.kazahstagram_shared_ai_characters c where c.world_id=p_world_id and lower(c.username)=a.username);
 return result;
end $$;
create or replace function public.kazahstagram_shared_avatar_candidates(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('name',b.name,'username',b.username,'bio',coalesce(b.bio,''),'is_news',b.is_news)),'[]'::jsonb) into result from (
  select distinct on(lower(x.username)) x.* from (
   select bot_name as name,bot_username as username,bot_bio as bio,coalesce(bot_is_news,false) as is_news,created_at,id from public.kazahstagram_shared_posts where world_id=p_world_id and bot_username is not null
   union all select bot_name,bot_username,bot_bio,false,created_at,id from public.kazahstagram_shared_comments where world_id=p_world_id and bot_username is not null
  ) x where not exists(select 1 from public.kazahstagram_shared_bot_avatars a where a.world_id=p_world_id and a.username=lower(x.username))
   and not exists(select 1 from public.kazahstagram_shared_members m where m.world_id=p_world_id and lower(m.username)=lower(x.username))
   and not exists(select 1 from public.kazahstagram_shared_ai_characters c where c.world_id=p_world_id and lower(c.username)=lower(x.username))
  order by lower(x.username),x.created_at desc,x.id desc limit 20
 ) b;
 return result;
end $$;
create or replace function public.kazahstagram_shared_avatar_finish(p_world_id uuid,p_actor_id uuid,p_avatars jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare item jsonb;u text;v text;n integer:=0;added integer;
begin
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) then return jsonb_build_object('error','Мир недоступен.');end if;
 if jsonb_typeof(p_avatars) is distinct from 'array' or jsonb_array_length(p_avatars)>20 then return jsonb_build_object('error','Неверные аватары.');end if;
 perform 1 from public.kazahstagram_shared_worlds where id=p_world_id for update;
 for item in select * from jsonb_array_elements(p_avatars) loop
  u:=lower(btrim(item->>'username'));v:=item->>'avatar_id';
  if u is null or u !~ '^[[:alnum:]_]{1,40}$' or (v is not null and v !~ '^(0[1-9]|[1-5][0-9]|6[0-7])$') or not (item ? 'avatar_id') then continue;end if;
  if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=u) or exists(select 1 from public.kazahstagram_shared_ai_characters where world_id=p_world_id and lower(username)=u) then continue;end if;
  if not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=u) and not exists(select 1 from public.kazahstagram_shared_comments where world_id=p_world_id and lower(bot_username)=u) then continue;end if;
  insert into public.kazahstagram_shared_bot_avatars(world_id,username,avatar_id) values(p_world_id,u,v) on conflict do nothing;
  get diagnostics added=row_count;n:=n+added;
 end loop;
 return jsonb_build_object('status','done','processed',n);
end $$;
create or replace function public.kazahstagram_shared_avatar_new(p_world_id uuid,p_username text,p_avatar text)
returns void language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if not exists(select 1 from public.kazahstagram_shared_ai_characters where world_id=p_world_id and lower(username)=lower(p_username)) and not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(p_username)) and not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=lower(p_username))
 and not exists(select 1 from public.kazahstagram_shared_comments where world_id=p_world_id and lower(bot_username)=lower(p_username)) then
  insert into public.kazahstagram_shared_bot_avatars(world_id,username,avatar_id) values(p_world_id,lower(p_username),case when p_avatar ~ '^(0[1-9]|[1-5][0-9]|6[0-7])$' then p_avatar else null end) on conflict do nothing;
 end if;
end $$;
create or replace function public.kazahstagram_shared_goal_activity(p_world_id uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(x.text order by x.created_at desc),'[]'::jsonb) into result from (
  select * from (
   select 'Публикация игрока: '||left(p.body,400) as text,p.created_at from public.kazahstagram_shared_posts p where p.world_id=p_world_id and p.author_id=uid and p.bot_name is null
   union all select 'Игрок прокомментировал пост @'||coalesce(p.bot_username,m.username)||' ('||left(p.body,180)||'): '||left(c.body,400),c.created_at from public.kazahstagram_shared_comments c join public.kazahstagram_shared_posts p on p.id=c.post_id join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where c.world_id=p_world_id and c.author_id=uid and c.bot_name is null
   union all select 'Личное событие «'||left(e.title,80)||'», решение: '||left(e.answer,350),e.created_at from public.kazahstagram_shared_private_events e where e.world_id=p_world_id and e.user_id=uid and e.answer is not null
   union all select 'Сообщение AI-персонажу @'||c.username||': '||left(t.player_text,350),t.created_at from public.kazahstagram_shared_ai_turns t join public.kazahstagram_shared_ai_characters c on c.id=t.character_id where c.world_id=p_world_id and t.player_id=uid
  ) a order by created_at desc limit 30
 ) x;return result;
end $$;
create or replace function public.kazahstagram_shared_goal_actions_by_goal(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 with actions as (
  select 'Публикация игрока: '||left(p.body,400) as text,p.created_at from public.kazahstagram_shared_posts p where p.world_id=p_world_id and p.author_id=uid and p.bot_name is null and p.event_id is null
  union all select 'Комментарий к посту @'||coalesce(p.bot_username,m.username)||': '||left(c.body,400),c.created_at from public.kazahstagram_shared_comments c join public.kazahstagram_shared_posts p on p.id=c.post_id and p.world_id=c.world_id join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where c.world_id=p_world_id and c.author_id=uid and c.bot_name is null
  union all select 'Решение события «'||left(e.title,80)||'»: '||left(e.answer,350),e.goal_answered_at from public.kazahstagram_shared_private_events e where e.world_id=p_world_id and e.user_id=uid and e.answer is not null and e.goal_answered_at is not null
  union all select 'Сообщение AI-персонажу @'||c.username||': '||left(t.player_text,350),t.created_at from public.kazahstagram_shared_ai_turns t join public.kazahstagram_shared_ai_characters c on c.id=t.character_id where c.world_id=p_world_id and t.player_id=uid
 )
 select coalesce(jsonb_object_agg(g.id::text,coalesce((select jsonb_agg(x.text order by x.created_at desc) from (select text,created_at from actions where created_at>g.created_at order by created_at desc limit 30) x),'[]'::jsonb)),'{}'::jsonb) into result
 from public.kazahstagram_shared_goals g where g.world_id=p_world_id and g.user_id=uid and g.is_current and not g.completed;
 return result;
end $$;
