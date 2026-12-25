import test from 'node:test'; import assert from 'node:assert/strict'; import { openDb } from '../dev/db.js';
const B = 'CA|Ontario|Barrie';
const { db, rpc, user } = await openDb();
const mk = async (email, extra = {}) => { const id = await user(email); await rpc(id, 'hub_create_profile', { p_name: email.split('@')[0].slice(0, 20), p_type: 'me', p_birth: '1990-01-01', p_news: false, p_terms: 'v1', ...extra }); return id; };
const old = id => db.query("update hub.profiles set created_at=now()-interval '3 days' where id=$1", [id]);
const post = (u, k, p) => rpc(u, 'hub_create_post', { p_city: B, p_kind: k, p: { t: 'Some title', a: 'Holly', w: 'Today', n: 'Details here', ...p } });
const board = async (u, c = B) => (await rpc(u, 'hub_board', { p_city: c })).posts;
const fails = (p, re) => assert.rejects(p, e => re.test(e.message));
const ann = await mk('ann@x.com'), bob = await mk('bob@x.com'), cat = await mk('cat@x.com'), adm = await mk('adm@x.com');
await db.query("update hub.profiles set role='admin' where id=$1", [adm]); for (const u of [ann, bob, cat]) await old(u);

test('tables cannot be reached directly by visitors or members', async () => {
  for (const role of ['anon', 'authenticated']) for (const t of ['profiles', 'posts', 'messages', 'bans', 'reports'])
    await fails(db.transaction(async tx => { await tx.exec(`set local role ${role}`); await tx.query(`select * from hub.${t}`); }), /permission denied/);
  await fails(db.transaction(async tx => { await tx.exec('set local role authenticated'); await tx.query("select hub.ban($1,'x','y')", [ann]); }), /permission denied/);
});
test('guests can look but not act', async () => { await board(null); await fails(rpc(null, 'hub_create_post', { p_city: B, p_kind: 'free', p: {} }), /permission denied/); await fails(rpc(null, 'hub_admin'), /permission denied/); });
test('under 18 is refused, and a second try with a new date is refused', async () => {
  const id = await user('kid@x.com'), a = { p_name: 'Kid', p_type: 'me', p_news: false, p_terms: 'v1' }, d = new Date(); d.setFullYear(d.getFullYear() - 18); d.setDate(d.getDate() + 2);
  assert.deepEqual(await rpc(id, 'hub_create_profile', { ...a, p_birth: d.toISOString().slice(0, 10) }), { minor: true });
  assert.deepEqual(await rpc(id, 'hub_create_profile', { ...a, p_birth: '1980-01-01' }), { minor: true });
  await fails(post(id, 'event', { c: 0 }), /sign in/);
});
test('pay is mandatory on hiring posts', async () => {
  const h = { org: 'Shop', jt: 'Full-time', per: 'hour' };
  await fails(post(ann, 'hire', h), /Pay is missing/); await fails(post(ann, 'hire', { ...h, lo: 0 }), /between/); await fails(post(ann, 'hire', { ...h, lo: 20, hi: 10 }), /lower/);
  assert.ok((await post(ann, 'hire', { ...h, lo: 18, hi: 22 })).id);
});
test('bad input and closed cities are refused', async () => {
  await fails(post(ann, 'play', {}), /Unknown/); await fails(post(ann, 'event', { c: 'abc' }), /number/); await fails(post(ann, 'event', { c: 0, t: 'x'.repeat(61) }), /long/); await fails(post(ann, 'event', { c: 0, img: bob + '/a.jpg' }), /photo/);
  await fails(rpc(ann, 'hub_create_post', { p_city: 'CA|Ontario|Toronto', p_kind: 'event', p: {} }), /not open/);
});
test('free means free: warn, then ban, email aliases stay banned, and a moderator can undo it', async () => {
  const u = await mk('sel.ler@gmail.com');
  assert.ok((await post(u, 'free', { cd: 'Good', t: 'Couch, 50 pounds' })).id, 'weight is fine');
  for (const [i, n] of ['Make me an offer', '20 bucks obo'].entries()) { const r = await post(u, 'free', { cd: 'Good', n }); assert.equal(i ? r.banned : r.warned, true); }
  await fails(post(u, 'event', { c: 0 }), /banned/); assert.equal((await board(ann)).some(p => p.t.startsWith('Couch')), false);
  const again = await user('seller+new@googlemail.com'); await fails(rpc(again, 'hub_create_profile', { p_name: 'New me', p_type: 'me', p_birth: '1990-01-01', p_news: false, p_terms: 'v1' }), /banned/);
  await rpc(u, 'hub_appeal_ban', { p_body: 'It was an honest mistake' });
  const a = await rpc(adm, 'hub_admin'); assert.equal(a.cases.length, 2); assert.match(JSON.stringify(a.cases[0].ev), /20 bucks/); assert.match(a.bans[0].ap, /honest/);
  await rpc(adm, 'hub_admin_do', { p_act: 'case_undo', p_id: a.cases[0].id, p_arg: '' });
  assert.equal((await board(ann)).some(p => p.t.startsWith('Couch')), true); assert.ok((await post(u, 'event', { c: 0 })).id);
});
test('asking for money in a free chat counts as a strike for the giver only', async () => {
  const g = await mk('giver@x.com'), { id } = await post(g, 'free', { cd: 'Good', t: 'Lamp' }), { thread } = await rpc(bob, 'hub_join', { p_id: id });
  assert.equal((await rpc(bob, 'hub_send', { p_thread: thread, p_body: 'can I give you $10' })).blocked, true);
  assert.equal((await rpc(g, 'hub_send', { p_thread: thread, p_body: 'just e-transfer me' })).warned, true);
  assert.equal((await rpc(bob, 'hub_chat', { p_thread: thread })).ms.length, 0);
});
test('two money reports hide a free post, and only its owner still sees it', async () => {
  const { id } = await post(ann, 'free', { cd: 'Good', t: 'Microwave' });
  await fails(rpc(bob, 'hub_report', { p_id: id, p_reason: 'Asked for money', p_note: '' }), /asked for/);
  await rpc(bob, 'hub_report', { p_id: id, p_reason: 'Asked for money', p_note: 'wanted 20' }); await fails(rpc(bob, 'hub_report', { p_id: id, p_reason: 'Spam', p_note: '' }), /already/); await fails(rpc(ann, 'hub_report', { p_id: id, p_reason: 'Spam', p_note: '' }), /own/);
  assert.equal((await rpc(cat, 'hub_report', { p_id: id, p_reason: 'Asked for money', p_note: 'wanted cash' })).lvl, 'hid');
  assert.equal((await board(bob)).some(p => p.id === id), false); assert.equal((await board(ann)).find(p => p.id === id).lvl, 'hid');
  await fails(rpc(bob, 'hub_join', { p_id: id }), /no longer/); await fails(rpc(ann, 'hub_delete_post', { p_id: id }), /under review/);
  await rpc(ann, 'hub_appeal', { p_id: id, p_body: 'I never asked for money', p_proof: '' });
  await rpc(adm, 'hub_admin_do', { p_act: 'clear', p_id: id, p_arg: '' }); assert.equal((await board(bob)).find(p => p.id === id).cleared, true);
});
test('brand new accounts cannot gang up to hide a post', async () => {
  const { id } = await post(ann, 'event', { c: 0, t: 'Target' }); let r;
  for (let i = 0; i < 6; i++) { const u = await mk(`new${i}@x.com`); r = await rpc(u, 'hub_report', { p_id: id, p_reason: 'Spam', p_note: '' }); }
  assert.equal(r.lvl, 'red'); await db.query("update hub.profiles set created_at=now()-interval '3 days' where name like 'new%'"); assert.equal((await board(bob)).some(p => p.id === id), false);
});
test('games fill up, open one group chat, and outsiders cannot read it', async () => {
  const { id } = await post(ann, 'sport', { need: 2, c: 5, lv: 'All levels' }), { thread } = await rpc(bob, 'hub_join', { p_id: id }); await rpc(cat, 'hub_join', { p_id: id });
  const d = await mk('dan@x.com'); await fails(rpc(d, 'hub_join', { p_id: id }), /taken/); await fails(rpc(d, 'hub_chat', { p_thread: thread }), /closed/); await fails(rpc(d, 'hub_send', { p_thread: thread, p_body: 'hi' }), /closed/);
  await rpc(bob, 'hub_send', { p_thread: thread, p_body: 'See you there' }); assert.equal((await rpc(cat, 'hub_chat', { p_thread: thread })).ms[0].x, 'See you there'); assert.equal((await rpc(ann, 'hub_me')).unread >= 1, true);
  await rpc(bob, 'hub_join', { p_id: id }); await rpc(d, 'hub_join', { p_id: id });
});
test('jobs: offers are private, only the owner hires, and only a finished job can be rated once', async () => {
  const { id } = await post(ann, 'job', { cat: 'handy', bk: 'flex', b: 60, n: '' }); await rpc(bob, 'hub_offer', { p_id: id, p_price: 50, p_when: 'Today' }); await rpc(cat, 'hub_offer', { p_id: id, p_price: 70, p_when: 'Today' });
  const seen = (await board(cat)).find(p => p.id === id); assert.equal(seen.offers, undefined); assert.equal(seen.low, 50);
  const o = (await board(ann)).find(p => p.id === id).offers[0]; await fails(rpc(cat, 'hub_hire', { p_offer: o.id }), /not yours/); await rpc(ann, 'hub_hire', { p_offer: o.id });
  await fails(rpc(ann, 'hub_rate', { p_id: id, p_stars: 5 }), /once/); await rpc(ann, 'hub_finish', { p_id: id }); await rpc(ann, 'hub_rate', { p_id: id, p_stars: 5 }); await rpc(ann, 'hub_rate', { p_id: id, p_stars: 1 });
  assert.equal((await db.query('select stars from hub.reviews where post=$1', [id])).rows[0].stars, 5); await fails(rpc(cat, 'hub_rate', { p_id: id, p_stars: 1 }), /once/);
});
test('blocking hides each person from the other', async () => {
  const x = await mk('xx@x.com'), y = await mk('yy@x.com'), { id } = await post(x, 'borrow', { c: 0, dep: 0 }), { thread } = await rpc(y, 'hub_join', { p_id: id });
  await rpc(x, 'hub_leave', { p_thread: thread, p_block: true }); assert.equal((await board(y)).some(p => p.id === id), false); await fails(rpc(y, 'hub_join', { p_id: id }), /no longer/); await fails(rpc(y, 'hub_send', { p_thread: thread, p_body: 'hey' }), /closed/);
});
test('people cannot change or remove posts that are not theirs', async () => {
  const { id } = await post(ann, 'svc', { cat: 'clean', c: 90, inc: 'Supplies', n: '' }); await fails(rpc(bob, 'hub_delete_post', { p_id: id }), /not yours/); await fails(rpc(bob, 'hub_set_price', { p_id: id, p_price: 1 }), /not yours/); await rpc(ann, 'hub_set_price', { p_id: id, p_price: 80 }); assert.equal((await board(bob)).find(p => p.id === id).was, 90);
});
test('admin is for admins, and sections, videos and cities can be switched', async () => {
  await fails(rpc(ann, 'hub_admin'), /Moderators/); await fails(rpc(ann, 'hub_admin_do', { p_act: 'videos', p_id: '', p_arg: 'true' }), /Moderators/);
  await rpc(adm, 'hub_admin_do', { p_act: 'section', p_id: 'event', p_arg: 'false' }); await fails(post(ann, 'event', { c: 0 }), /section/); assert.equal((await board(ann)).some(p => p.k === 'event'), false); await rpc(adm, 'hub_admin_do', { p_act: 'section', p_id: 'event', p_arg: 'true' });
  await fails(post(ann, 'event', { c: 0, vid: `${ann}/${crypto.randomUUID()}.mp4` }), /Videos/);
  const { id } = await rpc(ann, 'hub_ask_city', { p_country: 'CA', p_region: 'Ontario', p_name: 'Orillia', p_snow: true }); assert.equal((await rpc(null, 'hub_cities')).find(c => c.id === id).waiting, 1); await rpc(adm, 'hub_admin_do', { p_act: 'city', p_id: id, p_arg: 'true' }); assert.equal((await rpc(ann, 'hub_board', { p_city: id })).open, true);
});
test('emails never leak to other people', async () => { const out = JSON.stringify([await rpc(bob, 'hub_board', { p_city: B }), await rpc(bob, 'hub_chats')]).replace('bob@x.com', ''); assert.doesNotMatch(out, /@x\.com|@gmail/); });
test('deleting an account removes its posts and messages, but a ban remains', async () => {
  const z = await mk('zed@x.com'); const { id } = await post(z, 'event', { c: 0 }); assert.equal((await rpc(z, 'hub_my_data')).posts.length, 1); await rpc(z, 'hub_delete_account'); assert.equal((await db.query('select 1 from hub.posts where id=$1', [id])).rows.length, 0);
  const q = await mk('bad@x.com'), r = await post(q, 'hire', { org: 'Fake', jt: 'Part-time', per: 'hour', lo: 50 }); await rpc(adm, 'hub_admin_do', { p_act: 'remove_ban', p_id: r.id, p_arg: '' }); await rpc(q, 'hub_delete_account');
  const again = await user('bad@x.com'); await fails(rpc(again, 'hub_create_profile', { p_name: 'Back', p_type: 'me', p_birth: '1990-01-01', p_news: false, p_terms: 'v1' }), /banned/);
});
test('old posts are tidied away', async () => { await db.exec("update hub.posts set expires_at=now()-interval '91 days' where title='Lamp'; select hub.tidy()"); assert.equal((await db.query("select 1 from hub.posts where title='Lamp'")).rows.length, 0); });
test('photos of deleted posts are queued for an admin to clear, and only an admin can', async () => {
  const img = `${ann}/${crypto.randomUUID()}.jpg`, { id } = await post(ann, 'event', { c: 0, img }); await rpc(ann, 'hub_delete_post', { p_id: id }); await fails(rpc(ann, 'hub_trash'), /Moderators/);
  assert.ok((await rpc(adm, 'hub_trash')).some(x => x[1] === img)); await rpc(adm, 'hub_trash_done', { p_paths: [img] }); assert.ok(!(await rpc(adm, 'hub_trash')).some(x => x[1] === img)); assert.equal(await rpc(ann, 'hub_is_admin'), false);
});

