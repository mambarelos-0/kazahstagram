-- Requires private worlds and shared-world migrations through 20261229. Apply as one SQL Editor query.

-- Source: 20261231_moderation_and_events.sql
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

-- Source: 20270101_post_images.sql
-- Generated photos are private objects; the database stores references, not image bytes.
create table if not exists public.kazahstagram_post_images (
 id uuid primary key default gen_random_uuid(),
 world_type text not null check(world_type in ('single','shared')),
 world_id uuid not null,post_id uuid not null,
 actor_id uuid references auth.users(id) on delete set null,
 state text not null check(state in ('generating','ready','failed','deleted')),
 object_path text not null,created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 unique(world_type,world_id,post_id)
);
create index if not exists kazahstagram_post_images_actor_time on public.kazahstagram_post_images(actor_id,created_at desc);
alter table public.kazahstagram_post_images enable row level security;
revoke all on public.kazahstagram_post_images from public,anon,authenticated;

-- Service-only: reserve quota before any potentially billable request.
-- Failures and unknown outcomes count toward the 24h limit and are not retried.
create or replace function public.kazahstagram_image_claim(p_actor_id uuid,p_world_type text,p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare post jsonb;title text;author text;content text;job uuid;path text;existing public.kazahstagram_post_images%rowtype;
begin
 if p_actor_id is null or p_world_type is null or p_world_type not in ('single','shared') or p_world_id is null or p_post_id is null then return jsonb_build_object('error','Неверный запрос.');end if;
 if p_world_type='single' then
  select w.title,x into title,post from public.kazahstagram_worlds w cross join lateral jsonb_array_elements(case when jsonb_typeof(w.data->'feed')='array' then w.data->'feed' else '[]'::jsonb end) with ordinality f(x,n)
   where w.id=p_world_id and w.owner_id=p_actor_id and n<=50 and x->>'id'=p_post_id::text and x->'generated'='true'::jsonb and coalesce(x->'isUser','false'::jsonb)<>'true'::jsonb limit 1;
  content:=post->>'text';author:=post->>'name';
 else
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) then return jsonb_build_object('error','Мир недоступен.');end if;
  select w.title,p.body,p.bot_name into title,content,author from public.kazahstagram_shared_worlds w join lateral (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 50) p on p.world_id=w.id where w.id=p_world_id and p.id=p_post_id and p.bot_name is not null;
 end if;
 if title is null or content is null or btrim(content)='' then return jsonb_build_object('error','Пост недоступен.');end if;
 perform pg_advisory_xact_lock(hashtextextended(p_actor_id::text,0));
 select * into existing from public.kazahstagram_post_images where world_type=p_world_type and world_id=p_world_id and post_id=p_post_id;
 if found then return jsonb_build_object('status','existing');end if;
 if (select count(*) from public.kazahstagram_post_images where actor_id=p_actor_id and created_at>now()-interval '24 hours')>=3 then return jsonb_build_object('status','limit');end if;
 job:=gen_random_uuid();path:=p_world_type||'/'||p_world_id::text||'/'||job::text||'.jpg';
 insert into public.kazahstagram_post_images(id,world_type,world_id,post_id,actor_id,state,object_path) values(job,p_world_type,p_world_id,p_post_id,p_actor_id,'generating',path) on conflict(world_type,world_id,post_id) do nothing;
 if not found then return jsonb_build_object('status','existing');end if;
 return jsonb_build_object('status','claimed','id',job,'path',path,'text',left(content,1200));
end $$;
create or replace function public.kazahstagram_image_finish(p_id uuid,p_actor_id uuid,p_success boolean)
returns void language sql security definer set search_path=pg_catalog,public as $$
 update public.kazahstagram_post_images set state=case when p_success then 'ready' else 'failed' end,updated_at=now() where id=p_id and actor_id=p_actor_id and state='generating';
$$;
revoke all on function public.kazahstagram_image_claim(uuid,text,uuid,uuid),public.kazahstagram_image_finish(uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.kazahstagram_image_claim(uuid,text,uuid,uuid),public.kazahstagram_image_finish(uuid,uuid,boolean) to service_role;

-- Read only images in the first 50 posts, after checking the current viewer.
create or replace function public.kazahstagram_image_list(p_world_type text,p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход.');end if;
 if p_world_type='single' then
  if not exists(select 1 from public.kazahstagram_worlds where id=p_world_id and owner_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
  select coalesce(jsonb_agg(jsonb_build_object('post_id',i.post_id,'path',i.object_path)),'[]'::jsonb) into result from public.kazahstagram_post_images i join public.kazahstagram_worlds w on w.id=i.world_id
  where i.world_type='single' and i.world_id=p_world_id and i.state='ready' and exists(select 1 from jsonb_array_elements(case when jsonb_typeof(w.data->'feed')='array' then w.data->'feed' else '[]'::jsonb end) with ordinality f(x,n) where n<=50 and x->>'id'=i.post_id::text);
 elsif p_world_type='shared' then
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
  select coalesce(jsonb_agg(jsonb_build_object('post_id',i.post_id,'path',i.object_path)),'[]'::jsonb) into result from public.kazahstagram_post_images i
  where i.world_type='shared' and i.world_id=p_world_id and i.state='ready' and exists(select 1 from (select id from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 50) p where p.id=i.post_id);
 else return jsonb_build_object('error','Неверный тип мира.');end if;
 return result;
end $$;
revoke all on function public.kazahstagram_image_list(text,uuid) from public,anon;
grant execute on function public.kazahstagram_image_list(text,uuid) to authenticated;

-- Safe garbage collection: candidates are removed via Storage API, never SQL.
create or replace function public.kazahstagram_image_cleanup_candidates(p_actor_id uuid,p_world_type text,p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare result jsonb;
begin
 if p_world_type='single' then
  if not exists(select 1 from public.kazahstagram_worlds where id=p_world_id and owner_id=p_actor_id) then return jsonb_build_object('error','Мир недоступен.');end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'path',i.object_path)),'[]'::jsonb) into result from public.kazahstagram_post_images i join public.kazahstagram_worlds w on w.id=i.world_id
  where i.world_type='single' and i.world_id=p_world_id and i.state in ('ready','failed','generating') and (i.state<>'generating' or i.updated_at<now()-interval '10 minutes') and (i.state<>'ready' or not exists(select 1 from jsonb_array_elements(case when jsonb_typeof(w.data->'feed')='array' then w.data->'feed' else '[]'::jsonb end) with ordinality f(x,n) where n<=50 and x->>'id'=i.post_id::text));
 elsif p_world_type='shared' then
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) then return jsonb_build_object('error','Мир недоступен.');end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'path',i.object_path)),'[]'::jsonb) into result from public.kazahstagram_post_images i
  where i.world_type='shared' and i.world_id=p_world_id and i.state in ('ready','failed','generating') and (i.state<>'generating' or i.updated_at<now()-interval '10 minutes') and (i.state<>'ready' or not exists(select 1 from (select id from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 50) p where p.id=i.post_id));
 else return jsonb_build_object('error','Неверный тип мира.');end if;
 return result;
