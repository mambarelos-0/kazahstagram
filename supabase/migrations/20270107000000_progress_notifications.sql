-- Private, server-derived activity; never sends conversations with human players to AI.
create or replace function public.kazahstagram_shared_goal_activity(p_world_id uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(x.text order by x.created_at desc),'[]'::jsonb) into result from (
  select * from (
   select 'Публикация игрока: '||left(p.body,400) as text,p.created_at from public.kazahstagram_shared_posts p where p.world_id=p_world_id and p.author_id=uid and p.bot_name is null
   union all select 'Игрок прокомментировал пост @'||coalesce(p.bot_username,m.username)||' ('||left(p.body,180)||'): '||left(c.body,400),c.created_at from public.kazahstagram_shared_comments c join public.kazahstagram_shared_posts p on p.id=c.post_id join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where c.world_id=p_world_id and c.author_id=uid and c.bot_name is null
   union all select 'Личное событие «'||left(e.title,80)||'», решение: '||left(e.answer,350),e.created_at from public.kazahstagram_shared_private_events e where e.world_id=p_world_id and e.user_id=uid and e.answer is not null
   union all select 'Сообщение AI-персонажу @'||c.username||': '||left(t.player_text,350),t.created_at from public.kazahstagram_shared_ai_turns t join public.kazahstagram_shared_ai_characters c on c.id=t.character_id where c.world_id=p_world_id and c.user_id=uid
  ) a order by created_at desc limit 30
 ) x;return result;
