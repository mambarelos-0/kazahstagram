-- Goals and their history are private to a member of a shared world.
create table if not exists public.kazahstagram_shared_goal_state (
  world_id uuid not null,user_id uuid not null,version integer not null default 0,
  primary key(world_id,user_id),
  foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
create table if not exists public.kazahstagram_shared_goals (
  id uuid primary key default gen_random_uuid(),world_id uuid not null,user_id uuid not null,
  title text not null check(char_length(title) between 1 and 100),description text not null check(char_length(description) between 1 and 500),
  completed boolean not null default false,reason text not null default '',is_current boolean not null default true,created_at timestamptz not null default now(),
  foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
create index if not exists kazahstagram_shared_goals_owner on public.kazahstagram_shared_goals(world_id,user_id,is_current,created_at);
create table if not exists public.kazahstagram_shared_goal_jobs (
  world_id uuid not null,user_id uuid not null,client_id uuid not null,kind text not null check(kind in ('generate','check')),
  target_id uuid, evidence text not null default '', replace_current boolean not null default false,
  version integer not null,attempt_id uuid not null default gen_random_uuid(),state text not null check(state in ('processing','done','failed')),updated_at timestamptz not null default now(),
  primary key(world_id,user_id,client_id),foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_goal_state enable row level security;
alter table public.kazahstagram_shared_goals enable row level security;
alter table public.kazahstagram_shared_goal_jobs enable row level security;
revoke all on public.kazahstagram_shared_goal_state,public.kazahstagram_shared_goals,public.kazahstagram_shared_goal_jobs from public,anon,authenticated;

create or replace function public.kazahstagram_shared_goals_list(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
  select jsonb_build_object('completed',(select count(*) from public.kazahstagram_shared_goals where world_id=p_world_id and user_id=uid and completed),
    'current',coalesce((select jsonb_agg(jsonb_build_object('id',g.id,'title',g.title,'description',g.description,'completed',g.completed,'reason',g.reason) order by g.created_at,g.id) from public.kazahstagram_shared_goals g where g.world_id=p_world_id and g.user_id=uid and g.is_current),'[]'::jsonb)) into result;
  return result;
end $$;

create or replace function public.kazahstagram_shared_goal_claim(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_kind text,p_target_id uuid,p_evidence text,p_replace boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare job public.kazahstagram_shared_goal_jobs%rowtype; goal public.kazahstagram_shared_goals%rowtype; v integer; inserted integer; pending_count integer; preserved integer; evidence text:=btrim(coalesce(p_evidence,''));
begin
  if p_client_id is null or p_kind is null or p_kind not in ('generate','check') or p_replace is null or char_length(evidence)>2000 or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) then return jsonb_build_object('error','Неверный запрос или мир недоступен.');end if;
  if p_kind='check' and (p_target_id is null or evidence='') then return jsonb_build_object('error','Укажи цель и своё действие.');end if;
  if p_kind='generate' and (p_target_id is not null or evidence<>'') then return jsonb_build_object('error','Неверный запрос целей.');end if;
  insert into public.kazahstagram_shared_goal_state(world_id,user_id) values(p_world_id,p_actor_id) on conflict do nothing;
  select version into v from public.kazahstagram_shared_goal_state where world_id=p_world_id and user_id=p_actor_id for update;
  select * into job from public.kazahstagram_shared_goal_jobs where world_id=p_world_id and user_id=p_actor_id and client_id=p_client_id for update;
  if found then
    if job.kind<>p_kind or job.target_id is distinct from p_target_id or job.evidence<>evidence or job.replace_current<>p_replace then return jsonb_build_object('error','Этот запрос уже использован для другого действия.');end if;
    if job.state='done' then return jsonb_build_object('status','done');end if;
    if job.state='processing' and job.updated_at>=now()-interval '90 seconds' then return jsonb_build_object('status','processing');end if;
  end if;
  if p_kind='check' then
    select * into goal from public.kazahstagram_shared_goals where world_id=p_world_id and user_id=p_actor_id and id=p_target_id and is_current and not completed;
    if not found then return jsonb_build_object('error','Цель недоступна или уже выполнена.');end if;
  else
    select count(*) into pending_count from public.kazahstagram_shared_goals where world_id=p_world_id and user_id=p_actor_id and is_current and not completed;
    if pending_count>0 and not p_replace then return jsonb_build_object('error','Сначала выполни цели или выбери замену невыполненных.');end if;
  end if;
  insert into public.kazahstagram_shared_goal_jobs(world_id,user_id,client_id,kind,target_id,evidence,replace_current,version,state)
    values(p_world_id,p_actor_id,p_client_id,p_kind,p_target_id,evidence,p_replace,v,'processing')
    on conflict(world_id,user_id,client_id) do update set version=excluded.version,state='processing',attempt_id=gen_random_uuid(),updated_at=now()
    returning * into job;
  if p_kind='check' then return jsonb_build_object('status','claimed','attempt_id',job.attempt_id,'target_goal',jsonb_build_object('id',goal.id,'title',goal.title,'description',goal.description),'evidence',evidence);end if;
  select count(*) into preserved from public.kazahstagram_shared_goals where world_id=p_world_id and user_id=p_actor_id and is_current and completed and p_replace;
  return jsonb_build_object('status','claimed','attempt_id',job.attempt_id,'goal_count',5-preserved);
end $$;

create or replace function public.kazahstagram_shared_goal_finish(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid,p_result jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare job public.kazahstagram_shared_goal_jobs%rowtype; v integer; item jsonb; needed integer; valid_count integer:=0; v_title text; v_description text; v_reason text; seen text[]:=array[]::text[];
begin
  select version into v from public.kazahstagram_shared_goal_state where world_id=p_world_id and user_id=p_actor_id for update;
  select * into job from public.kazahstagram_shared_goal_jobs where world_id=p_world_id and user_id=p_actor_id and client_id=p_client_id for update;
  if not found then return jsonb_build_object('error','Запрос не найден.');end if;
  if job.state='done' then return jsonb_build_object('status','done');end if;
  if job.state<>'processing' or job.attempt_id is distinct from p_attempt_id then return jsonb_build_object('error','Запрос уже повторяется.');end if;
  if job.version<>v then update public.kazahstagram_shared_goal_jobs set state='failed',updated_at=now() where world_id=p_world_id and user_id=p_actor_id and client_id=p_client_id;return jsonb_build_object('error','Цели изменились на другом устройстве. Обнови и повтори.');end if;
  if job.kind='check' then
    if jsonb_typeof(p_result->'completed') is distinct from 'boolean' then return jsonb_build_object('error','Не удалось проверить цель.');end if;
    v_reason:=left(btrim(coalesce(p_result->>'reason','')),500);
    if (p_result->>'completed')::boolean then update public.kazahstagram_shared_goals set completed=true,reason=v_reason where world_id=p_world_id and user_id=p_actor_id and id=job.target_id and is_current and not completed;
    else update public.kazahstagram_shared_goals set reason=v_reason where world_id=p_world_id and user_id=p_actor_id and id=job.target_id and is_current and not completed;end if;
    if not found then return jsonb_build_object('error','Цель больше недоступна.');end if;
  else
    select 5-count(*) into needed from public.kazahstagram_shared_goals where world_id=p_world_id and user_id=p_actor_id and is_current and completed and job.replace_current;
    if jsonb_typeof(p_result->'goals') is distinct from 'array' then return jsonb_build_object('error','Нейросеть не создала цели.');end if;
    if jsonb_array_length(p_result->'goals')>5 then return jsonb_build_object('error','Нейросеть вернула слишком много целей.');end if;
    for item in select * from jsonb_array_elements(p_result->'goals') loop
      v_title:=btrim(item->>'title');v_description:=btrim(item->>'description');
      if v_title is not null and char_length(v_title) between 1 and 100 and v_description is not null and char_length(v_description) between 1 and 500 and not (lower(v_title)=any(seen)) and not exists(select 1 from public.kazahstagram_shared_goals g where g.world_id=p_world_id and g.user_id=p_actor_id and g.is_current and g.completed and job.replace_current and lower(g.title)=lower(v_title)) then seen:=array_append(seen,lower(v_title));valid_count:=valid_count+1;end if;
    end loop;
    if valid_count<needed then update public.kazahstagram_shared_goal_jobs set state='failed',updated_at=now() where world_id=p_world_id and user_id=p_actor_id and client_id=p_client_id;return jsonb_build_object('error','Нейросеть вернула недостаточно целей. Старые сохранены.');end if;
    update public.kazahstagram_shared_goals set is_current=false where world_id=p_world_id and user_id=p_actor_id and is_current and (not job.replace_current or not completed);
    seen:=array[]::text[];
    for item in select * from jsonb_array_elements(p_result->'goals') loop
      exit when needed=0;v_title:=btrim(item->>'title');v_description:=btrim(item->>'description');
      if v_title is not null and char_length(v_title) between 1 and 100 and v_description is not null and char_length(v_description) between 1 and 500 and not (lower(v_title)=any(seen)) and not exists(select 1 from public.kazahstagram_shared_goals g where g.world_id=p_world_id and g.user_id=p_actor_id and g.is_current and g.completed and job.replace_current and lower(g.title)=lower(v_title)) then insert into public.kazahstagram_shared_goals(world_id,user_id,title,description) values(p_world_id,p_actor_id,v_title,v_description);seen:=array_append(seen,lower(v_title));needed:=needed-1;end if;
    end loop;
  end if;
  update public.kazahstagram_shared_goal_state set version=version+1 where world_id=p_world_id and user_id=p_actor_id;
  update public.kazahstagram_shared_goal_jobs set state='done',updated_at=now() where world_id=p_world_id and user_id=p_actor_id and client_id=p_client_id;
  return jsonb_build_object('status','done');
end $$;

create or replace function public.kazahstagram_shared_goal_fail(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid)
returns void language sql security definer set search_path=pg_catalog,public as $$
 update public.kazahstagram_shared_goal_jobs set state='failed',updated_at=now() where world_id=p_world_id and user_id=p_actor_id and client_id=p_client_id and state='processing' and attempt_id=p_attempt_id;
$$;

-- One free personal AI character, then one extra for each five private goals.
create or replace function public.kazahstagram_shared_ai_character_add(p_world_id uuid,p_name text,p_username text,p_description text,p_personality text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); n text:=btrim(p_name); u text:=btrim(p_username); d text:=btrim(p_description); p text:=btrim(p_personality); new_id uuid; character_count integer; completed_count integer;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
  perform 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid for update;
  if not found then return jsonb_build_object('error','Мир недоступен.');end if;
  if n is null or char_length(n) not between 1 and 60 or u is null or u !~ '^[[:alnum:]_]{1,40}$' or d is null or char_length(d) not between 1 and 350 or p is null or char_length(p) not between 1 and 250 then return jsonb_build_object('error','Проверь данные персонажа.');end if;
  select count(*) into character_count from public.kazahstagram_shared_ai_characters where world_id=p_world_id and user_id=uid;
  select count(*) into completed_count from public.kazahstagram_shared_goals where world_id=p_world_id and user_id=uid and completed;
  if character_count>=20 then return jsonb_build_object('error','Достигнут предел: 20 персонажей.');end if;
  if character_count>=1+(completed_count/5) then return jsonb_build_object('error','Сначала выполни пять личных целей для нового персонажа.');end if;
  if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) or exists(select 1 from public.kazahstagram_shared_ai_characters where world_id=p_world_id and user_id=uid and lower(username)=lower(u)) then return jsonb_build_object('error','Этот юзернейм уже занят.');end if;
  insert into public.kazahstagram_shared_ai_characters(world_id,user_id,name,username,description,personality) values(p_world_id,uid,n,u,d,p) returning id into new_id;
  return jsonb_build_object('id',new_id);
end $$;
revoke all on function public.kazahstagram_shared_goals_list(uuid),public.kazahstagram_shared_ai_character_add(uuid,text,text,text,text) from public,anon;
grant execute on function public.kazahstagram_shared_goals_list(uuid),public.kazahstagram_shared_ai_character_add(uuid,text,text,text,text) to authenticated;
revoke all on function public.kazahstagram_shared_goal_claim(uuid,uuid,uuid,text,uuid,text,boolean),public.kazahstagram_shared_goal_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_goal_fail(uuid,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_goal_claim(uuid,uuid,uuid,text,uuid,text,boolean),public.kazahstagram_shared_goal_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_goal_fail(uuid,uuid,uuid,uuid) to service_role;
