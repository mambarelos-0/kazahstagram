-- Each member has a separate list of saved posts and comments.
create table if not exists public.kazahstagram_shared_bookmarks (
 world_id uuid not null,user_id uuid not null,kind text not null check(kind in ('post','comment')),
 post_id uuid references public.kazahstagram_shared_posts(id) on delete cascade,
 comment_id uuid references public.kazahstagram_shared_comments(id) on delete cascade,
 created_at timestamptz not null default now(),
 foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
 check((kind='post' and post_id is not null and comment_id is null) or (kind='comment' and comment_id is not null and post_id is null))
);
create unique index if not exists shared_bookmark_post_unique on public.kazahstagram_shared_bookmarks(world_id,user_id,post_id) where kind='post';
create unique index if not exists shared_bookmark_comment_unique on public.kazahstagram_shared_bookmarks(world_id,user_id,comment_id) where kind='comment';
alter table public.kazahstagram_shared_bookmarks enable row level security;
revoke all on public.kazahstagram_shared_bookmarks from public,anon,authenticated;
create or replace function public.kazahstagram_shared_bookmark_set(p_world_id uuid,p_kind text,p_id uuid,p_saved boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 if p_saved is null or p_kind is null or p_kind not in ('post','comment') or not ((p_kind='post' and exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_id)) or (p_kind='comment' and exists(select 1 from public.kazahstagram_shared_comments where world_id=p_world_id and id=p_id))) then return jsonb_build_object('error','Публикация недоступна.');end if;
 if p_saved then insert into public.kazahstagram_shared_bookmarks(world_id,user_id,kind,post_id,comment_id) values(p_world_id,uid,p_kind,case when p_kind='post' then p_id end,case when p_kind='comment' then p_id end) on conflict do nothing;
 else delete from public.kazahstagram_shared_bookmarks where world_id=p_world_id and user_id=uid and kind=p_kind and (post_id=p_id or comment_id=p_id);end if;
 return jsonb_build_object('saved',p_saved);
end $$;
create or replace function public.kazahstagram_shared_bookmarks_list(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('kind',b.kind,'id',coalesce(c.id,p.id),'text',coalesce(c.body,p.body),'name',coalesce(c.bot_name,cm.name,p.bot_name,pm.name),'username',coalesce(c.bot_username,cm.username,p.bot_username,pm.username),'post',jsonb_build_object('id',p.id,'text',p.body,'name',coalesce(p.bot_name,pm.name),'username',coalesce(p.bot_username,pm.username),'is_ai',p.bot_name is not null,'is_mine',p.bot_name is null and p.author_id=uid)) order by b.created_at desc),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_bookmarks where world_id=p_world_id and user_id=uid order by created_at desc) b
 left join public.kazahstagram_shared_comments c on c.id=b.comment_id and c.world_id=b.world_id
 join public.kazahstagram_shared_posts p on p.id=coalesce(b.post_id,c.post_id) and p.world_id=b.world_id
 join public.kazahstagram_shared_members pm on pm.world_id=p.world_id and pm.user_id=p.author_id
 left join public.kazahstagram_shared_members cm on cm.world_id=c.world_id and cm.user_id=c.author_id;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_bookmark_set(uuid,text,uuid,boolean),public.kazahstagram_shared_bookmarks_list(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_bookmark_set(uuid,text,uuid,boolean),public.kazahstagram_shared_bookmarks_list(uuid) to authenticated;
