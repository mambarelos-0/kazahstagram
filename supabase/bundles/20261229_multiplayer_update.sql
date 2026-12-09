-- Shared-world update through 20261229000000; requires migrations through 20261217000000.

-- Source: 20261218000000_shared_ai_comments.sql
-- AI comments are generated once per shared post and stored for all members.
alter table public.kazahstagram_shared_comments add column if not exists bot_name text;
alter table public.kazahstagram_shared_comments add column if not exists bot_username text;
create table if not exists public.kazahstagram_shared_comment_jobs (
 post_id uuid primary key references public.kazahstagram_shared_posts(id) on delete cascade,
 world_id uuid not null,actor_id uuid not null,attempt_id uuid not null default gen_random_uuid(),
 state text not null check(state in ('processing','done','failed')),updated_at timestamptz not null default now(),
 foreign key(world_id,actor_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_comment_jobs enable row level security;
revoke all on public.kazahstagram_shared_comment_jobs from public,anon,authenticated;

create or replace function public.kazahstagram_shared_check_member_handle()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 perform 1 from public.kazahstagram_shared_worlds where id=new.world_id for update;
 if exists(select 1 from public.kazahstagram_shared_posts where world_id=new.world_id and lower(bot_username)=lower(new.username)) or exists(select 1 from public.kazahstagram_shared_comments where world_id=new.world_id and lower(bot_username)=lower(new.username)) then raise unique_violation using message='Этот юзернейм уже занят в мире.';end if;
 return new;
end $$;
revoke all on function public.kazahstagram_shared_check_member_handle() from public,anon,authenticated;

create or replace function public.kazahstagram_shared_comment_context(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select jsonb_build_object('text',p.body,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username)) into result from public.kazahstagram_shared_posts p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where p.world_id=p_world_id and p.id=p_post_id;
 return coalesce(result,jsonb_build_object('error','Пост недоступен.'));
end $$;

create or replace function public.kazahstagram_shared_comment_ai_claim(p_world_id uuid,p_post_id uuid,p_actor_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare job public.kazahstagram_shared_comment_jobs%rowtype; inserted integer;
begin
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_post_id) then return jsonb_build_object('error','Пост недоступен.');end if;
 insert into public.kazahstagram_shared_comment_jobs(post_id,world_id,actor_id,state) values(p_post_id,p_world_id,p_actor_id,'processing') on conflict do nothing;
 get diagnostics inserted=row_count;
 select * into job from public.kazahstagram_shared_comment_jobs where post_id=p_post_id and world_id=p_world_id for update;
 if job.state='done' then return jsonb_build_object('status','done');end if;
 if inserted=1 then return jsonb_build_object('status','claimed','attempt_id',job.attempt_id);end if;
 if job.state='failed' or job.updated_at<now()-interval '90 seconds' then
  update public.kazahstagram_shared_comment_jobs set state='processing',actor_id=p_actor_id,attempt_id=gen_random_uuid(),updated_at=now() where post_id=p_post_id returning * into job;
  return jsonb_build_object('status','claimed','attempt_id',job.attempt_id);
 end if;
 return jsonb_build_object('status','processing');
end $$;
create or replace function public.kazahstagram_shared_comment_ai_finish(p_world_id uuid,p_post_id uuid,p_actor_id uuid,p_attempt_id uuid,p_comments jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare job public.kazahstagram_shared_comment_jobs%rowtype; item jsonb; n text; u text; t text; written integer:=0;
begin
 select * into job from public.kazahstagram_shared_comment_jobs where world_id=p_world_id and post_id=p_post_id for update;
 if not found then return jsonb_build_object('error','Запрос не найден.');end if;
 if job.state='done' then return jsonb_build_object('status','done');end if;
 if job.state<>'processing' or job.attempt_id is distinct from p_attempt_id or job.actor_id<>p_actor_id then return jsonb_build_object('error','Запрос уже повторяется.');end if;
 perform 1 from public.kazahstagram_shared_worlds where id=p_world_id for update;
 if jsonb_typeof(p_comments) is distinct from 'array' then return jsonb_build_object('error','Неверные комментарии.');end if;
 if jsonb_array_length(p_comments)>30 then return jsonb_build_object('error','Слишком много комментариев.');end if;
 for item in select * from jsonb_array_elements(p_comments) loop
  n:=btrim(item->>'name');u:=regexp_replace(btrim(item->>'username'),'^@+','');t:=btrim(item->>'text');
  if n is null or char_length(n) not between 1 and 60 or u is null or u !~ '^[[:alnum:]_]{1,40}$' or t is null or char_length(t) not between 1 and 500 then continue;end if;
  if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) then continue;end if;
  insert into public.kazahstagram_shared_comments(world_id,post_id,author_id,client_id,body,bot_name,bot_username) values(p_world_id,p_post_id,p_actor_id,gen_random_uuid(),t,n,u);written:=written+1;
 end loop;
 if written=0 then update public.kazahstagram_shared_comment_jobs set state='failed',updated_at=now() where post_id=p_post_id;return jsonb_build_object('error','Нейросеть не создала подходящих комментариев.');end if;
 update public.kazahstagram_shared_comment_jobs set state='done',updated_at=now() where post_id=p_post_id;
 return jsonb_build_object('status','done','count',written);
end $$;
create or replace function public.kazahstagram_shared_comment_ai_fail(p_world_id uuid,p_post_id uuid,p_actor_id uuid,p_attempt_id uuid)
returns void language sql security definer set search_path=pg_catalog,public as $$
 update public.kazahstagram_shared_comment_jobs set state='failed',updated_at=now() where post_id=p_post_id and world_id=p_world_id and actor_id=p_actor_id and state='processing' and attempt_id=p_attempt_id;
$$;
create or replace function public.kazahstagram_shared_comments_list(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_post_id) then return jsonb_build_object('error','Пост недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'text',c.body,'name',coalesce(c.bot_name,m.name),'username',coalesce(c.bot_username,m.username),'is_mine',c.bot_name is null and c.author_id=uid,'is_ai',c.bot_name is not null,'created_at',c.created_at) order by c.created_at,c.id),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_comments where post_id=p_post_id and world_id=p_world_id order by created_at desc,id desc limit 100) c join public.kazahstagram_shared_members m on m.world_id=c.world_id and m.user_id=c.author_id;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_comment_context(uuid,uuid),public.kazahstagram_shared_comments_list(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_comment_context(uuid,uuid),public.kazahstagram_shared_comments_list(uuid,uuid) to authenticated;
revoke all on function public.kazahstagram_shared_comment_ai_claim(uuid,uuid,uuid),public.kazahstagram_shared_comment_ai_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_comment_ai_fail(uuid,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_comment_ai_claim(uuid,uuid,uuid),public.kazahstagram_shared_comment_ai_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_comment_ai_fail(uuid,uuid,uuid,uuid) to service_role;

create or replace function public.kazahstagram_shared_notification_insert()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare recipient uuid; member record; content text; v_kind text; source uuid; is_bot boolean := false;
begin
  if tg_table_name='kazahstagram_shared_messages' then
    insert into public.kazahstagram_shared_notifications(world_id,recipient_id,actor_id,kind,source_id) values(new.world_id,new.recipient_id,new.sender_id,'message',new.id) on conflict do nothing;
  elsif tg_table_name='kazahstagram_shared_follows' then
    insert into public.kazahstagram_shared_notifications(world_id,recipient_id,actor_id,kind,source_id) values(new.world_id,new.target_id,new.follower_id,'follow',new.follower_id) on conflict(world_id,recipient_id,actor_id,kind,source_id) do update set read_at=null,created_at=now();
  elsif tg_table_name='kazahstagram_shared_likes' then
    select author_id into recipient from public.kazahstagram_shared_posts where id=new.post_id and world_id=new.world_id and bot_name is null;
    if recipient is not null and recipient<>new.user_id then insert into public.kazahstagram_shared_notifications(world_id,recipient_id,actor_id,kind,source_id) values(new.world_id,recipient,new.user_id,'like',new.post_id) on conflict do nothing; end if;
  elsif tg_table_name in ('kazahstagram_shared_posts','kazahstagram_shared_comments') then
    content:=new.body;source:=new.id;
    if tg_table_name='kazahstagram_shared_posts' then v_kind:='mention_post';is_bot:=new.bot_name is not null;else v_kind:='mention_comment';is_bot:=new.bot_name is not null;end if;
    for member in select user_id,username from public.kazahstagram_shared_members where world_id=new.world_id loop
      -- Member usernames are restricted to letters, numbers and underscore.
      -- Boundaries avoid @ann matching @anna or @ann.suffix.
      if (member.user_id<>new.author_id or is_bot) and content ~* ('(^|[^[:alnum:]_])@'||member.username||'(?![[:alnum:]_]|\.[[:alnum:]_])') then
        insert into public.kazahstagram_shared_notifications(world_id,recipient_id,actor_id,kind,source_id) values(new.world_id,member.user_id,new.author_id,v_kind,source) on conflict do nothing;
      end if;
    end loop;
  end if;
  return new;
end $$;

create or replace function public.kazahstagram_shared_notifications_list(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',n.id,'kind',n.kind,'read',n.read_at is not null,'created_at',n.created_at,'name',coalesce(p.bot_name,c.bot_name,m.name),'username',coalesce(p.bot_username,c.bot_username,m.username),'source_id',n.source_id,'post_id',case when n.kind='mention_comment' then (select c.post_id from public.kazahstagram_shared_comments c where c.id=n.source_id and c.world_id=n.world_id) when n.kind in ('mention_post','like') then n.source_id else null end) order by n.created_at desc,n.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_notifications where world_id=p_world_id and recipient_id=uid order by created_at desc,id desc limit 100) n
  join public.kazahstagram_shared_members m on m.world_id=n.world_id and m.user_id=n.actor_id
  left join public.kazahstagram_shared_posts p on n.kind='mention_post' and p.id=n.source_id and p.world_id=n.world_id
  left join public.kazahstagram_shared_comments c on n.kind='mention_comment' and c.id=n.source_id and c.world_id=n.world_id;
  return result;
end $$;

revoke all on function public.kazahstagram_shared_notification_insert() from public,anon,authenticated;
revoke all on function public.kazahstagram_shared_notifications_list(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_notifications_list(uuid) to authenticated;

create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'is_mine',p.bot_name is null and p.author_id=uid,'is_ai',p.bot_name is not null,
    'likes',(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),
    'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),
    'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;
revoke all on function public.kazahstagram_shared_feed(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_feed(uuid) to authenticated;

-- Source: 20261219000000_shared_forwarding.sql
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

-- Source: 20261220000000_shared_bot_profiles.sql
-- Public AI author metadata in a shared world, and each member's subscriptions.
alter table public.kazahstagram_shared_posts add column if not exists bot_bio text;
alter table public.kazahstagram_shared_posts add column if not exists bot_followers integer;
alter table public.kazahstagram_shared_posts add column if not exists bot_is_news boolean;
alter table public.kazahstagram_shared_comments add column if not exists bot_bio text;
alter table public.kazahstagram_shared_comments add column if not exists bot_followers integer;
create table if not exists public.kazahstagram_shared_bot_follows (
 world_id uuid not null,user_id uuid not null,username text not null,created_at timestamptz not null default now(),
 primary key(world_id,user_id,username),
 foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_bot_follows enable row level security;
revoke all on public.kazahstagram_shared_bot_follows from public,anon,authenticated;

create or replace function public.kazahstagram_shared_bot_profile(p_world_id uuid,p_username text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); bot record; result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select * into bot from (
   select bot_name as name,bot_username as username,bot_bio as bio,bot_followers as followers,coalesce(bot_is_news,false) as is_news,created_at,id from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=lower(p_username)
   union all select bot_name,bot_username,bot_bio,bot_followers,false,created_at,id from public.kazahstagram_shared_comments where world_id=p_world_id and lower(bot_username)=lower(p_username)
 ) a order by (a.bio is not null and a.bio<>'') desc,a.created_at desc,a.id desc limit 1;
 if not found then return jsonb_build_object('error','Аккаунт недоступен.');end if;
 select jsonb_build_object('name',bot.name,'username',bot.username,'bio',coalesce(bot.bio,''),'followers',greatest(0,coalesce(bot.followers,0))+(select count(*) from public.kazahstagram_shared_bot_follows where world_id=p_world_id and username=lower(bot.username)),
 'is_news',exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=lower(bot.username) and bot_is_news),'following',exists(select 1 from public.kazahstagram_shared_bot_follows where world_id=p_world_id and user_id=uid and username=lower(bot.username)),
 'posts',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.bot_name,'username',p.bot_username,'text',p.body,'is_ai',true,'is_mine',false,'likes',(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc) from (select * from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=lower(p_username) order by created_at desc,id desc limit 100) p),'[]'::jsonb)) into result;
 return result;
end $$;
create or replace function public.kazahstagram_shared_bot_follow(p_world_id uuid,p_username text,p_following boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); u text:=lower(btrim(p_username));
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 if p_following is null or not (exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=u) or exists(select 1 from public.kazahstagram_shared_comments where world_id=p_world_id and lower(bot_username)=u)) then return jsonb_build_object('error','Аккаунт недоступен.');end if;
 if p_following then insert into public.kazahstagram_shared_bot_follows(world_id,user_id,username) values(p_world_id,uid,u) on conflict do nothing;
 else delete from public.kazahstagram_shared_bot_follows where world_id=p_world_id and user_id=uid and username=u;end if;
 return jsonb_build_object('following',p_following);
end $$;
create or replace function public.kazahstagram_shared_following(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(u),'[]'::jsonb) into result from (select username as u from public.kazahstagram_shared_bot_follows where world_id=p_world_id and user_id=uid union select lower(m.username) from public.kazahstagram_shared_follows f join public.kazahstagram_shared_members m on m.world_id=f.world_id and m.user_id=f.target_id where f.world_id=p_world_id and f.follower_id=uid) a;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_bot_profile(uuid,text),public.kazahstagram_shared_bot_follow(uuid,text,boolean),public.kazahstagram_shared_following(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_bot_profile(uuid,text),public.kazahstagram_shared_bot_follow(uuid,text,boolean),public.kazahstagram_shared_following(uuid) to authenticated;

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
    insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body,bot_name,bot_username,bot_bio,bot_followers,bot_is_news) values(p_world_id,p_actor_id,gen_random_uuid(),t,n,u,left(btrim(coalesce(item->>'bio','')),200),case when coalesce(item->>'followers','') ~ '^[0-9]{1,9}$' then least((item->>'followers')::integer,100000000) else 0 end,coalesce(item->'is_news'='true'::jsonb,false));
    written:=written+1;
  end loop;
  if written=0 then update public.kazahstagram_shared_ai_batches set state='failed',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;return jsonb_build_object('error','Нейросеть не создала подходящих постов.'); end if;
  update public.kazahstagram_shared_ai_batches set state='done',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;
  return jsonb_build_object('status','done','count',written);
end $$;


create or replace function public.kazahstagram_shared_comment_ai_finish(p_world_id uuid,p_post_id uuid,p_actor_id uuid,p_attempt_id uuid,p_comments jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare job public.kazahstagram_shared_comment_jobs%rowtype; item jsonb; n text; u text; t text; written integer:=0;
begin
 select * into job from public.kazahstagram_shared_comment_jobs where world_id=p_world_id and post_id=p_post_id for update;
 if not found then return jsonb_build_object('error','Запрос не найден.');end if;
 if job.state='done' then return jsonb_build_object('status','done');end if;
 if job.state<>'processing' or job.attempt_id is distinct from p_attempt_id or job.actor_id<>p_actor_id then return jsonb_build_object('error','Запрос уже повторяется.');end if;
 perform 1 from public.kazahstagram_shared_worlds where id=p_world_id for update;
 if jsonb_typeof(p_comments) is distinct from 'array' then return jsonb_build_object('error','Неверные комментарии.');end if;
 if jsonb_array_length(p_comments)>30 then return jsonb_build_object('error','Слишком много комментариев.');end if;
 for item in select * from jsonb_array_elements(p_comments) loop
  n:=btrim(item->>'name');u:=regexp_replace(btrim(item->>'username'),'^@+','');t:=btrim(item->>'text');
  if n is null or char_length(n) not between 1 and 60 or u is null or u !~ '^[[:alnum:]_]{1,40}$' or t is null or char_length(t) not between 1 and 500 then continue;end if;
  if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) then continue;end if;
  insert into public.kazahstagram_shared_comments(world_id,post_id,author_id,client_id,body,bot_name,bot_username,bot_bio,bot_followers) values(p_world_id,p_post_id,p_actor_id,gen_random_uuid(),t,n,u,left(btrim(coalesce(item->>'bio','')),200),case when coalesce(item->>'followers','') ~ '^[0-9]{1,9}$' then least((item->>'followers')::integer,100000000) else 0 end);written:=written+1;
 end loop;
 if written=0 then update public.kazahstagram_shared_comment_jobs set state='failed',updated_at=now() where post_id=p_post_id;return jsonb_build_object('error','Нейросеть не создала подходящих комментариев.');end if;
 update public.kazahstagram_shared_comment_jobs set state='done',updated_at=now() where post_id=p_post_id;
 return jsonb_build_object('status','done','count',written);
end $$;

revoke all on function public.kazahstagram_shared_ai_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_comment_ai_finish(uuid,uuid,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_ai_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_comment_ai_finish(uuid,uuid,uuid,uuid,jsonb) to service_role;

create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'is_mine',p.bot_name is null and p.author_id=uid,'is_ai',p.bot_name is not null,'is_news',coalesce(p.bot_is_news,false),
    'likes',(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),
    'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),
    'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;

revoke all on function public.kazahstagram_shared_feed(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_feed(uuid) to authenticated;

-- Source: 20261221000000_shared_bookmarks.sql
-- Each member has a separate list of saved posts and comments.
create table if not exists public.kazahstagram_shared_bookmarks (
 world_id uuid not null,user_id uuid not null,kind text not null check(kind in ('post','comment')),
 post_id uuid references public.kazahstagram_shared_posts(id) on delete cascade,
 comment_id uuid references public.kazahstagram_shared_comments(id) on delete cascade,
 created_at timestamptz not null default now(),
 foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
 check((kind='post' and post_id is not null and comment_id is null) or (kind='comment' and comment_id is not null and post_id is null))
);
create unique index if not exists shared_bookmark_post_unique on public.kazahstagram_shared_bookmarks(world_id,user_id,post_id) where kind='post';
create unique index if not exists shared_bookmark_comment_unique on public.kazahstagram_shared_bookmarks(world_id,user_id,comment_id) where kind='comment';
alter table public.kazahstagram_shared_bookmarks enable row level security;
revoke all on public.kazahstagram_shared_bookmarks from public,anon,authenticated;
create or replace function public.kazahstagram_shared_bookmark_set(p_world_id uuid,p_kind text,p_id uuid,p_saved boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 if p_saved is null or p_kind is null or p_kind not in ('post','comment') or not ((p_kind='post' and exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_id)) or (p_kind='comment' and exists(select 1 from public.kazahstagram_shared_comments where world_id=p_world_id and id=p_id))) then return jsonb_build_object('error','Публикация недоступна.');end if;
 if p_saved then insert into public.kazahstagram_shared_bookmarks(world_id,user_id,kind,post_id,comment_id) values(p_world_id,uid,p_kind,case when p_kind='post' then p_id end,case when p_kind='comment' then p_id end) on conflict do nothing;
 else delete from public.kazahstagram_shared_bookmarks where world_id=p_world_id and user_id=uid and kind=p_kind and (post_id=p_id or comment_id=p_id);end if;
 return jsonb_build_object('saved',p_saved);
end $$;
create or replace function public.kazahstagram_shared_bookmarks_list(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('kind',b.kind,'id',coalesce(c.id,p.id),'text',coalesce(c.body,p.body),'name',coalesce(c.bot_name,cm.name,p.bot_name,pm.name),'username',coalesce(c.bot_username,cm.username,p.bot_username,pm.username),'post',jsonb_build_object('id',p.id,'text',p.body,'name',coalesce(p.bot_name,pm.name),'username',coalesce(p.bot_username,pm.username),'is_ai',p.bot_name is not null,'is_mine',p.bot_name is null and p.author_id=uid)) order by b.created_at desc),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_bookmarks where world_id=p_world_id and user_id=uid order by created_at desc) b
 left join public.kazahstagram_shared_comments c on c.id=b.comment_id and c.world_id=b.world_id
 join public.kazahstagram_shared_posts p on p.id=coalesce(b.post_id,c.post_id) and p.world_id=b.world_id
 join public.kazahstagram_shared_members pm on pm.world_id=p.world_id and pm.user_id=p.author_id
 left join public.kazahstagram_shared_members cm on cm.world_id=c.world_id and cm.user_id=c.author_id;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_bookmark_set(uuid,text,uuid,boolean),public.kazahstagram_shared_bookmarks_list(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_bookmark_set(uuid,text,uuid,boolean),public.kazahstagram_shared_bookmarks_list(uuid) to authenticated;

-- Source: 20261222000000_shared_comment_likes.sql
-- Comment reactions are scoped to a shared world, and each user has one like.
create table if not exists public.kazahstagram_shared_comment_likes (
 world_id uuid not null,comment_id uuid not null references public.kazahstagram_shared_comments(id) on delete cascade,user_id uuid not null,
 primary key(comment_id,user_id),foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_comment_likes enable row level security;
revoke all on public.kazahstagram_shared_comment_likes from public,anon,authenticated;
create or replace function public.kazahstagram_shared_comment_like(p_world_id uuid,p_comment_id uuid,p_liked boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) or not exists(select 1 from public.kazahstagram_shared_comments where world_id=p_world_id and id=p_comment_id) then return jsonb_build_object('error','Комментарий недоступен.');end if;
 if p_liked is null then return jsonb_build_object('error','Не выбрано действие.');end if;
 if p_liked then insert into public.kazahstagram_shared_comment_likes(world_id,comment_id,user_id) values(p_world_id,p_comment_id,uid) on conflict do nothing;
 else delete from public.kazahstagram_shared_comment_likes where world_id=p_world_id and comment_id=p_comment_id and user_id=uid;end if;
 return jsonb_build_object('liked',p_liked);
end $$;
revoke all on function public.kazahstagram_shared_comment_like(uuid,uuid,boolean) from public,anon;
grant execute on function public.kazahstagram_shared_comment_like(uuid,uuid,boolean) to authenticated;

create or replace function public.kazahstagram_shared_comments_list(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_post_id) then return jsonb_build_object('error','Пост недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'text',c.body,'name',coalesce(c.bot_name,m.name),'username',coalesce(c.bot_username,m.username),'is_mine',c.bot_name is null and c.author_id=uid,'is_ai',c.bot_name is not null,'created_at',c.created_at,'likes',(select count(*) from public.kazahstagram_shared_comment_likes l where l.comment_id=c.id),'liked',exists(select 1 from public.kazahstagram_shared_comment_likes l where l.comment_id=c.id and l.user_id=uid)) order by c.created_at,c.id),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_comments where post_id=p_post_id and world_id=p_world_id order by created_at desc,id desc limit 100) c join public.kazahstagram_shared_members m on m.world_id=c.world_id and m.user_id=c.author_id;
 return result;
end $$;

revoke all on function public.kazahstagram_shared_comments_list(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_comments_list(uuid,uuid) to authenticated;

-- Source: 20261223000000_shared_reply_posts.sql
-- Replies are separate shared posts pointing to a source in the same world.
alter table public.kazahstagram_shared_posts add column if not exists reply_to uuid references public.kazahstagram_shared_posts(id) on delete set null;
create or replace function public.kazahstagram_shared_publish_reply(p_world_id uuid,p_client_id uuid,p_text text,p_reply_to uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); clean text:=btrim(p_text); saved public.kazahstagram_shared_posts%rowtype;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 if p_client_id is null or clean is null or char_length(clean) not between 1 and 2000 or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_reply_to) then return jsonb_build_object('error','Проверь текст и исходный пост.');end if;
 insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body,reply_to) values(p_world_id,uid,p_client_id,clean,p_reply_to) on conflict(world_id,author_id,client_id) do nothing;
 select * into saved from public.kazahstagram_shared_posts where world_id=p_world_id and author_id=uid and client_id=p_client_id;
 if saved.body<>clean or saved.reply_to is distinct from p_reply_to then return jsonb_build_object('error','Этот запрос уже использован для другого поста.');end if;
 return jsonb_build_object('id',saved.id);
end $$;
revoke all on function public.kazahstagram_shared_publish_reply(uuid,uuid,text,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_publish_reply(uuid,uuid,text,uuid) to authenticated;

create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'is_mine',p.bot_name is null and p.author_id=uid,'is_ai',p.bot_name is not null,'is_news',coalesce(p.bot_is_news,false),'reply_to',(select jsonb_build_object('id',r.id,'text',r.body,'name',coalesce(r.bot_name,rm.name),'username',coalesce(r.bot_username,rm.username)) from public.kazahstagram_shared_posts r join public.kazahstagram_shared_members rm on rm.world_id=r.world_id and rm.user_id=r.author_id where r.id=p.reply_to and r.world_id=p.world_id),
    'likes',(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),
    'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),
    'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;


revoke all on function public.kazahstagram_shared_feed(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_feed(uuid) to authenticated;

create or replace function public.kazahstagram_shared_publish(p_world_id uuid, p_client_id uuid, p_text text)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare uid uuid := auth.uid(); post_id uuid; saved_text text; saved_reply uuid; clean_text text := btrim(p_text);
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists (select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  if p_client_id is null or clean_text is null or char_length(clean_text) not between 1 and 2000 then return jsonb_build_object('error','Напиши пост длиной до 2000 символов.'); end if;
  insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body) values(p_world_id,uid,p_client_id,clean_text)
    on conflict (world_id,author_id,client_id) do nothing;
  select id,body,reply_to into post_id,saved_text,saved_reply from public.kazahstagram_shared_posts where world_id=p_world_id and author_id=uid and client_id=p_client_id;
  if saved_text <> clean_text or saved_reply is not null then return jsonb_build_object('error','Этот запрос уже использован для другого поста.'); end if;
  return jsonb_build_object('id',post_id);
end $$;

revoke all on function public.kazahstagram_shared_publish(uuid,uuid,text) from public,anon;
grant execute on function public.kazahstagram_shared_publish(uuid,uuid,text) to authenticated;

-- Source: 20261224000000_shared_ai_followups.sql
-- Optional delayed follow-up remains private to the AI character's owner.
alter table public.kazahstagram_shared_ai_turns add column if not exists follow_up text;
alter table public.kazahstagram_shared_ai_turns add column if not exists follow_up_due timestamptz;
create or replace function public.kazahstagram_shared_ai_chat_finish_followup(p_world_id uuid,p_character_id uuid,p_client_id uuid,p_reply text,p_delta integer,p_follow_up text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();turn public.kazahstagram_shared_ai_turns%rowtype;result jsonb;clean text:=btrim(coalesce(p_follow_up,''));
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 perform 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and user_id=uid for update;
 if not found then return jsonb_build_object('error','Персонаж недоступен.');end if;
 select * into turn from public.kazahstagram_shared_ai_turns where character_id=p_character_id and client_id=p_client_id for update;
 if not found then return jsonb_build_object('error','Сообщение не найдено.');end if;
 if turn.reply is not null then return jsonb_build_object('status','done','reply',turn.reply);end if;
 if char_length(clean)>1000 then return jsonb_build_object('error','Слишком длинное дополнительное сообщение.');end if;
 result:=public.kazahstagram_shared_ai_chat_finish(p_world_id,p_character_id,p_client_id,p_reply,p_delta);
 if result->>'status'='done' and clean<>'' then update public.kazahstagram_shared_ai_turns set follow_up=clean,follow_up_due=now()+interval '30 seconds' where id=turn.id;end if;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_ai_chat_finish_followup(uuid,uuid,uuid,text,integer,text) from public,anon;
grant execute on function public.kazahstagram_shared_ai_chat_finish_followup(uuid,uuid,uuid,text,integer,text) to authenticated;

create or replace function public.kazahstagram_shared_ai_chat(p_world_id uuid,p_character_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Персонаж недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('client_id',t.client_id,'text',t.player_text,'reply',t.reply,'forward',t.forward_data,'note',t.forward_note,'follow_up',case when t.follow_up_due<=now() then t.follow_up else null end) order by t.created_at,t.id),'[]'::jsonb) into result from (select * from public.kazahstagram_shared_ai_turns where character_id=p_character_id order by created_at desc,id desc limit 50) t;
 return result;
end $$;

revoke all on function public.kazahstagram_shared_ai_chat(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_ai_chat(uuid,uuid) to authenticated;

-- Source: 20261225000000_shared_comment_responses.sql
-- A player comment has at most one AI response batch; only the author can request it.
create table if not exists public.kazahstagram_shared_comment_response_jobs (
 comment_id uuid primary key references public.kazahstagram_shared_comments(id) on delete cascade,
 world_id uuid not null,actor_id uuid not null,attempt_id uuid not null default gen_random_uuid(),
 state text not null check(state in ('processing','done','failed')),updated_at timestamptz not null default now(),
 foreign key(world_id,actor_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_comment_response_jobs enable row level security;
revoke all on public.kazahstagram_shared_comment_response_jobs from public,anon,authenticated;
create or replace function public.kazahstagram_shared_comment_response_claim(p_world_id uuid,p_comment_id uuid,p_actor_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare job public.kazahstagram_shared_comment_response_jobs%rowtype;c public.kazahstagram_shared_comments%rowtype;inserted integer;
begin
 select * into c from public.kazahstagram_shared_comments where world_id=p_world_id and id=p_comment_id and author_id=p_actor_id and bot_name is null;
 if not found or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) then return jsonb_build_object('error','Комментарий недоступен.');end if;
 insert into public.kazahstagram_shared_comment_response_jobs(world_id,comment_id,actor_id,state) values(p_world_id,p_comment_id,p_actor_id,'processing') on conflict do nothing;
 get diagnostics inserted=row_count;select * into job from public.kazahstagram_shared_comment_response_jobs where comment_id=p_comment_id for update;
 if job.state='done' then return jsonb_build_object('status','done');end if;
 if inserted=1 then return jsonb_build_object('status','claimed','attempt_id',job.attempt_id,'post_id',c.post_id,'text',c.body);end if;
 if job.state='failed' or job.updated_at<now()-interval '90 seconds' then update public.kazahstagram_shared_comment_response_jobs set state='processing',attempt_id=gen_random_uuid(),updated_at=now() where comment_id=p_comment_id returning * into job;return jsonb_build_object('status','claimed','attempt_id',job.attempt_id,'post_id',c.post_id,'text',c.body);end if;
 return jsonb_build_object('status','processing');
end $$;
create or replace function public.kazahstagram_shared_comment_response_finish(p_world_id uuid,p_comment_id uuid,p_actor_id uuid,p_attempt_id uuid,p_comments jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare job public.kazahstagram_shared_comment_response_jobs%rowtype;post uuid;item jsonb;n text;u text;t text;written integer:=0;
begin
 select * into job from public.kazahstagram_shared_comment_response_jobs where world_id=p_world_id and comment_id=p_comment_id for update;
 if not found then return jsonb_build_object('error','Запрос не найден.');end if;
 if job.state='done' then return jsonb_build_object('status','done');end if;
 if job.state<>'processing' or job.attempt_id is distinct from p_attempt_id or job.actor_id<>p_actor_id then return jsonb_build_object('error','Запрос уже повторяется.');end if;
 select post_id into post from public.kazahstagram_shared_comments where id=p_comment_id and world_id=p_world_id and author_id=p_actor_id and bot_name is null;
 if post is null then return jsonb_build_object('error','Комментарий недоступен.');end if;
 perform 1 from public.kazahstagram_shared_worlds where id=p_world_id for update;
 if jsonb_typeof(p_comments) is distinct from 'array' then return jsonb_build_object('error','Неверные комментарии.');end if;
 if jsonb_array_length(p_comments)>30 then return jsonb_build_object('error','Неверные комментарии.');end if;
 for item in select * from jsonb_array_elements(p_comments) loop
  n:=btrim(item->>'name');u:=regexp_replace(btrim(item->>'username'),'^@+','');t:=btrim(item->>'text');
  if n is null or char_length(n) not between 1 and 60 or u is null or u !~ '^[[:alnum:]_]{1,40}$' or t is null or char_length(t) not between 1 and 500 then continue;end if;
  if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) then continue;end if;
  insert into public.kazahstagram_shared_comments(world_id,post_id,author_id,client_id,body,bot_name,bot_username,bot_bio,bot_followers) values(p_world_id,post,p_actor_id,gen_random_uuid(),t,n,u,left(btrim(coalesce(item->>'bio','')),200),case when coalesce(item->>'followers','') ~ '^[0-9]{1,9}$' then least((item->>'followers')::integer,100000000) else 0 end);written:=written+1;
 end loop;
 if written=0 then update public.kazahstagram_shared_comment_response_jobs set state='failed',updated_at=now() where comment_id=p_comment_id;return jsonb_build_object('error','Нейросеть не создала подходящих комментариев.');end if;
 update public.kazahstagram_shared_comment_response_jobs set state='done',updated_at=now() where comment_id=p_comment_id;return jsonb_build_object('status','done','count',written);
end $$;
create or replace function public.kazahstagram_shared_comment_response_fail(p_world_id uuid,p_comment_id uuid,p_actor_id uuid,p_attempt_id uuid)
returns void language sql security definer set search_path=pg_catalog,public as $$
 update public.kazahstagram_shared_comment_response_jobs set state='failed',updated_at=now() where world_id=p_world_id and comment_id=p_comment_id and actor_id=p_actor_id and state='processing' and attempt_id=p_attempt_id;
$$;
revoke all on function public.kazahstagram_shared_comment_response_claim(uuid,uuid,uuid),public.kazahstagram_shared_comment_response_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_comment_response_fail(uuid,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_comment_response_claim(uuid,uuid,uuid),public.kazahstagram_shared_comment_response_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_comment_response_fail(uuid,uuid,uuid,uuid) to service_role;

-- Source: 20261226000000_shared_story_context.sql
-- Public world context only: recent posts and public bot profiles, never private chats/goals/events.
create or replace function public.kazahstagram_shared_ai_context(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select jsonb_build_object('name',m.name,'username',m.username,'bio',m.description,'world',w.title,'scenario',w.scenario,
   'own_action',coalesce((select p.body from public.kazahstagram_shared_posts p where p.world_id=p_world_id and p.author_id=uid and p.bot_name is null order by p.created_at desc,p.id desc limit 1),''),
   'recent',coalesce((select jsonb_agg(jsonb_build_object('name',coalesce(p.bot_name,a.name),'username',coalesce(p.bot_username,a.username),'text',p.body) order by p.created_at desc,p.id desc) from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 16) p join public.kazahstagram_shared_members a on a.world_id=p.world_id and a.user_id=p.author_id),'[]'::jsonb),
   'accounts',coalesce((select jsonb_agg(jsonb_build_object('name',x.name,'username',x.username,'bio',x.bio,'is_news',x.is_news,'is_player',x.is_player) order by x.is_player desc,x.sort_date desc,x.username) from (
      select a.name,a.username,a.description as bio,false as is_news,true as is_player,a.joined_at as sort_date from public.kazahstagram_shared_members a where a.world_id=p_world_id
      union all
      select b.bot_name,b.bot_username,coalesce(b.bot_bio,''),coalesce(b.bot_is_news,false),false,b.created_at from (
        select distinct on(lower(bot_username)) bot_name,bot_username,bot_bio,bot_is_news,created_at,id from public.kazahstagram_shared_posts where world_id=p_world_id and bot_username is not null order by lower(bot_username),created_at desc,id desc
      ) b order by is_player desc,sort_date desc limit 20
   ) x),'[]'::jsonb)) into result
 from public.kazahstagram_shared_worlds w join public.kazahstagram_shared_members m on m.world_id=w.id and m.user_id=uid where w.id=p_world_id;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_ai_context(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_ai_context(uuid) to authenticated;

-- Source: 20261227000000_shared_ai_feed_order.sql
-- Preserve generated batch order instead of sorting equal timestamps by random UUID.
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
    insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body,bot_name,bot_username,bot_bio,bot_followers,bot_is_news,created_at) values(p_world_id,p_actor_id,gen_random_uuid(),t,n,u,left(btrim(coalesce(item->>'bio','')),200),case when coalesce(item->>'followers','') ~ '^[0-9]{1,9}$' then least((item->>'followers')::integer,100000000) else 0 end,coalesce(item->'is_news'='true'::jsonb,false),now() - (written * interval '1 microsecond'));
    written:=written+1;
  end loop;
  if written=0 then update public.kazahstagram_shared_ai_batches set state='failed',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;return jsonb_build_object('error','Нейросеть не создала подходящих постов.'); end if;
  update public.kazahstagram_shared_ai_batches set state='done',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;
  return jsonb_build_object('status','done','count',written);
end $$;



revoke all on function public.kazahstagram_shared_ai_finish(uuid,uuid,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_ai_finish(uuid,uuid,uuid,uuid,jsonb) to service_role;

-- Source: 20261228000000_shared_search.sql
-- Membership-checked search across world history, without exposing private data.
create or replace function public.kazahstagram_shared_search(p_world_id uuid,p_query text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();q text:=lower(btrim(coalesce(p_query,'')));result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 if char_length(q) not between 1 and 100 then return jsonb_build_object('error','Введи запрос длиной до 100 символов.');end if;
 select jsonb_build_object(
 'accounts',coalesce((select jsonb_agg(jsonb_build_object('name',a.name,'username',a.username,'is_ai',a.is_ai)) from (select * from (
  select m.name,m.username,false as is_ai from public.kazahstagram_shared_members m where m.world_id=p_world_id and (position(q in lower(m.name))>0 or position(q in lower(m.username))>0)
  union all
  select bot.name,bot.username,true as is_ai from (select distinct on(lower(b.username)) b.name,b.username from (
   select bot_name as name,bot_username as username,created_at,id from public.kazahstagram_shared_posts where world_id=p_world_id and bot_username is not null
   union all select bot_name,bot_username,created_at,id from public.kazahstagram_shared_comments where world_id=p_world_id and bot_username is not null
  ) b where position(q in lower(b.name))>0 or position(q in lower(b.username))>0 order by lower(b.username),b.created_at desc,b.id desc limit 50) bot
 ) combined limit 50) a),'[]'::jsonb),
 'posts',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'text',p.body,'is_ai',p.bot_name is not null,'is_mine',p.bot_name is null and p.author_id=uid) order by p.created_at desc,p.id desc) from (
  select * from public.kazahstagram_shared_posts where world_id=p_world_id and position(q in lower(body))>0 order by created_at desc,id desc limit 50
 ) p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id),'[]'::jsonb)) into result;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_search(uuid,text) from public,anon;
grant execute on function public.kazahstagram_shared_search(uuid,text) to authenticated;

-- Open a specific source from a notification or forwarded message, even if it
-- has fallen out of the latest-100 feed window.
create or replace function public.kazahstagram_shared_post_get(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select jsonb_build_object('id',p.id,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'text',p.body,'is_ai',p.bot_name is not null,'is_mine',p.bot_name is null and p.author_id=uid) into result from public.kazahstagram_shared_posts p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where p.world_id=p_world_id and p.id=p_post_id;
 return coalesce(result,jsonb_build_object('error','Пост недоступен.'));
end $$;
revoke all on function public.kazahstagram_shared_post_get(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_post_get(uuid,uuid) to authenticated;

-- Source: 20261229000000_shared_avatars.sql
-- Shared avatar choice is per world and bot handle, not per post or viewer.
create table if not exists public.kazahstagram_shared_bot_avatars (
 world_id uuid not null references public.kazahstagram_shared_worlds(id) on delete cascade,
 username text not null check(username=lower(username)),
 avatar_id text check(avatar_id is null or avatar_id ~ '^(0[1-9]|[1-5][0-9]|6[0-7])$'),
 primary key(world_id,username)
);
alter table public.kazahstagram_shared_bot_avatars enable row level security;
revoke all on public.kazahstagram_shared_bot_avatars from public,anon,authenticated;

-- Called while the world lock is held, before inserting a newly generated bot.
-- Old accounts are deliberately left unassigned until explicit backfill.
create or replace function public.kazahstagram_shared_avatar_new(p_world_id uuid,p_username text,p_avatar text)
returns void language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=lower(p_username))
 and not exists(select 1 from public.kazahstagram_shared_comments where world_id=p_world_id and lower(bot_username)=lower(p_username)) then
  insert into public.kazahstagram_shared_bot_avatars(world_id,username,avatar_id) values(p_world_id,lower(p_username),case when p_avatar ~ '^(0[1-9]|[1-5][0-9]|6[0-7])$' then p_avatar else null end) on conflict do nothing;
 end if;
end $$;
revoke all on function public.kazahstagram_shared_avatar_new(uuid,text,text) from public,anon,authenticated;

-- Returns only public avatar choices visible to this member. Their personal main
-- characters remain private and are suppressed in their own view.
create or replace function public.kazahstagram_shared_avatars(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('username',a.username,'avatar_id',a.avatar_id)),'[]'::jsonb) into result from public.kazahstagram_shared_bot_avatars a
 where a.world_id=p_world_id and a.avatar_id is not null
 and not exists(select 1 from public.kazahstagram_shared_members m where m.world_id=p_world_id and lower(m.username)=a.username)
 and not exists(select 1 from public.kazahstagram_shared_ai_characters c where c.world_id=p_world_id and c.user_id=uid and lower(c.username)=a.username);
 return result;
end $$;
revoke all on function public.kazahstagram_shared_avatars(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_avatars(uuid) to authenticated;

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
   and not exists(select 1 from public.kazahstagram_shared_ai_characters c where c.world_id=p_world_id and c.user_id=uid and lower(c.username)=lower(x.username))
  order by lower(x.username),x.created_at desc,x.id desc limit 20
 ) b;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_avatar_candidates(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_avatar_candidates(uuid) to authenticated;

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
  if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=u) or exists(select 1 from public.kazahstagram_shared_ai_characters where world_id=p_world_id and user_id=p_actor_id and lower(username)=u) then continue;end if;
  if not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=u) and not exists(select 1 from public.kazahstagram_shared_comments where world_id=p_world_id and lower(bot_username)=u) then continue;end if;
  insert into public.kazahstagram_shared_bot_avatars(world_id,username,avatar_id) values(p_world_id,u,v) on conflict do nothing;
  get diagnostics added=row_count;n:=n+added;
 end loop;
 return jsonb_build_object('status','done','processed',n);
end $$;
revoke all on function public.kazahstagram_shared_avatar_finish(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_avatar_finish(uuid,uuid,jsonb) to service_role;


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
  perform public.kazahstagram_shared_avatar_new(p_world_id,u,item->>'avatar_id');
    insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body,bot_name,bot_username,bot_bio,bot_followers,bot_is_news,created_at) values(p_world_id,p_actor_id,gen_random_uuid(),t,n,u,left(btrim(coalesce(item->>'bio','')),200),case when coalesce(item->>'followers','') ~ '^[0-9]{1,9}$' then least((item->>'followers')::integer,100000000) else 0 end,coalesce(item->'is_news'='true'::jsonb,false),now() - (written * interval '1 microsecond'));
    written:=written+1;
  end loop;
  if written=0 then update public.kazahstagram_shared_ai_batches set state='failed',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;return jsonb_build_object('error','Нейросеть не создала подходящих постов.'); end if;
  update public.kazahstagram_shared_ai_batches set state='done',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;
  return jsonb_build_object('status','done','count',written);
end $$;

create or replace function public.kazahstagram_shared_comment_ai_finish(p_world_id uuid,p_post_id uuid,p_actor_id uuid,p_attempt_id uuid,p_comments jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare job public.kazahstagram_shared_comment_jobs%rowtype; item jsonb; n text; u text; t text; written integer:=0;
begin
 select * into job from public.kazahstagram_shared_comment_jobs where world_id=p_world_id and post_id=p_post_id for update;
 if not found then return jsonb_build_object('error','Запрос не найден.');end if;
 if job.state='done' then return jsonb_build_object('status','done');end if;
 if job.state<>'processing' or job.attempt_id is distinct from p_attempt_id or job.actor_id<>p_actor_id then return jsonb_build_object('error','Запрос уже повторяется.');end if;
 perform 1 from public.kazahstagram_shared_worlds where id=p_world_id for update;
 if jsonb_typeof(p_comments) is distinct from 'array' then return jsonb_build_object('error','Неверные комментарии.');end if;
 if jsonb_array_length(p_comments)>30 then return jsonb_build_object('error','Слишком много комментариев.');end if;
 for item in select * from jsonb_array_elements(p_comments) loop
  n:=btrim(item->>'name');u:=regexp_replace(btrim(item->>'username'),'^@+','');t:=btrim(item->>'text');
  if n is null or char_length(n) not between 1 and 60 or u is null or u !~ '^[[:alnum:]_]{1,40}$' or t is null or char_length(t) not between 1 and 500 then continue;end if;
  if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) then continue;end if;
  perform public.kazahstagram_shared_avatar_new(p_world_id,u,item->>'avatar_id');
  insert into public.kazahstagram_shared_comments(world_id,post_id,author_id,client_id,body,bot_name,bot_username,bot_bio,bot_followers) values(p_world_id,p_post_id,p_actor_id,gen_random_uuid(),t,n,u,left(btrim(coalesce(item->>'bio','')),200),case when coalesce(item->>'followers','') ~ '^[0-9]{1,9}$' then least((item->>'followers')::integer,100000000) else 0 end);written:=written+1;
 end loop;
 if written=0 then update public.kazahstagram_shared_comment_jobs set state='failed',updated_at=now() where post_id=p_post_id;return jsonb_build_object('error','Нейросеть не создала подходящих комментариев.');end if;
 update public.kazahstagram_shared_comment_jobs set state='done',updated_at=now() where post_id=p_post_id;
 return jsonb_build_object('status','done','count',written);
end $$;

create or replace function public.kazahstagram_shared_comment_response_finish(p_world_id uuid,p_comment_id uuid,p_actor_id uuid,p_attempt_id uuid,p_comments jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare job public.kazahstagram_shared_comment_response_jobs%rowtype;post uuid;item jsonb;n text;u text;t text;written integer:=0;
begin
 select * into job from public.kazahstagram_shared_comment_response_jobs where world_id=p_world_id and comment_id=p_comment_id for update;
 if not found then return jsonb_build_object('error','Запрос не найден.');end if;
 if job.state='done' then return jsonb_build_object('status','done');end if;
 if job.state<>'processing' or job.attempt_id is distinct from p_attempt_id or job.actor_id<>p_actor_id then return jsonb_build_object('error','Запрос уже повторяется.');end if;
 select post_id into post from public.kazahstagram_shared_comments where id=p_comment_id and world_id=p_world_id and author_id=p_actor_id and bot_name is null;
 if post is null then return jsonb_build_object('error','Комментарий недоступен.');end if;
 perform 1 from public.kazahstagram_shared_worlds where id=p_world_id for update;
 if jsonb_typeof(p_comments) is distinct from 'array' then return jsonb_build_object('error','Неверные комментарии.');end if;
 if jsonb_array_length(p_comments)>30 then return jsonb_build_object('error','Неверные комментарии.');end if;
 for item in select * from jsonb_array_elements(p_comments) loop
  n:=btrim(item->>'name');u:=regexp_replace(btrim(item->>'username'),'^@+','');t:=btrim(item->>'text');
  if n is null or char_length(n) not between 1 and 60 or u is null or u !~ '^[[:alnum:]_]{1,40}$' or t is null or char_length(t) not between 1 and 500 then continue;end if;
  if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) then continue;end if;
  perform public.kazahstagram_shared_avatar_new(p_world_id,u,item->>'avatar_id');
  insert into public.kazahstagram_shared_comments(world_id,post_id,author_id,client_id,body,bot_name,bot_username,bot_bio,bot_followers) values(p_world_id,post,p_actor_id,gen_random_uuid(),t,n,u,left(btrim(coalesce(item->>'bio','')),200),case when coalesce(item->>'followers','') ~ '^[0-9]{1,9}$' then least((item->>'followers')::integer,100000000) else 0 end);written:=written+1;
 end loop;
 if written=0 then update public.kazahstagram_shared_comment_response_jobs set state='failed',updated_at=now() where comment_id=p_comment_id;return jsonb_build_object('error','Нейросеть не создала подходящих комментариев.');end if;
 update public.kazahstagram_shared_comment_response_jobs set state='done',updated_at=now() where comment_id=p_comment_id;return jsonb_build_object('status','done','count',written);
end $$;
