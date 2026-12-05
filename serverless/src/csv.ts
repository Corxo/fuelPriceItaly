export const MISE_URL = {
    stations: 'https://www.mise.gov.it/images/exportCSV/anagrafica_impianti_attivi.csv',
    prices: 'https://www.mise.gov.it/images/exportCSV/prezzo_alle_8.csv',
} as const;

export async function fetchCSV(url: string): Promise<string> {
    const res = await fetch(url);
    if (!res.ok)
        throw new Error(`MISE fetch failed: ${res.status} ${url}`);
    return res.text();
}

// Pipe-delimited rows; first 2 lines are header/metadata. NULL -> '' and quotes stripped.
export function parseRows(file: string): string[][] {
    return file
        .split('\n')
        .slice(2)
        .map(line => line.split('|').map(v => v !== 'NULL' ? v.replace(/"/g, '') : ''));
}

export function chunk<T>(arr: T[], size: number): T[][] {
    const out: T[][] = [];
    for (let i = 0; i < arr.length; i += size)
        out.push(arr.slice(i, i + size));
    return out;
}
