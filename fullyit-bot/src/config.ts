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

export const TELEGRAM_KEY = env('TELEGRAM_KEY');
export const TELEGRAM_KEY_DEV = env('TELEGRAM_KEY_DEV');
export const GEOAPIFY_TOKEN = env('GEOAPIFY_TOKEN');
export const DB_PATH = env('DB_PATH', false);

//DB
export const SUPABASE_URL = env('SUPABASE_URL');
export const SUPABASE_PUBLISHABLE_KEY = env('SUPABASE_PUBLISHABLE_KEY');
export const SUPABASE_SECRET_KEY = env('SUPABASE_SECRET_KEY');
export const SUPABASE_JWKS_URL = env('SUPABASE_JWKS_URL');