end $$;
create or replace function public.kazahstagram_image_cleanup_done(p_actor_id uuid,p_world_type text,p_world_id uuid,p_ids uuid[])
returns void language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if p_world_type='single' and not exists(select 1 from public.kazahstagram_worlds where id=p_world_id and owner_id=p_actor_id) then return;end if;
 if p_world_type='shared' and not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) then return;end if;
 if p_world_type not in ('single','shared') or p_ids is null or cardinality(p_ids)>1000 then return;end if;
 update public.kazahstagram_post_images set state='deleted',updated_at=now() where world_type=p_world_type and world_id=p_world_id and id=any(p_ids);
end $$;
revoke all on function public.kazahstagram_image_cleanup_candidates(uuid,text,uuid),public.kazahstagram_image_cleanup_done(uuid,text,uuid,uuid[]) from public,anon,authenticated;
grant execute on function public.kazahstagram_image_cleanup_candidates(uuid,text,uuid),public.kazahstagram_image_cleanup_done(uuid,text,uuid,uuid[]) to service_role;

-- Return IDs of exactly this batch, so images cannot be attached to older posts by accident.
create or replace function public.kazahstagram_shared_ai_finish(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid,p_posts jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare batch public.kazahstagram_shared_ai_batches%rowtype; item jsonb; n text; u text; t text; written integer:=0; inserted_id uuid; inserted_ids uuid[]:='{}';
begin
  select * into batch from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id for update;
  if not found then return jsonb_build_object('error','Запрос не найден.'); end if;
  if batch.state='done' then return jsonb_build_object('status','done'); end if;
  if batch.state<>'processing' or batch.attempt_id<>p_attempt_id then return jsonb_build_object('error','Запрос уже повторяется.'); end if;
  perform 1 from public.kazahstagram_shared_worlds where id=p_world_id for update;
  if jsonb_typeof(p_posts) is distinct from 'array' then return jsonb_build_object('error','Неверные данные нейросети.'); end if;
  if jsonb_array_length(p_posts)>15 then return jsonb_build_object('error','Неверные данные нейросети.'); end if;
  for item in select * from jsonb_array_elements(p_posts) loop
    n:=btrim(item->>'name'); u:=regexp_replace(btrim(item->>'username'),'^@+',''); t:=btrim(item->>'text');
    if n is null or char_length(n) not between 1 and 60 or u is null or char_length(u) not between 1 and 40 or u !~ '^[[:alnum:]_]+$' or t is null or char_length(t) not between 1 and 1200 then continue; end if;
    if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=lower(u)) then continue; end if;
  perform public.kazahstagram_shared_avatar_new(p_world_id,u,item->>'avatar_id');
    insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body,bot_name,bot_username,bot_bio,bot_followers,bot_is_news,created_at) values(p_world_id,p_actor_id,gen_random_uuid(),t,n,u,left(btrim(coalesce(item->>'bio','')),200),case when coalesce(item->>'followers','') ~ '^[0-9]{1,9}$' then least((item->>'followers')::integer,100000000) else 0 end,coalesce(item->'is_news'='true'::jsonb,false),now() - (written * interval '1 microsecond')) returning id into inserted_id;
    inserted_ids:=array_append(inserted_ids,inserted_id);
    written:=written+1;
  end loop;
  if written=0 then update public.kazahstagram_shared_ai_batches set state='failed',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;return jsonb_build_object('error','Нейросеть не создала подходящих постов.'); end if;
  update public.kazahstagram_shared_ai_batches set state='done',updated_at=now() where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id;
  return jsonb_build_object('status','done','count',written,'post_ids',to_jsonb(inserted_ids));
end $$;
-- Scheduled worker also handles deleted worlds and interrupted jobs.
create or replace function public.kazahstagram_image_gc_candidates()
returns jsonb language sql security definer set search_path=pg_catalog,public as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'path',x.object_path)),'[]'::jsonb) from (
  select i.id,i.object_path from public.kazahstagram_post_images i
  left join public.kazahstagram_worlds w on i.world_type='single' and w.id=i.world_id
  left join public.kazahstagram_shared_worlds sw on i.world_type='shared' and sw.id=i.world_id
  where i.state in ('ready','failed','generating') and (i.state<>'generating' or i.updated_at<now()-interval '10 minutes')
   and (i.state<>'ready' or (i.world_type='single' and (w.id is null or not exists(select 1 from jsonb_array_elements(case when jsonb_typeof(w.data->'feed')='array' then w.data->'feed' else '[]'::jsonb end) with ordinality f(x,n) where n<=50 and x->>'id'=i.post_id::text)))
   or (i.world_type='shared' and (sw.id is null or not exists(select 1 from (select id from public.kazahstagram_shared_posts where world_id=i.world_id order by created_at desc,id desc limit 50) p where p.id=i.post_id))))
  order by i.updated_at limit 100
 ) x;
