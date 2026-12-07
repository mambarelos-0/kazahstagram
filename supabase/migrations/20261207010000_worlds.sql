-- Run in the Supabase SQL Editor. A world is accessible only to its owner.
create table if not exists public.kazahstagram_worlds (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 60),
  data jsonb not null default '{}'::jsonb check (octet_length(data::text) <= 900000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.kazahstagram_worlds enable row level security;
revoke all on public.kazahstagram_worlds from anon, authenticated;
grant select, insert, update, delete on public.kazahstagram_worlds to authenticated;
drop policy if exists "Players read their worlds" on public.kazahstagram_worlds;
create policy "Players read their worlds" on public.kazahstagram_worlds for select to authenticated using (owner_id = auth.uid());
drop policy if exists "Players create their worlds" on public.kazahstagram_worlds;
create policy "Players create their worlds" on public.kazahstagram_worlds for insert to authenticated with check (owner_id = auth.uid());
drop policy if exists "Players update their worlds" on public.kazahstagram_worlds;
create policy "Players update their worlds" on public.kazahstagram_worlds for update to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
drop policy if exists "Players delete their worlds" on public.kazahstagram_worlds;
create policy "Players delete their worlds" on public.kazahstagram_worlds for delete to authenticated using (owner_id = auth.uid());
