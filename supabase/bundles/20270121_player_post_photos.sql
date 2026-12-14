-- Uploads share the private bucket, but never consume the generated-image quota.
alter table public.kazahstagram_post_images add column if not exists source text not null default 'generated';
alter table public.kazahstagram_post_images add column if not exists description text;
alter table public.kazahstagram_post_images drop constraint if exists kazahstagram_post_images_state_check;
alter table public.kazahstagram_post_images add constraint kazahstagram_post_images_state_check check(state in ('generating','ready','failed','deleting','deleted'));
create or replace function public.kazahstagram_upload_claim(p_actor_id uuid,p_world_type text,p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare job uuid:=gen_random_uuid();path text; old public.kazahstagram_post_images%rowtype;
begin
 if p_actor_id is null or p_world_type not in ('single','shared') then return jsonb_build_object('error','Неверный запрос.');end if;
 if p_world_type='single' then
  if not exists(select 1 from public.kazahstagram_worlds w cross join lateral jsonb_array_elements(case when jsonb_typeof(w.data->'feed')='array' then w.data->'feed' else '[]'::jsonb end) with ordinality f(x,n) where w.id=p_world_id and w.owner_id=p_actor_id and n<=50 and x->>'id'=p_post_id::text and x->'isUser'='true'::jsonb and coalesce(x->'isEvent','false'::jsonb)<>'true'::jsonb) then return jsonb_build_object('error','Пост недоступен.');end if;
 else
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) or not exists(select 1 from (select * from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 50) p where p.id=p_post_id and p.author_id=p_actor_id and p.bot_name is null and p.event_id is null) then return jsonb_build_object('error','Пост недоступен.');end if;
 end if;
 perform pg_advisory_xact_lock(hashtextextended(p_world_id::text||p_post_id::text,0));
 select * into old from public.kazahstagram_post_images where world_type=p_world_type and world_id=p_world_id and post_id=p_post_id for update;
 if found and old.state<>'deleted' then return jsonb_build_object('status','existing','state',old.state);end if;
 path:=p_world_type||'/'||p_world_id::text||'/'||job::text||'.jpg';
 if old.id is not null then
  update public.kazahstagram_post_images set id=job,actor_id=p_actor_id,state='generating',object_path=path,quota_counted=false,source='upload',description=null,created_at=now(),updated_at=now() where id=old.id and state='deleted';
 else
  insert into public.kazahstagram_post_images(id,world_type,world_id,post_id,actor_id,state,object_path,quota_counted,source) values(job,p_world_type,p_world_id,p_post_id,p_actor_id,'generating',path,false,'upload');
 end if;
 return jsonb_build_object('status','claimed','id',job,'path',path);
end $$;
create or replace function public.kazahstagram_upload_finish(p_id uuid,p_actor_id uuid,p_success boolean,p_description text)
returns void language sql security definer set search_path=pg_catalog,public as $$
 update public.kazahstagram_post_images set state=case when p_success then 'ready' else 'failed' end,description=nullif(left(p_description,1000),''),updated_at=now() where id=p_id and actor_id=p_actor_id and source='upload' and state='generating';
$$;
revoke all on function public.kazahstagram_upload_claim(uuid,text,uuid,uuid),public.kazahstagram_upload_finish(uuid,uuid,boolean,text) from public,anon,authenticated;
grant execute on function public.kazahstagram_upload_claim(uuid,text,uuid,uuid),public.kazahstagram_upload_finish(uuid,uuid,boolean,text) to service_role;

-- List recent pictures and the picture of each pinned post.
create or replace function public.kazahstagram_image_list(p_world_type text,p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход.');end if;
 if p_world_type='single' then
  if not exists(select 1 from public.kazahstagram_worlds where id=p_world_id and owner_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'post_id',i.post_id,'path',i.object_path,'description',i.description)),'[]'::jsonb) into result from public.kazahstagram_post_images i join public.kazahstagram_worlds w on w.id=i.world_id where i.world_type='single' and i.world_id=p_world_id and i.state='ready' and (w.data->>'pinnedPostId'=i.post_id::text or exists(select 1 from jsonb_array_elements(case when jsonb_typeof(w.data->'feed')='array' then w.data->'feed' else '[]'::jsonb end) with ordinality f(x,n) where n<=50 and x->>'id'=i.post_id::text));
 elsif p_world_type='shared' then
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'post_id',i.post_id,'path',i.object_path,'description',i.description)),'[]'::jsonb) into result from public.kazahstagram_post_images i where i.world_type='shared' and i.world_id=p_world_id and i.state='ready' and (exists(select 1 from public.kazahstagram_shared_pins pin where pin.world_id=i.world_id and pin.post_id=i.post_id) or exists(select 1 from (select id from public.kazahstagram_shared_posts where world_id=p_world_id order by created_at desc,id desc limit 50) p where p.id=i.post_id));
 else return jsonb_build_object('error','Неверный тип мира.');end if;
 return result;
