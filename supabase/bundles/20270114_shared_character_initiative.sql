-- Private, rate-limited character-initiated messages. No synthetic player turn.
create table if not exists public.kazahstagram_shared_ai_initiatives (
 id uuid primary key default gen_random_uuid(),
 world_id uuid not null,
 user_id uuid not null references auth.users(id) on delete cascade,
 character_id uuid not null references public.kazahstagram_shared_ai_characters(id) on delete cascade,
 client_id uuid not null,
 body text not null check(char_length(body) between 1 and 1000),
 created_at timestamptz not null default now(),
 read_at timestamptz,
 unique(world_id,user_id,client_id)
);
create index if not exists kazahstagram_shared_initiative_user_time on public.kazahstagram_shared_ai_initiatives(world_id,user_id,created_at desc);
alter table public.kazahstagram_shared_ai_initiatives enable row level security;
revoke all on public.kazahstagram_shared_ai_initiatives from public,anon,authenticated;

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
   select id into c from public.kazahstagram_shared_ai_characters where world_id=p_world_id and user_id=p_actor_id and lower(username)=u;
   if c is not null and not exists(select 1 from public.kazahstagram_shared_ai_initiatives where world_id=p_world_id and user_id=p_actor_id and created_at>now()-interval '24 hours') and not exists(select 1 from public.kazahstagram_shared_ai_initiatives where character_id=c and created_at>now()-interval '48 hours') then
    insert into public.kazahstagram_shared_ai_initiatives(world_id,user_id,character_id,client_id,body) values(p_world_id,p_actor_id,c,p_client_id,body_text) on conflict(world_id,user_id,client_id) do nothing;
   end if;
  end if;
 end if;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_feed_finish_with_initiative(uuid,uuid,uuid,uuid,jsonb,numeric,boolean,jsonb,text,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_feed_finish_with_initiative(uuid,uuid,uuid,uuid,jsonb,numeric,boolean,jsonb,text,jsonb,jsonb) to service_role;

create or replace function public.kazahstagram_shared_ai_initiative_unread(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(distinct character_id),'[]'::jsonb) into result from public.kazahstagram_shared_ai_initiatives where world_id=p_world_id and user_id=uid and read_at is null;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_ai_initiative_unread(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_ai_initiative_unread(uuid) to authenticated;

create or replace function public.kazahstagram_shared_ai_chat(p_world_id uuid,p_character_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Персонаж недоступен.');end if;
 select coalesce(jsonb_agg(x.data order by x.created_at,x.id),'[]'::jsonb) into result from (
  select * from (
   select t.id,t.created_at,jsonb_build_object('client_id',t.client_id,'text',t.player_text,'reply',t.reply,'forward',t.forward_data,'note',t.forward_note,'follow_up',case when t.follow_up_due<=now() then t.follow_up else null end) as data from public.kazahstagram_shared_ai_turns t where t.character_id=p_character_id
   union all
   select i.id,i.created_at,jsonb_build_object('client_id',i.client_id,'text',null,'reply',i.body,'initiative',true) from public.kazahstagram_shared_ai_initiatives i where i.world_id=p_world_id and i.user_id=uid and i.character_id=p_character_id
  ) q order by q.created_at desc,q.id desc limit 50
 ) x;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_ai_chat(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_ai_chat(uuid,uuid) to authenticated;

create or replace function public.kazahstagram_shared_ai_initiative_read(p_world_id uuid,p_character_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Персонаж недоступен.');end if;
 update public.kazahstagram_shared_ai_initiatives set read_at=now() where world_id=p_world_id and user_id=uid and character_id=p_character_id and read_at is null;
 return jsonb_build_object('status','done');
end $$;
revoke all on function public.kazahstagram_shared_ai_initiative_read(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_ai_initiative_read(uuid,uuid) to authenticated;
