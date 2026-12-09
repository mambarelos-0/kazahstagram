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
