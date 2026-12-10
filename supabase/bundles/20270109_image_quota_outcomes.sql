-- Apply after 20270108. Legacy failed rows did not record whether Yandex billed them;
-- release their old reservations once. New uncertain results remain counted.
alter table public.kazahstagram_post_images add column if not exists quota_counted boolean;
update public.kazahstagram_post_images set quota_counted=(state<>'failed') where quota_counted is null;
alter table public.kazahstagram_post_images alter column quota_counted set default true;
alter table public.kazahstagram_post_images alter column quota_counted set not null;
create table if not exists public.kazahstagram_image_attempts (
 id uuid primary key default gen_random_uuid(), actor_id uuid not null references auth.users(id) on delete cascade, created_at timestamptz not null default now()
);
create index if not exists kazahstagram_image_attempts_actor_time on public.kazahstagram_image_attempts(actor_id,created_at desc);
alter table public.kazahstagram_image_attempts enable row level security;
revoke all on public.kazahstagram_image_attempts from public,anon,authenticated;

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
 select * into existing from public.kazahstagram_post_images where world_type=p_world_type and world_id=p_world_id and post_id=p_post_id for update;
 if found and not (existing.state='failed' and existing.quota_counted=false) then return jsonb_build_object('status','existing','state',existing.state);end if;
 if (select count(*) from public.kazahstagram_post_images where actor_id=p_actor_id and quota_counted and created_at>now()-interval '24 hours')>=10 then return jsonb_build_object('status','limit');end if;
 delete from public.kazahstagram_image_attempts where actor_id=p_actor_id and created_at<=now()-interval '24 hours';
 if (select count(*) from public.kazahstagram_image_attempts where actor_id=p_actor_id and created_at>now()-interval '24 hours')>=30 then return jsonb_build_object('status','attempt_limit');end if;
 job:=gen_random_uuid();path:=p_world_type||'/'||p_world_id::text||'/'||job::text||'.jpg';
 if existing.id is not null then
  update public.kazahstagram_post_images set id=job,actor_id=p_actor_id,state='generating',object_path=path,created_at=now(),updated_at=now(),quota_counted=true where id=existing.id and state='failed' and quota_counted=false;
 else
  insert into public.kazahstagram_post_images(id,world_type,world_id,post_id,actor_id,state,object_path,quota_counted) values(job,p_world_type,p_world_id,p_post_id,p_actor_id,'generating',path,true) on conflict(world_type,world_id,post_id) do nothing;
 end if;
 if not found then return jsonb_build_object('status','existing');end if;
 insert into public.kazahstagram_image_attempts(actor_id) values(p_actor_id);
 return jsonb_build_object('status','claimed','id',job,'path',path,'text',left(content,1200));
end $$;

-- Only a confirmed non-generation can release the quota reservation.
create or replace function public.kazahstagram_image_finish_outcome(p_id uuid,p_actor_id uuid,p_success boolean,p_definite_failure boolean)
returns void language sql security definer set search_path=pg_catalog,public as $$
 update public.kazahstagram_post_images set state=case when p_success then 'ready' else 'failed' end,quota_counted=(p_success or not coalesce(p_definite_failure,false)),updated_at=now() where id=p_id and actor_id=p_actor_id and state='generating';
$$;
revoke all on function public.kazahstagram_image_finish_outcome(uuid,uuid,boolean,boolean) from public,anon,authenticated;
grant execute on function public.kazahstagram_image_finish_outcome(uuid,uuid,boolean,boolean) to service_role;
