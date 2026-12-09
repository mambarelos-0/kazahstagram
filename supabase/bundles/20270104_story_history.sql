-- Events remain private; only answers explicitly published by their authors are public.
create or replace function public.kazahstagram_shared_history(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'is_mine',e.user_id=uid,'published',e.published,'author',m.name,'title',case when e.user_id=uid then e.title else null end,'description',case when e.user_id=uid then e.description else null end,'answer',e.answer,'created_at',e.created_at) order by e.created_at desc,e.id desc),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_private_events where world_id=p_world_id and answer is not null and (user_id=uid or published=true) order by created_at desc,id desc limit 100) e join public.kazahstagram_shared_members m on m.world_id=e.world_id and m.user_id=e.user_id;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_history(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_history(uuid) to authenticated;
