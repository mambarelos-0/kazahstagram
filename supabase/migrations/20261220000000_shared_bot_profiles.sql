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
