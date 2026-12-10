-- Add ten fictional example companies. Safe to run again: existing tickers are left alone.
-- Requires the startup and trading setup from scripts 002 and 003.
insert into public.startups (name, ticker, description, total_shares, price, pool_shares, pool_cash_cents, is_example)
select seed.name, seed.ticker, seed.description, 1000000, seed.price, 500000,
       (seed.price * 100 * 500000)::bigint, true
from (values
  ('Cedar Cloud', 'CDAR', 'Example company simplifying cloud operations for growing teams.', 14.25::numeric),
  ('Lumen Robotics', 'LMNR', 'Example company building helpful robots for everyday workplaces.', 21.60::numeric),
  ('Blue Current', 'BLCR', 'Example company improving water monitoring and conservation.', 9.80::numeric),
  ('Patchwork Labs', 'PTCH', 'Example company making collaboration software for creative teams.', 7.45::numeric),
  ('Meadow Foods', 'MEAD', 'Example company developing more sustainable food ingredients.', 11.30::numeric),
  ('Mosaic Learning', 'MOSC', 'Example company creating personalized learning tools.', 18.40::numeric),
  ('Terra Materials', 'TRRA', 'Example company inventing lower-impact construction materials.', 13.70::numeric),
  ('Waypoint Mobility', 'WAYP', 'Example company building software for shared transportation.', 8.95::numeric),
  ('Signal Harbor', 'SGNL', 'Example company helping businesses understand their data.', 16.75::numeric),
  ('Canopy Bio', 'CNPY', 'Example company researching new approaches to plant health.', 12.10::numeric)
) as seed(name, ticker, description, price)
on conflict (ticker) do nothing;
