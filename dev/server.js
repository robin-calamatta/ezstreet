// Practice server: the real app and the real database rules, with a pretend email code (2468).
// Never put this on the internet. The live site uses Supabase instead.
import http from 'node:http'; import { readFile, writeFile, mkdir, rm, readdir } from 'node:fs/promises'; import { join, normalize, extname } from 'node:path'; import { fileURLToPath } from 'node:url'; import { randomUUID } from 'node:crypto';
import { openDb } from './db.js'; import { sample } from './sample.js';
const root = fileURLToPath(new URL('..', import.meta.url)), data = process.env.HUB_DATA || join(root, '.data'), pub = join(root, 'public'), port = process.env.PORT || 5173;
await mkdir(data, { recursive: true });
const { db, rpc, user } = await openDb(join(data, 'db')); if (process.env.HUB_SAMPLE !== '0') await sample({ db, rpc, user });
const csp = /Content-Security-Policy: (.*)/.exec(await readFile(join(pub, '_headers'), 'utf8'))[1]; // same rules as the live site
const sf = join(data, 'sessions.json'); let sessions = {}; try { sessions = JSON.parse(await readFile(sf, 'utf8')); } catch {}
const T = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.png': 'image/png', '.jpg': 'image/jpeg', '.mp4': 'video/mp4', '.mov': 'video/quicktime', '.webm': 'video/webm', '.webmanifest': 'application/manifest+json' };
const FILE = /^(photos|videos)\/([0-9a-f-]{36})\/[0-9a-f-]{36}\.(jpg|mp4|mov|webm)$/;
http.createServer(async (q, r) => {
  const send = (c, o) => { r.writeHead(c, { 'content-type': 'application/json' }); r.end(JSON.stringify(o)); }, path = decodeURIComponent(new URL(q.url, 'http://x').pathname);
  try {
    if (path.startsWith('/api/')) {
      const chunks = []; let n = 0; for await (const c of q) { if ((n += c.length) > 9e7) return send(413, { error: 'That file is too large' }); chunks.push(c); }
      const raw = Buffer.concat(chunks), uid = sessions[q.headers['x-session']]?.id || null, a = path.slice(5);
      if (a.startsWith('upload/')) { const f = a.slice(7), m = FILE.exec(f); if (!m || m[2] !== uid || !(await rpc(uid, 'hub_can_upload'))) return send(403, { error: 'Not allowed' }); await mkdir(join(data, 'media', m[1], uid), { recursive: true }); await writeFile(join(data, 'media', f), raw); return send(200, { out: true }); }
      const b = JSON.parse(raw.toString() || '{}');
      if (a === 'code') return /^\S+@\S+\.\S+$/.test(b.email || '') ? send(200, { out: true }) : send(400, { error: 'Check the email address' });
      if (a === 'verify') { if (b.code !== '2468') return send(400, { error: 'That code does not match, or it has expired.' }); const s = { id: await user(b.email), token: randomUUID() }; sessions[s.token] = { id: s.id }; await writeFile(sf, JSON.stringify(sessions)); return send(200, { out: s }); }
      if (a === 'files') return send(200, { out: (await readdir(join(data, 'media', b.bucket === 'videos' ? 'videos' : 'photos', uid)).catch(() => [])).map(f => `${uid}/${f}`) });
      if (a === 'remove') { const boss = uid && await rpc(uid, 'hub_is_admin'); for (const p of b.paths || []) { const m = FILE.exec(`${b.bucket}/${p}`); if (m && (m[2] === uid || boss)) await rm(join(data, 'media', b.bucket, p), { force: true }); } return send(200, { out: true }); }
      if (a.startsWith('rpc/')) { const out = await rpc(uid, a.slice(4), b); if (a === 'rpc/hub_create_profile') await db.query("update hub.profiles set role='admin' where id=(select id from auth.users where email='admin@example.com')"); return send(200, { out }); }
      return send(404, { error: 'Not found' });
    }
    const f = path.startsWith('/media/') ? (FILE.test(path.slice(7)) ? join(data, path) : null) : join(pub, normalize(path === '/' ? '/index.html' : path)); if (!f || (!f.startsWith(pub) && !f.startsWith(data))) throw 0;
    const body = await readFile(f); r.writeHead(200, { 'content-type': T[extname(f)] || 'application/octet-stream', 'cache-control': 'no-cache', 'content-security-policy': csp }); r.end(body);
  } catch (e) { if (path.startsWith('/api/')) { const mine = e?.code === 'P0001'; if (!mine) console.error(e?.message); send(400, { error: mine ? e.message : e?.code === '42501' ? 'Please sign in first' : 'Something went wrong. Please try again.' }); } else { r.writeHead(404); r.end('Not found'); } }
}).listen(port, '127.0.0.1', () => console.log(`EZStreet practice server: http://localhost:${port}\nSign in with any made-up email and the code 2468. Use admin@example.com for the admin pages.`));
