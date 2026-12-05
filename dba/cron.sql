-- SCHEDULED INGESTION OF MISE OPEN DATA, ENTIRELY INSIDE SUPABASE (pg_cron + pg_net). Idempotent.
-- Flow: pg_cron -> ingest.request(kind) enqueues an attempt (ingest.requests, run_at = now()).
--       pg_cron (every minute) -> ingest.process():
--         1. fires due attempts: pg_net downloads the CSV asynchronously
--         2. collects responses: parses and upserts, or on failure schedules the next attempt
--            at now() + 5 minutes. After 5 failed attempts the job goes to ingest.dead_letters (DLQ).
-- Replay a dead job with: SELECT ingest.replay(<dead_letters.id>);
-- Everything lives in schema `ingest`, which is NOT exposed through the Supabase API.
-- Apply after schema.sql. Replaces the former Cloudflare Worker.

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

CREATE SCHEMA IF NOT EXISTS ingest;

CREATE TABLE IF NOT EXISTS ingest.requests (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    kind text NOT NULL CHECK (kind IN ('stations', 'prices')),
    request_id bigint,                   -- net.http_get request id, NULL until the attempt is fired
    attempt int NOT NULL DEFAULT 1,
    created_at timestamptz NOT NULL DEFAULT now(),
    run_at timestamptz NOT NULL DEFAULT now(),  -- not fired before this time
    fired_at timestamptz,
    processed_at timestamptz,
    status text,                         -- ok | failed | NULL while open (scheduled or in flight)
    detail text                          -- rows loaded or error message
);
-- upgrade path from the first version of this table
ALTER TABLE ingest.requests ALTER COLUMN request_id DROP NOT NULL;
ALTER TABLE ingest.requests ADD COLUMN IF NOT EXISTS run_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE ingest.requests ADD COLUMN IF NOT EXISTS fired_at timestamptz;
CREATE INDEX IF NOT EXISTS idx_ingest_requests_open ON ingest.requests (kind) WHERE status IS NULL;

-- Dead letter queue: jobs that failed all attempts
CREATE TABLE IF NOT EXISTS ingest.dead_letters (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    kind text NOT NULL,
    attempts int NOT NULL,
    last_error text,
    failed_at timestamptz NOT NULL DEFAULT now(),
    replayed_at timestamptz
);

