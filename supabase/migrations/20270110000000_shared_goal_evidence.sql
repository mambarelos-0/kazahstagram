-- Evidence for personal goals is scoped to the goal owner and the period after each goal was created.
-- Old events lack an answer timestamp: do not guess when they were completed.
alter table public.kazahstagram_shared_private_events add column if not exists goal_answered_at timestamptz;
create or replace function public.kazahstagram_shared_goal_event_answer_time() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if new.answer is not null and (tg_op='INSERT' or old.answer is null) then new.goal_answered_at:=clock_timestamp();end if;
 return new;
end $$;
revoke all on function public.kazahstagram_shared_goal_event_answer_time() from public,anon,authenticated;
drop trigger if exists kazahstagram_goal_event_answer_time on public.kazahstagram_shared_private_events;
create trigger kazahstagram_goal_event_answer_time before insert or update of answer on public.kazahstagram_shared_private_events for each row execute function public.kazahstagram_shared_goal_event_answer_time();

create or replace function public.kazahstagram_shared_goal_actions_by_goal(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 with actions as (
  select 'Публикация игрока: '||left(p.body,400) as text,p.created_at from public.kazahstagram_shared_posts p where p.world_id=p_world_id and p.author_id=uid and p.bot_name is null and p.event_id is null
  union all select 'Комментарий к посту @'||coalesce(p.bot_username,m.username)||': '||left(c.body,400),c.created_at from public.kazahstagram_shared_comments c join public.kazahstagram_shared_posts p on p.id=c.post_id and p.world_id=c.world_id join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where c.world_id=p_world_id and c.author_id=uid and c.bot_name is null
  union all select 'Решение события «'||left(e.title,80)||'»: '||left(e.answer,350),e.goal_answered_at from public.kazahstagram_shared_private_events e where e.world_id=p_world_id and e.user_id=uid and e.answer is not null and e.goal_answered_at is not null
  union all select 'Сообщение AI-персонажу @'||c.username||': '||left(t.player_text,350),t.created_at from public.kazahstagram_shared_ai_turns t join public.kazahstagram_shared_ai_characters c on c.id=t.character_id where c.world_id=p_world_id and c.user_id=uid
 )
 select coalesce(jsonb_object_agg(g.id::text,coalesce((select jsonb_agg(x.text order by x.created_at desc) from (select text,created_at from actions where created_at>g.created_at order by created_at desc limit 30) x),'[]'::jsonb)),'{}'::jsonb) into result
 from public.kazahstagram_shared_goals g where g.world_id=p_world_id and g.user_id=uid and g.is_current and not g.completed;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_goal_actions_by_goal(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_goal_actions_by_goal(uuid) to authenticated;
