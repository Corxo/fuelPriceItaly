import Update from './update.ts';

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

class UpdateStation extends Update {

    file: string = '';

    constructor() {
        super('stations');
    }

    async main(): Promise<void> {
        this.file = await this.getCSVContent();
        await this.updateDB()
    }

    prepareInsertValues(): StationInsert[] {
        let arr = this.file.split("\n");
        arr = arr.splice(2, arr.length - 2)

        let res: StationInsert[] = [];
        let idCache = new Set<string>();
        arr.forEach(line => {
            let i = line.split("|").map(v => v != 'NULL' ? v.replace(/\"/gi, "") : '');
            if (!!i[0] && !!i[8] && !!i[9]) {
                if (!idCache.has(i[0]) && !isNaN(Number(i[8])) && !isNaN(Number(i[9]))) {
                    res.push({
                        st_id: Number(i[0]),
                        st_company: i[1],
                        st_flag: i[2],
                        st_type: i[3],
                        st_name: i[4],
                        st_address: i[5],
                        st_municipality: i[6],
                        st_province: i[7],
                        st_lat: Number(i[8]),
                        st_log: Number(i[9]),
                    })
                } else
                    idCache.add(i[0])
            }
        })

        return res;
    }

    async updateDB(): Promise<void> {
        try {
            let inserts = this.prepareInsertValues();
            const { error } = await this.db
                .from('stations')
                .upsert(inserts, { onConflict: 'st_id' });
            if (error)
                throw new Error(error.message)
        } catch (err) {
            console.log(err)
        }
    }

}

let us = new UpdateStation();
us.main();
