-- Public world context only: recent posts and public bot profiles, never private chats/goals/events.
create or replace function public.kazahstagram_shared_ai_context(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select jsonb_build_object('name',m.name,'username',m.username,'bio',m.description,'world',w.title,'scenario',w.scenario,
   'own_action',coalesce((select p.body from public.kazahstagram_shared_posts p where p.world_id=p_world_id and p.author_id=uid and p.bot_name is null order by p.created_at desc,p.id desc limit 1),''),
   'recent',coalesce((select jsonb_agg(jsonb_build_object('name',coalesce(p.bot_name,a.name),'username',coalesce(p.bot_username,a.username),'text',p.body) order by p.created_at desc,p.id desc) from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 16) p join public.kazahstagram_shared_members a on a.world_id=p.world_id and a.user_id=p.author_id),'[]'::jsonb),
   'accounts',coalesce((select jsonb_agg(jsonb_build_object('name',x.name,'username',x.username,'bio',x.bio,'is_news',x.is_news,'is_player',x.is_player) order by x.is_player desc,x.sort_date desc,x.username) from (
      select a.name,a.username,a.description as bio,false as is_news,true as is_player,a.joined_at as sort_date from public.kazahstagram_shared_members a where a.world_id=p_world_id
      union all
      select b.bot_name,b.bot_username,coalesce(b.bot_bio,''),coalesce(b.bot_is_news,false),false,b.created_at from (
        select distinct on(lower(bot_username)) bot_name,bot_username,bot_bio,bot_is_news,created_at,id from public.kazahstagram_shared_posts where world_id=p_world_id and bot_username is not null order by lower(bot_username),created_at desc,id desc
      ) b order by is_player desc,sort_date desc limit 20
   ) x),'[]'::jsonb)) into result
 from public.kazahstagram_shared_worlds w join public.kazahstagram_shared_members m on m.world_id=w.id and m.user_id=uid where w.id=p_world_id;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_ai_context(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_ai_context(uuid) to authenticated;
