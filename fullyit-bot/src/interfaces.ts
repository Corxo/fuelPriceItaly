export interface PriceRow {
    idStation: number;
    fuel: string;
    price: number;
    isSelf: number;
    tsCattura: string;
    flag: string;
    address: string;
    municipality: string;
    province: string;
    lat: number;
    log: number;
    distance: number;
}

export interface FuelPrice {
    fuel: string;
    isSelf: boolean;
    price: number;
}

export interface StationData {
    id: number;
    flag: string;
    address: string;
    municipality: string;
    province: string;
    tsCattura: string;
    log: number;
    lat: number;
    distance: string;
    fuels: FuelPrice[];
}

export interface LowestPrice {
    station: number;
    price: number;
}