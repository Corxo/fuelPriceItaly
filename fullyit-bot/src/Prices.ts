import { createClient, SupabaseClient } from '@supabase/supabase-js';
import { SUPABASE_URL, SUPABASE_SECRET_KEY } from './config.ts';
import { LowestPrice,  PriceRow, StationData } from './interfaces.ts';

export default class Prices {

    db: SupabaseClient = createClient(SUPABASE_URL as string, SUPABASE_SECRET_KEY as string);
    pricesFromCloserStations: PriceRow[] = [];

    async getPriceFromCloserStations(lat: number, log: number, nRes = 5, unit: 'km' | 'mi' = 'km'): Promise<Record<number, StationData>> {
        let conv = unit == 'km' ? 111.045 : 69.1;

      let closest: Array<{
        st_id: number,
        st_flag: string,
        st_address: string,
        st_municipality: string,
        st_province: string,
        st_lat: number,
        st_log: number,
        distance: number
      }> = [];
        let radiusKm = 15;

        while (closest.length < nRes && radiusKm <= 480) {
            let latDelta = radiusKm / conv;
            let logDelta = radiusKm / (conv * Math.cos(lat / 57.3));

            const { data: stations, error: stationsErr } = await this.db
                .from('stations')
                .select('st_id, st_flag, st_address, st_municipality, st_province, st_lat, st_log')
                .gte('st_lat', lat - latDelta)
                .lte('st_lat', lat + latDelta)
                .gte('st_log', log - logDelta)
                .lte('st_log', log + logDelta);
            if (stationsErr)
                throw stationsErr;

            closest = (stations ?? [])
                .map(s => ({
                    ...s,
                    distance: Math.sqrt(
                        Math.pow(conv * (s.st_lat - lat), 2)
                        + Math.pow(conv * (log - s.st_log) * Math.cos(s.st_lat / 57.3), 2)
                    )
                }))
                .sort((a, b) => a.distance - b.distance);

            radiusKm *= 2;
        }

        closest = closest.slice(0, nRes);
        let stationById = new Map(closest.map(s => [s.st_id, s]));

        const { data: prices, error: pricesErr } = await this.db
            .from('prices')
            .select('pr_st_id, pr_fuel, pr_price, pr_is_self, pr_ts_cattura')
            .in('pr_st_id', closest.map(s => s.st_id));
        if (pricesErr)
            throw pricesErr;

        let latestByGroup = new Map<string, typeof prices[number]>();
        (prices ?? []).forEach(p => {
            let key = `${p.pr_st_id}_${p.pr_fuel}_${p.pr_is_self}`;
            let current = latestByGroup.get(key);
            if (!current || p.pr_ts_cattura > current.pr_ts_cattura)
                latestByGroup.set(key, p);
        });

        let rows: PriceRow[] = Array.from(latestByGroup.values()).map(p => {
            let s = stationById.get(p.pr_st_id)!;
            return {
                idStation: p.pr_st_id,
                fuel: p.pr_fuel,
                price: p.pr_price,
                isSelf: p.pr_is_self,
                tsCattura: p.pr_ts_cattura,
                flag: s.st_flag,
                address: s.st_address,
                municipality: s.st_municipality,
                province: s.st_province,
                lat: s.st_lat,
                log: s.st_log,
                distance: s.distance,
            };
        }).sort((a, b) => a.distance - b.distance);

        this.pricesFromCloserStations = rows;
        return this.parseData(rows);
    }

    private parseData(data: PriceRow[]): Record<number, StationData> {
        let d: Record<number, StationData> = {};
        data.forEach(r => {
            if (!d[r.idStation]) {
                d[r.idStation] = {
                    id: r.idStation,
                    flag: r.flag,
                    address: r.address,
                    municipality: r.municipality,
                    province: r.province,
                    tsCattura: r.tsCattura,
                    log: r.log,
                    lat: r.lat,
                    distance: r.distance.toFixed(2),
                    fuels: []
                };
            }
            d[r.idStation].fuels.push({
                fuel: r.fuel,
                isSelf: !!r.isSelf,
                price: r.price,
            })
        })
        return d;
    }

    getLowerPricerPerStation(_data?: Record<number, StationData>): Record<string, LowestPrice> {
        let res: Record<string, LowestPrice> = {};
        this.pricesFromCloserStations.forEach(d => {
            let key = `${d.fuel}_${d.isSelf}`
            if (!res[key])
                res[key] = {
                    station: d.idStation,
                    price: d.price
                };
            else if (d.price < res[key].price)
                res[key] = {
                    station: d.idStation,
                    price: d.price
                };
        })
        return res;
    }
}
