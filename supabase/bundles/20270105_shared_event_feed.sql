-- A completed event becomes a public, non-interactive story card.
alter table public.kazahstagram_shared_posts add column if not exists event_id uuid references public.kazahstagram_shared_private_events(id) on delete set null;
create unique index if not exists kazahstagram_shared_event_post_unique on public.kazahstagram_shared_posts(event_id) where event_id is not null;
create or replace function public.kazahstagram_shared_event_complete(p_world_id uuid,p_event_id uuid,p_answer text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();e public.kazahstagram_shared_private_events%rowtype;clean text:=btrim(p_answer);post public.kazahstagram_shared_posts%rowtype;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход.');end if;
 select * into e from public.kazahstagram_shared_private_events where world_id=p_world_id and user_id=uid and id=p_event_id for update;
 if not found or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Событие недоступно.');end if;
 if clean is null or char_length(clean) not between 1 and 1800 then return jsonb_build_object('error','Напиши ответ длиной до 1800 символов.');end if;
 if e.answer is not null and e.answer<>clean then return jsonb_build_object('error','Ответ уже сохранён.');end if;
 insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body,event_id) values(p_world_id,uid,e.id,clean,e.id) on conflict(world_id,author_id,client_id) do nothing;
 select * into post from public.kazahstagram_shared_posts where world_id=p_world_id and author_id=uid and client_id=e.id;
 if post.body is distinct from clean or post.event_id is distinct from e.id then return jsonb_build_object('error','Этот ответ уже был сохранён в прежнем формате.');end if;
 update public.kazahstagram_shared_private_events set answer=clean,published=true where id=e.id;
 return jsonb_build_object('status','done','post_id',post.id);
end $$;
revoke all on function public.kazahstagram_shared_event_complete(uuid,uuid,text) from public,anon;
grant execute on function public.kazahstagram_shared_event_complete(uuid,uuid,text) to authenticated;

-- Block direct API attempts as well as UI interactions on event cards.
create or replace function public.kazahstagram_shared_block_event_interaction() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if exists(select 1 from public.kazahstagram_shared_posts where id=new.post_id and event_id is not null) then raise exception 'У события нет лайков и комментариев.';end if;
 return new;
end $$;
revoke all on function public.kazahstagram_shared_block_event_interaction() from public,anon,authenticated;
drop trigger if exists kazahstagram_event_no_likes on public.kazahstagram_shared_likes;
create trigger kazahstagram_event_no_likes before insert or update on public.kazahstagram_shared_likes for each row execute function public.kazahstagram_shared_block_event_interaction();
drop trigger if exists kazahstagram_event_no_comments on public.kazahstagram_shared_comments;
create trigger kazahstagram_event_no_comments before insert or update on public.kazahstagram_shared_comments for each row execute function public.kazahstagram_shared_block_event_interaction();

-- Both jobs are committed together, so an uncertain retry cannot duplicate posts or relationship changes.
create or replace function public.kazahstagram_shared_event_finish(p_world_id uuid,p_actor_id uuid,p_event_id uuid,p_attempt_id uuid,p_relationship_attempt uuid,p_posts jsonb,p_changes jsonb,p_virality numeric)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare result jsonb; rel jsonb;
begin
 if p_relationship_attempt is not null then
  rel:=public.kazahstagram_shared_event_relationship_finish(p_world_id,p_event_id,p_actor_id,p_relationship_attempt,p_changes);
  if rel->>'status' is distinct from 'done' then raise exception 'Не удалось сохранить отношения.';end if;
 end if;
 result:=public.kazahstagram_shared_ai_finish_audience(p_world_id,p_actor_id,p_event_id,p_attempt_id,p_posts,p_virality,true);
 if result->>'status' is distinct from 'done' then raise exception 'Не удалось сохранить реакции.';end if;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_event_finish(uuid,uuid,uuid,uuid,uuid,jsonb,jsonb,numeric) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_event_finish(uuid,uuid,uuid,uuid,uuid,jsonb,jsonb,numeric) to service_role;

