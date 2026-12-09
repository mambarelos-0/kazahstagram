-- Simulated audience is separate from real player-to-player follows.
alter table public.kazahstagram_shared_members add column if not exists ai_audience integer not null default 0 check (ai_audience between 0 and 100000000);
create table if not exists public.kazahstagram_shared_audience_awards (
 world_id uuid not null, actor_id uuid not null, client_id uuid not null,
 primary key(world_id,actor_id,client_id),
 foreign key(world_id,actor_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_audience_awards enable row level security;
revoke all on public.kazahstagram_shared_audience_awards from public,anon,authenticated;

-- Posts and audience award commit atomically; a completed batch can never award twice.
create or replace function public.kazahstagram_shared_ai_finish_audience(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid,p_posts jsonb,p_virality numeric,p_award boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare result jsonb; batch_state text; audience integer; gain integer;
begin
 select state into batch_state from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id for update;
 if batch_state is null then return jsonb_build_object('error','Запрос не найден.'); end if;
 result:=public.kazahstagram_shared_ai_finish(p_world_id,p_actor_id,p_client_id,p_attempt_id,p_posts);
 if result->>'status'='done' and batch_state='processing' and p_award then
  insert into public.kazahstagram_shared_audience_awards(world_id,actor_id,client_id) values(p_world_id,p_actor_id,p_client_id) on conflict do nothing;
  if found then
   select ai_audience into audience from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id for update;
   gain:=greatest(1,round((4+audience*0.20)*greatest(0.5,least(1.5,coalesce(p_virality,1)))))::integer;
   update public.kazahstagram_shared_members set ai_audience=least(100000000,ai_audience+gain) where world_id=p_world_id and user_id=p_actor_id;
  end if;
 end if;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_ai_finish_audience(uuid,uuid,uuid,uuid,jsonb,numeric,boolean) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_ai_finish_audience(uuid,uuid,uuid,uuid,jsonb,numeric,boolean) to service_role;

create or replace function public.kazahstagram_shared_players(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('name',m.name,'username',m.username,'description',m.description,'is_mine',m.user_id=uid,
 'following',exists(select 1 from public.kazahstagram_shared_follows f where f.world_id=p_world_id and f.follower_id=uid and f.target_id=m.user_id),
 'follows_me',exists(select 1 from public.kazahstagram_shared_follows f where f.world_id=p_world_id and f.follower_id=m.user_id and f.target_id=uid),
 'followers',m.ai_audience+(select count(*) from public.kazahstagram_shared_follows f where f.world_id=p_world_id and f.target_id=m.user_id)) order by m.joined_at,m.username),'[]'::jsonb) into result from public.kazahstagram_shared_members m where m.world_id=p_world_id;
 return result;
end $$;

create or replace function public.kazahstagram_shared_notification_read(p_world_id uuid,p_notification_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 update public.kazahstagram_shared_notifications set read_at=coalesce(read_at,now()) where world_id=p_world_id and recipient_id=uid and id=p_notification_id;
 if not found then return jsonb_build_object('error','Уведомление недоступно.');end if;
 return jsonb_build_object('status','done');
end $$;
revoke all on function public.kazahstagram_shared_notification_read(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_notification_read(uuid,uuid) to authenticated;
