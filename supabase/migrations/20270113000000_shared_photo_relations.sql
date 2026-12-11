-- Requires migrations through 20270107. Does not overwrite photo quota rules.
create or replace function public.kazahstagram_shared_ai_finish(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid,p_posts jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare batch public.kazahstagram_shared_ai_batches%rowtype; item jsonb; n text; u text; t text; written integer:=0; post_ids uuid[]:=array[]::uuid[]; created_post uuid;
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
    insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body,bot_name,bot_username,bot_bio,bot_followers,bot_is_news,created_at) values(p_world_id,p_actor_id,gen_random_uuid(),t,n,u,left(btrim(coalesce(item->>'bio','')),200),case when coalesce(item->>'followers','') ~ '^[0-9]{1,9}$' then least((item->>'followers')::integer,100000000) else 0 end,coalesce(item->'is_news'='true'::jsonb,false),now() - (written * interval '1 microsecond')) returning id into created_post;
    post_ids:=array_append(post_ids,created_post);
    written:=written+1;
  end loop;
  if written=0 then update public.kazahstagram_shared_ai_batches set state='failed',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;return jsonb_build_object('error','Нейросеть не создала подходящих постов.'); end if;
  update public.kazahstagram_shared_ai_batches set state='done',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;
  return jsonb_build_object('status','done','count',written,'post_ids',to_jsonb(post_ids));
end $$;


-- Commit player-post relationship changes exactly once, in the feed transaction.
create or replace function public.kazahstagram_shared_feed_finish_with_relationships(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid,p_posts jsonb,p_virality numeric,p_award boolean,p_goal_updates jsonb,p_follower_name text,p_changes jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare r jsonb;state_before text;item jsonb;u text;delta integer;seen text[]:='{}';
begin
 select state into state_before from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id for update;
 if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_array_length(p_changes)>20 then raise exception 'Неверные изменения отношений.';end if;
 r:=public.kazahstagram_shared_feed_finish_progress(p_world_id,p_actor_id,p_client_id,p_attempt_id,p_posts,p_virality,p_award,p_goal_updates,p_follower_name);
 if r->>'status' is distinct from 'done' then raise exception 'Не удалось сохранить реакции.';end if;
 if state_before='processing' and p_award then
  for item in select * from jsonb_array_elements(p_changes) loop
   u:=lower(btrim(item->>'username'));if u is null or u=any(seen) or coalesce(item->>'delta','') !~ '^(-?[0-5])$' then continue;end if;
   seen:=array_append(seen,u);delta:=(item->>'delta')::integer;
   update public.kazahstagram_shared_ai_characters set relationship=greatest(-100,least(100,relationship+delta)) where world_id=p_world_id and user_id=p_actor_id and lower(username)=u;
  end loop;
 end if;
 return r;
end $$;
revoke all on function public.kazahstagram_shared_feed_finish_with_relationships(uuid,uuid,uuid,uuid,jsonb,numeric,boolean,jsonb,text,jsonb) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_feed_finish_with_relationships(uuid,uuid,uuid,uuid,jsonb,numeric,boolean,jsonb,text,jsonb) to service_role;
