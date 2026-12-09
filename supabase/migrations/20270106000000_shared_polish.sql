-- Explicitly configured character audiences and user-supplied world bot avatars.
alter table public.kazahstagram_shared_ai_characters add column if not exists followers integer default null check(followers between 0 and 100000000);
alter table public.kazahstagram_shared_ai_characters add column if not exists use_custom_avatar boolean not null default false;
create table if not exists public.kazahstagram_shared_custom_bot_avatars(world_id uuid not null references public.kazahstagram_shared_worlds(id) on delete cascade,username text not null,avatar text not null,primary key(world_id,username));
alter table public.kazahstagram_shared_custom_bot_avatars enable row level security;
revoke all on public.kazahstagram_shared_custom_bot_avatars from public,anon,authenticated;
create or replace function public.kazahstagram_shared_avatar_file_valid(p_avatar text) returns boolean language plpgsql immutable set search_path=pg_catalog,public as $$
declare bytes bytea;mime text;
begin
 if p_avatar is null or length(p_avatar)>266700 or p_avatar !~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/]+={0,2}$' then return false;end if;
 begin bytes:=decode(split_part(p_avatar,',',2),'base64');exception when others then return false;end;
 mime:=split_part(split_part(p_avatar,':',2),';',1);
 return length(bytes) between 12 and 200000 and ((mime='image/png' and substring(bytes from 1 for 8)=decode('89504e470d0a1a0a','hex')) or (mime='image/jpeg' and substring(bytes from 1 for 3)=decode('ffd8ff','hex')) or (mime='image/webp' and substring(bytes from 1 for 4)=decode('52494646','hex') and substring(bytes from 9 for 4)=decode('57454250','hex')));
end $$;
revoke all on function public.kazahstagram_shared_avatar_file_valid(text) from public,anon,authenticated;
create or replace function public.kazahstagram_shared_custom_avatar_set(p_world_id uuid,p_username text,p_avatar text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();u text:=lower(btrim(p_username));
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=u) then return jsonb_build_object('error','Нельзя менять аватар игрока.');end if;
 if not exists(select 1 from public.kazahstagram_shared_ai_characters where world_id=p_world_id and user_id=uid and lower(username)=u) and not (exists(select 1 from public.kazahstagram_shared_worlds where id=p_world_id and owner_id=uid) and (exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=u) or exists(select 1 from public.kazahstagram_shared_comments where world_id=p_world_id and lower(bot_username)=u))) then return jsonb_build_object('error','Аватар может изменить создатель мира или владелец главного персонажа.');end if;
 if p_avatar='' then delete from public.kazahstagram_shared_custom_bot_avatars where world_id=p_world_id and username=u;update public.kazahstagram_shared_ai_characters set use_custom_avatar=false where world_id=p_world_id and user_id=uid and lower(username)=u;return jsonb_build_object('status','done');end if;
 if not coalesce(public.kazahstagram_shared_avatar_file_valid(p_avatar),false) then return jsonb_build_object('error','Выбери PNG, JPEG или WebP до 200 КБ.');end if;
 insert into public.kazahstagram_shared_custom_bot_avatars(world_id,username,avatar) values(p_world_id,u,p_avatar) on conflict(world_id,username) do update set avatar=excluded.avatar;
 update public.kazahstagram_shared_ai_characters set use_custom_avatar=true where world_id=p_world_id and user_id=uid and lower(username)=u;
 return jsonb_build_object('status','done');
