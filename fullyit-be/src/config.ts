import dotenv from 'dotenv'
import path from 'path';
import { fileURLToPath } from 'url';

dotenv.config({ path: path.join(path.dirname(fileURLToPath(import.meta.url)), '../.env') });

function env(name: string, required = true): string | null {
    const value = process.env[name] ?? null;
    if (!value && required)
        throw new Error(`Missing required env var: ${name}`);
    return value;
}

export const SUPABASE_URL = env('SUPABASE_URL');
export const SUPABASE_SECRET_KEY = env('SUPABASE_SECRET_KEY');
