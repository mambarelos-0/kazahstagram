-- One post per player and world. Clients cannot pin somebody else's post.
create table if not exists public.kazahstagram_shared_pins (
 world_id uuid not null, user_id uuid not null, post_id uuid not null references public.kazahstagram_shared_posts(id) on delete cascade,
 primary key(world_id,user_id), foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_pins enable row level security;
revoke all on public.kazahstagram_shared_pins from public,anon,authenticated;
create or replace function public.kazahstagram_shared_pin_set(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 if p_post_id is null then delete from public.kazahstagram_shared_pins where world_id=p_world_id and user_id=uid;
 else
  if not exists(select 1 from public.kazahstagram_shared_posts where id=p_post_id and world_id=p_world_id and author_id=uid and bot_name is null and event_id is null) then return jsonb_build_object('error','Можно закрепить только свой пост.');end if;
  insert into public.kazahstagram_shared_pins(world_id,user_id,post_id) values(p_world_id,uid,p_post_id) on conflict(world_id,user_id) do update set post_id=excluded.post_id;
 end if;
 return jsonb_build_object('status','done');
end $$;
create or replace function public.kazahstagram_shared_pin_get(p_world_id uuid,p_username text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result uuid;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select p.post_id into result from public.kazahstagram_shared_pins p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.user_id where p.world_id=p_world_id and lower(m.username)=lower(p_username);
 return jsonb_build_object('post_id',result);
end $$;
revoke all on function public.kazahstagram_shared_pin_set(uuid,uuid),public.kazahstagram_shared_pin_get(uuid,text) from public,anon;
grant execute on function public.kazahstagram_shared_pin_set(uuid,uuid),public.kazahstagram_shared_pin_get(uuid,text) to authenticated;
