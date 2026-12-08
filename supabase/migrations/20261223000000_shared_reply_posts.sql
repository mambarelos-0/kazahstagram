-- Replies are separate shared posts pointing to a source in the same world.
alter table public.kazahstagram_shared_posts add column if not exists reply_to uuid references public.kazahstagram_shared_posts(id) on delete set null;
create or replace function public.kazahstagram_shared_publish_reply(p_world_id uuid,p_client_id uuid,p_text text,p_reply_to uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); clean text:=btrim(p_text); saved public.kazahstagram_shared_posts%rowtype;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 if p_client_id is null or clean is null or char_length(clean) not between 1 and 2000 or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_reply_to) then return jsonb_build_object('error','Проверь текст и исходный пост.');end if;
 insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body,reply_to) values(p_world_id,uid,p_client_id,clean,p_reply_to) on conflict(world_id,author_id,client_id) do nothing;
 select * into saved from public.kazahstagram_shared_posts where world_id=p_world_id and author_id=uid and client_id=p_client_id;
 if saved.body<>clean or saved.reply_to is distinct from p_reply_to then return jsonb_build_object('error','Этот запрос уже использован для другого поста.');end if;
 return jsonb_build_object('id',saved.id);
end $$;
revoke all on function public.kazahstagram_shared_publish_reply(uuid,uuid,text,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_publish_reply(uuid,uuid,text,uuid) to authenticated;

create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'is_mine',p.bot_name is null and p.author_id=uid,'is_ai',p.bot_name is not null,'is_news',coalesce(p.bot_is_news,false),'reply_to',(select jsonb_build_object('id',r.id,'text',r.body,'name',coalesce(r.bot_name,rm.name),'username',coalesce(r.bot_username,rm.username)) from public.kazahstagram_shared_posts r join public.kazahstagram_shared_members rm on rm.world_id=r.world_id and rm.user_id=r.author_id where r.id=p.reply_to and r.world_id=p.world_id),
    'likes',(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),
    'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),
    'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;


revoke all on function public.kazahstagram_shared_feed(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_feed(uuid) to authenticated;

create or replace function public.kazahstagram_shared_publish(p_world_id uuid, p_client_id uuid, p_text text)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare uid uuid := auth.uid(); post_id uuid; saved_text text; saved_reply uuid; clean_text text := btrim(p_text);
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists (select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  if p_client_id is null or clean_text is null or char_length(clean_text) not between 1 and 2000 then return jsonb_build_object('error','Напиши пост длиной до 2000 символов.'); end if;
  insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body) values(p_world_id,uid,p_client_id,clean_text)
    on conflict (world_id,author_id,client_id) do nothing;
  select id,body,reply_to into post_id,saved_text,saved_reply from public.kazahstagram_shared_posts where world_id=p_world_id and author_id=uid and client_id=p_client_id;
  if saved_text <> clean_text or saved_reply is not null then return jsonb_build_object('error','Этот запрос уже использован для другого поста.'); end if;
  return jsonb_build_object('id',post_id);
end $$;

revoke all on function public.kazahstagram_shared_publish(uuid,uuid,text) from public,anon;
grant execute on function public.kazahstagram_shared_publish(uuid,uuid,text) to authenticated;
