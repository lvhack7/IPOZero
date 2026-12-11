-- Run ONCE after scripts 001–004. Reconstructs average cost from user trades.
-- Founder shares granted on listing have zero basis; virtual cash deposited to the
-- liquidity pool is not assigned to those shares. Bot portfolios are not affected.
begin;
-- Block concurrent user position changes while rebuilding and replacing the trade function.
lock table public.holdings in share row exclusive mode;
alter table public.holdings add column cost_basis_cents numeric not null default 0 check (cost_basis_cents >= 0);
create index if not exists trades_user_startup_history_idx on public.trades(user_id, startup_id, created_at, id) where user_id is not null;
do $$
declare h record; t record; position_shares bigint; basis numeric; net_buys numeric;
begin
  for h in select user_id, startup_id, shares from public.holdings loop
    select coalesce(sum(case when side='buy' then shares else -shares end),0) into net_buys
      from public.trades where user_id=h.user_id and startup_id=h.startup_id;
    -- Shares with no purchase record are assumed to be founder grants at zero basis.
    position_shares := h.shares - net_buys;
    if position_shares < 0 then raise exception 'Inconsistent trade history for holding %, %', h.user_id, h.startup_id; end if;
    basis := 0;
    for t in select side, shares, total_amount from public.trades
      where user_id=h.user_id and startup_id=h.startup_id order by created_at, id loop
      if t.side='buy' then
        position_shares := position_shares + t.shares;
        basis := basis + t.total_amount * 100;
      else
        if t.shares > position_shares then raise exception 'Inconsistent trade history for holding %, %', h.user_id, h.startup_id; end if;
        basis := case when t.shares = position_shares then 0 else basis * (position_shares - t.shares)::numeric / position_shares end;
        position_shares := position_shares - t.shares;
      end if;
    end loop;
    if position_shares <> h.shares then raise exception 'Holding does not match recorded trades'; end if;
    update public.holdings set cost_basis_cents=basis where user_id=h.user_id and startup_id=h.startup_id;
  end loop;
end $$;
create or replace function public.execute_trade(p_startup_id uuid, p_side text, p_shares bigint, p_limit_cents bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := auth.uid();
  v_cash numeric(16,2);
  v_market public.startups%rowtype;
  v_owned bigint;
  v_amount bigint;
  v_new_shares bigint;
  v_new_cash bigint;
  v_price numeric;
begin
  if v_user is null then raise exception 'Please sign in to trade.'; end if;
  if p_side is null or p_side not in ('buy', 'sell') or p_shares is null or p_shares < 1 or p_shares > 10000 or p_limit_cents is null or p_limit_cents < 1 then
    raise exception 'Enter a whole number between 1 and 10,000 shares.';
  end if;
  select cash_balance into v_cash from public.profiles where id = v_user for update;
  if not found then raise exception 'Your account balance is unavailable.'; end if;
  select * into v_market from public.startups where id = p_startup_id for update;
  if not found then raise exception 'Startup not found.'; end if;
  select shares into v_owned from public.holdings where user_id = v_user and startup_id = p_startup_id;
  v_owned := coalesce(v_owned, 0);
  if p_side = 'buy' then
    if p_shares >= v_market.pool_shares then raise exception 'Not enough simulated shares available.'; end if;
    v_new_shares := v_market.pool_shares - p_shares;
    v_amount := ceil((v_market.pool_cash_cents::numeric * p_shares) / v_new_shares)::bigint;
    if v_amount > p_limit_cents then raise exception 'The price changed. Review the new quote and try again.'; end if;
    if v_cash * 100 < v_amount then raise exception 'Not enough virtual cash.'; end if;
    v_new_cash := v_market.pool_cash_cents + v_amount;
    update public.profiles set cash_balance = cash_balance - v_amount::numeric / 100 where id = v_user;
    insert into public.holdings (user_id, startup_id, shares, cost_basis_cents) values (v_user, p_startup_id, p_shares, v_amount)
      on conflict (user_id, startup_id) do update set shares = public.holdings.shares + excluded.shares, cost_basis_cents = public.holdings.cost_basis_cents + excluded.cost_basis_cents;
  else
    if v_owned < p_shares then raise exception 'You do not own enough shares.'; end if;
    v_new_shares := v_market.pool_shares + p_shares;
    v_amount := floor((v_market.pool_cash_cents::numeric * p_shares) / v_new_shares)::bigint;
    if v_amount < 1 then raise exception 'Trade value is below one cent.'; end if;
    if v_amount < p_limit_cents then raise exception 'The price changed. Review the new quote and try again.'; end if;
    v_new_cash := v_market.pool_cash_cents - v_amount;
    update public.profiles set cash_balance = cash_balance + v_amount::numeric / 100 where id = v_user;
    update public.holdings set cost_basis_cents = case when shares = p_shares then 0 else cost_basis_cents * (shares - p_shares)::numeric / shares end, shares = shares - p_shares where user_id = v_user and startup_id = p_startup_id;
  end if;
  v_price := greatest(0.01, round(v_new_cash::numeric / v_new_shares / 100, 2));
  update public.startups set pool_shares = v_new_shares, pool_cash_cents = v_new_cash, price = v_price where id = p_startup_id;
  insert into public.trades (user_id, startup_id, side, shares, total_amount)
    values (v_user, p_startup_id, p_side, p_shares, v_amount::numeric / 100);
  return jsonb_build_object('total_cents', v_amount, 'price', v_price);
end;
$$;
revoke all on function public.execute_trade(uuid, text, bigint, bigint) from public, anon;
grant execute on function public.execute_trade(uuid, text, bigint, bigint) to authenticated;

commit;
