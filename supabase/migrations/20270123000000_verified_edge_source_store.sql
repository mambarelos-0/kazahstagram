-- Connector deployment: immutable payloads, accessible only to the service role.
-- Function bootstraps additionally verify the pinned digest before evaluating.
create table if not exists public.kazahstagram_edge_sources (
 sha256 text primary key check (sha256 ~ '^[0-9a-f]{64}$'),
 source text not null,
 created_at timestamptz not null default now(),
 check (encode(sha256(convert_to(source,'UTF8')),'hex') = sha256)
);
alter table public.kazahstagram_edge_sources enable row level security;
revoke all on public.kazahstagram_edge_sources from public,anon,authenticated;
create or replace function public.kazahstagram_edge_source(p_sha256 text)
returns text language sql stable security definer set search_path=pg_catalog,public as $$
 select source from public.kazahstagram_edge_sources where sha256=p_sha256
$$;
revoke all on function public.kazahstagram_edge_source(text) from public,anon,authenticated;
grant execute on function public.kazahstagram_edge_source(text) to service_role;
