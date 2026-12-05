import { createClient } from '@supabase/supabase-js';
import { updateStations } from './stations.ts';
import { updatePrices } from './prices.ts';

interface Env {
    SUPABASE_URL: string;
    SUPABASE_SECRET_KEY: string;
}

// Must match triggers.crons in wrangler.jsonc
const CRON_STATIONS = '50 8 * * 1';
const CRON_PRICES = '20 9 * * *';

export default {
    async scheduled(controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
        console.log(controller);
        const db = createClient(env.SUPABASE_URL, env.SUPABASE_SECRET_KEY, {
            auth: { persistSession: false },
        });

        switch (controller.cron) {
            case CRON_STATIONS:
                ctx.waitUntil(updateStations(db));
                break;
            case CRON_PRICES:
                ctx.waitUntil(updatePrices(db));
                break;
            default:
                console.error(`Unknown cron: ${controller.cron}`);
        }
    },
} satisfies ExportedHandler<Env>;