create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'is_mine',p.bot_name is null and p.author_id=uid,'is_ai',p.bot_name is not null,'is_event',p.event_id is not null,'event_title',(select e.title from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'event_description',(select e.description from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'is_news',coalesce(p.bot_is_news,false),'reply_to',(select jsonb_build_object('id',r.id,'text',r.body,'name',coalesce(r.bot_name,rm.name),'username',coalesce(r.bot_username,rm.username)) from public.kazahstagram_shared_posts r join public.kazahstagram_shared_members rm on rm.world_id=r.world_id and rm.user_id=r.author_id where r.id=p.reply_to and r.world_id=p.world_id),
    'likes',(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),
    'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),
    'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;



-- New event cards publish title and description; older answer-only shares remain private.
create or replace function public.kazahstagram_shared_history(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'is_mine',e.user_id=uid,'published',e.published,'is_public_event',exists(select 1 from public.kazahstagram_shared_posts p where p.event_id=e.id),'author',m.name,'title',case when e.user_id=uid or exists(select 1 from public.kazahstagram_shared_posts p where p.event_id=e.id) then e.title else null end,'description',case when e.user_id=uid or exists(select 1 from public.kazahstagram_shared_posts p where p.event_id=e.id) then e.description else null end,'answer',e.answer,'created_at',e.created_at) order by e.created_at desc,e.id desc),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_private_events where world_id=p_world_id and answer is not null and (user_id=uid or published=true) order by created_at desc,id desc limit 100) e join public.kazahstagram_shared_members m on m.world_id=e.world_id and m.user_id=e.user_id;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_history(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_history(uuid) to authenticated;

-- Only the owner of an explicitly published full event may request its reactions.
create or replace function public.kazahstagram_shared_event_for_feed(p_world_id uuid,p_event_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select jsonb_build_object('id',e.id,'title',e.title,'description',e.description,'answer',e.answer,'published',e.published) into result from public.kazahstagram_shared_private_events e where e.world_id=p_world_id and e.id=p_event_id and e.user_id=uid and e.published and e.answer is not null and exists(select 1 from public.kazahstagram_shared_posts p where p.world_id=e.world_id and p.event_id=e.id);
 return coalesce(result,jsonb_build_object('error','Опубликованное событие недоступно.'));
end $$;
revoke all on function public.kazahstagram_shared_event_for_feed(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_event_for_feed(uuid,uuid) to authenticated;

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
 'posts',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'text',p.body,'is_event',p.event_id is not null,'event_title',(select e.title from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'event_description',(select e.description from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'is_ai',p.bot_name is not null,'is_mine',p.bot_name is null and p.author_id=uid) order by p.created_at desc,p.id desc) from (
  select * from public.kazahstagram_shared_posts where world_id=p_world_id and position(q in lower(body))>0 order by created_at desc,id desc limit 50
 ) p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id),'[]'::jsonb)) into result;
 return result;
end $$;

create or replace function public.kazahstagram_shared_post_get(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select jsonb_build_object('id',p.id,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'text',p.body,'is_event',p.event_id is not null,'event_title',(select e.title from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'event_description',(select e.description from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'is_ai',p.bot_name is not null,'is_mine',p.bot_name is null and p.author_id=uid) into result from public.kazahstagram_shared_posts p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where p.world_id=p_world_id and p.id=p_post_id;
 return coalesce(result,jsonb_build_object('error','Пост недоступен.'));
end $$;

create or replace function public.kazahstagram_shared_bookmarks_list(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('kind',b.kind,'id',coalesce(c.id,p.id),'text',coalesce(c.body,p.body),'name',coalesce(c.bot_name,cm.name,p.bot_name,pm.name),'username',coalesce(c.bot_username,cm.username,p.bot_username,pm.username),'post',jsonb_build_object('id',p.id,'text',p.body,'name',coalesce(p.bot_name,pm.name),'username',coalesce(p.bot_username,pm.username),'is_event',p.event_id is not null,'event_title',(select e.title from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'event_description',(select e.description from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'is_ai',p.bot_name is not null,'is_mine',p.bot_name is null and p.author_id=uid)) order by b.created_at desc),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_bookmarks where world_id=p_world_id and user_id=uid order by created_at desc) b
 left join public.kazahstagram_shared_comments c on c.id=b.comment_id and c.world_id=b.world_id
 join public.kazahstagram_shared_posts p on p.id=coalesce(b.post_id,c.post_id) and p.world_id=b.world_id
 join public.kazahstagram_shared_members pm on pm.world_id=p.world_id and pm.user_id=p.author_id
 left join public.kazahstagram_shared_members cm on cm.world_id=c.world_id and cm.user_id=c.author_id;
 return result;
end $$;
