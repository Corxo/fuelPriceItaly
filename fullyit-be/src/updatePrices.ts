import Update from './update.ts';
import dayjs from 'dayjs';
import customParseFormat from 'dayjs/plugin/customParseFormat.js'

dayjs.extend(customParseFormat)

interface PriceInsert {
    pr_st_id: number;
    pr_fuel: string;
    pr_price: number;
    pr_is_self: number;
    pr_ts_cattura: string;
}

class UpdatePrices extends Update {

    file: string = '';

    constructor() {
        super('prices');
    }

    async main(): Promise<void> {
        this.file = await this.getCSVContent();
        await this.updateDB()
    }

    private parseDate(date: string): string {
        return dayjs(date, "DD/MM/YYYY HH:mm:SS").format("YYYY-MM-DD HH:mm:ss")
    }

    prepareInsertValues(): PriceInsert[] {
        let arr = this.file.split("\n");
        arr = arr.splice(2, arr.length - 2)

        let res: PriceInsert[] = [];
        arr.forEach(line => {
            let i = line.split("|").map(v => v != 'NULL' ? v.replace(/\"/gi, "") : '');
            if (!!i[0]) {
                res.push({
                    pr_st_id: Number(i[0]),
                    pr_fuel: i[1],
                    pr_price: Number(i[2]),
                    pr_is_self: Number(i[3]),
                    pr_ts_cattura: this.parseDate(i[4]),
                })
            }
        })

        return res;
    }

    async updateDB(): Promise<void> {
        try {
            let inserts = this.prepareInsertValues();
            const { error } = await this.db
                .from('prices')
                .upsert(inserts, { onConflict: 'pr_st_id,pr_fuel,pr_is_self,pr_ts_cattura' });
            if (error)
                throw new Error(error.message)
        } catch (err) {
            console.log(err)
        }
    }

}

let us = new UpdatePrices();
us.main();
