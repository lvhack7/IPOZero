-- Run after scripts 004, 006 and 007. Everything here is simulated.
-- Add bot portfolios without resetting existing balances or holdings.
insert into public.exchange_bots(name,cash_cents) values
  ('Ember',10000000), ('Echo',10000000), ('Orion',10000000),
  ('Mica',10000000), ('River',10000000), ('Sage',10000000),
  ('Indigo',10000000), ('Pioneer',10000000), ('Sol',10000000)
on conflict (name) do nothing;

-- Public market bulletins contain no user IDs or private portfolio information.
create or replace function public.startup_trade_feed(p_startup_id uuid)
returns table(traded_at timestamptz, actor text, side text, shares bigint, price numeric)
language sql stable security definer set search_path = '' as $$
  select t.created_at, case when t.bot_id is not null then 'Bot · ' || b.name else 'Investor' end,
         t.side, t.shares, t.price_after
  from public.trades t left join public.exchange_bots b on b.id=t.bot_id
  where t.startup_id=p_startup_id and t.price_after is not null
  order by t.created_at desc, t.id desc limit 8;
$$;
revoke all on function public.startup_trade_feed(uuid) from public;
grant execute on function public.startup_trade_feed(uuid) to anon, authenticated;

-- Visit up to eight markets every second, cycling across the full market.
create or replace function public.run_market_bot_batch() returns void
language plpgsql security definer set search_path = '' as $$
declare market record;
begin
  for market in
    select s.id from public.startups s
    left join public.bot_market_visits recent on recent.startup_id = s.id
    order by recent.visited_at asc nulls first, s.id limit 8
  loop
    perform public.run_market_bot_for(market.id);
    insert into public.bot_market_visits(startup_id, visited_at)
      values (market.id, clock_timestamp())
      on conflict(startup_id) do update set visited_at = excluded.visited_at;
  end loop;
end;
$$;
revoke all on function public.run_market_bot_batch() from public, anon, authenticated;
-- Reschedule the same job; do not create a second scheduler.
select cron.schedule('ipo-simulated-trading', '1 second', 'select public.run_market_bot_batch()');
