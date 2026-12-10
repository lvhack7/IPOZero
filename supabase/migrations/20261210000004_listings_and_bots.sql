-- Run after 001, 002 and 003. All cash and shares are simulated.
create or replace function public.list_startup(p_name text, p_ticker text, p_description text, p_total_shares bigint, p_pool_shares bigint, p_cash_cents bigint)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid(); v_balance numeric; v_id uuid; v_price numeric;
begin
  if v_user is null then raise exception 'Please sign in to list a startup.'; end if;
  p_name := trim(p_name); p_ticker := upper(trim(p_ticker)); p_description := trim(p_description);
  if p_name is null or length(p_name) not between 2 and 80 or p_ticker is null or p_ticker !~ '^[A-Z]{2,6}$' or p_description is null or length(p_description) not between 1 and 500 then raise exception 'Check the company name, ticker and description.'; end if;
  if p_total_shares is null or p_pool_shares is null or p_cash_cents is null or p_total_shares < 2 or p_total_shares > 100000000 or p_pool_shares < 1 or p_pool_shares >= p_total_shares or p_cash_cents < 100 or p_cash_cents > 10000000 then raise exception 'Check your share allocation and virtual liquidity.'; end if;
  v_price := round(p_cash_cents::numeric / p_pool_shares / 100, 2);
  if v_price < 0.01 then raise exception 'Starting price must be at least $0.01 per share.'; end if;
  select cash_balance into v_balance from public.profiles where id = v_user for update;
  if not found then raise exception 'Account balance not found.'; end if;
  if v_balance * 100 < p_cash_cents then raise exception 'Not enough virtual cash for this pool.'; end if;
  update public.profiles set cash_balance = cash_balance - p_cash_cents::numeric / 100 where id = v_user;
  insert into public.startups (founder_id,name,ticker,description,total_shares,price,pool_shares,pool_cash_cents)
    values (v_user,p_name,p_ticker,p_description,p_total_shares,v_price,p_pool_shares,p_cash_cents) returning id into v_id;
  insert into public.holdings (user_id,startup_id,shares) values (v_user,v_id,p_total_shares-p_pool_shares);
  return v_id;
exception when unique_violation then raise exception 'That ticker is already taken.';
end; $$;
revoke all on function public.list_startup(text,text,text,bigint,bigint,bigint) from public, anon;
grant execute on function public.list_startup(text,text,text,bigint,bigint,bigint) to authenticated;

-- Bot accounts are database-owned, never writable by app users.
create table public.exchange_bots (id bigint generated always as identity primary key, name text not null unique, cash_cents bigint not null check(cash_cents >= 0));
create table public.bot_holdings (bot_id bigint not null references public.exchange_bots(id), startup_id uuid not null references public.startups(id), shares bigint not null check(shares >= 0), primary key(bot_id,startup_id));
alter table public.exchange_bots enable row level security;
alter table public.bot_holdings enable row level security;
revoke all on public.exchange_bots, public.bot_holdings from anon, authenticated;
insert into public.exchange_bots(name,cash_cents) values ('Atlas',10000000),('Nova',10000000),('Scout',10000000);
alter table public.trades alter column user_id drop not null;
alter table public.trades add column bot_id bigint references public.exchange_bots(id);
alter table public.trades add constraint trade_one_actor check ((user_id is null) <> (bot_id is null));
alter table public.trades add column price_after numeric(16,2);
create or replace function public.capture_trade_price() returns trigger language plpgsql security definer set search_path = '' as $$
begin select price into new.price_after from public.startups where id = new.startup_id; return new; end; $$;
revoke all on function public.capture_trade_price() from public, anon, authenticated;
create trigger capture_trade_price before insert on public.trades for each row execute function public.capture_trade_price();

create or replace function public.recent_market_trades() returns table(ticker text, actor text, side text, shares bigint, total_amount numeric, price_after numeric, created_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select s.ticker, case when t.bot_id is not null then 'Bot · ' || b.name else 'Investor' end, t.side, t.shares, t.total_amount, t.price_after, t.created_at
  from public.trades t join public.startups s on s.id=t.startup_id left join public.exchange_bots b on b.id=t.bot_id order by t.created_at desc limit 30;
$$;
revoke all on function public.recent_market_trades() from public;
grant execute on function public.recent_market_trades() to anon, authenticated;

create or replace function public.run_market_bot() returns void language plpgsql security definer set search_path = '' as $$
declare b public.exchange_bots%rowtype; m public.startups%rowtype; owned bigint; qty bigint; amount bigint; new_pool bigint; new_cash bigint; do_buy boolean;
begin
  select * into b from public.exchange_bots order by random() limit 1 for update;
  select * into m from public.startups where pool_shares > 2 order by random() limit 1 for update;
  if b.id is null or m.id is null then return; end if;
  select shares into owned from public.bot_holdings where bot_id=b.id and startup_id=m.id;
  owned := coalesce(owned,0); do_buy := owned = 0 or random() < 0.6;
  if do_buy then
    qty := least(greatest(1, floor(m.pool_shares * 0.002 * (0.2 + random()))::bigint),1000,m.pool_shares-1);
    new_pool := m.pool_shares - qty; amount := ceil(m.pool_cash_cents::numeric * qty / new_pool)::bigint;
    if amount > b.cash_cents then return; end if;
    new_cash := m.pool_cash_cents + amount;
    update public.exchange_bots set cash_cents=cash_cents-amount where id=b.id;
    insert into public.bot_holdings(bot_id,startup_id,shares) values(b.id,m.id,qty) on conflict(bot_id,startup_id) do update set shares=public.bot_holdings.shares+excluded.shares;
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
revoke all on function public.run_market_bot() from public, anon, authenticated;
-- Realtime sends market updates to all connected clients.
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='startups') then
    alter publication supabase_realtime add table public.startups;
  end if;
end $$;