CREATE OR REPLACE FUNCTION ingest.url(p_kind text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE p_kind
        WHEN 'stations' THEN 'https://www.mise.gov.it/images/exportCSV/anagrafica_impianti_attivi.csv'
        WHEN 'prices'   THEN 'https://www.mise.gov.it/images/exportCSV/prezzo_alle_8.csv'
    END;
$$;

-- Enqueue a job (kind = 'stations' | 'prices'); no-op if one is already open for that kind
DROP FUNCTION IF EXISTS ingest.request(text, int);
CREATE OR REPLACE FUNCTION ingest.request(p_kind text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
    IF ingest.url(p_kind) IS NULL THEN
        RAISE EXCEPTION 'unknown kind %', p_kind;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ingest.requests WHERE kind = p_kind AND status IS NULL) THEN
        INSERT INTO ingest.requests (kind) VALUES (p_kind);
    END IF;
END $$;

-- Re-enqueue a dead-lettered job from attempt 1
CREATE OR REPLACE FUNCTION ingest.replay(p_dead_id bigint) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_kind text;
BEGIN
    UPDATE ingest.dead_letters SET replayed_at = now()
    WHERE id = p_dead_id AND replayed_at IS NULL RETURNING kind INTO v_kind;
    IF v_kind IS NULL THEN
        RAISE EXCEPTION 'dead letter % not found or already replayed', p_dead_id;
    END IF;
    PERFORM ingest.request(v_kind);
END $$;

-- Pipe-delimited file: 2 header lines, NULL -> NULL, quotes stripped.
CREATE OR REPLACE FUNCTION ingest.rows(p_content text) RETURNS TABLE (f text[])
LANGUAGE sql IMMUTABLE AS $$
    SELECT string_to_array(regexp_replace(replace(trim(trailing E'\r' FROM l), '"', ''), '\|NULL(?=\||$)', '|', 'g'), '|')
    FROM string_to_table(p_content, E'\n') WITH ORDINALITY AS t(l, n)
    WHERE n > 2 AND l <> '';
$$;

CREATE OR REPLACE FUNCTION ingest.load_prices(p_content text) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE v_n bigint;
BEGIN
    INSERT INTO public.prices (pr_st_id, pr_fuel, pr_price, pr_is_self, pr_ts_cattura)
    SELECT f[1]::int, f[2], f[3]::float8, f[4]::smallint,
           to_timestamp(f[5], 'DD/MM/YYYY HH24:MI:SS')::timestamp
    FROM ingest.rows(p_content)
    WHERE f[1] ~ '^\d+$' AND f[3] ~ '^\d+(\.\d+)?$' AND f[4] ~ '^[01]$'
      AND f[5] ~ '^\d{2}/\d{2}/\d{4} \d{2}:\d{2}:\d{2}$'
    ON CONFLICT (pr_st_id, pr_fuel, pr_is_self, pr_ts_cattura) DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n;
END $$;

CREATE OR REPLACE FUNCTION ingest.load_stations(p_content text) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE v_n bigint;
BEGIN
    INSERT INTO public.stations (st_id, st_company, st_flag, st_type, st_name, st_address,
                                 st_municipality, st_province, st_lat, st_log)
    SELECT DISTINCT ON (f[1]::int)
           f[1]::int, f[2], f[3], f[4], f[5], coalesce(f[6], ''), coalesce(f[7], ''),
           nullif(f[8], ''), f[9]::float8, f[10]::float8
    FROM ingest.rows(p_content)
    WHERE f[1] ~ '^\d+$' AND f[9] ~ '^-?\d+(\.\d+)?$' AND f[10] ~ '^-?\d+(\.\d+)?$'
    ORDER BY f[1]::int
    ON CONFLICT (st_id) DO UPDATE SET
        st_company = EXCLUDED.st_company, st_flag = EXCLUDED.st_flag, st_type = EXCLUDED.st_type,
        st_name = EXCLUDED.st_name, st_address = EXCLUDED.st_address,
        st_municipality = EXCLUDED.st_municipality, st_province = EXCLUDED.st_province,
        st_lat = EXCLUDED.st_lat, st_log = EXCLUDED.st_log;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n;
END $$;

-- Mark an attempt as failed: schedule the next one in 5 minutes, or dead-letter after 5 attempts.
CREATE OR REPLACE FUNCTION ingest.fail(r ingest.requests, p_error text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    c_max_attempts CONSTANT int := 5;
    c_delay CONSTANT interval := interval '5 minutes';
BEGIN
    UPDATE ingest.requests SET status = 'failed', processed_at = now(), detail = p_error WHERE id = r.id;
    IF r.attempt < c_max_attempts THEN
        INSERT INTO ingest.requests (kind, attempt, run_at) VALUES (r.kind, r.attempt + 1, now() + c_delay);
    ELSE
        INSERT INTO ingest.dead_letters (kind, attempts, last_error) VALUES (r.kind, r.attempt, p_error);
    END IF;
END $$;

-- Fire due attempts, then collect finished downloads. Runs every minute.
CREATE OR REPLACE FUNCTION ingest.process() RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    r ingest.requests;
    v_resp net._http_response;
    v_n bigint;
BEGIN
    -- 1. fire attempts that are due
    FOR r IN SELECT * FROM ingest.requests
             WHERE status IS NULL AND request_id IS NULL AND run_at <= now() ORDER BY id LOOP
        UPDATE ingest.requests
        SET request_id = net.http_get(ingest.url(r.kind), timeout_milliseconds := 120000), fired_at = now()
        WHERE id = r.id;
    END LOOP;

    -- 2. collect responses of fired attempts
    FOR r IN SELECT * FROM ingest.requests
             WHERE status IS NULL AND request_id IS NOT NULL ORDER BY id LOOP
        SELECT * INTO v_resp FROM net._http_response WHERE id = r.request_id;

        IF NOT FOUND THEN
            IF r.fired_at > now() - interval '10 minutes' THEN
                CONTINUE;  -- still downloading
            END IF;
            PERFORM ingest.fail(r, 'no response after 10 minutes');
            CONTINUE;
        END IF;

        BEGIN
            IF v_resp.status_code IS DISTINCT FROM 200 THEN
                RAISE EXCEPTION 'download failed: status=% error=%', v_resp.status_code, v_resp.error_msg;
            END IF;
            v_n := CASE r.kind WHEN 'prices' THEN ingest.load_prices(v_resp.content)
                               ELSE ingest.load_stations(v_resp.content) END;
            UPDATE ingest.requests SET status = 'ok', processed_at = now(),
                   detail = v_n || ' rows inserted/updated' WHERE id = r.id;
        EXCEPTION WHEN OTHERS THEN
            PERFORM ingest.fail(r, SQLERRM);
        END;
    END LOOP;
END $$;

-- Schedules (UTC). pg_cron upserts jobs by name.
SELECT cron.schedule('ingest-stations', '50 8 * * 1', $$SELECT ingest.request('stations')$$);  -- weekly, Mon
SELECT cron.schedule('ingest-prices',   '20 9 * * *', $$SELECT ingest.request('prices')$$);    -- daily
SELECT cron.schedule('ingest-process',  '* * * * *', $$SELECT ingest.process()$$);             -- fires/collects attempts
-- Keep the run log small
SELECT cron.schedule('ingest-cleanup',  '0 3 * * 0', $$DELETE FROM cron.job_run_details WHERE end_time < now() - interval '14 days'$$);
