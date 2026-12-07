-- Execute once in the Supabase SQL editor before deploying the function.
create table if not exists public.kazahstagram_generation_usage (
  player_id uuid not null,
  created_at timestamptz not null default now()
);
alter table public.kazahstagram_generation_usage enable row level security;
revoke all on public.kazahstagram_generation_usage from public, anon, authenticated;
create index if not exists kazahstagram_generation_usage_player_time on public.kazahstagram_generation_usage (player_id, created_at);

create or replace function public.kazahstagram_claim_generation(player_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare recent_count integer;
begin
  if player_id is null then return false; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(player_id::text, 0));
  delete from public.kazahstagram_generation_usage u where u.created_at < now() - interval '2 days';
  if exists (select 1 from public.kazahstagram_generation_usage u where u.player_id = $1 and u.created_at > now() - interval '60 seconds') then return false; end if;
  select count(*) into recent_count from public.kazahstagram_generation_usage u where u.player_id = $1 and u.created_at > now() - interval '24 hours';
  if recent_count >= 40 then return false; end if;
  insert into public.kazahstagram_generation_usage (player_id) values ($1);
  return true;
end;
$$;
revoke all on function public.kazahstagram_claim_generation(uuid) from public, anon, authenticated;
grant execute on function public.kazahstagram_claim_generation(uuid) to service_role;
