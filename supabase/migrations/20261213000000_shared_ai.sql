-- AI batches are written only by the authenticated Edge Function's service role.
alter table public.kazahstagram_shared_posts add column if not exists bot_name text;
alter table public.kazahstagram_shared_posts add column if not exists bot_username text;
create table if not exists public.kazahstagram_shared_ai_batches (
  world_id uuid not null,
  actor_id uuid not null,
  client_id uuid not null,
  attempt_id uuid not null default gen_random_uuid(),
  state text not null check(state in ('processing','done','failed')),
  updated_at timestamptz not null default now(),
  primary key(world_id,actor_id,client_id),
  foreign key(world_id,actor_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_ai_batches enable row level security;
revoke all on public.kazahstagram_shared_ai_batches from public,anon,authenticated;

-- Serialize membership and AI authorship so a new player cannot adopt a bot handle.
create or replace function public.kazahstagram_shared_check_member_handle()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
  perform 1 from public.kazahstagram_shared_worlds where id=new.world_id for update;
  if exists(select 1 from public.kazahstagram_shared_posts where world_id=new.world_id and lower(bot_username)=lower(new.username)) then
    raise unique_violation using message='Этот юзернейм уже занят в мире.';
  end if;
  return new;
end $$;
drop trigger if exists kazahstagram_shared_check_member_handle on public.kazahstagram_shared_members;
create trigger kazahstagram_shared_check_member_handle before insert or update of username on public.kazahstagram_shared_members for each row execute function public.kazahstagram_shared_check_member_handle();
revoke all on function public.kazahstagram_shared_check_member_handle() from public,anon,authenticated;

create or replace function public.kazahstagram_shared_ai_context(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select jsonb_build_object('name',m.name,'username',m.username,'bio',m.description,'world',w.title,'scenario',w.scenario,
    'own_action',coalesce((select p.body from public.kazahstagram_shared_posts p where p.world_id=p_world_id and p.author_id=uid and p.bot_name is null order by p.created_at desc,p.id desc limit 1),''),
    'recent',coalesce((select jsonb_agg(jsonb_build_object('name',coalesce(p.bot_name,a.name),'text',p.body) order by p.created_at desc,p.id desc) from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 6) p join public.kazahstagram_shared_members a on a.world_id=p.world_id and a.user_id=p.author_id),'[]'::jsonb),
    'accounts',coalesce((select jsonb_agg(jsonb_build_object('name',x.name,'username',x.username,'bio',x.description)) from public.kazahstagram_shared_members x where x.world_id=p_world_id),'[]'::jsonb)) into result
  from public.kazahstagram_shared_worlds w join public.kazahstagram_shared_members m on m.world_id=w.id and m.user_id=uid where w.id=p_world_id;
  return result;
end $$;

create or replace function public.kazahstagram_shared_ai_claim(p_world_id uuid,p_actor_id uuid,p_client_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare batch public.kazahstagram_shared_ai_batches%rowtype; inserted integer;
begin
  if p_client_id is null or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) then return jsonb_build_object('error','Мир недоступен.'); end if;
  insert into public.kazahstagram_shared_ai_batches(world_id,actor_id,client_id,state) values(p_world_id,p_actor_id,p_client_id,'processing') on conflict do nothing;
  get diagnostics inserted = row_count;
  select * into batch from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id for update;
  if batch.state='done' then return jsonb_build_object('status','done'); end if;
  if inserted=1 then return jsonb_build_object('status','claimed','attempt_id',batch.attempt_id); end if;
  if batch.state='failed' or batch.updated_at < now()-interval '90 seconds' then
    update public.kazahstagram_shared_ai_batches set state='processing',attempt_id=gen_random_uuid(),updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id returning * into batch;
    return jsonb_build_object('status','claimed','attempt_id',batch.attempt_id);
  end if;
  return jsonb_build_object('status','processing');
end $$;

create or replace function public.kazahstagram_shared_ai_finish(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid,p_posts jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare batch public.kazahstagram_shared_ai_batches%rowtype; item jsonb; n text; u text; t text; written integer:=0;
begin
  select * into batch from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id for update;
  if not found then return jsonb_build_object('error','Запрос не найден.'); end if;
  if batch.state='done' then return jsonb_build_object('status','done'); end if;
  if batch.state<>'processing' or batch.attempt_id<>p_attempt_id then return jsonb_build_object('error','Запрос уже повторяется.'); end if;
  perform 1 from public.kazahstagram_shared_worlds where id=p_world_id for update;
  if jsonb_typeof(p_posts) is distinct from 'array' then return jsonb_build_object('error','Неверные данные нейросети.'); end if;
  if jsonb_array_length(p_posts)>15 then return jsonb_build_object('error','Неверные данные нейросети.'); end if;
  for item in select * from jsonb_array_elements(p_posts) loop
    n:=btrim(item->>'name'); u:=regexp_replace(btrim(item->>'username'),'^@+',''); t:=btrim(item->>'text');
    if n is null or char_length(n) not between 1 and 60 or u is null or char_length(u) not between 1 and 40 or u !~ '^[[:alnum:]_]+$' or t is null or char_length(t) not between 1 and 1200 then continue; end if;
    if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) then continue; end if;
    insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body,bot_name,bot_username) values(p_world_id,p_actor_id,gen_random_uuid(),t,n,u);
    written:=written+1;
  end loop;
  if written=0 then update public.kazahstagram_shared_ai_batches set state='failed',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;return jsonb_build_object('error','Нейросеть не создала подходящих постов.'); end if;
  update public.kazahstagram_shared_ai_batches set state='done',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;
  return jsonb_build_object('status','done','count',written);
end $$;

create or replace function public.kazahstagram_shared_ai_fail(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid)
returns void language sql security definer set search_path=pg_catalog,public as $$
 update public.kazahstagram_shared_ai_batches set state='failed',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id and state='processing' and attempt_id=p_attempt_id;
$$;

create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'is_mine',p.bot_name is null and p.author_id=uid,'is_ai',p.bot_name is not null,
    'likes',(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),
    'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),
    'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id)) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;
revoke all on function public.kazahstagram_shared_ai_context(uuid),public.kazahstagram_shared_feed(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_ai_context(uuid),public.kazahstagram_shared_feed(uuid) to authenticated;
revoke all on function public.kazahstagram_shared_ai_claim(uuid,uuid,uuid),public.kazahstagram_shared_ai_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_ai_fail(uuid,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_ai_claim(uuid,uuid,uuid),public.kazahstagram_shared_ai_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_ai_fail(uuid,uuid,uuid,uuid) to service_role;