end $$;
-- Claim deletions in SQL before touching Storage. Pin changes lock the same row.
create or replace function public.kazahstagram_image_collect(p_type text default null,p_world uuid default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare i public.kazahstagram_post_images%rowtype; keep boolean; result jsonb:='[]'::jsonb;
begin
 for i in select * from public.kazahstagram_post_images where (p_type is null or world_type=p_type) and (p_world is null or world_id=p_world) and state in ('ready','failed','generating','deleting') and (state<>'generating' or updated_at<now()-interval '10 minutes') order by updated_at for update skip locked loop
  keep:=false;
  if i.state='ready' then
   if i.world_type='single' then
    select coalesce(w.data->>'pinnedPostId'=i.post_id::text,false) or exists(select 1 from jsonb_array_elements(case when jsonb_typeof(w.data->'feed')='array' then w.data->'feed' else '[]'::jsonb end) with ordinality f(x,n) where n<=50 and x->>'id'=i.post_id::text) into keep from public.kazahstagram_worlds w where w.id=i.world_id;
   else
    select exists(select 1 from public.kazahstagram_shared_pins pin where pin.world_id=i.world_id and pin.post_id=i.post_id) or exists(select 1 from (select id from public.kazahstagram_shared_posts where world_id=i.world_id order by created_at desc,id desc limit 50) p where p.id=i.post_id) into keep;
   end if;
  end if;
  if not coalesce(keep,false) then
   update public.kazahstagram_post_images set state='deleting',updated_at=now() where id=i.id;
   result:=result||jsonb_build_array(jsonb_build_object('id',i.id,'path',i.object_path));
   if jsonb_array_length(result)>=100 then exit;end if;
  end if;
 end loop;
 return result;
end $$;
create or replace function public.kazahstagram_image_gc_candidates()
returns jsonb language sql security definer set search_path=pg_catalog,public as $$ select public.kazahstagram_image_collect(null,null) $$;
create or replace function public.kazahstagram_image_cleanup_candidates(p_actor_id uuid,p_world_type text,p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if p_world_type='single' and not exists(select 1 from public.kazahstagram_worlds where id=p_world_id and owner_id=p_actor_id) then return jsonb_build_object('error','Мир недоступен.');end if;
 if p_world_type='shared' and not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) then return jsonb_build_object('error','Мир недоступен.');end if;
 if p_world_type not in ('single','shared') then return jsonb_build_object('error','Неверный тип мира.');end if;
 return public.kazahstagram_image_collect(p_world_type,p_world_id);
end $$;
create or replace function public.kazahstagram_image_gc_done(p_ids uuid[])
returns void language sql security definer set search_path=pg_catalog,public as $$ update public.kazahstagram_post_images set state='deleted',updated_at=now() where cardinality(p_ids)<=100 and id=any(p_ids) and state='deleting' $$;
create or replace function public.kazahstagram_image_cleanup_done(p_actor_id uuid,p_world_type text,p_world_id uuid,p_ids uuid[])
returns void language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if p_world_type='single' and not exists(select 1 from public.kazahstagram_worlds where id=p_world_id and owner_id=p_actor_id) then return;end if;
 if p_world_type='shared' and not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=p_actor_id) then return;end if;
 if p_world_type not in ('single','shared') or cardinality(p_ids)>100 then return;end if;
 update public.kazahstagram_post_images set state='deleted',updated_at=now() where world_type=p_world_type and world_id=p_world_id and id=any(p_ids) and state='deleting';
end $$;
revoke all on function public.kazahstagram_image_collect(text,uuid) from public,anon,authenticated;
grant execute on function public.kazahstagram_image_collect(text,uuid) to service_role;

create or replace function public.kazahstagram_pin_photo_guard()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare s text;
begin
 if new.data->>'pinnedPostId' is distinct from old.data->>'pinnedPostId' and new.data->>'pinnedPostId' is not null then
  select state into s from public.kazahstagram_post_images where world_type='single' and world_id=new.id and post_id::text=new.data->>'pinnedPostId' for update;
  if s='deleting' then raise exception 'Фотография этого поста уже удаляется; попробуй позже.';end if;
 end if;
 return new;
end $$;
drop trigger if exists kazahstagram_pin_photo_guard on public.kazahstagram_worlds;
create trigger kazahstagram_pin_photo_guard before update of data on public.kazahstagram_worlds for each row execute function public.kazahstagram_pin_photo_guard();
create or replace function public.kazahstagram_shared_pin_set(p_world_id uuid,p_post_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();s text;
begin
 if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) or not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.');end if;
 if p_post_id is null then delete from public.kazahstagram_shared_pins where world_id=p_world_id and user_id=uid;
 else
  if not exists(select 1 from public.kazahstagram_shared_posts where id=p_post_id and world_id=p_world_id and author_id=uid and bot_name is null and event_id is null) then return jsonb_build_object('error','Можно закрепить только свой пост.');end if;
  select state into s from public.kazahstagram_post_images where world_type='shared' and world_id=p_world_id and post_id=p_post_id for update;
  if s='deleting' then return jsonb_build_object('error','Фотография этого поста уже удаляется; попробуй позже.');end if;
  insert into public.kazahstagram_shared_pins(world_id,user_id,post_id) values(p_world_id,uid,p_post_id) on conflict(world_id,user_id) do update set post_id=excluded.post_id;
 end if;
 return jsonb_build_object('status','done');
end $$;
create or replace function public.kazahstagram_image_describe_set(p_id uuid,p_description text)
returns void language sql security definer set search_path=pg_catalog,public as $$ update public.kazahstagram_post_images set description=nullif(left(p_description,1000),'') where id=p_id and state='ready' and description is null $$;
revoke all on function public.kazahstagram_image_describe_set(uuid,text) from public,anon,authenticated;
grant execute on function public.kazahstagram_image_describe_set(uuid,text) to service_role;
alter table public.kazahstagram_post_images add column if not exists description_started timestamptz;
create or replace function public.kazahstagram_image_describe_claim(p_id uuid)
returns boolean language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 update public.kazahstagram_post_images set description_started=now() where id=p_id and state='ready' and description is null and (description_started is null or description_started<now()-interval '10 minutes');return found;
end $$;
revoke all on function public.kazahstagram_image_describe_claim(uuid) from public,anon,authenticated;
grant execute on function public.kazahstagram_image_describe_claim(uuid) to service_role;
