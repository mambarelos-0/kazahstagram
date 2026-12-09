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
