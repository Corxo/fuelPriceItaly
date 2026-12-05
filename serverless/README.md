# serverless

Cloudflare Worker with cron triggers that ingest MISE open data into Supabase (replaces `fullyit-be`).

- `src/index.ts` — `scheduled` handler, dispatches on `controller.cron`.
- `src/stations.ts` — weekly (Mon 08:50 UTC), upserts `stations` on `st_id`.
- `src/prices.ts` — daily (09:20 UTC), upserts `prices` on `pr_st_id,pr_fuel,pr_is_self,pr_ts_cattura`.
- Upserts run in chunks of 1000 rows.

## Setup

```bash
npm install
cp .dev.vars.example .dev.vars        # local secrets
npx wrangler secret put SUPABASE_URL
npx wrangler secret put SUPABASE_SECRET_KEY
```

## Commands

```bash
npm run dev        # wrangler dev --test-scheduled
npm run deploy
npm run typecheck
```

Local trigger: `curl "http://localhost:8787/__scheduled?cron=20+9+*+*+*"` (use `50+8+*+*+1` for stations).
`cpu_ms: 300000` in `wrangler.jsonc` needs the Workers Paid plan.
