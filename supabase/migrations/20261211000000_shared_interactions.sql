-- Interactions are shared only with members of the same world.
create unique index if not exists kazahstagram_shared_posts_id_world on public.kazahstagram_shared_posts(id,world_id);
create table if not exists public.kazahstagram_shared_likes (
  world_id uuid not null,
  post_id uuid not null,
  user_id uuid not null,
  primary key(post_id,user_id),
  foreign key(post_id,world_id) references public.kazahstagram_shared_posts(id,world_id) on delete cascade,
  foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
create table if not exists public.kazahstagram_shared_comments (
  id uuid primary key default gen_random_uuid(),
  world_id uuid not null,
  post_id uuid not null,
  author_id uuid not null,
  client_id uuid not null,
  body text not null check(char_length(body) between 1 and 2000),
  created_at timestamptz not null default now(),
  foreign key(post_id,world_id) references public.kazahstagram_shared_posts(id,world_id) on delete cascade,
  foreign key(world_id,author_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
  unique(world_id,author_id,client_id)
);
create index if not exists kazahstagram_shared_comments_post_order on public.kazahstagram_shared_comments(post_id,created_at desc,id desc);
alter table public.kazahstagram_shared_likes enable row level security;
alter table public.kazahstagram_shared_comments enable row level security;
revoke all on public.kazahstagram_shared_likes,public.kazahstagram_shared_comments from public,anon,authenticated;

create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',m.name,'username',m.username,'is_mine',p.author_id=uid,
    'likes',(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),
    'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),
    'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id)) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;

create or replace function public.kazahstagram_shared_set_like(p_world_id uuid,p_post_id uuid,p_liked boolean)
returns jsonb language plpgsql security definer set search_path = pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_post_id) then return jsonb_build_object('error','Пост недоступен.'); end if;
  if p_liked is null then return jsonb_build_object('error','Не выбрано действие.'); end if;
  if p_liked then insert into public.kazahstagram_shared_likes(world_id,post_id,user_id) values(p_world_id,p_post_id,uid) on conflict do nothing;
  else delete from public.kazahstagram_shared_likes where post_id=p_post_id and user_id=uid; end if;
  return jsonb_build_object('liked',p_liked);
end $$;

create or replace function public.kazahstagram_shared_comments_list(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_post_id) then return jsonb_build_object('error','Пост недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'text',c.body,'name',m.name,'username',m.username,'is_mine',c.author_id=uid,'created_at',c.created_at) order by c.created_at,c.id),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_comments where post_id=p_post_id and world_id=p_world_id order by created_at desc,id desc limit 100) c
  join public.kazahstagram_shared_members m on m.world_id=c.world_id and m.user_id=c.author_id;
  return result;
end $$;

create or replace function public.kazahstagram_shared_comment(p_world_id uuid,p_post_id uuid,p_client_id uuid,p_text text)
returns jsonb language plpgsql security definer set search_path = pg_catalog,public as $$
declare uid uuid:=auth.uid(); comment_id uuid; saved_text text; saved_post uuid; clean_text text:=btrim(p_text);
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_post_id) then return jsonb_build_object('error','Пост недоступен.'); end if;
  if p_client_id is null or clean_text is null or char_length(clean_text) not between 1 and 2000 then return jsonb_build_object('error','Напиши комментарий длиной до 2000 символов.'); end if;
  insert into public.kazahstagram_shared_comments(world_id,post_id,author_id,client_id,body) values(p_world_id,p_post_id,uid,p_client_id,clean_text) on conflict(world_id,author_id,client_id) do nothing;
  select id,body,post_id into comment_id,saved_text,saved_post from public.kazahstagram_shared_comments where world_id=p_world_id and author_id=uid and client_id=p_client_id;
  if saved_text<>clean_text or saved_post<>p_post_id then return jsonb_build_object('error','Этот запрос уже использован для другого комментария.'); end if;
  return jsonb_build_object('id',comment_id);
end $$;
revoke all on function public.kazahstagram_shared_feed(uuid),public.kazahstagram_shared_set_like(uuid,uuid,boolean),public.kazahstagram_shared_comments_list(uuid,uuid),public.kazahstagram_shared_comment(uuid,uuid,uuid,text) from public,anon;
grant execute on function public.kazahstagram_shared_feed(uuid),public.kazahstagram_shared_set_like(uuid,uuid,boolean),public.kazahstagram_shared_comments_list(uuid,uuid),public.kazahstagram_shared_comment(uuid,uuid,uuid,text) to authenticated;
