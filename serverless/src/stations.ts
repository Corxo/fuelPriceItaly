import type { SupabaseClient } from '@supabase/supabase-js';
import { MISE_URL, fetchCSV, parseRows, chunk } from './csv.ts';

interface StationInsert {
    st_id: number;
    st_company: string;
    st_flag: string;
    st_type: string;
    st_name: string;
    st_address: string;
    st_municipality: string;
    st_province: string;
    st_lat: number;
    st_log: number;
}

export function prepareStations(file: string): StationInsert[] {
    const seen = new Set<string>();
    const res: StationInsert[] = [];
    for (const i of parseRows(file)) {
        if (!i[0] || !i[8] || !i[9] || seen.has(i[0]))
            continue;
        const lat = Number(i[8]);
        const log = Number(i[9]);
        if (isNaN(lat) || isNaN(log))
            continue;
        seen.add(i[0]);
        res.push({
            st_id: Number(i[0]),
            st_company: i[1],
            st_flag: i[2],
            st_type: i[3],
            st_name: i[4],
            st_address: i[5],
            st_municipality: i[6],
            st_province: i[7],
            st_lat: lat,
            st_log: log,
        });
    }
    return res;
}

export async function updateStations(db: SupabaseClient): Promise<void> {
    const rows = prepareStations(await fetchCSV(MISE_URL.stations));
    for (const part of chunk(rows, 1000)) {
        const { error } = await db.from('stations').upsert(part, { onConflict: 'st_id' });
        if (error)
            throw new Error(`stations upsert: ${error.message}`);
    }
    console.log(`stations upserted: ${rows.length}`);
}
