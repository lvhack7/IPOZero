-- Run separately after 004. Requires pg_cron enabled in Supabase.
create extension if not exists pg_cron with schema pg_catalog;
select cron.schedule('ipo-simulated-trading', '* * * * *', 'select public.run_market_bot()');
