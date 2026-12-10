-- Requires all migrations through 20270107. Raised per-player photo quota and return newly saved public post IDs.
create or replace function public.kazahstagram_image_claim(p_actor_id uuid,p_world_type text,p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare post jsonb;title text;author text;content text;job uuid;path text;existing public.kazahstagram_post_images%rowtype;
begin
 if p_actor_id is null or p_world_type is null or p_world_type not in ('single','shared') or p_world_id is null or p_post_id is null then return jsonb_build_object('error','Неверный запрос.');end if;
 if p_world_type='single' then
  select w.title,x into title,post from public.kazahstagram_worlds w cross join lateral jsonb_array_elements(case when jsonb_typeof(w.data->'feed')='array' then w.data->'feed' else '[]'::jsonb end) with ordinality f(x,n)
   where w.id=p_world_id and w.owner_id=p_actor_id and n<=50 and x->>'id'=p_post_id::text and x->'generated'='true'::jsonb and coalesce(x->'isUser','false'::jsonb)<>'true'::jsonb limit 1;
  content:=post->>'text';author:=post->>'name';
 else
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) then return jsonb_build_object('error','Мир недоступен.');end if;
  select w.title,p.body,p.bot_name into title,content,author from public.kazahstagram_shared_worlds w join lateral (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 50) p on p.world_id=w.id where w.id=p_world_id and p.id=p_post_id and p.bot_name is not null;
 end if;
 if title is null or content is null or btrim(content)='' then return jsonb_build_object('error','Пост недоступен.');end if;
 perform pg_advisory_xact_lock(hashtextextended(p_actor_id::text,0));
 select * into existing from public.kazahstagram_post_images where world_type=p_world_type and world_id=p_world_id and post_id=p_post_id;
 if found then return jsonb_build_object('status','existing','state',existing.state);end if;
 if (select count(*) from public.kazahstagram_post_images where actor_id=p_actor_id and created_at>now()-interval '24 hours')>=10 then return jsonb_build_object('status','limit');end if;
 job:=gen_random_uuid();path:=p_world_type||'/'||p_world_id::text||'/'||job::text||'.jpg';
 insert into public.kazahstagram_post_images(id,world_type,world_id,post_id,actor_id,state,object_path) values(job,p_world_type,p_world_id,p_post_id,p_actor_id,'generating',path) on conflict(world_type,world_id,post_id) do nothing;
 if not found then return jsonb_build_object('status','existing');end if;
 return jsonb_build_object('status','claimed','id',job,'path',path,'text',left(content,1200));
end $$;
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

