-- Membership-checked search across world history, without exposing private data.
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
 'posts',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'text',p.body,'is_ai',p.bot_name is not null,'is_mine',p.bot_name is null and p.author_id=uid) order by p.created_at desc,p.id desc) from (
  select * from public.kazahstagram_shared_posts where world_id=p_world_id and position(q in lower(body))>0 order by created_at desc,id desc limit 50
 ) p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id),'[]'::jsonb)) into result;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_search(uuid,text) from public,anon;
grant execute on function public.kazahstagram_shared_search(uuid,text) to authenticated;

-- Open a specific source from a notification or forwarded message, even if it
-- has fallen out of the latest-100 feed window.
create or replace function public.kazahstagram_shared_post_get(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select jsonb_build_object('id',p.id,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'text',p.body,'is_ai',p.bot_name is not null,'is_mine',p.bot_name is null and p.author_id=uid) into result from public.kazahstagram_shared_posts p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where p.world_id=p_world_id and p.id=p_post_id;
 return coalesce(result,jsonb_build_object('error','Пост недоступен.'));
end $$;
revoke all on function public.kazahstagram_shared_post_get(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_post_get(uuid,uuid) to authenticated;
