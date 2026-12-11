-- Return only timestamps for the current member's own conversations.
create or replace function public.kazahstagram_shared_chat_recency(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('kind',q.kind,'id',q.id,'at',q.last_at)),'[]'::jsonb) into result from (
  select 'ai' as kind,c.id::text as id,greatest(
   (select max(t.created_at) from public.kazahstagram_shared_ai_turns t where t.character_id=c.id and t.player_id=uid),
   (select max(t.follow_up_due) from public.kazahstagram_shared_ai_turns t where t.character_id=c.id and t.player_id=uid and t.follow_up is not null and t.follow_up_due<=now()),
   (select max(i.created_at) from public.kazahstagram_shared_ai_initiatives i where i.character_id=c.id and i.user_id=uid and i.world_id=p_world_id and i.created_at<=now()-interval '30 seconds')) as last_at
  from public.kazahstagram_shared_ai_characters c where c.world_id=p_world_id
  union all
  select 'player',lower(m.username),max(x.created_at) from public.kazahstagram_shared_members m left join public.kazahstagram_shared_messages x on x.world_id=p_world_id and ((x.sender_id=uid and x.recipient_id=m.user_id) or (x.sender_id=m.user_id and x.recipient_id=uid)) where m.world_id=p_world_id and m.user_id<>uid group by m.user_id,m.username
 ) q where q.last_at is not null;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_chat_recency(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_chat_recency(uuid) to authenticated;
