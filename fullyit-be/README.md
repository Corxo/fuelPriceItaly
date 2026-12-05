# fullyit-be

Data ingestion for OilPriceItaly. Fetches Italy's MISE open data CSVs (stations registry and fuel prices) and upserts them into the shared Supabase Postgres DB.

Meant to run on a schedule (cron), not as a long-lived process.

## Structure

- `src/update.ts` — base `Update` class: holds the Supabase client, resolves the MISE CSV URL per table, fetches it over HTTP.
- `src/updateStations.ts` — parses `anagrafica_impianti_attivi.csv`, upserts into `stations` (conflict key: `st_id`).
- `src/updatePrices.ts` — parses `prezzo_alle_8.csv`, upserts into `prices` (conflict key: `pr_st_id, pr_fuel, pr_is_self, pr_ts_cattura`).
- `../dba/schema.sql` — table definitions, applied manually on Supabase (not run by this code).

## Setup

```bash
bun install
```

Config via `.env` (see `.env.example`): `SUPABASE_URL`, `SUPABASE_SECRET_KEY`.

## Commands

```bash
bun run build           # tsc -> dist/
bun run dev:stations     # bun src/updateStations.ts
bun run dev:prices       # bun src/updatePrices.ts
bun run start:stations   # bun dist/updateStations.js
bun run start:prices     # bun dist/updatePrices.js
```

There is no test runner configured.
