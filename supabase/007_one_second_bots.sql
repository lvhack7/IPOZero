-- Run after 006_faster_bots.sql. All trades remain simulated.
-- Rotate through at most three markets per second to limit database load.
create or replace function public.run_market_bot_batch() returns void
language plpgsql security definer set search_path = '' as $$
declare market record;
begin
  for market in
    select s.id from public.startups s
    left join public.bot_market_visits recent on recent.startup_id = s.id
    order by recent.visited_at asc nulls first, s.id limit 3
  loop
    perform public.run_market_bot_for(market.id);
    insert into public.bot_market_visits(startup_id, visited_at)
      values (market.id, clock_timestamp())
      on conflict(startup_id) do update set visited_at = excluded.visited_at;
  end loop;
end;
$$;
revoke all on function public.run_market_bot_batch() from public, anon, authenticated;
select cron.schedule('ipo-simulated-trading', '1 second', 'select public.run_market_bot_batch()');
