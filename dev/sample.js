// Made-up posts for the practice server only. The live site starts empty.
export async function sample({ db, rpc, user }) {
  if ((await db.query('select 1 from hub.profiles limit 1')).rows.length) return;
  const u = {}; for (const [n, t] of [['Sample Dana', 'me'], ['Sample Marcus', 'me'], ['Sample Priya', 'me'], ['Sample Shop', 'biz'], ['Sample Rick', 'me']]) { const id = await user(n.replace(' ', '.').toLowerCase() + '@example.com'); await rpc(id, 'hub_create_profile', { p_name: n, p_type: t, p_birth: '1990-01-01', p_news: false, p_terms: 'sample' }); u[n.split(' ')[1]] = id; }
  await db.query("update hub.profiles set created_at=now()-interval '200 days'");
  const add = (w, k, p) => rpc(u[w], 'hub_create_post', { p_city: 'CA|Ontario|Barrie', p_kind: k, p: { n: 'Sample post for testing.', ...p } });
  await add('Dana', 'alert', { t: 'Cars gone through overnight', a: 'Holly', w: 'Last night', n: 'Sample alert, not real. Several unlocked cars were searched.', ty: 'Break-in' });
  await add('Priya', 'event', { t: 'Outdoor skate and hot chocolate', a: 'Downtown', w: 'Saturday, 4 p.m.', c: 0 });
  await add('Marcus', 'sport', { t: 'Pickup hockey, two skaters and a goalie', a: 'Holly', w: 'Tonight, 9 p.m.', need: 3, c: 15, lv: 'Intermediate', n: 'Full gear needed. Friendly pace.' });
  await add('Priya', 'help', { t: 'Flood and shovel the neighbourhood rink', a: 'Painswick', w: 'Tuesdays, 8 p.m.', need: 6, ht: 'Rink', fq: 'Weekly', n: 'Dress warm. Shovels are at the rink.' });
  await add('Dana', 'give', { t: 'Winter coat drive', a: 'Letitia Heights', w: 'Saturday, 9 to noon', org: 'Sample neighbours group', n: 'Clean coats in good shape.' });
  await add('Dana', 'free', { t: 'Bookshelf, five shelves', a: 'Downtown', w: 'Any evening', cd: 'Good', n: 'One small scratch. Two people to carry it.' }); await add('Rick', 'free', { t: 'Microwave, works', a: 'Allandale', w: 'Any time', cd: 'Good', n: 'Message me before you come.' });
  await add('Marcus', 'borrow', { t: 'Roof rake', a: 'Ardagh', w: 'Available today', c: 0, dep: 20 }); await add('Shop', 'deal', { t: 'Two-for-one soup', a: 'Downtown', w: 'Today, 2 to 5 p.m.', c: 9, dk: 'Deal' });
  await add('Dana', 'job', { t: 'Double driveway and front walk', a: 'Holly', w: 'Today, before 5 p.m.', cat: 'snow', bk: 'flex', b: 50 }); await add('Priya', 'job', { t: 'Old couch and mattress', a: 'East End', w: 'This week', cat: 'junk', bk: 'open' });
  for (const [t, c, inc, a] of [['Sample Snow Crew', 48, 'Driveway, walkway and salt', 'Holly'], ['Sample Shovelling', 35, 'Shovel only, no salt', 'Ardagh'], ['Sample Plowing', 60, 'Driveway and plow bank', 'Painswick']]) await add('Shop', 'svc', { t, a, w: 'Today', cat: 'snow', c, inc });
  await add('Shop', 'hire', { t: 'Weekend barista', a: 'Downtown', w: 'Start in January', org: 'Sample Shop', jt: 'Part-time', per: 'hour', lo: 18, hi: 20 }); await add('Shop', 'rent', { t: 'Bright one-bedroom with parking', a: 'Holly', w: 'February 1', c: 1650, rt: 'Basement unit', bd: 1, pt: 'Cats only' }); await add('Marcus', 'want', { t: 'Looking for a room', a: 'Letitia Heights', w: 'January', c: 900, rt: 'Room', bd: 1 });
}
