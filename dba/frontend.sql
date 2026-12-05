-- READ-ONLY API FOR THE FRONTEND (fullyit-fe). Apply manually on Supabase after schema.sql.
-- Aggregations run in Postgres: `prices` is a large time series, never fetch it whole.

-- Latest price per station / fuel / self-service flag
CREATE OR REPLACE VIEW latest_prices AS
SELECT DISTINCT ON (pr_st_id, pr_fuel, pr_is_self)
    pr_st_id, pr_fuel, pr_is_self, pr_price, pr_ts_cattura
FROM prices
ORDER BY pr_st_id, pr_fuel, pr_is_self, pr_ts_cattura DESC;

-- Helps the daily trend scan
CREATE INDEX IF NOT EXISTS idx_prices_ts_fuel ON prices (pr_ts_cattura, pr_fuel);

-- Distinct values for the filter bar
CREATE OR REPLACE FUNCTION fe_filter_options()
RETURNS TABLE (kind text, value text) LANGUAGE sql STABLE AS $$
    SELECT 'fuel', pr_fuel FROM (
        SELECT DISTINCT pr_fuel FROM prices WHERE pr_ts_cattura > (SELECT max(pr_ts_cattura) FROM prices) - interval '3 days'
    ) f
    UNION ALL
    SELECT 'province', st_province FROM (
        SELECT DISTINCT st_province FROM stations WHERE st_province IS NOT NULL
    ) p
    UNION ALL
    SELECT 'flag', st_flag FROM (
        SELECT DISTINCT st_flag FROM stations WHERE st_flag IS NOT NULL
    ) b;
$$;

-- KPI: avg / min / max latest price and number of stations
CREATE OR REPLACE FUNCTION fe_summary(p_fuel text, p_self smallint, p_province text DEFAULT NULL, p_flag text DEFAULT NULL)
RETURNS TABLE (avg_price float8, min_price float8, max_price float8, stations bigint) LANGUAGE sql STABLE AS $$
    SELECT avg(l.pr_price), min(l.pr_price), max(l.pr_price), count(*)
    FROM latest_prices l JOIN stations s ON s.st_id = l.pr_st_id
    WHERE l.pr_fuel = p_fuel AND l.pr_is_self = p_self
      AND (p_province IS NULL OR s.st_province = p_province)
      AND (p_flag IS NULL OR s.st_flag = p_flag);
$$;

-- Daily avg / min / max price over the last p_days days of available data (relative to newest row, not now())
CREATE OR REPLACE FUNCTION fe_trend(p_fuel text, p_self smallint, p_days int DEFAULT 90, p_province text DEFAULT NULL, p_flag text DEFAULT NULL)
RETURNS TABLE (day date, avg_price float8, min_price float8, max_price float8) LANGUAGE sql STABLE AS $$
    SELECT p.pr_ts_cattura::date, avg(p.pr_price), min(p.pr_price), max(p.pr_price)
    FROM prices p JOIN stations s ON s.st_id = p.pr_st_id
    WHERE p.pr_fuel = p_fuel AND p.pr_is_self = p_self
      AND p.pr_ts_cattura >= (SELECT max(pr_ts_cattura) FROM prices) - make_interval(days => p_days)
      AND (p_province IS NULL OR s.st_province = p_province)
      AND (p_flag IS NULL OR s.st_flag = p_flag)
    GROUP BY 1 ORDER BY 1;
$$;

-- Average latest price grouped by province
CREATE OR REPLACE FUNCTION fe_by_province(p_fuel text, p_self smallint, p_flag text DEFAULT NULL)
RETURNS TABLE (province text, avg_price float8, stations bigint) LANGUAGE sql STABLE AS $$
    SELECT s.st_province::text, avg(l.pr_price), count(*)
    FROM latest_prices l JOIN stations s ON s.st_id = l.pr_st_id
    WHERE l.pr_fuel = p_fuel AND l.pr_is_self = p_self AND s.st_province IS NOT NULL
      AND (p_flag IS NULL OR s.st_flag = p_flag)
    GROUP BY 1 ORDER BY 2;
$$;

-- Average latest price grouped by brand (brands with at least p_min_stations stations)
CREATE OR REPLACE FUNCTION fe_by_flag(p_fuel text, p_self smallint, p_province text DEFAULT NULL, p_min_stations int DEFAULT 20)
RETURNS TABLE (flag text, avg_price float8, stations bigint) LANGUAGE sql STABLE AS $$
    SELECT s.st_flag::text, avg(l.pr_price), count(*)
    FROM latest_prices l JOIN stations s ON s.st_id = l.pr_st_id
    WHERE l.pr_fuel = p_fuel AND l.pr_is_self = p_self AND s.st_flag IS NOT NULL
      AND (p_province IS NULL OR s.st_province = p_province)
    GROUP BY 1 HAVING count(*) >= p_min_stations ORDER BY 2;
$$;

-- Cheapest / most expensive stations (p_desc = true for most expensive)
CREATE OR REPLACE FUNCTION fe_ranking(p_fuel text, p_self smallint, p_desc boolean DEFAULT false, p_limit int DEFAULT 20, p_province text DEFAULT NULL, p_flag text DEFAULT NULL)
RETURNS TABLE (st_id int, flag text, name text, address text, municipality text, province text, price float8, captured timestamp) LANGUAGE sql STABLE AS $$
    SELECT s.st_id, s.st_flag::text, s.st_name::text, s.st_address::text, s.st_municipality::text, s.st_province::text, l.pr_price, l.pr_ts_cattura
    FROM latest_prices l JOIN stations s ON s.st_id = l.pr_st_id
    WHERE l.pr_fuel = p_fuel AND l.pr_is_self = p_self AND l.pr_price > 0
      AND (p_province IS NULL OR s.st_province = p_province)
      AND (p_flag IS NULL OR s.st_flag = p_flag)
    ORDER BY CASE WHEN p_desc THEN -l.pr_price ELSE l.pr_price END
    LIMIT p_limit;
$$;

-- Stations with coordinates and latest price, for the map
CREATE OR REPLACE FUNCTION fe_map(p_fuel text, p_self smallint, p_province text DEFAULT NULL, p_flag text DEFAULT NULL, p_limit int DEFAULT 3000)
RETURNS TABLE (st_id int, flag text, name text, address text, municipality text, lat float8, lng float8, price float8) LANGUAGE sql STABLE AS $$
    SELECT s.st_id, s.st_flag::text, s.st_name::text, s.st_address::text, s.st_municipality::text, s.st_lat, s.st_log, l.pr_price
    FROM latest_prices l JOIN stations s ON s.st_id = l.pr_st_id
    WHERE l.pr_fuel = p_fuel AND l.pr_is_self = p_self AND l.pr_price > 0
      AND s.st_lat IS NOT NULL AND s.st_log IS NOT NULL
      AND (p_province IS NULL OR s.st_province = p_province)
      AND (p_flag IS NULL OR s.st_flag = p_flag)
    LIMIT p_limit;
$$;

-- Read-only access for the anon key
ALTER TABLE stations ENABLE ROW LEVEL SECURITY;
ALTER TABLE prices ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "anon read stations" ON stations;
CREATE POLICY "anon read stations" ON stations FOR SELECT TO anon USING (true);
DROP POLICY IF EXISTS "anon read prices" ON prices;
CREATE POLICY "anon read prices" ON prices FOR SELECT TO anon USING (true);
GRANT SELECT ON latest_prices TO anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO anon;

-- Make PostgREST pick up the new views/functions immediately
NOTIFY pgrst, 'reload schema';
