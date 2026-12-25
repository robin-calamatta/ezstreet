// A local stand-in for Supabase's database: real Postgres, running inside Node.
import { PGlite } from '@electric-sql/pglite';
import { readFileSync } from 'node:fs';
export async function openDb(dir) {
  const db = new PGlite(dir);
  const fresh = !(await db.query("select 1 from pg_namespace where nspname='hub'")).rows.length;
  if (fresh) {
    await db.exec(`create role anon nologin; create role authenticated nologin; create schema auth; grant usage on schema auth to anon, authenticated;
      create table auth.users (id uuid primary key default gen_random_uuid(), email text unique not null, created_at timestamptz default now());
      create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.uid',true),'')::uuid $$;`);
    await db.exec(readFileSync(new URL('../supabase/schema.sql', import.meta.url), 'utf8'));
  }
  if (!(await db.query("select 1 from pg_tables where schemaname='hub' and tablename='friends'")).rows.length) await db.exec(readFileSync(new URL('../supabase/social.sql', import.meta.url), 'utf8'));
  // Runs one function as the browser would: as "anon" or "authenticated", never as the owner.
  const rpc = (uid, name, args = {}) => {
    if (!/^hub_[a-z_]+$/.test(name)) throw new Error('Unknown function');
    const keys = Object.keys(args); if (keys.some(k => !/^p[a-z_]*$/.test(k))) throw new Error('Bad argument');
    return db.transaction(async tx => {
      await tx.query("select set_config('request.uid',$1,true)", [uid || '']);
      await tx.exec(`set local role ${uid ? 'authenticated' : 'anon'}`);
      const r = await tx.query(`select public.${name}(${keys.map((k, i) => `${k} => $${i + 1}`).join(',')}) as out`, keys.map(k => args[k]));
      return r.rows[0].out;
    });
  };
  const user = async email => (await db.query('insert into auth.users(email) values ($1) on conflict (email) do update set email=excluded.email returning id', [email.trim().toLowerCase()])).rows[0].id;
  return { db, rpc, user };
}
