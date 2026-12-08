-- Foundation only: shared worlds are deliberately separate from private saves.
-- Run in the Supabase SQL Editor; no client is switched to multiplayer yet.
create table if not exists public.kazahstagram_shared_worlds (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 60),
  scenario text not null check (char_length(scenario) between 1 and 2000),
  max_players integer not null check (max_players between 2 and 3),
  created_at timestamptz not null default now()
);
create table if not exists public.kazahstagram_shared_members (
  world_id uuid not null references public.kazahstagram_shared_worlds(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 60),
  username text not null check (char_length(username) between 1 and 40),
  description text not null default '' check (char_length(description) <= 1000),
  joined_at timestamptz not null default now(),
  primary key (world_id, user_id)
);
create unique index if not exists kazahstagram_shared_username_unique on public.kazahstagram_shared_members(world_id, lower(username));
create table if not exists public.kazahstagram_shared_codes (
  world_id uuid primary key references public.kazahstagram_shared_worlds(id) on delete cascade,
  code text not null unique
);
create table if not exists public.kazahstagram_join_attempts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  started_at timestamptz not null default now(),
  attempts integer not null default 0
);
alter table public.kazahstagram_shared_worlds enable row level security;
alter table public.kazahstagram_shared_members enable row level security;
alter table public.kazahstagram_shared_codes enable row level security;
alter table public.kazahstagram_join_attempts enable row level security;
revoke all on public.kazahstagram_shared_worlds, public.kazahstagram_shared_members, public.kazahstagram_shared_codes, public.kazahstagram_join_attempts from public, anon, authenticated;

-- Functions are the only authenticated interface; every privileged path verifies
-- the caller and never returns another user's invitation code.
create or replace function public.kazahstagram_create_shared_world(p_title text, p_scenario text, p_max_players integer, p_code text, p_name text, p_username text, p_description text)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare uid uuid := auth.uid(); new_id uuid; code_value text; clean_name text := btrim(p_name); clean_username text := btrim(p_username); clean_desc text := btrim(coalesce(p_description,'')); generated boolean := nullif(btrim(p_code),'') is null; tries integer := 0;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean, false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if p_title is null or char_length(btrim(p_title)) not between 1 and 60 or p_scenario is null or char_length(btrim(p_scenario)) not between 1 and 2000 or p_max_players is null or p_max_players not between 2 and 3 or clean_name is null or char_length(clean_name) not between 1 and 60 or clean_username is null or clean_username !~ '^[[:alnum:]_]{1,40}$' or char_length(clean_desc) > 1000 then return jsonb_build_object('error','Проверь данные мира и персонажа. Юзернейм: буквы, цифры и _.'); end if;
  code_value := upper(btrim(p_code));
  if not generated and (char_length(code_value) not between 6 and 32 or code_value !~ '^[A-Z0-9_-]+$') then return jsonb_build_object('error','Код должен содержать 6–32 латинские буквы, цифры, _ или -.'); end if;
  insert into public.kazahstagram_shared_worlds(owner_id,title,scenario,max_players) values(uid,btrim(p_title),btrim(p_scenario),p_max_players) returning id into new_id;
  insert into public.kazahstagram_shared_members(world_id,user_id,name,username,description) values(new_id,uid,clean_name,clean_username,clean_desc);
  loop
    tries := tries + 1;
    if generated then code_value := upper(replace(gen_random_uuid()::text,'-','')); end if;
    begin
      insert into public.kazahstagram_shared_codes(world_id,code) values(new_id,code_value);
      exit;
    exception when unique_violation then
      if not generated or tries >= 5 then
        delete from public.kazahstagram_shared_worlds where id = new_id;
        return jsonb_build_object('error','Не удалось использовать этот код. Выбери другой.');
      end if;
    end;
  end loop;
  return jsonb_build_object('id',new_id,'code',code_value);
end $$;

create or replace function public.kazahstagram_join_shared_world(p_code text, p_name text, p_username text, p_description text)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare uid uuid := auth.uid(); wid uuid; capacity integer; count_players integer; clean_name text := btrim(p_name); clean_username text := btrim(p_username); clean_desc text := btrim(coalesce(p_description,'')); attempt_count integer;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean, false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if p_code is null or char_length(btrim(p_code)) not between 6 and 32 or upper(btrim(p_code)) !~ '^[A-Z0-9_-]+$' or clean_name is null or char_length(clean_name) not between 1 and 60 or clean_username is null or clean_username !~ '^[[:alnum:]_]{1,40}$' or char_length(clean_desc) > 1000 then return jsonb_build_object('error','Проверь код и данные персонажа.'); end if;
  -- Upsert serializes attempts per user; returning errors (not raising) commits the counter.
  insert into public.kazahstagram_join_attempts(user_id,started_at,attempts) values(uid,now(),1)
  on conflict (user_id) do update set started_at = case when kazahstagram_join_attempts.started_at < now()-interval '15 minutes' then now() else kazahstagram_join_attempts.started_at end,
    attempts = case when kazahstagram_join_attempts.started_at < now()-interval '15 minutes' then 1 else kazahstagram_join_attempts.attempts + 1 end
  returning attempts into attempt_count;
  if attempt_count > 10 then return jsonb_build_object('error','Слишком много попыток. Подожди 15 минут.'); end if;
  select w.id,w.max_players into wid,capacity from public.kazahstagram_shared_codes c join public.kazahstagram_shared_worlds w on w.id=c.world_id where c.code=upper(btrim(p_code)) for update of w;
  if wid is null then return jsonb_build_object('error','Код не найден или вход недоступен.'); end if;
  if exists(select 1 from public.kazahstagram_shared_members where world_id=wid and user_id=uid) then return jsonb_build_object('id',wid,'already_member',true); end if;
  select count(*) into count_players from public.kazahstagram_shared_members where world_id=wid;
  if count_players >= capacity then return jsonb_build_object('error','В этом мире больше нет свободных мест.'); end if;
  begin
    insert into public.kazahstagram_shared_members(world_id,user_id,name,username,description) values(wid,uid,clean_name,clean_username,clean_desc);
  exception when unique_violation then return jsonb_build_object('error','Этот юзернейм уже занят в мире.'); end;
  delete from public.kazahstagram_join_attempts where user_id=uid;
  return jsonb_build_object('id',wid,'already_member',false);
end $$;

create or replace function public.kazahstagram_list_shared_worlds()
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean, false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',w.id,'title',w.title,'scenario',w.scenario,'max_players',w.max_players,'players',(select count(*) from public.kazahstagram_shared_members m where m.world_id=w.id),'is_owner',w.owner_id=uid,'code',case when w.owner_id=uid then c.code else null end,'character',jsonb_build_object('name',own.name,'username',own.username,'description',own.description)) order by w.created_at desc),'[]'::jsonb) into result
  from public.kazahstagram_shared_worlds w join public.kazahstagram_shared_members own on own.world_id=w.id and own.user_id=uid join public.kazahstagram_shared_codes c on c.world_id=w.id;
  return result;
end $$;
revoke all on function public.kazahstagram_create_shared_world(text,text,integer,text,text,text,text), public.kazahstagram_join_shared_world(text,text,text,text), public.kazahstagram_list_shared_worlds() from public, anon;
grant execute on function public.kazahstagram_create_shared_world(text,text,integer,text,text,text,text), public.kazahstagram_join_shared_world(text,text,text,text), public.kazahstagram_list_shared_worlds() to authenticated;
