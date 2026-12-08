-- Optional delayed follow-up remains private to the AI character's owner.
alter table public.kazahstagram_shared_ai_turns add column if not exists follow_up text;
alter table public.kazahstagram_shared_ai_turns add column if not exists follow_up_due timestamptz;
create or replace function public.kazahstagram_shared_ai_chat_finish_followup(p_world_id uuid,p_character_id uuid,p_client_id uuid,p_reply text,p_delta integer,p_follow_up text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();turn public.kazahstagram_shared_ai_turns%rowtype;result jsonb;clean text:=btrim(coalesce(p_follow_up,''));
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 perform 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and user_id=uid for update;
 if not found then return jsonb_build_object('error','Персонаж недоступен.');end if;
 select * into turn from public.kazahstagram_shared_ai_turns where character_id=p_character_id and client_id=p_client_id for update;
 if not found then return jsonb_build_object('error','Сообщение не найдено.');end if;
 if turn.reply is not null then return jsonb_build_object('status','done','reply',turn.reply);end if;
 if char_length(clean)>1000 then return jsonb_build_object('error','Слишком длинное дополнительное сообщение.');end if;
 result:=public.kazahstagram_shared_ai_chat_finish(p_world_id,p_character_id,p_client_id,p_reply,p_delta);
 if result->>'status'='done' and clean<>'' then update public.kazahstagram_shared_ai_turns set follow_up=clean,follow_up_due=now()+interval '30 seconds' where id=turn.id;end if;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_ai_chat_finish_followup(uuid,uuid,uuid,text,integer,text) from public,anon;
grant execute on function public.kazahstagram_shared_ai_chat_finish_followup(uuid,uuid,uuid,text,integer,text) to authenticated;

create or replace function public.kazahstagram_shared_ai_chat(p_world_id uuid,p_character_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_ai_characters where id=p_character_id and world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Персонаж недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('client_id',t.client_id,'text',t.player_text,'reply',t.reply,'forward',t.forward_data,'note',t.forward_note,'follow_up',case when t.follow_up_due<=now() then t.follow_up else null end) order by t.created_at,t.id),'[]'::jsonb) into result from (select * from public.kazahstagram_shared_ai_turns where character_id=p_character_id order by created_at desc,id desc limit 50) t;
 return result;
end $$;

revoke all on function public.kazahstagram_shared_ai_chat(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_ai_chat(uuid,uuid) to authenticated;
