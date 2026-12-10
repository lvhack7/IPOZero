-- Run after the listings, bots, and initial bot scheduler scripts.
create or replace function public.run_market_bot_for(p_startup_id uuid) returns void language plpgsql security definer set search_path = '' as $$
declare b public.exchange_bots%rowtype; m public.startups%rowtype; owned bigint; qty bigint; amount bigint; new_pool bigint; new_cash bigint; do_buy boolean;
begin
  select * into b from public.exchange_bots order by random() limit 1 for update;
  select * into m from public.startups where id = p_startup_id and pool_shares > 2 for update;
  if b.id is null or m.id is null then return; end if;
  select shares into owned from public.bot_holdings where bot_id=b.id and startup_id=m.id;
  owned := coalesce(owned,0); do_buy := owned = 0 or random() < 0.6;
  if do_buy then
    qty := least(greatest(1, floor(m.pool_shares * 0.002 * (0.2 + random()))::bigint),1000,m.pool_shares-1);
    new_pool := m.pool_shares - qty; amount := ceil(m.pool_cash_cents::numeric * qty / new_pool)::bigint;
    if amount > b.cash_cents then
      if owned = 0 then return; end if;
      do_buy := false; qty := least(owned, greatest(1, floor(m.pool_shares * 0.001)::bigint),1000);
      new_pool := m.pool_shares + qty; amount := floor(m.pool_cash_cents::numeric * qty / new_pool)::bigint;
      if amount < 1 then return; end if;
      new_cash := m.pool_cash_cents - amount;
      update public.exchange_bots set cash_cents=cash_cents+amount where id=b.id;
      update public.bot_holdings set shares=shares-qty where bot_id=b.id and startup_id=m.id;
    else
    new_cash := m.pool_cash_cents + amount;
    update public.exchange_bots set cash_cents=cash_cents-amount where id=b.id;
    insert into public.bot_holdings(bot_id,startup_id,shares) values(b.id,m.id,qty) on conflict(bot_id,startup_id) do update set shares=public.bot_holdings.shares+excluded.shares;
    end if;
  else
    qty := least(owned, greatest(1, floor(m.pool_shares * 0.001 * (0.2 + random()))::bigint),1000);
    new_pool := m.pool_shares + qty; amount := floor(m.pool_cash_cents::numeric * qty / new_pool)::bigint;
    if amount < 1 then return; end if;
    new_cash := m.pool_cash_cents - amount;
    update public.exchange_bots set cash_cents=cash_cents+amount where id=b.id;
    update public.bot_holdings set shares=shares-qty where bot_id=b.id and startup_id=m.id;
  end if;
  update public.startups set pool_shares=new_pool,pool_cash_cents=new_cash,price=greatest(0.01,round(new_cash::numeric / new_pool / 100,2)) where id=m.id;
  insert into public.trades(bot_id,startup_id,side,shares,total_amount) values(b.id,m.id,case when do_buy then 'buy' else 'sell' end,qty,amount::numeric/100);
end; $$;
revoke all on function public.run_market_bot_for(p_startup_id uuid) from public, anon, authenticated;

-- Track attempts so markets with insufficient bot funds do not block other listings.
create table if not exists public.bot_market_visits (startup_id uuid primary key references public.startups(id) on delete cascade, visited_at timestamptz not null);
alter table public.bot_market_visits enable row level security;
revoke all on public.bot_market_visits from anon, authenticated;
-- Visit at most 20 markets each tick, prioritizing the least recently visited.
create or replace function public.run_market_bot_batch() returns void language plpgsql security definer set search_path = '' as $$
declare market record;
begin
  for market in select s.id from public.startups s
    left join public.bot_market_visits recent on recent.startup_id = s.id
    order by recent.visited_at asc nulls first, s.id limit 20
  loop
    perform public.run_market_bot_for(market.id);
    insert into public.bot_market_visits(startup_id,visited_at) values (market.id, clock_timestamp()) on conflict(startup_id) do update set visited_at=excluded.visited_at;
  end loop;
end; $$;
revoke all on function public.run_market_bot_batch() from public, anon, authenticated;
-- Replaces the previous named job rather than adding a duplicate.
select cron.schedule('ipo-simulated-trading', '10 seconds', 'select public.run_market_bot_batch()');
