-- Run after 004_listings_and_bots.sql. Returns only simulated prices and times.
create or replace function public.startup_price_history(p_startup_id uuid)
returns table(traded_at timestamptz, price numeric)
language sql stable security definer set search_path = '' as $$
  select recent.created_at, recent.price_after
  from (
    select t.id, t.created_at, t.price_after from public.trades t
    where t.startup_id = p_startup_id and t.price_after is not null
    order by t.created_at desc, t.id desc limit 200
  ) recent
  order by recent.created_at asc, recent.id asc;
$$;
revoke all on function public.startup_price_history(uuid) from public;
grant execute on function public.startup_price_history(uuid) to anon, authenticated;
