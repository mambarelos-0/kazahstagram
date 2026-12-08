-- Personal events never leave their owner unless the owner chooses publication.
create table if not exists public.kazahstagram_shared_private_events (
  id uuid primary key default gen_random_uuid(),
  world_id uuid not null,
  user_id uuid not null,
  client_id uuid not null,
  title text not null check(char_length(title) between 1 and 100),
  description text not null check(char_length(description) between 1 and 1000),
  answer text,
  published boolean,
  created_at timestamptz not null default now(),
  foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
  unique(world_id,user_id,client_id)
);
alter table public.kazahstagram_shared_private_events enable row level security;
revoke all on public.kazahstagram_shared_private_events from public,anon,authenticated;
create index if not exists kazahstagram_private_events_owner on public.kazahstagram_shared_private_events(world_id,user_id,created_at desc,id desc);

create or replace function public.kazahstagram_shared_events(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'description',e.description,'answer',e.answer,'published',e.published) order by e.created_at desc,e.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_private_events where world_id=p_world_id and user_id=uid order by created_at desc,id desc limit 20) e;
  return result;
end $$;

create or replace function public.kazahstagram_shared_event_save(p_world_id uuid,p_client_id uuid,p_title text,p_description text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); event_id uuid; previous_title text; previous_description text; title text:=btrim(p_title); description text:=btrim(p_description);
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  if p_client_id is null or title is null or char_length(title) not between 1 and 100 or description is null or char_length(description) not between 1 and 1000 then return jsonb_build_object('error','Неверное событие.'); end if;
  insert into public.kazahstagram_shared_private_events(world_id,user_id,client_id,title,description) values(p_world_id,uid,p_client_id,title,description) on conflict(world_id,user_id,client_id) do nothing;
  select e.id,e.title,e.description into event_id,previous_title,previous_description from public.kazahstagram_shared_private_events e where e.world_id=p_world_id and e.user_id=uid and e.client_id=p_client_id;
  if previous_title<>title or previous_description<>description then return jsonb_build_object('error','Этот запрос уже использован для другого события.'); end if;
  return jsonb_build_object('id',event_id);
end $$;

create or replace function public.kazahstagram_shared_event_answer(p_world_id uuid,p_event_id uuid,p_answer text,p_publish boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); e public.kazahstagram_shared_private_events%rowtype; clean text:=btrim(p_answer); existing text;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select * into e from public.kazahstagram_shared_private_events where world_id=p_world_id and user_id=uid and id=p_event_id for update;
  if not found then return jsonb_build_object('error','Событие недоступно.'); end if;
  if clean is null or char_length(clean) not between 1 and 1800 or p_publish is null then return jsonb_build_object('error','Напиши ответ длиной до 1800 символов.'); end if;
  if e.answer is not null then
    if e.answer=clean and e.published=p_publish then return jsonb_build_object('status','done'); end if;
    return jsonb_build_object('error','Ответ на событие уже сохранён.');
  end if;
  if p_publish then
    -- Client id is the private event id; publication and answer commit together.
    insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body) values(p_world_id,uid,e.id,clean) on conflict(world_id,author_id,client_id) do nothing;
    select body into existing from public.kazahstagram_shared_posts where world_id=p_world_id and author_id=uid and client_id=e.id;
    if existing is distinct from clean then return jsonb_build_object('error','Не удалось опубликовать ответ.'); end if;
  end if;
  update public.kazahstagram_shared_private_events set answer=clean,published=p_publish where id=e.id;
  return jsonb_build_object('status','done');
end $$;
revoke all on function public.kazahstagram_shared_events(uuid),public.kazahstagram_shared_event_save(uuid,uuid,text,text),public.kazahstagram_shared_event_answer(uuid,uuid,text,boolean) from public,anon;
grant execute on function public.kazahstagram_shared_events(uuid),public.kazahstagram_shared_event_save(uuid,uuid,text,text),public.kazahstagram_shared_event_answer(uuid,uuid,text,boolean) to authenticated;
