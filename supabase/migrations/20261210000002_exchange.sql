-- Run after 001_profiles.sql in the Supabase SQL Editor.
-- All values are simulated. Trading writes will be added through a database function.
create table public.startups (
  id uuid primary key default gen_random_uuid(),
  founder_id uuid references auth.users(id) on delete set null,
  name text not null check (char_length(trim(name)) between 2 and 80),
  ticker text not null unique check (ticker ~ '^[A-Z]{2,6}$'),
  description text not null check (char_length(trim(description)) between 1 and 500),
  total_shares bigint not null default 1000000 check (total_shares > 0),
  price numeric(16,2) not null check (price > 0),
  is_example boolean not null default false,
  created_at timestamptz not null default now()
);

create table public.holdings (
  user_id uuid not null references public.profiles(id) on delete cascade,
  startup_id uuid not null references public.startups(id) on delete restrict,
  shares bigint not null check (shares >= 0),
  primary key (user_id, startup_id)
);

create table public.trades (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete restrict,
  startup_id uuid not null references public.startups(id) on delete restrict,
  side text not null check (side in ('buy', 'sell')),
  shares bigint not null check (shares > 0),
  total_amount numeric(16,2) not null check (total_amount > 0),
  created_at timestamptz not null default now()
);
create index trades_user_created_idx on public.trades (user_id, created_at desc);
create index trades_startup_created_idx on public.trades (startup_id, created_at desc);

alter table public.startups enable row level security;
alter table public.holdings enable row level security;
alter table public.trades enable row level security;
grant select on public.startups to anon, authenticated;
grant select on public.holdings, public.trades to authenticated;
create policy "Anyone can view startups" on public.startups for select to anon, authenticated using (true);
create policy "Users can view their own holdings" on public.holdings for select to authenticated using (auth.uid() = user_id);
create policy "Users can view their own trades" on public.trades for select to authenticated using (auth.uid() = user_id);

insert into public.startups (name, ticker, description, price, is_example) values
  ('Northstar AI', 'NSTR', 'Example company building AI tools for small businesses.', 12.50, true),
  ('Helio Energy', 'HLIO', 'Example company developing clean energy technology.', 8.75, true),
  ('Orbit Health', 'ORBT', 'Example company making preventive healthcare easier to access.', 16.20, true),
  ('Fieldwork', 'FLDW', 'Example company creating software for modern agriculture.', 6.40, true);
