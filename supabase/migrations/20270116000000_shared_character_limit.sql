-- Per-creator caps depend on the configured world capacity; existing characters are never removed.
create or replace function public.kazahstagram_shared_ai_character_add(p_world_id uuid,p_name text,p_username text,p_description text,p_personality text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); n text:=btrim(p_name); u text:=btrim(p_username); d text:=btrim(p_description); p text:=btrim(p_personality); new_id uuid; character_count integer; completed_count integer; character_limit integer;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
  perform 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid for update;
  if not found then return jsonb_build_object('error','Мир недоступен.');end if;
  if n is null or char_length(n) not between 1 and 60 or u is null or u !~ '^[[:alnum:]_]{1,40}$' or d is null or char_length(d) not between 1 and 350 or p is null or char_length(p) not between 1 and 250 then return jsonb_build_object('error','Проверь данные персонажа.');end if;
  perform 1 from public.kazahstagram_shared_worlds where id=p_world_id for update;
  select count(*) into character_count from public.kazahstagram_shared_ai_characters where world_id=p_world_id and user_id=uid;
  select count(*) into completed_count from public.kazahstagram_shared_goals where world_id=p_world_id and user_id=uid and completed;
  select case max_players when 2 then 10 when 3 then 7 else 0 end into character_limit from public.kazahstagram_shared_worlds where id=p_world_id;
  if character_count>=character_limit then return jsonb_build_object('error','Достигнут предел: '||character_limit||' персонажей на игрока.');end if;
  if character_count>=1+(completed_count/5) then return jsonb_build_object('error','Сначала выполни пять личных целей для нового персонажа.');end if;
  if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) or exists(select 1 from public.kazahstagram_shared_ai_characters where world_id=p_world_id and lower(username)=lower(u)) then return jsonb_build_object('error','Этот юзернейм уже занят.');end if;
  insert into public.kazahstagram_shared_ai_characters(world_id,user_id,name,username,description,personality) values(p_world_id,uid,n,u,d,p) returning id into new_id;
  return jsonb_build_object('id',new_id);
end $$;
