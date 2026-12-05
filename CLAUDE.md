# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project overview

OilPriceItaly: a Telegram bot that returns the 5 closest fuel stations (with prices and a map) given a user's location. Source data is Italy's MISE open data CSVs for stations and prices, ingested into a shared Supabase Postgres database.

## Structure

npm workspaces monorepo (root `package.json`, single `npm install` at root, deps hoisted to root `node_modules`). `dba/` is NOT a workspace: SQL schema only.

- `fullyit-bot/` — Telegraf Telegram bot. Entry `src/main.ts`, DB logic in `src/Prices.ts`, `src/commands/`, `src/utils/db.ts`.
- `fullyit-be/` — manual/local data ingestion (MISE CSV → Supabase); scheduled ingestion runs in Supabase via `dba/cron.sql`. `src/update.ts` base class, `updateStations.ts`, `updatePrices.ts`. Run on schedule, not long-lived.
- `dba/cron.sql` — scheduled ingestion inside Supabase (pg_cron + pg_net, schema `ingest`): stations weekly Mon 08:50 UTC, prices daily 09:20 UTC; replaces the former Cloudflare Worker. Apply after `schema.sql`; every attempt is logged in `ingest.requests`; failed attempts retry every 5 min, max 5, then land in `ingest.dead_letters` (replay with `SELECT ingest.replay(id)`).
- `dba/schema.sql` — DB schema reference, applied manually on Supabase.

Each workspace has own `tsconfig.json`, `package.json`, `.env`. Relative imports use `.ts` extension (`rewriteRelativeImportExtensions`).

## Commands

Run from repo root:

```bash
npm install
npm run build          # all workspaces
npm run dev:bot        # nodemon + tsx, TEST env (TELEGRAM_KEY_DEV)
npm run dev:prices     # fullyit-be
npm run dev:stations   # fullyit-be
npm run typecheck
```

Single workspace: `npm run <script> -w fullyit-bot` (or `-w fullyit-be`).
No test runner configured.

## Data model (`dba/schema.sql`)

- `stations`: static station registry (`idStation` PK, brand/`flag`, address, lat/`log` as strings).
- `prices`: time series of fuel prices per station (`idStation`, `fuel`, `price`, `isSelf`, `tsCattura`), uniqued on `(idStation, fuel, isSelf, tsCattura)` so re-running the updater is idempotent.
- `users` / `flags`: present in `dba/schema.sql` but not currently read/written by any code.

`Prices.getPriceFromCloserStations` computes distance with an equirectangular approximation (inline SQL, no PostGIS/spatial index) and joins the closest N stations' latest price per fuel/isSelf combo.

## Docker

`fullyit-bot/Dockerfile` builds only the bot workspace; build context is repo root. Run `docker compose -f fullyit-bot/docker-compose.yml up` from repo root.

## Commits

Every commit message MUST follow [Conventional Commits](https://www.conventionalcommits.org/): `<type>(<optional scope>): <description>`.

- Types: `feat`, `fix`, `refactor`, `perf`, `docs`, `style`, `test`, `build`, `ci`, `chore`, `revert`.
- Scope = workspace when relevant: `bot`, `be`, `dba`. Example: `fix(bot): handle missing location`.
- Description: imperative, lowercase, no trailing period. Breaking changes: `!` after type/scope (`feat(dba)!: ...`) and/or a `BREAKING CHANGE:` footer.
