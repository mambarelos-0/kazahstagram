-- Comment reactions are scoped to a shared world, and each user has one like.
create table if not exists public.kazahstagram_shared_comment_likes (
 world_id uuid not null,comment_id uuid not null references public.kazahstagram_shared_comments(id) on delete cascade,user_id uuid not null,
 primary key(comment_id,user_id),foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_comment_likes enable row level security;
revoke all on public.kazahstagram_shared_comment_likes from public,anon,authenticated;
create or replace function public.kazahstagram_shared_comment_like(p_world_id uuid,p_comment_id uuid,p_liked boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) or not exists(select 1 from public.kazahstagram_shared_comments where world_id=p_world_id and id=p_comment_id) then return jsonb_build_object('error','Комментарий недоступен.');end if;
 if p_liked is null then return jsonb_build_object('error','Не выбрано действие.');end if;
 if p_liked then insert into public.kazahstagram_shared_comment_likes(world_id,comment_id,user_id) values(p_world_id,p_comment_id,uid) on conflict do nothing;
 else delete from public.kazahstagram_shared_comment_likes where world_id=p_world_id and comment_id=p_comment_id and user_id=uid;end if;
 return jsonb_build_object('liked',p_liked);
end $$;
revoke all on function public.kazahstagram_shared_comment_like(uuid,uuid,boolean) from public,anon;
grant execute on function public.kazahstagram_shared_comment_like(uuid,uuid,boolean) to authenticated;

create or replace function public.kazahstagram_shared_comments_list(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_post_id) then return jsonb_build_object('error','Пост недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'text',c.body,'name',coalesce(c.bot_name,m.name),'username',coalesce(c.bot_username,m.username),'is_mine',c.bot_name is null and c.author_id=uid,'is_ai',c.bot_name is not null,'created_at',c.created_at,'likes',(select count(*) from public.kazahstagram_shared_comment_likes l where l.comment_id=c.id),'liked',exists(select 1 from public.kazahstagram_shared_comment_likes l where l.comment_id=c.id and l.user_id=uid)) order by c.created_at,c.id),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_comments where post_id=p_post_id and world_id=p_world_id order by created_at desc,id desc limit 100) c join public.kazahstagram_shared_members m on m.world_id=c.world_id and m.user_id=c.author_id;
 return result;
end $$;

revoke all on function public.kazahstagram_shared_comments_list(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_comments_list(uuid,uuid) to authenticated;
