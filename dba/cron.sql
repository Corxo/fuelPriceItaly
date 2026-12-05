-- SCHEDULED INGESTION OF MISE OPEN DATA, ENTIRELY INSIDE SUPABASE (pg_cron + pg_net). Idempotent.
-- Flow: pg_cron -> ingest.request(kind) -> pg_net downloads the CSV asynchronously ->
--       pg_cron (every 5 min) -> ingest.process() parses the stored response and upserts.
-- Everything lives in schema `ingest`, which is NOT exposed through the Supabase API.
-- Apply after schema.sql. Replaces the former Cloudflare Worker..

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net;

CREATE SCHEMA IF NOT EXISTS ingest;

CREATE TABLE IF NOT EXISTS ingest.requests (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    kind text NOT NULL CHECK (kind IN ('stations', 'prices')),
    request_id bigint NOT NULL,          -- net.http_get request id
    attempt int NOT NULL DEFAULT 1,
    created_at timestamptz NOT NULL DEFAULT now(),
    processed_at timestamptz,
    status text,                         -- ok | failed | NULL while pending
    detail text                          -- rows loaded or error message
);

-- Start the download of one CSV (kind = 'stations' | 'prices')
CREATE OR REPLACE FUNCTION ingest.request(p_kind text, p_attempt int DEFAULT 1) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_url text := CASE p_kind
        WHEN 'stations' THEN 'https://www.mise.gov.it/images/exportCSV/anagrafica_impianti_attivi.csv'
        WHEN 'prices'   THEN 'https://www.mise.gov.it/images/exportCSV/prezzo_alle_8.csv'
    END;
BEGIN
    IF v_url IS NULL THEN
        RAISE EXCEPTION 'unknown kind %', p_kind;
    END IF;
    INSERT INTO ingest.requests (kind, request_id, attempt)
    VALUES (p_kind, net.http_get(v_url, timeout_milliseconds := 120000), p_attempt);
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

-- Handle finished downloads: load them, or retry (max 3 attempts) on failure.
CREATE OR REPLACE FUNCTION ingest.process() RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    r ingest.requests;
    v_resp net._http_response;
    v_n bigint;
BEGIN
    FOR r IN SELECT * FROM ingest.requests WHERE status IS NULL ORDER BY id LOOP
        SELECT * INTO v_resp FROM net._http_response WHERE id = r.request_id;

        IF NOT FOUND THEN
            IF r.created_at > now() - interval '30 minutes' THEN
                CONTINUE;  -- still downloading
            END IF;
            v_resp.error_msg := 'no response after 30 minutes';
        END IF;

        BEGIN
            IF v_resp.status_code = 200 THEN
                v_n := CASE r.kind WHEN 'prices' THEN ingest.load_prices(v_resp.content)
                                   ELSE ingest.load_stations(v_resp.content) END;
                UPDATE ingest.requests SET status = 'ok', processed_at = now(),
                       detail = v_n || ' rows inserted/updated' WHERE id = r.id;
            ELSE
                RAISE EXCEPTION 'download failed: status=% error=%', v_resp.status_code, v_resp.error_msg;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            UPDATE ingest.requests SET status = 'failed', processed_at = now(), detail = SQLERRM
            WHERE id = r.id;
            IF r.attempt < 3 THEN
                PERFORM ingest.request(r.kind, r.attempt + 1);
            END IF;
        END;
    END LOOP;
END $$;

-- Schedules (UTC). pg_cron upserts jobs by name.
SELECT cron.schedule('ingest-stations', '50 8 * * 1', $$SELECT ingest.request('stations')$$);  -- weekly, Mon
SELECT cron.schedule('ingest-prices',   '20 9 * * *', $$SELECT ingest.request('prices')$$);    -- daily
SELECT cron.schedule('ingest-process',  '*/5 * * * *', $$SELECT ingest.process()$$);           -- picks up downloads
-- Keep the run log small
SELECT cron.schedule('ingest-cleanup',  '0 3 * * 0', $$DELETE FROM cron.job_run_details WHERE end_time < now() - interval '14 days'$$);
