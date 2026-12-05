import type { SupabaseClient } from '@supabase/supabase-js';
import { MISE_URL, fetchCSV, parseRows, chunk } from './csv.ts';

interface PriceInsert {
    pr_st_id: number;
    pr_fuel: string;
    pr_price: number;
    pr_is_self: number;
    pr_ts_cattura: string;
}

// "DD/MM/YYYY HH:mm:ss" -> "YYYY-MM-DD HH:mm:ss"
function parseDate(date: string): string | null {
    const m = /^(\d{2})\/(\d{2})\/(\d{4}) (\d{2}):(\d{2}):(\d{2})$/.exec(date);
    return m ? `${m[3]}-${m[2]}-${m[1]} ${m[4]}:${m[5]}:${m[6]}` : null;
}

export function preparePrices(file: string): PriceInsert[] {
    const res: PriceInsert[] = [];
    for (const i of parseRows(file)) {
        if (!i[0])
            continue;
        const ts = parseDate(i[4]);
        if (!ts)
            continue;
        res.push({
            pr_st_id: Number(i[0]),
            pr_fuel: i[1],
            pr_price: Number(i[2]),
            pr_is_self: Number(i[3]),
            pr_ts_cattura: ts,
        });
    }
    return res;
}

export async function updatePrices(db: SupabaseClient): Promise<void> {
    const rows = preparePrices(await fetchCSV(MISE_URL.prices));
    for (const part of chunk(rows, 1000)) {
        const { error } = await db
            .from('prices')
            .upsert(part, { onConflict: 'pr_st_id,pr_fuel,pr_is_self,pr_ts_cattura' });
        if (error)
            throw new Error(`prices upsert: ${error.message}`);
    }
    console.log(`prices upserted: ${rows.length}`);
}