const pal = async (a, b) => { await rpc(a, 'hub_friend_ask', { p_id: b }); await rpc(b, 'hub_friend_answer', { p_id: a, p_yes: true }); };
test('only accepted friends can message each other, and a decline is not revealed', async () => {
  const [a, b, c] = await Promise.all(['fa', 'fb', 'fc'].map(n => mk(n + '@x.com')));
  await rpc(a, 'hub_friend_ask', { p_id: b }); await fails(rpc(a, 'hub_dm', { p_id: b }), /only message friends/); await fails(rpc(a, 'hub_friend_answer', { p_id: b, p_yes: true }), /gone/);
  assert.equal((await rpc(b, 'hub_me')).me.reqs, 1); await rpc(b, 'hub_friend_answer', { p_id: a, p_yes: false });
  assert.equal((await rpc(a, 'hub_friend_ask', { p_id: b })).rel, 'asked'); assert.equal((await rpc(b, 'hub_me')).me.reqs, 0, 'a declined person cannot ask again');
  assert.equal((await rpc(b, 'hub_friend_ask', { p_id: a })).rel, 'asked'); assert.equal((await rpc(a, 'hub_friend_ask', { p_id: b })).rel, 'friend', 'asking back accepts');
  const { thread } = await rpc(a, 'hub_dm', { p_id: b }); await rpc(a, 'hub_send', { p_thread: thread, p_body: 'hello' });
  const x = await rpc(b, 'hub_chat', { p_thread: thread }); assert.equal(x.dm, true); assert.equal(x.ms[0].x, 'hello'); await fails(rpc(c, 'hub_chat', { p_thread: thread }), /closed/); await fails(rpc(c, 'hub_send', { p_thread: thread, p_body: 'hi' }), /closed/);
  assert.equal((await rpc(b, 'hub_chats'))[0].w, 'fa');
});
test('sharing sends a post to friends only, and free stays free', async () => {
  const [a, b, c] = await Promise.all(['ga', 'gb', 'gc'].map(n => mk(n + '@x.com'))); await pal(a, b); const { id } = await post(a, 'event', { c: 0 }), f = await post(c, 'free', { cd: 'Good' });
  await fails(rpc(a, 'hub_share', { p_id: id, p_to: [b, c], p_note: '' }), /only message friends/); assert.equal((await rpc(b, 'hub_chats')).length, 0, 'nothing is half sent');
  await rpc(a, 'hub_share', { p_id: id, p_to: [b], p_note: 'come' }); const t = (await rpc(b, 'hub_chats'))[0]; assert.equal(t.un, 1); assert.equal((await rpc(b, 'hub_chat', { p_thread: t.id })).ms[0].sh.id, id);
  assert.equal((await rpc(a, 'hub_share', { p_id: f.id, p_to: [b], p_note: 'only $20' })).blocked, true);
  await rpc(a, 'hub_delete_post', { p_id: id }); assert.equal((await rpc(b, 'hub_chat', { p_thread: t.id })).ms[0].sh, null);
});
test('saves are private, and links open only what a person may see', async () => {
  const [a, b] = await Promise.all(['ha', 'hb'].map(n => mk(n + '@x.com'))), { id } = await post(a, 'event', { c: 0 });
  assert.equal((await rpc(null, 'hub_post', { p_id: id })).id, id); await fails(rpc(null, 'hub_save', { p_id: id }), /permission denied/); await rpc(b, 'hub_save', { p_id: id });
  assert.equal((await rpc(b, 'hub_saved')).length, 1); assert.equal((await rpc(a, 'hub_saved')).length, 0); assert.equal((await board(b)).find(p => p.id === id).saved, true);
  await rpc(b, 'hub_friend_remove', { p_id: a, p_block: true }); assert.equal(await rpc(b, 'hub_post', { p_id: id }), null); assert.equal((await rpc(b, 'hub_saved')).length, 0);
  await fails(rpc(a, 'hub_friend_ask', { p_id: b }), /not available/); assert.equal(await rpc(a, 'hub_person', { p_id: b, p_code: null }), null); await rpc(b, 'hub_unblock', { p_id: a }); assert.equal((await rpc(b, 'hub_saved')).length, 1);
});
test('removing a friend deletes the chat, and reports about a person reach moderators with the messages', async () => {
  const [a, b] = await Promise.all(['ia', 'ib'].map(n => mk(n + '@x.com'))); await pal(a, b); const { thread } = await rpc(a, 'hub_dm', { p_id: b }); await rpc(a, 'hub_send', { p_thread: thread, p_body: 'something awful' });
  await rpc(b, 'hub_report_person', { p_id: a, p_reason: 'Harassment or threats', p_note: 'see chat' }); await fails(rpc(b, 'hub_report_person', { p_id: a, p_reason: 'Spam', p_note: 'again' }), /already/);
  await rpc(b, 'hub_leave', { p_thread: thread, p_block: false }); await fails(rpc(a, 'hub_chat', { p_thread: thread }), /closed/); assert.equal((await rpc(a, 'hub_person', { p_id: b, p_code: null })).rel, 'none');
  const r = (await rpc(adm, 'hub_admin')).persons.find(r => r.n === 'ia'); assert.match(JSON.stringify(r.ev), /something awful/); await fails(rpc(b, 'hub_admin'), /Moderators/); await fails(rpc(b, 'hub_admin_do', { p_act: 'p_ban', p_id: r.id, p_arg: '' }), /Moderators/);
  await rpc(adm, 'hub_admin_do', { p_act: 'p_ban', p_id: r.id, p_arg: '' }); assert.equal((await rpc(a, 'hub_me')).me.banned, true); assert.ok(!(await rpc(adm, 'hub_admin')).persons.length);
});
test('an invite code finds one person and can be replaced', async () => {
  const [a, b] = await Promise.all(['ja', 'jb'].map(n => mk(n + '@x.com'))), { code } = await rpc(a, 'hub_friends'); assert.equal((await rpc(b, 'hub_person', { p_id: null, p_code: code })).n, 'ja');
  await rpc(a, 'hub_new_code'); assert.equal(await rpc(b, 'hub_person', { p_id: null, p_code: code }), null); await fails(rpc(null, 'hub_person', { p_id: null, p_code: code }), /permission denied/);
});
