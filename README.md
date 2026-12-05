### FullyIt

A simple telegram bot used to obtain the prices of the clostest fueling station.

Just send the bot the position, it will get back the 5 closer station with a convinient map and indications to reach them.

Link to the [bot](https://t.me/italyoilpricebot)

### TODO
- Select the brand

### Monorepo

npm workspaces at repo root:

- `fullyit-bot/` — Telegraf bot
- `fullyit-be/` — data ingestion (MISE CSV → Supabase)
- `serverless/` — Cloudflare Worker (wrangler), cron DB updates
- `dba/` — DB schema (SQL only, not a package)

```bash
npm install            # once, at root
npm run build          # all workspaces
npm run dev:bot
npm run dev:prices
npm run dev:stations
npm run dev:serverless
npm run typecheck
```
