import { createClient, SupabaseClient } from '@supabase/supabase-js';
import axios from 'axios';
import { SUPABASE_URL, SUPABASE_SECRET_KEY } from './config.ts';

export type TableName = 'stations' | 'prices';

export default class Update {
    table: TableName;
    db: SupabaseClient;
    url: string;

    constructor(type: TableName) {
        this.table = type;
        this.db = createClient(SUPABASE_URL as string, SUPABASE_SECRET_KEY as string);

        switch (type) {
            case 'stations':
                this.url = "https://www.mise.gov.it/images/exportCSV/anagrafica_impianti_attivi.csv";
                break;
            case 'prices':
                this.url = "https://www.mise.gov.it/images/exportCSV/prezzo_alle_8.csv";
                break;
        }
    }

    async getCSVContent(): Promise<string> {
        try {
            let res = await axios<string>({
                url: this.url,
                responseType: 'text'
            })
            return res.data;
        } catch (err) {
            console.error(err)
            return '';
        }
    }
}
