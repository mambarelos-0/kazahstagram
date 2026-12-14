-- A new player post gives a small, one-time chance of renewed discussion on that player's pin.
create table if not exists public.kazahstagram_pinned_reply_jobs(source_id uuid primary key references public.kazahstagram_shared_posts(id) on delete cascade,world_id uuid not null,actor_id uuid not null,target_id uuid not null,state text not null check(state in ('processing','skipped','done')));
alter table public.kazahstagram_pinned_reply_jobs enable row level security;
revoke all on public.kazahstagram_pinned_reply_jobs from public,anon,authenticated;
create or replace function public.kazahstagram_pinned_reply_claim(p_world_id uuid,p_actor_id uuid,p_source_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare target uuid;post record;chosen boolean;
begin
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) or not exists(select 1 from public.kazahstagram_shared_posts where id=p_source_id and world_id=p_world_id and author_id=p_actor_id and bot_name is null and event_id is null and created_at>now()-interval '10 minutes') then return jsonb_build_object('error','Пост недоступен.');end if;
 select post_id into target from public.kazahstagram_shared_pins where world_id=p_world_id and user_id=p_actor_id;
 if target is null or target=p_source_id then return jsonb_build_object('status','skipped');end if;
 chosen:=random()<0.2;
 insert into public.kazahstagram_pinned_reply_jobs(source_id,world_id,actor_id,target_id,state) values(p_source_id,p_world_id,p_actor_id,target,case when chosen then 'processing' else 'skipped' end) on conflict do nothing;
 if not found then return jsonb_build_object('status','done');end if;
 if not chosen then return jsonb_build_object('status','skipped');end if;
 select p.body,m.name,m.username into post from public.kazahstagram_shared_posts p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where p.id=target and p.world_id=p_world_id;
 return jsonb_build_object('status','claimed','post_id',target,'text',post.body,'name',post.name,'username',post.username,'count',1+floor(random()*2)::int);
end $$;
create or replace function public.kazahstagram_pinned_reply_finish(p_world_id uuid,p_actor_id uuid,p_source_id uuid,p_comments jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare j public.kazahstagram_pinned_reply_jobs%rowtype;item jsonb;n text;u text;t text;written int:=0;
begin
 select * into j from public.kazahstagram_pinned_reply_jobs where source_id=p_source_id and world_id=p_world_id and actor_id=p_actor_id for update;
 if not found or j.state<>'processing' then return jsonb_build_object('status','done');end if;
 update public.kazahstagram_pinned_reply_jobs set state='done' where source_id=p_source_id;
 if jsonb_typeof(p_comments)<>'array' then return jsonb_build_object('status','done');end if;
 perform 1 from public.kazahstagram_shared_worlds where id=p_world_id for update;
 for item in select * from jsonb_array_elements(p_comments) limit 2 loop
  n:=btrim(item->>'name');u:=regexp_replace(btrim(item->>'username'),'^@+','');t:=btrim(item->>'text');
  if n is null or char_length(n) not between 1 and 60 or u is null or u !~ '^[[:alnum:]_]{1,40}$' or t is null or char_length(t) not between 1 and 500 or exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) then continue;end if;
  insert into public.kazahstagram_shared_comments(world_id,post_id,author_id,client_id,body,bot_name,bot_username) values(p_world_id,j.target_id,p_actor_id,gen_random_uuid(),t,n,u);written:=written+1;
 end loop;
 return jsonb_build_object('status','done','count',written);
end $$;
revoke all on function public.kazahstagram_pinned_reply_claim(uuid,uuid,uuid),public.kazahstagram_pinned_reply_finish(uuid,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.kazahstagram_pinned_reply_claim(uuid,uuid,uuid),public.kazahstagram_pinned_reply_finish(uuid,uuid,uuid,jsonb) to service_role;
