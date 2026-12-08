-- AI comments are generated once per shared post and stored for all members.
alter table public.kazahstagram_shared_comments add column if not exists bot_name text;
alter table public.kazahstagram_shared_comments add column if not exists bot_username text;
create table if not exists public.kazahstagram_shared_comment_jobs (
 post_id uuid primary key references public.kazahstagram_shared_posts(id) on delete cascade,
 world_id uuid not null,actor_id uuid not null,attempt_id uuid not null default gen_random_uuid(),
 state text not null check(state in ('processing','done','failed')),updated_at timestamptz not null default now(),
 foreign key(world_id,actor_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_comment_jobs enable row level security;
revoke all on public.kazahstagram_shared_comment_jobs from public,anon,authenticated;

create or replace function public.kazahstagram_shared_check_member_handle()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 perform 1 from public.kazahstagram_shared_worlds where id=new.world_id for update;
 if exists(select 1 from public.kazahstagram_shared_posts where world_id=new.world_id and lower(bot_username)=lower(new.username)) or exists(select 1 from public.kazahstagram_shared_comments where world_id=new.world_id and lower(bot_username)=lower(new.username)) then raise unique_violation using message='Этот юзернейм уже занят в мире.';end if;
 return new;
end $$;
revoke all on function public.kazahstagram_shared_check_member_handle() from public,anon,authenticated;

create or replace function public.kazahstagram_shared_comment_context(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select jsonb_build_object('text',p.body,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username)) into result from public.kazahstagram_shared_posts p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where p.world_id=p_world_id and p.id=p_post_id;
 return coalesce(result,jsonb_build_object('error','Пост недоступен.'));
end $$;

create or replace function public.kazahstagram_shared_comment_ai_claim(p_world_id uuid,p_post_id uuid,p_actor_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare job public.kazahstagram_shared_comment_jobs%rowtype; inserted integer;
begin
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_post_id) then return jsonb_build_object('error','Пост недоступен.');end if;
 insert into public.kazahstagram_shared_comment_jobs(post_id,world_id,actor_id,state) values(p_post_id,p_world_id,p_actor_id,'processing') on conflict do nothing;
 get diagnostics inserted=row_count;
 select * into job from public.kazahstagram_shared_comment_jobs where post_id=p_post_id and world_id=p_world_id for update;
 if job.state='done' then return jsonb_build_object('status','done');end if;
 if inserted=1 then return jsonb_build_object('status','claimed','attempt_id',job.attempt_id);end if;
 if job.state='failed' or job.updated_at<now()-interval '90 seconds' then
  update public.kazahstagram_shared_comment_jobs set state='processing',actor_id=p_actor_id,attempt_id=gen_random_uuid(),updated_at=now() where post_id=p_post_id returning * into job;
  return jsonb_build_object('status','claimed','attempt_id',job.attempt_id);
 end if;
 return jsonb_build_object('status','processing');
end $$;
create or replace function public.kazahstagram_shared_comment_ai_finish(p_world_id uuid,p_post_id uuid,p_actor_id uuid,p_attempt_id uuid,p_comments jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare job public.kazahstagram_shared_comment_jobs%rowtype; item jsonb; n text; u text; t text; written integer:=0;
begin
 select * into job from public.kazahstagram_shared_comment_jobs where world_id=p_world_id and post_id=p_post_id for update;
 if not found then return jsonb_build_object('error','Запрос не найден.');end if;
 if job.state='done' then return jsonb_build_object('status','done');end if;
 if job.state<>'processing' or job.attempt_id is distinct from p_attempt_id or job.actor_id<>p_actor_id then return jsonb_build_object('error','Запрос уже повторяется.');end if;
 perform 1 from public.kazahstagram_shared_worlds where id=p_world_id for update;
 if jsonb_typeof(p_comments) is distinct from 'array' then return jsonb_build_object('error','Неверные комментарии.');end if;
 if jsonb_array_length(p_comments)>30 then return jsonb_build_object('error','Слишком много комментариев.');end if;
 for item in select * from jsonb_array_elements(p_comments) loop
  n:=btrim(item->>'name');u:=regexp_replace(btrim(item->>'username'),'^@+','');t:=btrim(item->>'text');
  if n is null or char_length(n) not between 1 and 60 or u is null or u !~ '^[[:alnum:]_]{1,40}$' or t is null or char_length(t) not between 1 and 500 then continue;end if;
  if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) then continue;end if;
  insert into public.kazahstagram_shared_comments(world_id,post_id,author_id,client_id,body,bot_name,bot_username) values(p_world_id,p_post_id,p_actor_id,gen_random_uuid(),t,n,u);written:=written+1;
 end loop;
 if written=0 then update public.kazahstagram_shared_comment_jobs set state='failed',updated_at=now() where post_id=p_post_id;return jsonb_build_object('error','Нейросеть не создала подходящих комментариев.');end if;
 update public.kazahstagram_shared_comment_jobs set state='done',updated_at=now() where post_id=p_post_id;
 return jsonb_build_object('status','done','count',written);
end $$;
create or replace function public.kazahstagram_shared_comment_ai_fail(p_world_id uuid,p_post_id uuid,p_actor_id uuid,p_attempt_id uuid)
returns void language sql security definer set search_path=pg_catalog,public as $$
 update public.kazahstagram_shared_comment_jobs set state='failed',updated_at=now() where post_id=p_post_id and world_id=p_world_id and actor_id=p_actor_id and state='processing' and attempt_id=p_attempt_id;
$$;
create or replace function public.kazahstagram_shared_comments_list(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_post_id) then return jsonb_build_object('error','Пост недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'text',c.body,'name',coalesce(c.bot_name,m.name),'username',coalesce(c.bot_username,m.username),'is_mine',c.bot_name is null and c.author_id=uid,'is_ai',c.bot_name is not null,'created_at',c.created_at) order by c.created_at,c.id),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_comments where post_id=p_post_id and world_id=p_world_id order by created_at desc,id desc limit 100) c join public.kazahstagram_shared_members m on m.world_id=c.world_id and m.user_id=c.author_id;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_comment_context(uuid,uuid),public.kazahstagram_shared_comments_list(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_comment_context(uuid,uuid),public.kazahstagram_shared_comments_list(uuid,uuid) to authenticated;
revoke all on function public.kazahstagram_shared_comment_ai_claim(uuid,uuid,uuid),public.kazahstagram_shared_comment_ai_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_comment_ai_fail(uuid,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_comment_ai_claim(uuid,uuid,uuid),public.kazahstagram_shared_comment_ai_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_comment_ai_fail(uuid,uuid,uuid,uuid) to service_role;

create or replace function public.kazahstagram_shared_notification_insert()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare recipient uuid; member record; content text; v_kind text; source uuid; is_bot boolean := false;
begin
  if tg_table_name='kazahstagram_shared_messages' then
    insert into public.kazahstagram_shared_notifications(world_id,recipient_id,actor_id,kind,source_id) values(new.world_id,new.recipient_id,new.sender_id,'message',new.id) on conflict do nothing;
  elsif tg_table_name='kazahstagram_shared_follows' then
    insert into public.kazahstagram_shared_notifications(world_id,recipient_id,actor_id,kind,source_id) values(new.world_id,new.target_id,new.follower_id,'follow',new.follower_id) on conflict(world_id,recipient_id,actor_id,kind,source_id) do update set read_at=null,created_at=now();
  elsif tg_table_name='kazahstagram_shared_likes' then
    select author_id into recipient from public.kazahstagram_shared_posts where id=new.post_id and world_id=new.world_id and bot_name is null;
    if recipient is not null and recipient<>new.user_id then insert into public.kazahstagram_shared_notifications(world_id,recipient_id,actor_id,kind,source_id) values(new.world_id,recipient,new.user_id,'like',new.post_id) on conflict do nothing; end if;
  elsif tg_table_name in ('kazahstagram_shared_posts','kazahstagram_shared_comments') then
    content:=new.body;source:=new.id;
    if tg_table_name='kazahstagram_shared_posts' then v_kind:='mention_post';is_bot:=new.bot_name is not null;else v_kind:='mention_comment';is_bot:=new.bot_name is not null;end if;
    for member in select user_id,username from public.kazahstagram_shared_members where world_id=new.world_id loop
      -- Member usernames are restricted to letters, numbers and underscore.
      -- Boundaries avoid @ann matching @anna or @ann.suffix.
      if (member.user_id<>new.author_id or is_bot) and content ~* ('(^|[^[:alnum:]_])@'||member.username||'(?![[:alnum:]_]|\.[[:alnum:]_])') then
        insert into public.kazahstagram_shared_notifications(world_id,recipient_id,actor_id,kind,source_id) values(new.world_id,member.user_id,new.author_id,v_kind,source) on conflict do nothing;
      end if;
    end loop;
  end if;
  return new;
end $$;

create or replace function public.kazahstagram_shared_notifications_list(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',n.id,'kind',n.kind,'read',n.read_at is not null,'created_at',n.created_at,'name',coalesce(p.bot_name,c.bot_name,m.name),'username',coalesce(p.bot_username,c.bot_username,m.username),'source_id',n.source_id,'post_id',case when n.kind='mention_comment' then (select c.post_id from public.kazahstagram_shared_comments c where c.id=n.source_id and c.world_id=n.world_id) when n.kind in ('mention_post','like') then n.source_id else null end) order by n.created_at desc,n.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_notifications where world_id=p_world_id and recipient_id=uid order by created_at desc,id desc limit 100) n
  join public.kazahstagram_shared_members m on m.world_id=n.world_id and m.user_id=n.actor_id
  left join public.kazahstagram_shared_posts p on n.kind='mention_post' and p.id=n.source_id and p.world_id=n.world_id
  left join public.kazahstagram_shared_comments c on n.kind='mention_comment' and c.id=n.source_id and c.world_id=n.world_id;
  return result;
end $$;

revoke all on function public.kazahstagram_shared_notification_insert() from public,anon,authenticated;
revoke all on function public.kazahstagram_shared_notifications_list(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_notifications_list(uuid) to authenticated;

create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'is_mine',p.bot_name is null and p.author_id=uid,'is_ai',p.bot_name is not null,
    'likes',(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),
    'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),
    'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;
revoke all on function public.kazahstagram_shared_feed(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_feed(uuid) to authenticated;
