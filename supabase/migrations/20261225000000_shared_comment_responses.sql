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
