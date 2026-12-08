-- Run once in Supabase SQL Editor after 20261207000000_generation_limit.sql.
-- Keep 5 requests per rolling minute and raise the daily limit to 250; preserve usage records.
create or replace function public.kazahstagram_claim_generation(player_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  minute_count integer;
  daily_count integer;
begin
  if player_id is null then return false; end if;
  -- Serialize requests for one player, so concurrent calls cannot exceed the limit.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(player_id::text, 0));
  delete from public.kazahstagram_generation_usage u where u.created_at < now() - interval '2 days';
  select count(*) into minute_count from public.kazahstagram_generation_usage u
    where u.player_id = $1 and u.created_at > now() - interval '60 seconds';
  if minute_count >= 5 then return false; end if;
  select count(*) into daily_count from public.kazahstagram_generation_usage u
    where u.player_id = $1 and u.created_at > now() - interval '24 hours';
  if daily_count >= 250 then return false; end if;
  insert into public.kazahstagram_generation_usage (player_id) values ($1);
  return true;
end;
$$;
revoke all on function public.kazahstagram_claim_generation(uuid) from public, anon, authenticated;
grant execute on function public.kazahstagram_claim_generation(uuid) to service_role;
