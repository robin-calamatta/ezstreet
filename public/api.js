// Talks to Supabase when config.js is filled in, or to the practice server (npm run dev) when it is not.
window.api = (() => {
  const cfg = window.HUB_CONFIG || {}, live = !!(cfg.url && cfg.key);
  const fail = m => { throw new Error(m || 'Something went wrong. Please try again.'); };
  const id = () => crypto.randomUUID();
  if (live) {
    const sb = window.supabase.createClient(cfg.url, cfg.key, { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true } });
    // The email can hold a code or a link. A link comes back with the result after the #, so finish signing in before drawing anything.
    const linked = /[#&](access_token|error_description)=/.test(location.hash), bad = linked && new URLSearchParams(location.hash.slice(1)).get('error_description');
    const ready = (async () => { if (!linked) return; await sb.auth.getSession(); history.replaceState(null, '', location.pathname + '#home'); })();
    const uid = async () => (await sb.auth.getSession()).data.session?.user.id || null;
    return {
      live, uid, ready, linked, bad,
      async rpc(name, args = {}) {
        const { data, error } = await sb.rpc(name, args);
        if (error) fail(error.code === 'P0001' ? error.message : /fetch|network/i.test(error.message) ? 'No connection. Please try again.' : error.code === '42501' ? 'Please sign in first' : 'Something went wrong. Please try again.');
        return data;
      },
      async sendCode(email) { const { error } = await sb.auth.signInWithOtp({ email, options: { shouldCreateUser: true, emailRedirectTo: location.origin } }); if (error) fail(error.status === 429 ? 'Please wait a minute before asking for another code.' : error.message); },
      async verify(email, token) { const { error } = await sb.auth.verifyOtp({ email, token, type: 'email' }); if (error) fail('That code does not match, or it has expired.'); },
      async signOut() { await sb.auth.signOut({ scope: 'local' }); },
      async upload(bucket, blob, ext) { const path = `${await uid()}/${id()}.${ext}`; const { error } = await sb.storage.from(bucket).upload(path, blob, { contentType: blob.type, cacheControl: '31536000' }); if (error) fail('The file could not be uploaded. Please try again.'); return path; },
      url: (bucket, path) => sb.storage.from(bucket).getPublicUrl(path).data.publicUrl,
      async remove(bucket, paths) { if (!paths.length) return true; const { error } = await sb.storage.from(bucket).remove(paths); return !error; },
      async myFiles(bucket) { const u = await uid(); const { data } = await sb.storage.from(bucket).list(u, { limit: 1000 }); return (data || []).map(f => `${u}/${f.name}`); }
    };
  }
  let s = null; try { s = JSON.parse(localStorage.getItem('hub-dev')); } catch (e) {}
  const call = async (path, body, raw) => {
    let r; try { r = await fetch('/api/' + path, { method: 'POST', headers: { 'x-session': s?.token || '', ...(raw ? {} : { 'content-type': 'application/json' }) }, body: raw || JSON.stringify(body || {}) }); } catch (e) { fail('No connection. Please try again.'); }
    const j = await r.json().catch(() => fail('EZStreet is not connected to a database yet. See the README.')); if (!r.ok) fail(j.error); return j.out;
  };
  return {
    live, ready: Promise.resolve(), linked: false, uid: async () => s?.id || null, rpc: (n, a) => call('rpc/' + n, a), sendCode: email => call('code', { email }),
    async verify(email, code) { s = await call('verify', { email, code }); localStorage.setItem('hub-dev', JSON.stringify(s)); },
    async signOut() { s = null; localStorage.removeItem('hub-dev'); },
    upload: (bucket, blob, ext) => { const path = `${s.id}/${id()}.${ext}`; return call(`upload/${bucket}/${path}`, null, blob).then(() => path); },
    url: (b, p) => `/media/${b}/${p}`, remove: (bucket, paths) => call('remove', { bucket, paths }), myFiles: b => call('files', { bucket: b })
  };
})();