$$;
create or replace function public.kazahstagram_image_gc_done(p_ids uuid[])
returns void language sql security definer set search_path=pg_catalog,public as $$
 update public.kazahstagram_post_images set state='deleted',updated_at=now() where cardinality(p_ids)<=100 and id=any(p_ids);
$$;
revoke all on function public.kazahstagram_image_gc_candidates(),public.kazahstagram_image_gc_done(uuid[]) from public,anon,authenticated;
grant execute on function public.kazahstagram_image_gc_candidates(),public.kazahstagram_image_gc_done(uuid[]) to service_role;

-- Source: 20270102_shared_profile.sql
-- Profile data remains scoped to members of the shared world. No player gets an automatic avatar.
alter table public.kazahstagram_shared_members add column if not exists profile_bio text not null default '';
alter table public.kazahstagram_shared_members add column if not exists avatar text;

create or replace function public.kazahstagram_shared_profiles(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('name',m.name,'username',m.username,'description',m.description,'profile_bio',m.profile_bio,'avatar',m.avatar,'is_mine',m.user_id=uid)),'[]'::jsonb) into result from public.kazahstagram_shared_members m where m.world_id=p_world_id;
 return result;
end $$;

-- Username is intentionally immutable: posts, mentions and follows refer to it.
-- NULL avatar means preserve; empty string explicitly removes a user-uploaded image.
create or replace function public.kazahstagram_shared_profile_update(p_world_id uuid,p_name text,p_description text,p_profile_bio text,p_avatar text,p_title text default null,p_scenario text default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();owner boolean; image_bytes bytea; mime text;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 if p_name is null or char_length(btrim(p_name)) not between 1 and 60 or p_description is null or char_length(p_description)>1000 or p_profile_bio is null or char_length(p_profile_bio)>160 then return jsonb_build_object('error','Проверь поля профиля.');end if;
 if p_avatar is not null and p_avatar<>'' then
  if length(p_avatar)>266700 or p_avatar !~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/]+={0,2}$' then return jsonb_build_object('error','Неверный файл аватара.');end if;
  begin image_bytes:=decode(split_part(p_avatar,',',2),'base64');exception when others then return jsonb_build_object('error','Неверный файл аватара.');end;
  mime:=split_part(split_part(p_avatar,':',2),';',1);
  if length(image_bytes)>200000 or length(image_bytes)<12 or not ((mime='image/png' and substring(image_bytes from 1 for 8)=decode('89504e470d0a1a0a','hex')) or (mime='image/jpeg' and substring(image_bytes from 1 for 3)=decode('ffd8ff','hex')) or (mime='image/webp' and substring(image_bytes from 1 for 4)=decode('52494646','hex') and substring(image_bytes from 9 for 4)=decode('57454250','hex'))) then return jsonb_build_object('error','Выбери PNG, JPEG или WebP размером до 200 КБ.');end if;
 end if;
 select owner_id=uid into owner from public.kazahstagram_shared_worlds where id=p_world_id;
 if p_title is not null or p_scenario is not null then
  if not coalesce(owner,false) then return jsonb_build_object('error','Только создатель может изменить мир.');end if;
  if p_title is null or char_length(btrim(p_title)) not between 1 and 60 or p_scenario is null or char_length(btrim(p_scenario)) not between 1 and 2000 then return jsonb_build_object('error','Проверь название и сценарий мира.');end if;
  update public.kazahstagram_shared_worlds set title=btrim(p_title),scenario=btrim(p_scenario) where id=p_world_id;
 end if;
 update public.kazahstagram_shared_members set name=btrim(p_name),description=p_description,profile_bio=p_profile_bio,avatar=case when p_avatar is null then avatar when p_avatar='' then null else p_avatar end where world_id=p_world_id and user_id=uid;
 return jsonb_build_object('status','done');
end $$;
revoke all on function public.kazahstagram_shared_profiles(uuid),public.kazahstagram_shared_profile_update(uuid,text,text,text,text,text,text) from public,anon;
grant execute on function public.kazahstagram_shared_profiles(uuid),public.kazahstagram_shared_profile_update(uuid,text,text,text,text,text,text) to authenticated;

