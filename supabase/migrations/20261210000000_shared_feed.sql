-- Shared text posts only. Existing private world JSON and AI features remain separate.
create table if not exists public.kazahstagram_shared_posts (
  id uuid primary key default gen_random_uuid(),
  world_id uuid not null,
  author_id uuid not null,
  client_id uuid not null,
  body text not null check (char_length(body) between 1 and 2000),
  created_at timestamptz not null default now(),
  foreign key (world_id,author_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
  unique (world_id,author_id,client_id)
);
create index if not exists kazahstagram_shared_posts_order on public.kazahstagram_shared_posts(world_id,created_at desc,id desc);
alter table public.kazahstagram_shared_posts enable row level security;
revoke all on public.kazahstagram_shared_posts from public,anon,authenticated;

create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists (select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',m.name,'username',m.username,'is_mine',p.author_id=uid) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;

create or replace function public.kazahstagram_shared_publish(p_world_id uuid, p_client_id uuid, p_text text)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare uid uuid := auth.uid(); post_id uuid; saved_text text; clean_text text := btrim(p_text);
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists (select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  if p_client_id is null or clean_text is null or char_length(clean_text) not between 1 and 2000 then return jsonb_build_object('error','Напиши пост длиной до 2000 символов.'); end if;
  insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body) values(p_world_id,uid,p_client_id,clean_text)
    on conflict (world_id,author_id,client_id) do nothing;
  select id,body into post_id,saved_text from public.kazahstagram_shared_posts where world_id=p_world_id and author_id=uid and client_id=p_client_id;
  if saved_text <> clean_text then return jsonb_build_object('error','Этот запрос уже использован для другого поста.'); end if;
  return jsonb_build_object('id',post_id);
end $$;
revoke all on function public.kazahstagram_shared_feed(uuid),public.kazahstagram_shared_publish(uuid,uuid,text) from public,anon;
grant execute on function public.kazahstagram_shared_feed(uuid),public.kazahstagram_shared_publish(uuid,uuid,text) to authenticated;
