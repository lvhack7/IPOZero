-- Run after 008_price_history.sql. Prices and returns are simulated.
-- Older trades without a recorded post-trade price cannot be used as a baseline.
create or replace function public.market_performance()
returns table(startup_id uuid, hour_percent numeric, hour_since timestamptz, hour_is_since_first boolean,
              day_percent numeric, day_since timestamptz, day_is_since_first boolean)
language sql stable security definer set search_path = '' as $$
  select s.id,
    case when coalesce(h.price_after, first_trade.price_after) > 0 then
      round((s.price / coalesce(h.price_after, first_trade.price_after) - 1) * 100, 2) end,
    coalesce(h.created_at, first_trade.created_at), h.created_at is null and first_trade.created_at is not null,
    case when coalesce(d.price_after, first_trade.price_after) > 0 then
      round((s.price / coalesce(d.price_after, first_trade.price_after) - 1) * 100, 2) end,
    coalesce(d.created_at, first_trade.created_at), d.created_at is null and first_trade.created_at is not null
  from public.startups s
  left join lateral (
    select t.created_at, t.price_after from public.trades t
    where t.startup_id = s.id and t.price_after is not null
    order by t.created_at asc, t.id asc limit 1
  ) first_trade on true
  left join lateral (
    select t.created_at, t.price_after from public.trades t
    where t.startup_id = s.id and t.price_after is not null and t.created_at <= now() - interval '1 hour'
    order by t.created_at desc, t.id desc limit 1
  ) h on true
  left join lateral (
    select t.created_at, t.price_after from public.trades t
    where t.startup_id = s.id and t.price_after is not null and t.created_at <= now() - interval '24 hours'
    order by t.created_at desc, t.id desc limit 1
  ) d on true;
$$;
revoke all on function public.market_performance() from public;
grant execute on function public.market_performance() to anon, authenticated;
