-- Run after multiplayer migrations through 20261229000000 and private worlds SQL.

-- Source: 20261230000000_moderation.sql
-- Admins are existing Supabase Auth users explicitly granted by the project owner.
-- Never place passwords, service keys, or an admin login in public frontend code.
create table if not exists public.kazahstagram_admins (
 user_id uuid primary key references auth.users(id) on delete cascade,
 created_at timestamptz not null default now()
);
create table if not exists public.kazahstagram_reports (
 id uuid primary key default gen_random_uuid(),
 reporter_id uuid not null references auth.users(id) on delete cascade,
 world_id uuid not null,world_type text not null check(world_type in ('single','shared')),
 world_title text not null,post_id text not null,comment_id uuid,comment_index integer,
 item_type text not null check(item_type in ('post','comment')),
 author_name text not null,author_username text not null,content text not null,post_context text,
 reason text not null,created_at timestamptz not null default now(),
 status text not null default 'open' check(status in ('open','resolved')),
 reviewed_at timestamptz,reviewed_by uuid references auth.users(id) on delete set null
);
create index if not exists kazahstagram_reports_reporter_time on public.kazahstagram_reports(reporter_id,created_at desc);
create index if not exists kazahstagram_reports_status_time on public.kazahstagram_reports(status,created_at desc);
alter table public.kazahstagram_admins enable row level security;
alter table public.kazahstagram_reports enable row level security;
revoke all on public.kazahstagram_admins,public.kazahstagram_reports from public,anon,authenticated;

create or replace function public.kazahstagram_report(p_world_type text,p_world_id uuid,p_post_id text,p_comment_index integer,p_comment_id uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); title text; item jsonb; post jsonb; n text; u text; content text; context text; kind text; reason text:=btrim(coalesce(p_reason,'')); rid uuid;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if p_world_type is null or p_world_type not in ('single','shared') or p_world_id is null or p_post_id is null or char_length(p_post_id) not between 1 and 100 or char_length(reason) not between 1 and 500 then return jsonb_build_object('error','Проверь жалобу и причину.');end if;
 if p_world_type='single' then
  if p_comment_id is not null or (p_comment_index is not null and p_comment_index not between 0 and 9999) then return jsonb_build_object('error','Неверный комментарий.');end if;
  select w.title,x into title,post from public.kazahstagram_worlds w cross join lateral jsonb_array_elements(case when jsonb_typeof(w.data->'feed')='array' then w.data->'feed' else '[]'::jsonb end) x where w.id=p_world_id and w.owner_id=uid and x->>'id'=p_post_id limit 1;
  if post is null then return jsonb_build_object('error','Публикация недоступна или ещё не сохранена.');end if;
  if p_comment_index is null then item:=post;kind:='post';else
   if jsonb_typeof(post->'comments') is distinct from 'array' then return jsonb_build_object('error','Комментарий недоступен.');end if;
   item:=post->'comments'->p_comment_index;kind:='comment';context:=left(coalesce(post->>'text',''),2000);
  end if;
  n:=left(coalesce(item->>'name',''),60);u:=left(coalesce(item->>'username',''),40);content:=left(coalesce(item->>'text',''),2000);
 else
  if p_comment_index is not null or p_post_id !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then return jsonb_build_object('error','Неверная публикация.');end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
  select w.title,coalesce(p.bot_name,m.name),coalesce(p.bot_username,m.username),p.body into title,n,u,content from public.kazahstagram_shared_posts p join public.kazahstagram_shared_worlds w on w.id=p.world_id join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where p.world_id=p_world_id and p.id=p_post_id::uuid;
  if title is null then return jsonb_build_object('error','Публикация недоступна.');end if;
  kind:='post';if p_comment_id is not null then
   context:=left(content,2000);kind:='comment';
   select coalesce(c.bot_name,m.name),coalesce(c.bot_username,m.username),c.body into n,u,content from public.kazahstagram_shared_comments c join public.kazahstagram_shared_members m on m.world_id=c.world_id and m.user_id=c.author_id where c.world_id=p_world_id and c.post_id=p_post_id::uuid and c.id=p_comment_id;
  end if;
 end if;
 if content is null or btrim(content)='' then return jsonb_build_object('error','Комментарий или пост недоступен.');end if;
 -- Serialize per reporter so parallel requests cannot bypass the daily limit or duplicate check.
 perform pg_advisory_xact_lock(hashtextextended(uid::text,0));
 if exists(select 1 from public.kazahstagram_reports r where r.reporter_id=uid and r.world_type=p_world_type and r.world_id=p_world_id and r.post_id=p_post_id and r.comment_id is not distinct from p_comment_id and r.comment_index is not distinct from p_comment_index and r.status='open') then return jsonb_build_object('error','Ты уже отправил жалобу на эту публикацию или комментарий.');end if;
 if (select count(*) from public.kazahstagram_reports where reporter_id=uid and created_at>now()-interval '24 hours')>=30 then return jsonb_build_object('error','Лимит жалоб за 24 часа исчерпан.');end if;
 insert into public.kazahstagram_reports(reporter_id,world_id,world_type,world_title,post_id,comment_id,comment_index,item_type,author_name,author_username,content,post_context,reason) values(uid,p_world_id,p_world_type,left(title,60),p_post_id,p_comment_id,p_comment_index,kind,coalesce(n,''),coalesce(u,''),left(content,2000),context,reason) returning id into rid;
 return jsonb_build_object('status','sent','id',rid);
end $$;
revoke all on function public.kazahstagram_report(text,uuid,text,integer,uuid,text) from public,anon;
grant execute on function public.kazahstagram_report(text,uuid,text,integer,uuid,text) to authenticated;

create or replace function public.kazahstagram_admin_reports(p_status text default 'open')
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_admins where user_id=uid) then return jsonb_build_object('error','Доступ запрещён.');end if;
 if p_status is null or p_status not in ('open','resolved') then return jsonb_build_object('error','Неверный статус.');end if;
 select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc,r.id desc),'[]'::jsonb) into result from (select id,reporter_id,world_id,world_type,world_title,item_type,author_name,author_username,content,post_context,reason,created_at,status,reviewed_at from public.kazahstagram_reports where status=p_status order by created_at desc,id desc limit 100) r;
 return result;
end $$;
create or replace function public.kazahstagram_admin_report_status(p_id uuid,p_status text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_admins where user_id=uid) then return jsonb_build_object('error','Доступ запрещён.');end if;
 if p_status is null or p_status not in ('open','resolved') then return jsonb_build_object('error','Неверный статус.');end if;
 update public.kazahstagram_reports set status=p_status,reviewed_at=case when p_status='resolved' then now() else null end,reviewed_by=case when p_status='resolved' then uid else null end where id=p_id;
 if not found then return jsonb_build_object('error','Жалоба не найдена.');end if;return jsonb_build_object('status',p_status);
end $$;
revoke all on function public.kazahstagram_admin_reports(text),public.kazahstagram_admin_report_status(uuid,text) from public,anon;
grant execute on function public.kazahstagram_admin_reports(text),public.kazahstagram_admin_report_status(uuid,text) to authenticated;

-- Source: 20261231000000_shared_event_relationships.sql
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