end $$;
revoke all on function public.kazahstagram_shared_goal_activity(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_goal_activity(uuid) to authenticated;

-- Only service-generated goal updates may change the current owner's goals.
create or replace function public.kazahstagram_shared_goal_apply_auto(p_world_id uuid,p_actor_id uuid,p_updates jsonb) returns void language plpgsql security definer set search_path=pg_catalog,public as $$
declare item jsonb;changed integer:=0; n integer;
begin
 if jsonb_typeof(p_updates) is distinct from 'array' or jsonb_array_length(p_updates)>20 then raise exception 'Неверные цели.';end if;
 insert into public.kazahstagram_shared_goal_state(world_id,user_id) values(p_world_id,p_actor_id) on conflict do nothing;
 perform 1 from public.kazahstagram_shared_goal_state where world_id=p_world_id and user_id=p_actor_id for update;
 for item in select * from jsonb_array_elements(p_updates) loop
  if item->>'id' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or item->'completed' is distinct from 'true'::jsonb then continue;end if;
  update public.kazahstagram_shared_goals set completed=true,reason=left(coalesce(item->>'reason',''),500) where world_id=p_world_id and user_id=p_actor_id and id=(item->>'id')::uuid and is_current and not completed;
  get diagnostics n=row_count;changed:=changed+n;
 end loop;
 if changed>0 then update public.kazahstagram_shared_goal_state set version=version+1 where world_id=p_world_id and user_id=p_actor_id;end if;
end $$;
revoke all on function public.kazahstagram_shared_goal_apply_auto(uuid,uuid,jsonb) from public,anon,authenticated;

-- Stable estimates replace the previous fixed five comments for every post.
alter table public.kazahstagram_shared_posts add column if not exists comment_target integer;
create or replace function public.kazahstagram_shared_comment_target() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare audience integer:=0;
begin
 if new.bot_username is not null then audience:=coalesce(new.bot_followers,0);else select ai_audience into audience from public.kazahstagram_shared_members where world_id=new.world_id and user_id=new.author_id;end if;
 new.comment_target:=least(25,greatest(3,3+floor(log(greatest(1,coalesce(audience,0))::numeric)*3)::integer+floor(random()*5)::integer));return new;
end $$;
revoke all on function public.kazahstagram_shared_comment_target() from public,anon,authenticated;
drop trigger if exists kazahstagram_comment_target_new on public.kazahstagram_shared_posts;
create trigger kazahstagram_comment_target_new before insert on public.kazahstagram_shared_posts for each row execute function public.kazahstagram_shared_comment_target();
update public.kazahstagram_shared_posts set comment_target=least(25,greatest(3,3+floor(log(greatest(1,coalesce(bot_followers,0))::numeric)*3)::integer+(abs(hashtext(id::text)::bigint)%5)::integer)) where comment_target is null;

-- One award notification per completed generation, owned by its recipient.
alter table public.kazahstagram_shared_audience_awards add column if not exists gained integer not null default 0;
alter table public.kazahstagram_shared_audience_awards add column if not exists follower_name text;
alter table public.kazahstagram_shared_audience_awards add column if not exists read_at timestamptz;
alter table public.kazahstagram_shared_audience_awards add column if not exists created_at timestamptz not null default now();
create or replace function public.kazahstagram_shared_award_notifications(p_world_id uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',x.client_id,'kind','audience','gain',x.gained,'name',x.follower_name,'read',x.read_at is not null,'created_at',x.created_at) order by x.created_at desc),'[]'::jsonb) into result from (select * from public.kazahstagram_shared_audience_awards where world_id=p_world_id and actor_id=uid and gained>0 order by created_at desc limit 100) x;return result;
end $$;
create or replace function public.kazahstagram_shared_award_read(p_world_id uuid,p_id uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 update public.kazahstagram_shared_audience_awards set read_at=coalesce(read_at,now()) where world_id=p_world_id and actor_id=uid and (p_id is null or client_id=p_id);return jsonb_build_object('status','done');
end $$;
revoke all on function public.kazahstagram_shared_award_notifications(uuid),public.kazahstagram_shared_award_read(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_award_notifications(uuid),public.kazahstagram_shared_award_read(uuid,uuid) to authenticated;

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
   gain:=least(gain,100000000-audience);
   update public.kazahstagram_shared_audience_awards set gained=gain where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;
   update public.kazahstagram_shared_members set ai_audience=least(100000000,ai_audience+gain) where world_id=p_world_id and user_id=p_actor_id;
   update public.kazahstagram_shared_posts set simulated_likes=greatest(coalesce(simulated_likes,0),least(10000000,greatest(1,round((least(100000000,audience+gain)+(select count(*) from public.kazahstagram_shared_follows f where f.world_id=p_world_id and f.target_id=p_actor_id))*0.025)))::integer) where id=(select id from public.kazahstagram_shared_posts where world_id=p_world_id and author_id=p_actor_id and bot_name is null order by created_at desc,id desc limit 1) and event_id is null;
  end if;
 end if;
 return result;
end $$;


create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'is_mine',p.bot_name is null and p.author_id=uid,'is_ai',p.bot_name is not null,'is_event',p.event_id is not null,'event_title',(select e.title from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'event_description',(select e.description from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'is_news',coalesce(p.bot_is_news,false),'reply_to',(select jsonb_build_object('id',r.id,'text',r.body,'name',coalesce(r.bot_name,rm.name),'username',coalesce(r.bot_username,rm.username)) from public.kazahstagram_shared_posts r join public.kazahstagram_shared_members rm on rm.world_id=r.world_id and rm.user_id=r.author_id where r.id=p.reply_to and r.world_id=p.world_id),
    'likes',coalesce(p.simulated_likes,0)+(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),
    'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),
    'comment_target',p.comment_target,'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;





create or replace function public.kazahstagram_shared_comment_context(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select jsonb_build_object('text',p.body,'comment_target',p.comment_target,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username)) into result from public.kazahstagram_shared_posts p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where p.world_id=p_world_id and p.id=p_post_id;
 return coalesce(result,jsonb_build_object('error','Пост недоступен.'));
end $$;


-- Commit AI reactions, goal progress and award metadata in one transaction.
create or replace function public.kazahstagram_shared_feed_finish_progress(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid,p_posts jsonb,p_virality numeric,p_award boolean,p_goal_updates jsonb,p_follower_name text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare r jsonb;state_before text;
begin
 select state into state_before from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id for update;
 r:=public.kazahstagram_shared_ai_finish_audience(p_world_id,p_actor_id,p_client_id,p_attempt_id,p_posts,p_virality,p_award);
 if r->>'status' is distinct from 'done' then raise exception 'Не удалось сохранить реакции.';end if;
 if state_before='processing' then
  perform public.kazahstagram_shared_goal_apply_auto(p_world_id,p_actor_id,coalesce(p_goal_updates,'[]'::jsonb));
  update public.kazahstagram_shared_audience_awards set follower_name=nullif(left(btrim(coalesce(p_follower_name,'')),60),'') where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;
 end if;return r;
end $$;
create or replace function public.kazahstagram_shared_event_finish_progress(p_world_id uuid,p_actor_id uuid,p_event_id uuid,p_attempt_id uuid,p_relationship_attempt uuid,p_posts jsonb,p_changes jsonb,p_virality numeric,p_goal_updates jsonb,p_follower_name text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare r jsonb;state_before text;
begin
 select state into state_before from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_event_id for update;
 r:=public.kazahstagram_shared_event_finish(p_world_id,p_actor_id,p_event_id,p_attempt_id,p_relationship_attempt,p_posts,p_changes,p_virality);
 if r->>'status' is distinct from 'done' then raise exception 'Не удалось сохранить событие.';end if;
 if state_before='processing' then
  perform public.kazahstagram_shared_goal_apply_auto(p_world_id,p_actor_id,coalesce(p_goal_updates,'[]'::jsonb));
  update public.kazahstagram_shared_audience_awards set follower_name=nullif(left(btrim(coalesce(p_follower_name,'')),60),'') where world_id=p_world_id and actor_id=p_actor_id and client_id=p_event_id;
 end if;return r;
end $$;
create or replace function public.kazahstagram_shared_comment_finish_progress(p_world_id uuid,p_comment_id uuid,p_actor_id uuid,p_attempt_id uuid,p_comments jsonb,p_goal_updates jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare r jsonb; state_before text;
begin
 select state into state_before from public.kazahstagram_shared_comment_response_jobs where world_id=p_world_id and comment_id=p_comment_id and actor_id=p_actor_id for update;
 r:=public.kazahstagram_shared_comment_response_finish(p_world_id,p_comment_id,p_actor_id,p_attempt_id,p_comments);
 if r->>'status' is distinct from 'done' then raise exception 'Не удалось сохранить ответы.';end if;
 if state_before='processing' then perform public.kazahstagram_shared_goal_apply_auto(p_world_id,p_actor_id,coalesce(p_goal_updates,'[]'::jsonb));end if;
 return r;
end $$;
revoke all on function public.kazahstagram_shared_feed_finish_progress(uuid,uuid,uuid,uuid,jsonb,numeric,boolean,jsonb,text),public.kazahstagram_shared_event_finish_progress(uuid,uuid,uuid,uuid,uuid,jsonb,jsonb,numeric,jsonb,text),public.kazahstagram_shared_comment_finish_progress(uuid,uuid,uuid,uuid,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_feed_finish_progress(uuid,uuid,uuid,uuid,jsonb,numeric,boolean,jsonb,text),public.kazahstagram_shared_event_finish_progress(uuid,uuid,uuid,uuid,uuid,jsonb,jsonb,numeric,jsonb,text),public.kazahstagram_shared_comment_finish_progress(uuid,uuid,uuid,uuid,jsonb,jsonb) to service_role;
