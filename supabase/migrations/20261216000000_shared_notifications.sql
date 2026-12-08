-- Notifications belong to the recipient, not the shared world as a whole.
create table if not exists public.kazahstagram_shared_notifications (
  id uuid primary key default gen_random_uuid(),
  world_id uuid not null,
  recipient_id uuid not null,
  actor_id uuid not null,
  kind text not null check(kind in ('message','follow','like','mention_post','mention_comment')),
  source_id uuid not null,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  foreign key(world_id,recipient_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
  foreign key(world_id,actor_id) references public.kazahstagram_shared_members(world_id,user_id) on delete cascade,
  unique(world_id,recipient_id,actor_id,kind,source_id)
);
create index if not exists kazahstagram_shared_notifications_recipient on public.kazahstagram_shared_notifications(world_id,recipient_id,created_at desc,id desc);
alter table public.kazahstagram_shared_notifications enable row level security;
revoke all on public.kazahstagram_shared_notifications from public,anon,authenticated;

create or replace function public.kazahstagram_shared_notification_insert()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare recipient uuid; member record; content text; v_kind text; source uuid; is_bot boolean := false;
begin
  if tg_table_name='kazahstagram_shared_messages' then
    insert into public.kazahstagram_shared_notifications(world_id,recipient_id,actor_id,kind,source_id) values(new.world_id,new.recipient_id,new.sender_id,'message',new.id) on conflict do nothing;
  elsif tg_table_name='kazahstagram_shared_follows' then
    insert into public.kazahstagram_shared_notifications(world_id,recipient_id,actor_id,kind,source_id) values(new.world_id,new.target_id,new.follower_id,'follow',new.follower_id) on conflict(world_id,recipient_id,actor_id,kind,source_id) do update set read_at=null,created_at=now();
  elsif tg_table_name='kazahstagram_shared_likes' then
    select author_id into recipient from public.kazahstagram_shared_posts where id=new.post_id and world_id=new.world_id and bot_name is null;
    if recipient is not null and recipient<>new.user_id then insert into public.kazahstagram_shared_notifications(world_id,recipient_id,actor_id,kind,source_id) values(new.world_id,recipient,new.user_id,'like',new.post_id) on conflict do nothing; end if;
  elsif tg_table_name in ('kazahstagram_shared_posts','kazahstagram_shared_comments') then
    content:=new.body;source:=new.id;
    if tg_table_name='kazahstagram_shared_posts' then v_kind:='mention_post';is_bot:=new.bot_name is not null;else v_kind:='mention_comment';end if;
    for member in select user_id,username from public.kazahstagram_shared_members where world_id=new.world_id loop
      -- Member usernames are restricted to letters, numbers and underscore.
      -- Boundaries avoid @ann matching @anna or @ann.suffix.
      if (member.user_id<>new.author_id or is_bot) and content ~* ('(^|[^[:alnum:]_])@'||member.username||'(?![[:alnum:]_]|\.[[:alnum:]_])') then
        insert into public.kazahstagram_shared_notifications(world_id,recipient_id,actor_id,kind,source_id) values(new.world_id,member.user_id,new.author_id,v_kind,source) on conflict do nothing;
      end if;
    end loop;
  end if;
  return new;
end $$;
revoke all on function public.kazahstagram_shared_notification_insert() from public,anon,authenticated;
drop trigger if exists kazahstagram_shared_message_notify on public.kazahstagram_shared_messages;
create trigger kazahstagram_shared_message_notify after insert on public.kazahstagram_shared_messages for each row execute function public.kazahstagram_shared_notification_insert();
drop trigger if exists kazahstagram_shared_follow_notify on public.kazahstagram_shared_follows;
create trigger kazahstagram_shared_follow_notify after insert on public.kazahstagram_shared_follows for each row execute function public.kazahstagram_shared_notification_insert();
drop trigger if exists kazahstagram_shared_like_notify on public.kazahstagram_shared_likes;
create trigger kazahstagram_shared_like_notify after insert on public.kazahstagram_shared_likes for each row execute function public.kazahstagram_shared_notification_insert();
drop trigger if exists kazahstagram_shared_post_notify on public.kazahstagram_shared_posts;
create trigger kazahstagram_shared_post_notify after insert on public.kazahstagram_shared_posts for each row execute function public.kazahstagram_shared_notification_insert();
drop trigger if exists kazahstagram_shared_comment_notify on public.kazahstagram_shared_comments;
create trigger kazahstagram_shared_comment_notify after insert on public.kazahstagram_shared_comments for each row execute function public.kazahstagram_shared_notification_insert();

create or replace function public.kazahstagram_shared_notifications_list(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid(); result jsonb;
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',n.id,'kind',n.kind,'read',n.read_at is not null,'created_at',n.created_at,'name',coalesce(p.bot_name,m.name),'username',coalesce(p.bot_username,m.username),'source_id',n.source_id,'post_id',case when n.kind='mention_comment' then (select c.post_id from public.kazahstagram_shared_comments c where c.id=n.source_id and c.world_id=n.world_id) when n.kind in ('mention_post','like') then n.source_id else null end) order by n.created_at desc,n.id desc),'[]'::jsonb) into result
  from (select * from public.kazahstagram_shared_notifications where world_id=p_world_id and recipient_id=uid order by created_at desc,id desc limit 100) n
  join public.kazahstagram_shared_members m on m.world_id=n.world_id and m.user_id=n.actor_id
  left join public.kazahstagram_shared_posts p on n.kind='mention_post' and p.id=n.source_id and p.world_id=n.world_id;
  return result;
end $$;
create or replace function public.kazahstagram_shared_notifications_read(p_world_id uuid)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare uid uuid:=auth.uid();
begin
  if uid is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then return jsonb_build_object('error','Требуется вход в аккаунт.'); end if;
  if not exists(select 1 from public.kazahstagram_shared_members where world_id=p_world_id and user_id=uid) then return jsonb_build_object('error','Мир недоступен.'); end if;
  update public.kazahstagram_shared_notifications set read_at=now() where world_id=p_world_id and recipient_id=uid and read_at is null;
  return jsonb_build_object('status','done');
end $$;
revoke all on function public.kazahstagram_shared_notifications_list(uuid),public.kazahstagram_shared_notifications_read(uuid) from public,anon;
grant execute on function public.kazahstagram_shared_notifications_list(uuid),public.kazahstagram_shared_notifications_read(uuid) to authenticated;