end $$;
create or replace function public.kazahstagram_shared_custom_avatars(p_world_id uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('username',username,'avatar',avatar)),'[]'::jsonb) into result from public.kazahstagram_shared_custom_bot_avatars a where a.world_id=p_world_id and not exists(select 1 from public.kazahstagram_shared_ai_characters c where c.world_id=a.world_id and c.user_id=uid and lower(c.username)=a.username and not c.use_custom_avatar);return result;
end $$;
revoke all on function public.kazahstagram_shared_custom_avatar_set(uuid,text,text),public.kazahstagram_shared_custom_avatars(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_custom_avatar_set(uuid,text,text),public.kazahstagram_shared_custom_avatars(uuid) to authenticated;

-- Creation and optional upload commit in one transaction; no avatar is assigned automatically.
create or replace function public.kazahstagram_shared_character_create(p_world_id uuid,p_name text,p_username text,p_description text,p_personality text,p_followers integer,p_avatar text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare result jsonb; avatar_result jsonb;
begin
 if p_followers is null or p_followers<0 or p_followers>100000000 then return jsonb_build_object('error','Укажи число подписчиков от 0 до 100 000 000.');end if;
 if p_avatar is not null and not coalesce(public.kazahstagram_shared_avatar_file_valid(p_avatar),false) then return jsonb_build_object('error','Выбери PNG, JPEG или WebP до 200 КБ.');end if;
 result:=public.kazahstagram_shared_ai_character_add(p_world_id,p_name,p_username,p_description,p_personality);
 if result->>'error' is not null then return result;end if;
 update public.kazahstagram_shared_ai_characters set followers=p_followers where id=(result->>'id')::uuid and user_id=auth.uid();
 if p_avatar is not null then avatar_result:=public.kazahstagram_shared_custom_avatar_set(p_world_id,p_username,p_avatar);if avatar_result->>'status' is distinct from 'done' then raise exception 'Не удалось сохранить аватар.';end if;end if;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_character_create(uuid,text,text,text,text,integer,text) from public,anon;
grant execute on function public.kazahstagram_shared_character_create(uuid,text,text,text,text,integer,text) to authenticated;

-- Snapshots of simulated engagement, in addition to actual member likes.
alter table public.kazahstagram_shared_posts add column if not exists simulated_likes integer;
alter table public.kazahstagram_shared_comments add column if not exists simulated_likes integer;
create or replace function public.kazahstagram_shared_estimate_likes() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare audience numeric:=0;factor numeric;
begin
 if new.bot_username is not null then
  if tg_table_name='kazahstagram_shared_posts' then select coalesce((select c.followers from public.kazahstagram_shared_ai_characters c where c.world_id=new.world_id and c.user_id=new.author_id and lower(c.username)=lower(new.bot_username) limit 1),new.bot_followers,0) into audience;
  else audience:=coalesce(new.bot_followers,0);end if;
 else select m.ai_audience+(select count(*) from public.kazahstagram_shared_follows f where f.world_id=new.world_id and f.target_id=new.author_id) into audience from public.kazahstagram_shared_members m where m.world_id=new.world_id and m.user_id=new.author_id;end if;
 factor:=case when tg_table_name='kazahstagram_shared_posts' then 0.025 else 0.012 end;
 new.simulated_likes:=case when coalesce(audience,0)>0 then least(10000000,greatest(1,round(audience*factor)))::integer else 0 end;return new;
end $$;
revoke all on function public.kazahstagram_shared_estimate_likes() from public,anon,authenticated;
drop trigger if exists kazahstagram_post_estimate_likes on public.kazahstagram_shared_posts;
create trigger kazahstagram_post_estimate_likes before insert on public.kazahstagram_shared_posts for each row execute function public.kazahstagram_shared_estimate_likes();
drop trigger if exists kazahstagram_comment_estimate_likes on public.kazahstagram_shared_comments;
create trigger kazahstagram_comment_estimate_likes before insert on public.kazahstagram_shared_comments for each row execute function public.kazahstagram_shared_estimate_likes();
update public.kazahstagram_shared_posts p set simulated_likes=least(10000000,round(greatest(0,case when p.bot_username is not null then coalesce((select c.followers from public.kazahstagram_shared_ai_characters c where c.world_id=p.world_id and c.user_id=p.author_id and lower(c.username)=lower(p.bot_username) limit 1),p.bot_followers,0) else coalesce((select m.ai_audience from public.kazahstagram_shared_members m where m.world_id=p.world_id and m.user_id=p.author_id),0) end)*0.025))::integer where simulated_likes is null;
update public.kazahstagram_shared_comments c set simulated_likes=least(10000000,round(greatest(0,coalesce(c.bot_followers,0))*0.012))::integer where simulated_likes is null;
update public.kazahstagram_shared_posts p set simulated_likes=1 where simulated_likes=0 and ((p.bot_username is not null and coalesce(p.bot_followers,0)>0) or (p.bot_username is null and exists(select 1 from public.kazahstagram_shared_members m where m.world_id=p.world_id and m.user_id=p.author_id and m.ai_audience>0)));
update public.kazahstagram_shared_comments set simulated_likes=1 where simulated_likes=0 and coalesce(bot_followers,0)>0;

-- Presence is scoped to shared-world members, expires automatically and is only an approximation.
create table if not exists public.kazahstagram_shared_presence(world_id uuid not null,user_id uuid not null,last_seen timestamptz not null default now(),primary key(world_id,user_id),foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade);
alter table public.kazahstagram_shared_presence enable row level security;
revoke all on public.kazahstagram_shared_presence from public,anon,authenticated;
create or replace function public.kazahstagram_shared_presence_ping(p_world_id uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 insert into public.kazahstagram_shared_presence(world_id,user_id,last_seen) values(p_world_id,uid,now()) on conflict(world_id,user_id) do update set last_seen=excluded.last_seen where public.kazahstagram_shared_presence.last_seen<now()-interval '20 seconds';return jsonb_build_object('status','done');
end $$;
create or replace function public.kazahstagram_shared_presence_list(p_world_id uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(m.username),'[]'::jsonb) into result from public.kazahstagram_shared_presence p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.user_id where p.world_id=p_world_id and p.user_id<>uid and p.last_seen>now()-interval '90 seconds';return result;
end $$;
revoke all on function public.kazahstagram_shared_presence_ping(uuid),public.kazahstagram_shared_presence_list(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_presence_ping(uuid),public.kazahstagram_shared_presence_list(uuid) to authenticated;

create or replace function public.kazahstagram_shared_ai_characters_list(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'username',c.username,'description',c.description,'personality',c.personality,'relationship',c.relationship,'followers',c.followers) order by c.created_at,c.id),'[]'::jsonb) into result from public.kazahstagram_shared_ai_characters c where c.world_id=p_world_id and c.user_id=uid;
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
    'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;




create or replace function public.kazahstagram_shared_comments_list(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_post_id) then return jsonb_build_object('error','Пост недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'text',c.body,'name',coalesce(c.bot_name,m.name),'username',coalesce(c.bot_username,m.username),'is_mine',c.bot_name is null and c.author_id=uid,'is_ai',c.bot_name is not null,'created_at',c.created_at,'likes',coalesce(c.simulated_likes,0)+(select count(*) from public.kazahstagram_shared_comment_likes l where l.comment_id=c.id),'liked',exists(select 1 from public.kazahstagram_shared_comment_likes l where l.comment_id=c.id and l.user_id=uid)) order by c.created_at,c.id),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_comments where post_id=p_post_id and world_id=p_world_id order by created_at desc,id desc limit 100) c join public.kazahstagram_shared_members m on m.world_id=c.world_id and m.user_id=c.author_id;
 return result;
end $$;

create or replace function public.kazahstagram_shared_presence_ping_all() returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход.');end if;
 insert into public.kazahstagram_shared_presence(world_id,user_id,last_seen) select world_id,uid,now() from public.kazahstagram_shared_members where user_id=uid on conflict(world_id,user_id) do update set last_seen=excluded.last_seen where public.kazahstagram_shared_presence.last_seen<now()-interval '20 seconds';return jsonb_build_object('status','done');
end $$;
revoke all on function public.kazahstagram_shared_presence_ping_all() from public,anon;
grant execute on function public.kazahstagram_shared_presence_ping_all() to authenticated;

create or replace function public.kazahstagram_shared_bot_profile(p_world_id uuid,p_username text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); bot record; result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select * into bot from (
   select bot_name as name,bot_username as username,bot_bio as bio,bot_followers as followers,coalesce(bot_is_news,false) as is_news,created_at,id from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=lower(p_username)
   union all select bot_name,bot_username,bot_bio,bot_followers,false,created_at,id from public.kazahstagram_shared_comments where world_id=p_world_id and lower(bot_username)=lower(p_username)
 ) a order by (a.bio is not null and a.bio<>'') desc,a.created_at desc,a.id desc limit 1;
 if not found then return jsonb_build_object('error','Аккаунт недоступен.');end if;
 select jsonb_build_object('name',bot.name,'username',bot.username,'bio',coalesce(bot.bio,''),'followers',greatest(0,coalesce((select c.followers from public.kazahstagram_shared_ai_characters c where c.world_id=p_world_id and lower(c.username)=lower(bot.username) order by c.created_at,c.id limit 1),bot.followers,0))+(select count(*) from public.kazahstagram_shared_bot_follows where world_id=p_world_id and username=lower(bot.username)),
 'is_news',exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=lower(bot.username) and bot_is_news),'following',exists(select 1 from public.kazahstagram_shared_bot_follows where world_id=p_world_id and user_id=uid and username=lower(bot.username)),
 'posts',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.bot_name,'username',p.bot_username,'text',p.body,'is_ai',true,'is_mine',false,'likes',coalesce(p.simulated_likes,0)+(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc) from (select * from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=lower(p_username) order by created_at desc,id desc limit 100) p),'[]'::jsonb)) into result;
 return result;
end $$;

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
   update public.kazahstagram_shared_members set ai_audience=least(100000000,ai_audience+gain) where world_id=p_world_id and user_id=p_actor_id;
   update public.kazahstagram_shared_posts set simulated_likes=greatest(coalesce(simulated_likes,0),least(10000000,greatest(1,round((least(100000000,audience+gain)+(select count(*) from public.kazahstagram_shared_follows f where f.world_id=p_world_id and f.target_id=p_actor_id))*0.025)))::integer) where id=(select id from public.kazahstagram_shared_posts where world_id=p_world_id and author_id=p_actor_id and bot_name is null order by created_at desc,id desc limit 1) and event_id is null;
  end if;
 end if;
 return result;
end $$;
