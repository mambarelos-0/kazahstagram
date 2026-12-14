-- Read markers are private to the player; existing follow-ups do not become new alerts.
do $$ begin
 if not exists(select 1 from information_schema.columns where table_schema='public' and table_name='kazahstagram_shared_ai_turns' and column_name='follow_up_read_at') then
  alter table public.kazahstagram_shared_ai_turns add column follow_up_read_at timestamptz;
  update public.kazahstagram_shared_ai_turns set follow_up_read_at=now() where follow_up is not null and follow_up_due<=now();
 end if;
end $$;
create or replace function public.kazahstagram_shared_ai_initiative_unread(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(distinct v.character_id),'[]'::jsonb) into result from (
  select character_id from public.kazahstagram_shared_ai_initiatives where world_id=p_world_id and user_id=uid and read_at is null and created_at<=now()-interval '30 seconds'
  union all
  select t.character_id from public.kazahstagram_shared_ai_turns t join public.kazahstagram_shared_ai_characters c on c.id=t.character_id where c.world_id=p_world_id and t.player_id=uid and t.follow_up is not null and t.follow_up_due<=now() and t.follow_up_read_at is null
 ) v;
 return result;
end $$;
create or replace function public.kazahstagram_shared_ai_initiative_read(p_world_id uuid,p_character_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_ai_characters c join public.kazahstagram_shared_members m on m.world_id=c.world_id and m.user_id=uid where c.id=p_character_id and c.world_id=p_world_id) then return jsonb_build_object('error','Персонаж недоступен.');end if;
 update public.kazahstagram_shared_ai_initiatives set read_at=now() where world_id=p_world_id and user_id=uid and character_id=p_character_id and read_at is null and created_at<=now()-interval '30 seconds';
 update public.kazahstagram_shared_ai_turns set follow_up_read_at=now() where character_id=p_character_id and player_id=uid and follow_up is not null and follow_up_due<=now() and follow_up_read_at is null;
 return jsonb_build_object('status','done');
end $$;
revoke all on function public.kazahstagram_shared_ai_initiative_unread(uuid),public.kazahstagram_shared_ai_initiative_read(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_ai_initiative_unread(uuid),public.kazahstagram_shared_ai_initiative_read(uuid,uuid) to authenticated;
