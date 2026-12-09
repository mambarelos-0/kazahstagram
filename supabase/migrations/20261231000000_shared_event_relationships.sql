-- Private, idempotent evaluation of an answered event; no personal event text is published.
create table if not exists public.kazahstagram_shared_event_relationship_jobs (
 event_id uuid primary key references public.kazahstagram_shared_private_events(id) on delete cascade,
 world_id uuid not null,actor_id uuid not null,attempt_id uuid not null default gen_random_uuid(),
 state text not null check(state in ('processing','done','failed')),updated_at timestamptz not null default now(),
 foreign key(world_id,actor_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_event_relationship_jobs enable row level security;
revoke all on public.kazahstagram_shared_event_relationship_jobs from public,anon,authenticated;
create or replace function public.kazahstagram_shared_event_relationship_claim(p_world_id uuid,p_event_id uuid,p_actor_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare e public.kazahstagram_shared_private_events%rowtype;j public.kazahstagram_shared_event_relationship_jobs%rowtype;inserted integer;
begin
 select * into e from public.kazahstagram_shared_private_events where world_id=p_world_id and id=p_event_id and user_id=p_actor_id and answer is not null;
 if not found or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) then return jsonb_build_object('error','Событие недоступно.');end if;
 insert into public.kazahstagram_shared_event_relationship_jobs(event_id,world_id,actor_id,state) values(p_event_id,p_world_id,p_actor_id,'processing') on conflict do nothing;
 get diagnostics inserted=row_count;select * into j from public.kazahstagram_shared_event_relationship_jobs where event_id=p_event_id for update;
 if j.state='done' then return jsonb_build_object('status','done');end if;
 if inserted=1 then return jsonb_build_object('status','claimed','attempt_id',j.attempt_id,'title',e.title,'description',e.description,'answer',e.answer);end if;
 if j.state='failed' or j.updated_at<now()-interval '90 seconds' then update public.kazahstagram_shared_event_relationship_jobs set state='processing',attempt_id=gen_random_uuid(),updated_at=now() where event_id=p_event_id returning * into j;return jsonb_build_object('status','claimed','attempt_id',j.attempt_id,'title',e.title,'description',e.description,'answer',e.answer);end if;
 return jsonb_build_object('status','processing');
end $$;
create or replace function public.kazahstagram_shared_event_relationship_finish(p_world_id uuid,p_event_id uuid,p_actor_id uuid,p_attempt_id uuid,p_changes jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare j public.kazahstagram_shared_event_relationship_jobs%rowtype;item jsonb;u text;delta integer;seen text[]:='{}';
begin
 select * into j from public.kazahstagram_shared_event_relationship_jobs where world_id=p_world_id and event_id=p_event_id and actor_id=p_actor_id for update;
 if not found then return jsonb_build_object('error','Запрос не найден.');end if;
 if j.state='done' then return jsonb_build_object('status','done');end if;
 if j.state<>'processing' or j.attempt_id is distinct from p_attempt_id then return jsonb_build_object('error','Запрос уже повторяется.');end if;
 if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_array_length(p_changes)>20 then return jsonb_build_object('error','Неверные изменения.');end if;
 for item in select * from jsonb_array_elements(p_changes) loop
  u:=lower(btrim(item->>'username'));if u is null or u=any(seen) or coalesce(item->>'delta','') !~ '^(-?[0-5])$' then continue;end if;seen:=array_append(seen,u);delta:=(item->>'delta')::integer;
  update public.kazahstagram_shared_ai_characters set relationship=greatest(-100,least(100,relationship+delta)) where world_id=p_world_id and user_id=p_actor_id and lower(username)=u;
 end loop;
 update public.kazahstagram_shared_event_relationship_jobs set state='done',updated_at=now() where event_id=p_event_id;
 return jsonb_build_object('status','done');
end $$;
create or replace function public.kazahstagram_shared_event_relationship_fail(p_world_id uuid,p_event_id uuid,p_actor_id uuid,p_attempt_id uuid)
returns void language sql security definer set search_path=pg_catalog,public as $$
 update public.kazahstagram_shared_event_relationship_jobs set state='failed',updated_at=now() where world_id=p_world_id and event_id=p_event_id and actor_id=p_actor_id and attempt_id=p_attempt_id and state='processing';
$$;
revoke all on function public.kazahstagram_shared_event_relationship_claim(uuid,uuid,uuid),public.kazahstagram_shared_event_relationship_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_event_relationship_fail(uuid,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_event_relationship_claim(uuid,uuid,uuid),public.kazahstagram_shared_event_relationship_finish(uuid,uuid,uuid,uuid,jsonb),public.kazahstagram_shared_event_relationship_fail(uuid,uuid,uuid,uuid) to service_role;