-- Source: 20270103_shared_social_fixes.sql
-- Simulated audience is separate from real player-to-player follows.
alter table public.kazahstagram_shared_members add column if not exists ai_audience integer not null default 0 check (ai_audience between 0 and 100000000);
create table if not exists public.kazahstagram_shared_audience_awards (
 world_id uuid not null, actor_id uuid not null, client_id uuid not null,
 primary key(world_id,actor_id,client_id),
 foreign key(world_id,actor_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade
);
alter table public.kazahstagram_shared_audience_awards enable row level security;
revoke all on public.kazahstagram_shared_audience_awards from public,anon,authenticated;

-- Posts and audience award commit atomically; a completed batch can never award twice.
create or replace function public.kazahstagram_shared_ai_finish_audience(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid,p_posts jsonb,p_virality numeric,p_award boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare result jsonb; batch_state text; audience integer; gain integer;
begin
 select state into batch_state from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id for update;
 if batch_state is null then return jsonb_build_object('error','Запрос не найден.'); end if;
 result:=public.kazahstagram_shared_ai_finish(p_world_id,p_actor_id,p_client_id,p_attempt_id,p_posts);
 if result->>'status'='done' and batch_state='processing' and p_award then
  insert into public.kazahstagram_shared_audience_awards(world_id,actor_id,client_id) values(p_world_id,p_actor_id,p_client_id) on conflict do nothing;
  if found then
   select ai_audience into audience from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id for update;
   gain:=greatest(1,round((4+audience*0.20)*greatest(0.5,least(1.5,coalesce(p_virality,1)))))::integer;
   update public.kazahstagram_shared_members set ai_audience=least(100000000,ai_audience+gain) where world_id=p_world_id and user_id=p_actor_id;
  end if;
 end if;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_ai_finish_audience(uuid,uuid,uuid,uuid,jsonb,numeric,boolean) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_ai_finish_audience(uuid,uuid,uuid,uuid,jsonb,numeric,boolean) to service_role;

create or replace function public.kazahstagram_shared_players(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('name',m.name,'username',m.username,'description',m.description,'is_mine',m.user_id=uid,
 'following',exists(select 1 from public.kazahstagram_shared_follows f where f.world_id=p_world_id and f.follower_id=uid and f.target_id=m.user_id),
 'follows_me',exists(select 1 from public.kazahstagram_shared_follows f where f.world_id=p_world_id and f.follower_id=m.user_id and f.target_id=uid),
 'followers',m.ai_audience+(select count(*) from public.kazahstagram_shared_follows f where f.world_id=p_world_id and f.target_id=m.user_id)) order by m.joined_at,m.username),'[]'::jsonb) into result from public.kazahstagram_shared_members m where m.world_id=p_world_id;
 return result;
end $$;

create or replace function public.kazahstagram_shared_notification_read(p_world_id uuid,p_notification_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 update public.kazahstagram_shared_notifications set read_at=coalesce(read_at,now()) where world_id=p_world_id and recipient_id=uid and id=p_notification_id;
 if not found then return jsonb_build_object('error','Уведомление недоступно.');end if;
 return jsonb_build_object('status','done');
end $$;
revoke all on function public.kazahstagram_shared_notification_read(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_notification_read(uuid,uuid) to authenticated;

-- Source: 20270104_story_history.sql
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

-- Source: 20270105_shared_event_feed.sql
-- A completed event becomes a public, non-interactive story card.
alter table public.kazahstagram_shared_posts add column if not exists event_id uuid references public.kazahstagram_shared_private_events(id) on delete set null;
create unique index if not exists kazahstagram_shared_event_post_unique on public.kazahstagram_shared_posts(event_id) where event_id is not null;
create or replace function public.kazahstagram_shared_event_complete(p_world_id uuid,p_event_id uuid,p_answer text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();e public.kazahstagram_shared_private_events%rowtype;clean text:=btrim(p_answer);post public.kazahstagram_shared_posts%rowtype;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход.');end if;
 select * into e from public.kazahstagram_shared_private_events where world_id=p_world_id and user_id=uid and id=p_event_id for update;
 if not found or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Событие недоступно.');end if;
 if clean is null or char_length(clean) not between 1 and 1800 then return jsonb_build_object('error','Напиши ответ длиной до 1800 символов.');end if;
 if e.answer is not null and e.answer<>clean then return jsonb_build_object('error','Ответ уже сохранён.');end if;
 insert into public.kazahstagram_shared_posts(world_id,author_id,client_id,body,event_id) values(p_world_id,uid,e.id,clean,e.id) on conflict(world_id,author_id,client_id) do nothing;
 select * into post from public.kazahstagram_shared_posts where world_id=p_world_id and author_id=uid and client_id=e.id;
 if post.body is distinct from clean or post.event_id is distinct from e.id then return jsonb_build_object('error','Этот ответ уже был сохранён в прежнем формате.');end if;
 update public.kazahstagram_shared_private_events set answer=clean,published=true where id=e.id;
 return jsonb_build_object('status','done','post_id',post.id);
end $$;
revoke all on function public.kazahstagram_shared_event_complete(uuid,uuid,text) from public,anon;
grant execute on function public.kazahstagram_shared_event_complete(uuid,uuid,text) to authenticated;

-- Block direct API attempts as well as UI interactions on event cards.
create or replace function public.kazahstagram_shared_block_event_interaction() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if exists(select 1 from public.kazahstagram_shared_posts where id=new.post_id and event_id is not null) then raise exception 'У события нет лайков и комментариев.';end if;
 return new;
end $$;
revoke all on function public.kazahstagram_shared_block_event_interaction() from public,anon,authenticated;
drop trigger if exists kazahstagram_event_no_likes on public.kazahstagram_shared_likes;
create trigger kazahstagram_event_no_likes before insert or update on public.kazahstagram_shared_likes for each row execute function public.kazahstagram_shared_block_event_interaction();
drop trigger if exists kazahstagram_event_no_comments on public.kazahstagram_shared_comments;
create trigger kazahstagram_event_no_comments before insert or update on public.kazahstagram_shared_comments for each row execute function public.kazahstagram_shared_block_event_interaction();

-- Both jobs are committed together, so an uncertain retry cannot duplicate posts or relationship changes.
create or replace function public.kazahstagram_shared_event_finish(p_world_id uuid,p_actor_id uuid,p_event_id uuid,p_attempt_id uuid,p_relationship_attempt uuid,p_posts jsonb,p_changes jsonb,p_virality numeric)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare result jsonb; rel jsonb;
begin
 if p_relationship_attempt is not null then
  rel:=public.kazahstagram_shared_event_relationship_finish(p_world_id,p_event_id,p_actor_id,p_relationship_attempt,p_changes);
  if rel->>'status' is distinct from 'done' then raise exception 'Не удалось сохранить отношения.';end if;
 end if;
 result:=public.kazahstagram_shared_ai_finish_audience(p_world_id,p_actor_id,p_event_id,p_attempt_id,p_posts,p_virality,true);
 if result->>'status' is distinct from 'done' then raise exception 'Не удалось сохранить реакции.';end if;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_event_finish(uuid,uuid,uuid,uuid,uuid,jsonb,jsonb,numeric) from public,anon,authenticated;
grant execute on function public.kazahstagram_shared_event_finish(uuid,uuid,uuid,uuid,uuid,jsonb,jsonb,numeric) to service_role;

create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'is_mine',p.bot_name is null and p.author_id=uid,'is_ai',p.bot_name is not null,'is_event',p.event_id is not null,'event_title',(select e.title from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'event_description',(select e.description from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'is_news',coalesce(p.bot_is_news,false),'reply_to',(select jsonb_build_object('id',r.id,'text',r.body,'name',coalesce(r.bot_name,rm.name),'username',coalesce(r.bot_username,rm.username)) from public.kazahstagram_shared_posts r join public.kazahstagram_shared_members rm on rm.world_id=r.world_id and rm.user_id=r.author_id where r.id=p.reply_to and r.world_id=p.world_id),
    'likes',(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),
    'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),
    'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;



-- New event cards publish title and description; older answer-only shares remain private.
create or replace function public.kazahstagram_shared_history(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'is_mine',e.user_id=uid,'published',e.published,'is_public_event',exists(select 1 from public.kazahstagram_shared_posts p where p.event_id=e.id),'author',m.name,'title',case when e.user_id=uid or exists(select 1 from public.kazahstagram_shared_posts p where p.event_id=e.id) then e.title else null end,'description',case when e.user_id=uid or exists(select 1 from public.kazahstagram_shared_posts p where p.event_id=e.id) then e.description else null end,'answer',e.answer,'created_at',e.created_at) order by e.created_at desc,e.id desc),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_private_events where world_id=p_world_id and answer is not null and (user_id=uid or published=true) order by created_at desc,id desc limit 100) e join public.kazahstagram_shared_members m on m.world_id=e.world_id and m.user_id=e.user_id;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_history(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_history(uuid) to authenticated;

-- Only the owner of an explicitly published full event may request its reactions.
create or replace function public.kazahstagram_shared_event_for_feed(p_world_id uuid,p_event_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select jsonb_build_object('id',e.id,'title',e.title,'description',e.description,'answer',e.answer,'published',e.published) into result from public.kazahstagram_shared_private_events e where e.world_id=p_world_id and e.id=p_event_id and e.user_id=uid and e.published and e.answer is not null and exists(select 1 from public.kazahstagram_shared_posts p where p.world_id=e.world_id and p.event_id=e.id);
 return coalesce(result,jsonb_build_object('error','Опубликованное событие недоступно.'));
end $$;
revoke all on function public.kazahstagram_shared_event_for_feed(uuid,uuid) from public,anon;
grant execute on function public.kazahstagram_shared_event_for_feed(uuid,uuid) to authenticated;

create or replace function public.kazahstagram_shared_search(p_world_id uuid,p_query text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();q text:=lower(btrim(coalesce(p_query,'')));result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 if char_length(q) not between 1 and 100 then return jsonb_build_object('error','Введи запрос длиной до 100 символов.');end if;
 select jsonb_build_object(
 'accounts',coalesce((select jsonb_agg(jsonb_build_object('name',a.name,'username',a.username,'is_ai',a.is_ai)) from (select * from (
  select m.name,m.username,false as is_ai from public.kazahstagram_shared_members m where m.world_id=p_world_id and (position(q in lower(m.name))>0 or position(q in lower(m.username))>0)
  union all
  select bot.name,bot.username,true as is_ai from (select distinct on(lower(b.username)) b.name,b.username from (
   select bot_name as name,bot_username as username,created_at,id from public.kazahstagram_shared_posts where world_id=p_world_id and bot_username is not null
   union all select bot_name,bot_username,created_at,id from public.kazahstagram_shared_comments where world_id=p_world_id and bot_username is not null
  ) b where position(q in lower(b.name))>0 or position(q in lower(b.username))>0 order by lower(b.username),b.created_at desc,b.id desc limit 50) bot
 ) combined limit 50) a),'[]'::jsonb),
 'posts',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'text',p.body,'is_event',p.event_id is not null,'event_title',(select e.title from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'event_description',(select e.description from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'is_ai',p.bot_name is not null,'is_mine',p.bot_name is null and p.author_id=uid) order by p.created_at desc,p.id desc) from (
  select * from public.kazahstagram_shared_posts where world_id=p_world_id and position(q in lower(body))>0 order by created_at desc,id desc limit 50
 ) p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id),'[]'::jsonb)) into result;
 return result;
end $$;

create or replace function public.kazahstagram_shared_post_get(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select jsonb_build_object('id',p.id,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'text',p.body,'is_event',p.event_id is not null,'event_title',(select e.title from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'event_description',(select e.description from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'is_ai',p.bot_name is not null,'is_mine',p.bot_name is null and p.author_id=uid) into result from public.kazahstagram_shared_posts p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id where p.world_id=p_world_id and p.id=p_post_id;
 return coalesce(result,jsonb_build_object('error','Пост недоступен.'));
end $$;

create or replace function public.kazahstagram_shared_bookmarks_list(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('kind',b.kind,'id',coalesce(c.id,p.id),'text',coalesce(c.body,p.body),'name',coalesce(c.bot_name,cm.name,p.bot_name,pm.name),'username',coalesce(c.bot_username,cm.username,p.bot_username,pm.username),'post',jsonb_build_object('id',p.id,'text',p.body,'name',coalesce(p.bot_name,pm.name),'username',coalesce(p.bot_username,pm.username),'is_event',p.event_id is not null,'event_title',(select e.title from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'event_description',(select e.description from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'is_ai',p.bot_name is not null,'is_mine',p.bot_name is null and p.author_id=uid)) order by b.created_at desc),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_bookmarks where world_id=p_world_id and user_id=uid order by created_at desc) b
 left join public.kazahstagram_shared_comments c on c.id=b.comment_id and c.world_id=b.world_id
 join public.kazahstagram_shared_posts p on p.id=coalesce(b.post_id,c.post_id) and p.world_id=b.world_id
 join public.kazahstagram_shared_members pm on pm.world_id=p.world_id and pm.user_id=p.author_id
 left join public.kazahstagram_shared_members cm on cm.world_id=c.world_id and cm.user_id=c.author_id;
 return result;
end $$;

-- Source: 20270106_shared_polish.sql
-- Explicitly configured character audiences and user-supplied world bot avatars.
alter table public.kazahstagram_shared_ai_characters add column if not exists followers integer default null check(followers between 0 and 100000000);
alter table public.kazahstagram_shared_ai_characters add column if not exists use_custom_avatar boolean not null default false;
create table if not exists public.kazahstagram_shared_custom_bot_avatars(world_id uuid not null references public.kazahstagram_shared_worlds(id) on delete cascade,username text not null,avatar text not null,primary key(world_id,username));
alter table public.kazahstagram_shared_custom_bot_avatars enable row level security;
revoke all on public.kazahstagram_shared_custom_bot_avatars from public,anon,authenticated;
create or replace function public.kazahstagram_shared_avatar_file_valid(p_avatar text) returns boolean language plpgsql immutable set search_path=pg_catalog,public as $$
declare bytes bytea;mime text;
begin
 if p_avatar is null or length(p_avatar)>266700 or p_avatar !~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/]+={0,2}$' then return false;end if;
 begin bytes:=decode(split_part(p_avatar,',',2),'base64');exception when others then return false;end;
 mime:=split_part(split_part(p_avatar,':',2),';',1);
 return length(bytes) between 12 and 200000 and ((mime='image/png' and substring(bytes from 1 for 8)=decode('89504e470d0a1a0a','hex')) or (mime='image/jpeg' and substring(bytes from 1 for 3)=decode('ffd8ff','hex')) or (mime='image/webp' and substring(bytes from 1 for 4)=decode('52494646','hex') and substring(bytes from 9 for 4)=decode('57454250','hex')));
end $$;
revoke all on function public.kazahstagram_shared_avatar_file_valid(text) from public,anon,authenticated;
create or replace function public.kazahstagram_shared_custom_avatar_set(p_world_id uuid,p_username text,p_avatar text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();u text:=lower(btrim(p_username));
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 if exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and lower(username)=u) then return jsonb_build_object('error','Нельзя менять аватар игрока.');end if;
 if not exists(select 1 from public.kazahstagram_shared_ai_characters where world_id=p_world_id and user_id=uid and lower(username)=u) and not (exists(select 1 from public.kazahstagram_shared_worlds where id=p_world_id and owner_id=uid) and (exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=u) or exists(select 1 from public.kazahstagram_shared_comments where world_id=p_world_id and lower(bot_username)=u))) then return jsonb_build_object('error','Аватар может изменить создатель мира или владелец главного персонажа.');end if;
 if p_avatar='' then delete from public.kazahstagram_shared_custom_bot_avatars where world_id=p_world_id and username=u;update public.kazahstagram_shared_ai_characters set use_custom_avatar=false where world_id=p_world_id and user_id=uid and lower(username)=u;return jsonb_build_object('status','done');end if;
 if not coalesce(public.kazahstagram_shared_avatar_file_valid(p_avatar),false) then return jsonb_build_object('error','Выбери PNG, JPEG или WebP до 200 КБ.');end if;
 insert into public.kazahstagram_shared_custom_bot_avatars(world_id,username,avatar) values(p_world_id,u,p_avatar) on conflict(world_id,username) do update set avatar=excluded.avatar;
 update public.kazahstagram_shared_ai_characters set use_custom_avatar=true where world_id=p_world_id and user_id=uid and lower(username)=u;
 return jsonb_build_object('status','done');
end $$;
create or replace function public.kazahstagram_shared_custom_avatars(p_world_id uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('username',username,'avatar',avatar)),'[]'::jsonb) into result from public.kazahstagram_shared_custom_bot_avatars a where a.world_id=p_world_id and not exists(select 1 from public.kazahstagram_shared_ai_characters c where c.world_id=a.world_id and c.user_id=uid and lower(c.username)=a.username and not c.use_custom_avatar);return result;
end $$;
revoke all on function public.kazahstagram_shared_custom_avatar_set(uuid,text,text),public.kazahstagram_shared_custom_avatars(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_custom_avatar_set(uuid,text,text),public.kazahstagram_shared_custom_avatars(uuid) to authenticated;

-- Creation and optional upload commit in one transaction; no avatar is assigned automatically.
create or replace function public.kazahstagram_shared_character_create(p_world_id uuid,p_name text,p_username text,p_description text,p_personality text,p_followers integer,p_avatar text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare result jsonb; avatar_result jsonb;
begin
 if p_followers is null or p_followers<0 or p_followers>100000000 then return jsonb_build_object('error','Укажи число подписчиков от 0 до 100 000 000.');end if;
 if p_avatar is not null and not coalesce(public.kazahstagram_shared_avatar_file_valid(p_avatar),false) then return jsonb_build_object('error','Выбери PNG, JPEG или WebP до 200 КБ.');end if;
 result:=public.kazahstagram_shared_ai_character_add(p_world_id,p_name,p_username,p_description,p_personality);
 if result->>'error' is not null then return result;end if;
 update public.kazahstagram_shared_ai_characters set followers=p_followers where id=(result->>'id')::uuid and user_id=auth.uid();
 if p_avatar is not null then avatar_result:=public.kazahstagram_shared_custom_avatar_set(p_world_id,p_username,p_avatar);if avatar_result->>'status' is distinct from 'done' then raise exception 'Не удалось сохранить аватар.';end if;end if;
 return result;
end $$;
revoke all on function public.kazahstagram_shared_character_create(uuid,text,text,text,text,integer,text) from public,anon;
grant execute on function public.kazahstagram_shared_character_create(uuid,text,text,text,text,integer,text) to authenticated;

-- Snapshots of simulated engagement, in addition to actual member likes.
alter table public.kazahstagram_shared_posts add column if not exists simulated_likes integer;
alter table public.kazahstagram_shared_comments add column if not exists simulated_likes integer;
create or replace function public.kazahstagram_shared_estimate_likes() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare audience numeric:=0;factor numeric;
begin
 if new.bot_username is not null then
  if tg_table_name='kazahstagram_shared_posts' then select coalesce((select c.followers from public.kazahstagram_shared_ai_characters c where c.world_id=new.world_id and c.user_id=new.author_id and lower(c.username)=lower(new.bot_username) limit 1),new.bot_followers,0) into audience;
  else audience:=coalesce(new.bot_followers,0);end if;
 else select m.ai_audience+(select count(*) from public.kazahstagram_shared_follows f where f.world_id=new.world_id and f.target_id=new.author_id) into audience from public.kazahstagram_shared_members m where m.world_id=new.world_id and m.user_id=new.author_id;end if;
 factor:=case when tg_table_name='kazahstagram_shared_posts' then 0.025 else 0.012 end;
 new.simulated_likes:=case when coalesce(audience,0)>0 then least(10000000,greatest(1,round(audience*factor)))::integer else 0 end;return new;
end $$;
revoke all on function public.kazahstagram_shared_estimate_likes() from public,anon,authenticated;
drop trigger if exists kazahstagram_post_estimate_likes on public.kazahstagram_shared_posts;
create trigger kazahstagram_post_estimate_likes before insert on public.kazahstagram_shared_posts for each row execute function public.kazahstagram_shared_estimate_likes();
drop trigger if exists kazahstagram_comment_estimate_likes on public.kazahstagram_shared_comments;
create trigger kazahstagram_comment_estimate_likes before insert on public.kazahstagram_shared_comments for each row execute function public.kazahstagram_shared_estimate_likes();
update public.kazahstagram_shared_posts p set simulated_likes=least(10000000,round(greatest(0,case when p.bot_username is not null then coalesce((select c.followers from public.kazahstagram_shared_ai_characters c where c.world_id=p.world_id and c.user_id=p.author_id and lower(c.username)=lower(p.bot_username) limit 1),p.bot_followers,0) else coalesce((select m.ai_audience from public.kazahstagram_shared_members m where m.world_id=p.world_id and m.user_id=p.author_id),0) end)*0.025))::integer where simulated_likes is null;
update public.kazahstagram_shared_comments c set simulated_likes=least(10000000,round(greatest(0,coalesce(c.bot_followers,0))*0.012))::integer where simulated_likes is null;
update public.kazahstagram_shared_posts p set simulated_likes=1 where simulated_likes=0 and ((p.bot_username is not null and coalesce(p.bot_followers,0)>0) or (p.bot_username is null and exists(select 1 from public.kazahstagram_shared_members m where m.world_id=p.world_id and m.user_id=p.author_id and m.ai_audience>0)));
update public.kazahstagram_shared_comments set simulated_likes=1 where simulated_likes=0 and coalesce(bot_followers,0)>0;

-- Presence is scoped to shared-world members, expires automatically and is only an approximation.
create table if not exists public.kazahstagram_shared_presence(world_id uuid not null,user_id uuid not null,last_seen timestamptz not null default now(),primary key(world_id,user_id),foreign key(world_id,user_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade);
alter table public.kazahstagram_shared_presence enable row level security;
revoke all on public.kazahstagram_shared_presence from public,anon,authenticated;
create or replace function public.kazahstagram_shared_presence_ping(p_world_id uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 insert into public.kazahstagram_shared_presence(world_id,user_id,last_seen) values(p_world_id,uid,now()) on conflict(world_id,user_id) do update set last_seen=excluded.last_seen where public.kazahstagram_shared_presence.last_seen<now()-interval '20 seconds';return jsonb_build_object('status','done');
end $$;
create or replace function public.kazahstagram_shared_presence_list(p_world_id uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select coalesce(jsonb_agg(m.username),'[]'::jsonb) into result from public.kazahstagram_shared_presence p join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.user_id where p.world_id=p_world_id and p.user_id<>uid and p.last_seen>now()-interval '90 seconds';return result;
end $$;
revoke all on function public.kazahstagram_shared_presence_ping(uuid),public.kazahstagram_shared_presence_list(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_presence_ping(uuid),public.kazahstagram_shared_presence_list(uuid) to authenticated;

create or replace function public.kazahstagram_shared_ai_characters_list(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'username',c.username,'description',c.description,'personality',c.personality,'relationship',c.relationship,'followers',c.followers) order by c.created_at,c.id),'[]'::jsonb) into result from public.kazahstagram_shared_ai_characters c where c.world_id=p_world_id and c.user_id=uid;
  return result;
end $$;


create or replace function public.kazahstagram_shared_feed(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog, public as $$
declare uid uuid := auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'text',p.body,'created_at',p.created_at,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'is_mine',p.bot_name is null and p.author_id=uid,'is_ai',p.bot_name is not null,'is_event',p.event_id is not null,'event_title',(select e.title from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'event_description',(select e.description from public.kazahstagram_shared_private_events e where e.id=p.event_id and e.published=true),'is_news',coalesce(p.bot_is_news,false),'reply_to',(select jsonb_build_object('id',r.id,'text',r.body,'name',coalesce(r.bot_name,rm.name),'username',coalesce(r.bot_username,rm.username)) from public.kazahstagram_shared_posts r join public.kazahstagram_shared_members rm on rm.world_id=r.world_id and rm.user_id=r.author_id where r.id=p.reply_to and r.world_id=p.world_id),
    'likes',coalesce(p.simulated_likes,0)+(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),
    'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),
    'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 100) p
  join public.kazahstagram_shared_members m on m.world_id=p.world_id and m.user_id=p.author_id;
  return result;
end $$;




create or replace function public.kazahstagram_shared_comments_list(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) or not exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and id=p_post_id) then return jsonb_build_object('error','Пост недоступен.');end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'text',c.body,'name',coalesce(c.bot_name,m.name),'username',coalesce(c.bot_username,m.username),'is_mine',c.bot_name is null and c.author_id=uid,'is_ai',c.bot_name is not null,'created_at',c.created_at,'likes',coalesce(c.simulated_likes,0)+(select count(*) from public.kazahstagram_shared_comment_likes l where l.comment_id=c.id),'liked',exists(select 1 from public.kazahstagram_shared_comment_likes l where l.comment_id=c.id and l.user_id=uid)) order by c.created_at,c.id),'[]'::jsonb) into result
 from (select * from public.kazahstagram_shared_comments where post_id=p_post_id and world_id=p_world_id order by created_at desc,id desc limit 100) c join public.kazahstagram_shared_members m on m.world_id=c.world_id and m.user_id=c.author_id;
 return result;
end $$;

create or replace function public.kazahstagram_shared_presence_ping_all() returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход.');end if;
 insert into public.kazahstagram_shared_presence(world_id,user_id,last_seen) select world_id,uid,now() from public.kazahstagram_shared_members where user_id=uid on conflict(world_id,user_id) do update set last_seen=excluded.last_seen where public.kazahstagram_shared_presence.last_seen<now()-interval '20 seconds';return jsonb_build_object('status','done');
end $$;
revoke all on function public.kazahstagram_shared_presence_ping_all() from public,anon;
grant execute on function public.kazahstagram_shared_presence_ping_all() to authenticated;

create or replace function public.kazahstagram_shared_bot_profile(p_world_id uuid,p_username text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); bot record; result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.');end if;
 if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 select * into bot from (
   select bot_name as name,bot_username as username,bot_bio as bio,bot_followers as followers,coalesce(bot_is_news,false) as is_news,created_at,id from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=lower(p_username)
   union all select bot_name,bot_username,bot_bio,bot_followers,false,created_at,id from public.kazahstagram_shared_comments where world_id=p_world_id and lower(bot_username)=lower(p_username)
 ) a order by (a.bio is not null and a.bio<>'') desc,a.created_at desc,a.id desc limit 1;
 if not found then return jsonb_build_object('error','Аккаунт недоступен.');end if;
 select jsonb_build_object('name',bot.name,'username',bot.username,'bio',coalesce(bot.bio,''),'followers',greatest(0,coalesce((select c.followers from public.kazahstagram_shared_ai_characters c where c.world_id=p_world_id and lower(c.username)=lower(bot.username) order by c.created_at,c.id limit 1),bot.followers,0))+(select count(*) from public.kazahstagram_shared_bot_follows where world_id=p_world_id and username=lower(bot.username)),
 'is_news',exists(select 1 from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=lower(bot.username) and bot_is_news),'following',exists(select 1 from public.kazahstagram_shared_bot_follows where world_id=p_world_id and user_id=uid and username=lower(bot.username)),
 'posts',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.bot_name,'username',p.bot_username,'text',p.body,'is_ai',true,'is_mine',false,'likes',coalesce(p.simulated_likes,0)+(select count(*) from public.kazahstagram_shared_likes l where l.post_id=p.id),'liked',exists(select 1 from public.kazahstagram_shared_likes l where l.post_id=p.id and l.user_id=uid),'comments',(select count(*) from public.kazahstagram_shared_comments c where c.post_id=p.id),'ai_comments_ready',exists(select 1 from public.kazahstagram_shared_comment_jobs j where j.post_id=p.id and j.state='done')) order by p.created_at desc,p.id desc) from (select * from public.kazahstagram_shared_posts where world_id=p_world_id and lower(bot_username)=lower(p_username) order by created_at desc,id desc limit 100) p),'[]'::jsonb)) into result;
 return result;
end $$;

create or replace function public.kazahstagram_shared_ai_finish_audience(p_world_id uuid,p_actor_id uuid,p_client_id uuid,p_attempt_id uuid,p_posts jsonb,p_virality numeric,p_award boolean)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare result jsonb; batch_state text; audience integer; gain integer;
begin
 select state into batch_state from public.kazahstagram_shared_ai_batches where world_id=p_world_id and actor_id=p_actor_id and client_id=p_client_id for update;
 if batch_state is null then return jsonb_build_object('error','Запрос не найден.'); end if;
 result:=public.kazahstagram_shared_ai_finish(p_world_id,p_actor_id,p_client_id,p_attempt_id,p_posts);
 if result->>'status'='done' and batch_state='processing' and p_award then
  insert into public.kazahstagram_shared_audience_awards(world_id,actor_id,client_id) values(p_world_id,p_actor_id,p_client_id) on conflict do nothing;
  if found then
   select ai_audience into audience from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id for update;
   gain:=greatest(1,round((4+audience*0.20)*greatest(0.5,least(1.5,coalesce(p_virality,1)))))::integer;
   update public.kazahstagram_shared_members set ai_audience=least(100000000,ai_audience+gain) where world_id=p_world_id and user_id=p_actor_id;
   update public.kazahstagram_shared_posts set simulated_likes=greatest(coalesce(simulated_likes,0),least(10000000,greatest(1,round((least(100000000,audience+gain)+(select count(*) from public.kazahstagram_shared_follows f where f.world_id=p_world_id and f.target_id=p_actor_id))*0.025)))::integer) where id=(select id from public.kazahstagram_shared_posts where world_id=p_world_id and author_id=p_actor_id and bot_name is null order by created_at desc,id desc limit 1) and event_id is null;
  end if;
 end if;
 return result;
end $$;
