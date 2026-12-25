-- EZStreet database. Safe to run once on a new Supabase project (SQL Editor > paste > Run).
-- Tables live in the private "hub" schema, which the web API cannot reach.
-- The app can only call the functions in "public" below, and each one checks who is asking.

create schema if not exists hub;
revoke all on schema hub from public;

create table hub.cities (
  id text primary key, country text not null, region text not null, name text not null,
  snow boolean not null default false, open boolean not null default false, created_at timestamptz not null default now()
);
create table hub.settings (key text primary key, value jsonb not null);
create table hub.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null check (char_length(name) between 2 and 30),
  type text not null default 'me' check (type in ('me','biz')),
  bio text not null default '' check (char_length(bio) <= 160),
  show_city boolean not null default true, news boolean not null default false,
  adult_confirmed_at timestamptz not null, terms_version text not null,
  strikes int not null default 0, notice text not null default '',
  role text not null default 'user' check (role in ('user','admin')),
  status text not null default 'active' check (status in ('active','banned')),
  created_at timestamptz not null default now()
);
-- Someone who entered an age under 18 cannot try again with a new date. No birth date is ever stored.
create table hub.minors (user_id uuid primary key references auth.users(id) on delete cascade, created_at timestamptz not null default now());
create table hub.waitlist (city text references hub.cities(id) on delete cascade, user_id uuid references hub.profiles(id) on delete cascade, created_at timestamptz not null default now(), primary key (city,user_id));

create table hub.posts (
  id uuid primary key default gen_random_uuid(),
  city text not null references hub.cities(id), kind text not null,
  author uuid not null references hub.profiles(id) on delete cascade,
  title text not null, area text not null, when_text text not null default '', details text not null default '',
  data jsonb not null default '{}', image text, video text,
  status text not null default 'active' check (status in ('active','removed','banned')),
  cleared_at timestamptz, warned_at timestamptz,
  hired uuid, done_at timestamptz,
  created_at timestamptz not null default now(), expires_at timestamptz not null
);
create index on hub.posts (city, status, created_at desc);
create index on hub.posts (author);
create table hub.joins (post uuid references hub.posts(id) on delete cascade, user_id uuid references hub.profiles(id) on delete cascade, created_at timestamptz not null default now(), primary key (post,user_id));
create table hub.offers (id uuid primary key default gen_random_uuid(), post uuid not null references hub.posts(id) on delete cascade, user_id uuid not null references hub.profiles(id) on delete cascade, price numeric not null, when_text text not null, created_at timestamptz not null default now(), unique (post,user_id));
create table hub.reviews (post uuid references hub.posts(id) on delete cascade, reviewer uuid references hub.profiles(id) on delete cascade, subject uuid not null references hub.profiles(id) on delete cascade, stars int not null check (stars between 1 and 5), created_at timestamptz not null default now(), primary key (post,reviewer));
create index on hub.reviews (subject);
create table hub.reports (id uuid primary key default gen_random_uuid(), post uuid not null references hub.posts(id) on delete cascade, reporter uuid not null references hub.profiles(id) on delete cascade, reason text not null, note text not null default '', created_at timestamptz not null default now(), unique (post,reporter));
create table hub.appeals (id uuid primary key default gen_random_uuid(), post uuid not null references hub.posts(id) on delete cascade, body text not null, proof text not null default '', created_at timestamptz not null default now(), closed_at timestamptz);

create table hub.threads (id uuid primary key default gen_random_uuid(), post uuid not null references hub.posts(id) on delete cascade, is_group boolean not null default false, guest uuid references hub.profiles(id) on delete cascade, created_at timestamptz not null default now(), unique (post,guest));
create unique index on hub.threads (post) where is_group;
create table hub.members (thread uuid references hub.threads(id) on delete cascade, user_id uuid references hub.profiles(id) on delete cascade, last_read timestamptz not null default now(), primary key (thread,user_id));
create index on hub.members (user_id);
create table hub.messages (id bigint generated always as identity primary key, thread uuid not null references hub.threads(id) on delete cascade, author uuid references hub.profiles(id) on delete cascade, body text not null, created_at timestamptz not null default clock_timestamp());
create index on hub.messages (thread, id);
create table hub.blocks (blocker uuid references hub.profiles(id) on delete cascade, blocked uuid references hub.profiles(id) on delete cascade, primary key (blocker,blocked));

-- Evidence of someone trying to charge for something listed as free.
create table hub.attempts (id uuid primary key default gen_random_uuid(), user_id uuid not null references hub.profiles(id) on delete cascade, evidence jsonb not null, strike int not null, action text not null, resolution text, created_at timestamptz not null default now());
-- Emails are kept only as a scrambled code. No link to the account, so a ban outlives a deleted account.
create table hub.bans (id uuid primary key default gen_random_uuid(), email_hash text not null, user_id uuid, name text not null, reason text not null, attempt uuid, appeal text, created_at timestamptz not null default now(), lifted_at timestamptz);
create index on hub.bans (email_hash);
create table hub.trash (bucket text not null, path text primary key, at timestamptz not null default now());
create table hub.log (id bigint generated always as identity primary key, actor text not null, body text not null, created_at timestamptz not null default now());

do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname='hub' loop
    execute format('alter table hub.%I enable row level security', t);
    execute format('revoke all on hub.%I from anon, authenticated', t);
  end loop;
end $$;

insert into hub.settings values
 ('sections','{"alert":true,"event":true,"sport":true,"help":true,"free":true,"borrow":true,"give":true,"deal":true,"job":true,"svc":true,"hire":true,"rent":true}'),
 ('videos','false');
insert into hub.cities (id,country,region,name,snow,open) select c||'|'||g||'|'||n,c,g,n,s,o from (values
 ('CA','Ontario','Barrie',true,true),('CA','Ontario','Toronto',true,false),('CA','Ontario','Ottawa',true,false),('CA','Alberta','Calgary',true,false),('CA','British Columbia','Vancouver',false,false),('CA','Quebec','Montreal',true,false),('CA','Nova Scotia','Halifax',true,false),
 ('US','New York','New York City',true,false),('US','Illinois','Chicago',true,false),('US','Colorado','Denver',true,false),('US','Texas','Austin',false,false),('US','Florida','Miami',false,false),
 ('GB','England','London',false,false),('GB','England','Manchester',false,false),('GB','Scotland','Edinburgh',false,false),('IE','Leinster','Dublin',false,false),('IE','Munster','Cork',false,false),
 ('AU','New South Wales','Sydney',false,false),('AU','Victoria','Melbourne',false,false),('NZ','Auckland','Auckland',false,false),('IN','Karnataka','Bengaluru',false,false),('IN','Maharashtra','Mumbai',false,false)) v(c,g,n,s,o);

-- ---------- private helpers ----------
create function hub.fail(msg text) returns void language plpgsql as $$ begin raise exception '%', msg using errcode='P0001'; end $$;

create function hub.me() returns hub.profiles language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare p hub.profiles; begin
  select * into p from hub.profiles where id = auth.uid();
  if p.id is null then perform hub.fail('Please sign in first'); end if;
  if p.status <> 'active' then perform hub.fail('This account is banned'); end if;
  return p;
end $$;
create function hub.admin() returns hub.profiles language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare p hub.profiles := hub.me(); begin if p.role <> 'admin' then perform hub.fail('Moderators only'); end if; return p; end $$;

create function hub.email_hash(e text) returns text language plpgsql immutable as $$
declare u text := split_part(split_part(lower(trim(e)),'@',1),'+',1); d text := split_part(lower(trim(e)),'@',2);
begin if d in ('gmail.com','googlemail.com') then u := replace(u,'.',''); d := 'gmail.com'; end if;
  return encode(sha256(convert_to('local-hub:'||u||'@'||d,'UTF8')),'hex'); end $$;

-- Anything that reads like a price, a sale or a trade.
create function hub.money(t text) returns text language sql immutable as $$
  select (regexp_match(t, '([$€£¥₹]\s*\d*|\m\d+([.,]\d+)?\s*(dollars?|bucks?|cents?|cad|usd|eur|euros?|gbp|quid|rupees?|inr|aud|nzd|yen)\M|\m(one|two|five|ten|fifteen|twenty|thirty|forty|fifty|hundred)\s+(dollars?|bucks?|euros?|quid)\M|\m(obo|o\.b\.o|best offer|make (me )?an offer|for sale|selling|sell for|asking \d+|price[ds]?|cash|e-?transfer|interac|paypal|venmo|zelle|deposit|trade for|swap for)\M)', 'i'))[1] $$;

create function hub.txt(p jsonb, k text, lo int, hi int, label text) returns text language plpgsql immutable as $$
declare v text := trim(coalesce(p->>k,'')); begin
  if char_length(v) < lo then perform hub.fail(case when lo<=1 then label||' is missing' else label||' is too short' end); end if;
  if char_length(v) > hi then perform hub.fail(label||' is too long'); end if; return v; end $$;
create function hub.num(p jsonb, k text, lo numeric, hi numeric, label text) returns numeric language plpgsql immutable as $$
declare v numeric; begin
  begin v := round((p->>k)::numeric,2); exception when others then perform hub.fail(label||' must be a number'); end;
  if v is null then perform hub.fail(label||' is missing'); end if;
  if v < lo or v > hi then perform hub.fail(label||' must be between '||lo||' and '||hi); end if; return v; end $$;
create function hub.pick(p jsonb, k text, opts text[], label text) returns text language plpgsql immutable as $$
begin if not coalesce(p->>k,'') = any(opts) then perform hub.fail('Choose '||label); end if; return p->>k; end $$;

create function hub.ban(u uuid, why text, who text, att uuid default null) returns void language plpgsql security definer set search_path=hub,pg_temp as $$
declare e text; nm text; begin
  select name into nm from hub.profiles where id=u;
  select email into e from auth.users where id=u;
  update hub.profiles set status='banned' where id=u and role<>'admin';
  if not found then return; end if;
  update hub.posts set status='banned' where author=u and status='active';
  insert into hub.bans(email_hash,user_id,name,reason,attempt) values (hub.email_hash(e),u,nm,why,att);
  insert into hub.log(actor,body) values (who,'Banned '||nm||': '||why);
end $$;

-- First try: warning. Second try: ban. Evidence is always saved.
create function hub.strike(u uuid, ev jsonb, hit text) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare p hub.profiles; a uuid; begin
  update hub.profiles set strikes=strikes+1 where id=u returning * into p;
  insert into hub.attempts(user_id,evidence,strike,action) values (u,ev,p.strikes,case when p.strikes>1 then 'Banned automatically' else 'Warned automatically' end) returning id into a;
  if p.strikes>1 and p.role<>'admin' then
    perform hub.ban(u,'Asked for money in Free stuff after a warning','Automatic',a);
    return jsonb_build_object('banned',true);
  end if;
  update hub.profiles set notice='You tried to put a price, sale or trade in Free stuff ("'||hit||'"). It was not posted. If it happens again, your account and email will be banned.' where id=u;
  insert into hub.log(actor,body) values ('Automatic','Warned '||p.name||' for a price in Free stuff');
  return jsonb_build_object('warned',true,'found',hit);
end $$;

-- gold, green, new, red, hid or gone. Reports from accounts under a day old count for half.
create function hub.level(p hub.posts) returns text language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare good int; n int; pen numeric; cash int; s numeric; begin
  if p.status<>'active' then return 'gone'; end if;
  if p.kind='alert' then select count(*) into good from hub.joins where post=p.id;
  else select (select count(*) from hub.reviews where subject=p.author and stars>=4) + least(4, floor(extract(epoch from now()-a.created_at)/2592000))::int into good from hub.profiles a where a.id=p.author; end if;
  select count(*), coalesce(sum(case when f.created_at < now()-interval '1 day' then 12 else 6 end),0), count(*) filter (where r.reason='Asked for money')
    into n,pen,cash from hub.reports r join hub.profiles f on f.id=r.reporter and f.status='active' where r.post=p.id and (p.cleared_at is null or r.created_at>p.cleared_at);
  if p.kind='free' and cash>=2 then return 'hid'; end if;
  s := 50 + least(45,good*2) + (case when p.cleared_at is not null then 10 else 0 end) - pen;
  return case when n>=5 and s<=10 then 'hid' when s>=85 then 'gold' when s>=58 then 'green' when s<40 then 'red' else 'new' end;
end $$;

create function hub.post_json(p hub.posts, u uuid) returns jsonb language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare a hub.profiles; mine boolean := coalesce(p.author=u,false); j jsonb; begin
  select * into a from hub.profiles where id=p.author;
  j := p.data || jsonb_build_object('id',p.id,'k',p.kind,'t',p.title,'a',p.area,'w',p.when_text,'n',p.details,'img',p.image,'vid',p.video,'by',a.name,'by_id',a.id,'biz',a.type='biz','mine',mine,'at',p.created_at,
    'lvl',hub.level(p),'cleared',p.cleared_at is not null,
    'go',(select count(*) from hub.joins where post=p.id),'joined',exists(select 1 from hub.joins where post=p.id and user_id=u),
    'rp',(select count(*) from hub.reports r where r.post=p.id and (p.cleared_at is null or r.created_at>p.cleared_at)),'reported',exists(select 1 from hub.reports where post=p.id and reporter=u),
    'thread',(select t.id from hub.threads t join hub.members m on m.thread=t.id and m.user_id=u where t.post=p.id and (t.is_group or not mine) limit 1));
  if p.kind='svc' then j := j || jsonb_build_object('jobs',(select count(*) from hub.reviews where subject=p.author),'r',(select round(avg(stars),1) from hub.reviews where subject=p.author),'rated',exists(select 1 from hub.reviews where post=p.id and reviewer=u),
    'can_rate',u is not null and not mine and exists(select 1 from hub.threads t join hub.messages m on m.thread=t.id and m.author=p.author where t.post=p.id and t.guest=u)); end if;
  if p.kind='job' then j := j || jsonb_build_object('offers_n',(select count(*) from hub.offers where post=p.id),'low',(select min(price) from hub.offers where post=p.id),'hired',p.hired is not null,'done',p.done_at is not null,
      'my_offer',(select price from hub.offers where post=p.id and user_id=u));
    if mine then j := j || jsonb_build_object('offers',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'n',f.name,'p',o.price,'w',o.when_text,'r',(select round(avg(stars),1) from hub.reviews where subject=f.id),'pick',o.id=p.hired) order by o.price) from hub.offers o join hub.profiles f on f.id=o.user_id where o.post=p.id),'[]'),
      'rated',(select stars from hub.reviews where post=p.id and reviewer=u),'hired_thread',(select t.id from hub.threads t join hub.offers o on o.id=p.hired and o.user_id=t.guest where t.post=p.id)); end if; end if;
  if mine then j := j || jsonb_build_object('appeal',exists(select 1 from hub.appeals where post=p.id and closed_at is null)); end if;
  return j;
end $$;

create function hub.my_profile(u uuid) returns jsonb language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare p hub.profiles; b hub.bans; begin
  if u is null then return null; end if;
  select * into p from hub.profiles where id=u;
  if p.id is null then return jsonb_build_object('new',true,'minor',exists(select 1 from hub.minors where user_id=u)); end if;
  if p.status='banned' then select * into b from hub.bans where user_id=u and lifted_at is null order by created_at desc limit 1;
    return jsonb_build_object('banned',true,'reason',b.reason,'appealed',b.appeal is not null); end if;
  return jsonb_build_object('id',p.id,'n',p.name,'ty',p.type,'bio',p.bio,'area',p.show_city,'news',p.news,'notice',p.notice,'admin',p.role='admin','since',p.created_at,'em',(select email from auth.users where id=u));
end $$;

create function hub.unread(u uuid) returns int language sql stable security definer set search_path=hub,pg_temp as $$
  select count(*)::int from hub.members m join hub.messages x on x.thread=m.thread and x.created_at>m.last_read and x.author is distinct from u where m.user_id=u $$;

-- Finds or opens the chat for a post. Groups for games and volunteer projects, one to one for the rest.
create function hub.open_thread(p hub.posts, g uuid) returns uuid language plpgsql security definer set search_path=hub,pg_temp as $$
declare t uuid; grp boolean := p.kind in ('sport','help'); begin
  if grp then insert into hub.threads(post,is_group) values (p.id,true) on conflict do nothing; select id into t from hub.threads where post=p.id and is_group;
  else insert into hub.threads(post,guest) values (p.id,g) on conflict do nothing; select id into t from hub.threads where post=p.id and guest=g; end if;
  insert into hub.members(thread,user_id) values (t,p.author),(t,g) on conflict do nothing;
  return t;
end $$;

-- ---------- what the app can call ----------
create function public.hub_me() returns jsonb language sql stable security definer set search_path=hub,pg_temp as $$ select jsonb_build_object('me',hub.my_profile(auth.uid()),'unread',hub.unread(auth.uid())) $$;

create function public.hub_cities() returns jsonb language sql stable security definer set search_path=hub,pg_temp as $$
  select jsonb_agg(jsonb_build_object('id',c.id,'c',c.country,'g',c.region,'n',c.name,'snow',c.snow,'open',c.open,'waiting',(select count(*) from hub.waitlist w where w.city=c.id),'on_list',exists(select 1 from hub.waitlist w where w.city=c.id and w.user_id=auth.uid())) order by c.open desc,c.country,c.name) from hub.cities c $$;

create function public.hub_board(p_city text) returns jsonb language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare u uuid := auth.uid(); sec jsonb; c hub.cities; begin
  select * into c from hub.cities where id=p_city;
  if c.id is null then perform hub.fail('That city is not here yet'); end if;
  if not exists(select 1 from hub.profiles where id=u and status='active') then u := null; end if;
  select value into sec from hub.settings where key='sections';
  return jsonb_build_object('me',hub.my_profile(auth.uid()),'unread',hub.unread(u),'sections',sec,'videos',(select value from hub.settings where key='videos'),'open',c.open,
    'posts',coalesce((select jsonb_agg(j order by j->>'at' desc) from (select hub.post_json(p,u) j from (select * from hub.posts q where q.city=p_city and q.status='active' and (q.expires_at>now() or q.author=u)
        and coalesce((sec->>(case q.kind when 'want' then 'rent' else q.kind end))::boolean,false)
        and not exists(select 1 from hub.blocks b where (b.blocker=u and b.blocked=q.author) or (b.blocker=q.author and b.blocked=u))
        order by q.created_at desc limit 400) p) z where j->>'lvl' not in ('hid','gone') or (j->>'mine')::boolean),'[]'));
end $$;

create function public.hub_create_profile(p_name text, p_type text, p_birth date, p_news boolean, p_terms text) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare u uuid := auth.uid(); e text; begin
  if u is null then perform hub.fail('Please sign in first'); end if;
  if exists(select 1 from hub.profiles where id=u) then return hub.my_profile(u); end if;
  if exists(select 1 from hub.minors where user_id=u) then return jsonb_build_object('minor',true); end if;
  select email into e from auth.users where id=u;
  if e is null then perform hub.fail('An email address is needed'); end if;
  if exists(select 1 from hub.bans where email_hash=hub.email_hash(e) and lifted_at is null) then perform hub.fail('That email is banned and cannot be used'); end if;
  if coalesce(p_terms,'')='' then perform hub.fail('Please agree to the terms'); end if;
  if p_birth is null or p_birth < date '1900-01-01' or p_birth > current_date then perform hub.fail('Check your birth date'); end if;
  if p_birth > current_date - interval '18 years' then insert into hub.minors(user_id) values (u); return jsonb_build_object('minor',true); end if;
  insert into hub.profiles(id,name,type,news,adult_confirmed_at,terms_version) values (u,hub.txt(jsonb_build_object('n',p_name),'n',2,30,'Display name'),case when p_type='biz' then 'biz' else 'me' end,coalesce(p_news,false),now(),p_terms);
  return hub.my_profile(u);
end $$;

create function public.hub_save_profile(p jsonb) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); begin
  update hub.profiles set name=case when p?'n' then hub.txt(p,'n',2,30,'Display name') else name end, bio=case when p?'bio' then hub.txt(p,'bio',0,160,'About you') else bio end,
    show_city=coalesce((p->>'area')::boolean,show_city), news=coalesce((p->>'news')::boolean,news), notice=case when p?'ack' then '' else notice end where id=m.id;
  return hub.my_profile(m.id);
end $$;
create function public.hub_my_data() returns jsonb language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare u uuid := auth.uid(); begin if u is null then perform hub.fail('Please sign in first'); end if;
  return jsonb_build_object('profile',hub.my_profile(u),'posts',(select jsonb_agg(to_jsonb(p)) from hub.posts p where author=u),'joined',(select jsonb_agg(jsonb_build_object('title',p.title,'at',j.created_at)) from hub.joins j join hub.posts p on p.id=j.post where j.user_id=u),
   'offers',(select jsonb_agg(to_jsonb(o)) from hub.offers o where user_id=u),'messages_sent',(select jsonb_agg(jsonb_build_object('text',body,'at',created_at)) from hub.messages where author=u),'reports_made',(select jsonb_agg(jsonb_build_object('reason',reason,'note',note,'at',created_at)) from hub.reports where reporter=u),
   'reviews_received',(select jsonb_agg(jsonb_build_object('stars',stars,'at',created_at)) from hub.reviews where subject=u));
end $$;
create function public.hub_delete_account() returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
begin if auth.uid() is null then perform hub.fail('Please sign in first'); end if; delete from auth.users where id=auth.uid(); return '{"ok":true}'; end $$;

create function public.hub_can_upload() returns boolean language sql stable security definer set search_path=hub,pg_temp as $$ select exists(select 1 from hub.profiles where id=auth.uid() and status='active') $$;
create function public.hub_videos_on() returns boolean language sql stable security definer set search_path=hub,pg_temp as $$ select value='true'::jsonb from hub.settings where key='videos' $$;

create function public.hub_create_post(p_city text, p_kind text, p jsonb) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); d jsonb := '{}'; t text; ar text; w text; n text; hit text; days int := 60; r hub.posts; img text := nullif(p->>'img',''); vid text := nullif(p->>'vid',''); lo numeric; hi numeric; begin
  if not coalesce((select open from hub.cities where id=p_city),false) then perform hub.fail('This city is not open yet'); end if;
  if p_kind not in ('alert','event','sport','help','free','borrow','give','deal','job','svc','hire','rent','want') then perform hub.fail('Unknown kind of post'); end if;
  if not coalesce((select (value->>(case p_kind when 'want' then 'rent' else p_kind end))::boolean from hub.settings where key='sections'),false) then perform hub.fail('This section is not open yet'); end if;
  if (select count(*) from hub.posts where author=m.id and created_at>now()-interval '1 hour')>=10 then perform hub.fail('That is a lot of posts at once. Please try again in an hour.'); end if;
  t := hub.txt(p,'t',3,60,'Title'); ar := hub.txt(p,'a',2,40,'Area'); w := hub.txt(p,'w',1,40,'When'); n := hub.txt(p,'n',case when p_kind in ('job','svc','deal') then 0 else 1 end,300,'Details');
  if p_kind='free' then
    hit := hub.money(concat_ws(' / ',t,ar,w,n));
    if hit is not null then return hub.strike(m.id,jsonb_build_array(jsonb_build_array('Title',t),jsonb_build_array('Details',n),jsonb_build_array('Pickup times',w),jsonb_build_array('Area',ar)),hit); end if;
    d := jsonb_build_object('cd',hub.pick(p,'cd',array['Like new','Good','Worn but works','Needs fixing'],'the condition'));
  elsif p_kind='alert' then d := jsonb_build_object('ty',hub.pick(p,'ty',array['Break-in','Theft','Road or hazard','Outage','Weather','Scam','Missing','Notice'],'the type of alert')); days := 7;
  elsif p_kind='event' then d := jsonb_build_object('c',hub.num(p,'c',0,100000,'Cost'));
  elsif p_kind='sport' then d := jsonb_build_object('need',hub.num(p,'need',1,99,'Players needed')::int,'c',hub.num(p,'c',0,100000,'Cost'),'lv',hub.pick(p,'lv',array['All levels','Beginner','Intermediate','Competitive'],'a level')); days := 30;
  elsif p_kind='help' then d := jsonb_build_object('need',hub.num(p,'need',1,99,'Helpers needed')::int,'ht',hub.pick(p,'ht',array['Garden','Rink','Trail or park','Cleanup','Building or repair','Other'],'the kind of project'),'fq',hub.pick(p,'fq',array['One time','Weekly','All season'],'how often'));
  elsif p_kind='give' then d := jsonb_build_object('org',hub.txt(p,'org',2,50,'Organizer'),'goal',case when coalesce(p->>'goal','')<>'' then hub.num(p,'goal',1,100000000,'Goal') end,'got',case when coalesce(p->>'goal','')<>'' then hub.num(p||jsonb_build_object('got',coalesce(nullif(p->>'got',''),'0')),'got',0,100000000,'Raised so far') end);
  elsif p_kind='borrow' then d := jsonb_build_object('c',hub.num(p,'c',0,100000,'Price per day'),'dep',hub.num(p,'dep',0,100000,'Deposit'));
  elsif p_kind='deal' then d := jsonb_build_object('c',hub.num(p,'c',0,1000000,'Price'),'dk',hub.pick(p,'dk',array['Deal','Open slot'],'the kind of deal')); days := 7;
  elsif p_kind in ('rent','want') then d := jsonb_build_object('c',hub.num(p,'c',1,10000000,'Monthly amount'),'rt',hub.pick(p,'rt',array['Room','Apartment','Basement unit','House'],'the type'),'bd',hub.num(p,'bd',0,12,'Bedrooms')::int);
    if p_kind='rent' then d := d || jsonb_build_object('pt',hub.pick(p,'pt',array['Pets welcome','Cats only','Ask about pets','No pets'],'a pet policy')); end if;
  elsif p_kind='hire' then lo := hub.num(p,'lo',1,100000000,'Pay'); hi := case when coalesce(p->>'hi','')='' then lo else hub.num(p,'hi',1,100000000,'Top of the pay range') end;
    if hi<lo then perform hub.fail('The top of the pay range is lower than the bottom'); end if;
    d := jsonb_build_object('org',hub.txt(p,'org',2,50,'Employer'),'jt',hub.pick(p,'jt',array['Part-time','Full-time','Seasonal','Student'],'the type of work'),'per',hub.pick(p,'per',array['hour','year'],'hourly or yearly pay'),'lo',lo,'hi',hi,'vacant',coalesce((p->>'vacant')::boolean,true),'ai',coalesce((p->>'ai')::boolean,false)); days := 30;
  elsif p_kind='job' then d := jsonb_build_object('cat',hub.pick(p,'cat',array['snow','yard','clean','handy','junk','pet','tutor','other'],'the type of job'),'bk',hub.pick(p,'bk',array['fixed','flex','open'],'a budget type')); 
    if p->>'bk'<>'open' then d := d || jsonb_build_object('b',hub.num(p,'b',1,1000000,'Budget')); end if; days := 30;
  elsif p_kind='svc' then d := jsonb_build_object('cat',hub.pick(p,'cat',array['snow','yard','clean','handy','junk','pet','tutor'],'a service'),'c',hub.num(p,'c',1,1000000,'Price'),'inc',hub.txt(p,'inc',3,60,'What is included')); days := 365;
  end if;
  if img is not null and img !~ ('^'||m.id||'/[0-9a-f-]{36}\.jpg$') then perform hub.fail('That photo could not be used'); end if;
  if vid is not null and (vid !~ ('^'||m.id||'/[0-9a-f-]{36}\.(mp4|mov|webm)$') or not public.hub_videos_on() or p_kind in ('alert','hire','want')) then perform hub.fail('Videos are not available here'); end if;
  insert into hub.posts(city,kind,author,title,area,when_text,details,data,image,video,expires_at) values (p_city,p_kind,m.id,t,ar,w,n,jsonb_strip_nulls(d),img,vid,now()+make_interval(days=>days)) returning * into r;
  return jsonb_build_object('id',r.id);
end $$;

create function public.hub_delete_post(p_id uuid) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); f record; begin
  if exists(select 1 from hub.posts q where q.id=p_id and q.author=m.id and hub.level(q)='hid') then perform hub.fail('This post is under review and cannot be removed yet'); end if;
  delete from hub.posts where id=p_id and author=m.id returning image,video into f; if not found then perform hub.fail('That post is not yours'); end if;
  return jsonb_build_object('files',jsonb_build_array(f.image,f.video)); end $$;
create function public.hub_set_price(p_id uuid, p_price numeric) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); begin
  update hub.posts set data=data||jsonb_build_object('was',data->'c','c',hub.num(jsonb_build_object('c',p_price),'c',1,1000000,'Price')) where id=p_id and author=m.id and kind='svc' and status='active'; if not found then perform hub.fail('That service is not yours'); end if; return '{"ok":true}'; end $$;

create function hub.live(p_id uuid, m uuid) returns hub.posts language plpgsql security definer set search_path=hub,pg_temp as $$
declare p hub.posts; begin select * into p from hub.posts where id=p_id for update;
  if p.id is null or hub.level(p) in ('gone','hid') or p.expires_at<now() or not (select open from hub.cities where id=p.city) then perform hub.fail('That post is no longer available'); end if;
  if p.author=m then perform hub.fail('This is your own post'); end if;
  if exists(select 1 from hub.blocks where (blocker=p.author and blocked=m) or (blocker=m and blocked=p.author)) then perform hub.fail('That post is no longer available'); end if;
  return p; end $$;

create function public.hub_join(p_id uuid) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); p hub.posts; t uuid; begin
  if exists(select 1 from hub.joins where post=p_id and user_id=m.id) then
    delete from hub.joins where post=p_id and user_id=m.id;
    delete from hub.members x using hub.threads t2 where x.thread=t2.id and t2.post=p_id and x.user_id=m.id;
    return '{"joined":false}'; end if;
  p := hub.live(p_id,m.id);
  if p.kind='job' then perform hub.fail('Send an offer for this one'); end if;
  if p.data?'need' and (select count(*) from hub.joins where post=p.id) >= (p.data->>'need')::int then perform hub.fail('All the spots are taken'); end if;
  insert into hub.joins(post,user_id) values (p.id,m.id);
  if p.kind<>'alert' then t := hub.open_thread(p,m.id); end if;
  return jsonb_build_object('joined',true,'thread',t);
end $$;

create function public.hub_offer(p_id uuid, p_price numeric, p_when text) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); p hub.posts := hub.live(p_id,m.id); q jsonb := jsonb_build_object('p',p_price,'w',p_when); begin
  if p.kind<>'job' or p.hired is not null then perform hub.fail('This job is not taking offers'); end if;
  insert into hub.offers(post,user_id,price,when_text) values (p.id,m.id,hub.num(q,'p',1,1000000,'Price'),hub.txt(q,'w',1,40,'When')) on conflict (post,user_id) do update set price=excluded.price,when_text=excluded.when_text,created_at=now(); return '{"ok":true}'; end $$;
create function public.hub_hire(p_offer uuid) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); o hub.offers; p hub.posts; begin
  select * into o from hub.offers where id=p_offer; select * into p from hub.posts where id=o.post and author=m.id and status='active' for update;
  if p.id is null then perform hub.fail('That job is not yours'); end if; if p.hired is not null then perform hub.fail('You already hired someone for this'); end if;
  if (select status from hub.profiles where id=o.user_id)<>'active' then perform hub.fail('That person is no longer available'); end if;
  update hub.posts set hired=o.id where id=p.id; return jsonb_build_object('thread',hub.open_thread(p,o.user_id)); end $$;
create function public.hub_finish(p_id uuid) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); begin update hub.posts set done_at=now() where id=p_id and author=m.id and hired is not null and done_at is null; if not found then perform hub.fail('Hire someone first'); end if; return '{"ok":true}'; end $$;
-- Only someone who really hired or dealt with a person can rate them, once per job or service.
create function public.hub_rate(p_id uuid, p_stars int) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); p hub.posts; who uuid; begin
  select * into p from hub.posts where id=p_id;
  if p.kind='job' and p.author=m.id and p.done_at is not null then select user_id into who from hub.offers where id=p.hired;
  elsif p.kind='svc' and p.author<>m.id and exists(select 1 from hub.threads t join hub.messages x on x.thread=t.id and x.author=p.author where t.post=p.id and t.guest=m.id) then who := p.author; end if;
  if who is null then perform hub.fail('You can rate someone once you have dealt with them'); end if;
  if p_stars is null or p_stars not between 1 and 5 then perform hub.fail('Choose 1 to 5'); end if;
  insert into hub.reviews(post,reviewer,subject,stars) values (p.id,m.id,who,p_stars) on conflict (post,reviewer) do nothing; return '{"ok":true}'; end $$;

create function public.hub_chats() returns jsonb language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); begin return coalesce((select jsonb_agg(j order by j->>'at' desc) from (
  select jsonb_build_object('id',t.id,'k',p.kind,'t',p.title,'grp',t.is_group,'w',case when p.author=m.id then coalesce(g.name,p.title) else a.name end,'last',l.body,'last_me',l.author=m.id,'at',coalesce(l.created_at,t.created_at),
   'un',(select count(*) from hub.messages x where x.thread=t.id and x.created_at>mb.last_read and x.author is distinct from m.id)) j
  from hub.members mb join hub.threads t on t.id=mb.thread join hub.posts p on p.id=t.post join hub.profiles a on a.id=p.author left join hub.profiles g on g.id=t.guest
  left join lateral (select * from hub.messages x where x.thread=t.id order by x.id desc limit 1) l on true
  where mb.user_id=m.id and (l.body is not null or p.author<>m.id or not t.is_group)) z),'[]'); end $$;

create function public.hub_chat(p_thread uuid) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); t hub.threads; p hub.posts; begin
  update hub.members set last_read=clock_timestamp() where thread=p_thread and user_id=m.id; if not found then perform hub.fail('That chat is closed'); end if;
  select * into t from hub.threads where id=p_thread; select * into p from hub.posts where id=t.post;
  return jsonb_build_object('id',t.id,'post',p.id,'k',p.kind,'t',p.title,'grp',t.is_group,'host',p.author=m.id,'sum',concat_ws(' · ',p.area,nullif(p.when_text,'')),'w',(select name from hub.profiles where id=case when p.author=m.id then t.guest else p.author end),
   'closed',not t.is_group and (select count(*) from hub.members where thread=t.id)<2,'people',(select count(*) from hub.members where thread=t.id),
   'ms',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'me',x.author=m.id,'n',f.name,'x',x.body,'at',x.created_at) order by x.id) from (select * from hub.messages where thread=t.id order by id desc limit 200) x join hub.profiles f on f.id=x.author),'[]'));
end $$;
create function public.hub_send(p_thread uuid, p_body text) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); t hub.threads; p hub.posts; b text := hub.txt(jsonb_build_object('b',p_body),'b',1,500,'Message'); hit text; begin
  if not exists(select 1 from hub.members where thread=p_thread and user_id=m.id) then perform hub.fail('That chat is closed'); end if;
  select * into t from hub.threads where id=p_thread; select * into p from hub.posts where id=t.post;
  if not t.is_group and (select count(*) from hub.members where thread=t.id)<2 then perform hub.fail('The other person has left this chat'); end if;
  if p.status<>'active' then perform hub.fail('This post was removed, so the chat is closed'); end if;
  if (select count(*) from hub.messages where author=m.id and created_at>now()-interval '1 minute')>=20 then perform hub.fail('Slow down a little and try again in a minute'); end if;
  if p.kind='free' then hit := hub.money(b); if hit is not null then
    if p.author=m.id then return hub.strike(m.id,jsonb_build_array(jsonb_build_array('Chat about',p.title),jsonb_build_array('Message',b)),hit); end if;
    return jsonb_build_object('blocked',true); end if; end if;
  insert into hub.messages(thread,author,body) values (t.id,m.id,b); update hub.members set last_read=clock_timestamp() where thread=t.id and user_id=m.id;
  return '{"ok":true}'; end $$;
create function public.hub_leave(p_thread uuid, p_block boolean) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); t hub.threads; p hub.posts; o uuid; begin
  delete from hub.members where thread=p_thread and user_id=m.id; if not found then return '{"ok":true}'; end if;
  select * into t from hub.threads where id=p_thread; select * into p from hub.posts where id=t.post;
  delete from hub.joins where post=p.id and user_id=m.id;
  if p_block and not t.is_group then o := case when p.author=m.id then t.guest else p.author end; insert into hub.blocks values (m.id,o) on conflict do nothing;
    delete from hub.joins j using hub.posts q where q.id=j.post and ((q.author=m.id and j.user_id=o) or (q.author=o and j.user_id=m.id));
    delete from hub.members a using hub.threads x, hub.posts q where a.thread=x.id and q.id=x.post and not x.is_group and ((q.author=m.id and x.guest=o) or (q.author=o and x.guest=m.id)); end if;
  return '{"ok":true}'; end $$;

create function public.hub_report(p_id uuid, p_reason text, p_note text) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); p hub.posts; q jsonb := jsonb_build_object('r',p_reason,'n',p_note); begin
  select * into p from hub.posts where id=p_id and status='active'; if p.id is null then perform hub.fail('That post is no longer available'); end if;
  if p.author=m.id then perform hub.fail('This is your own post'); end if;
  perform hub.pick(q,'r',array['Asked for money','Scam or fraud','False or misleading','Unsafe','Names or targets a person','Spam'],'a reason');
  if (select count(*) from hub.reports where reporter=m.id and created_at>now()-interval '1 day')>=20 then perform hub.fail('You have reached the daily limit for reports'); end if;
  insert into hub.reports(post,reporter,reason,note) values (p.id,m.id,p_reason,hub.txt(q,'n',case when p_reason='Asked for money' then 3 else 0 end,300,'What they asked for')) on conflict do nothing;
  if not found then perform hub.fail('You already reported this'); end if;
  return jsonb_build_object('lvl',hub.level(p)); end $$;
create function public.hub_appeal(p_id uuid, p_body text, p_proof text) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); p hub.posts; q jsonb := jsonb_build_object('b',p_body,'p',p_proof); begin
  select * into p from hub.posts where id=p_id and author=m.id; if p.id is null or hub.level(p)<>'hid' then perform hub.fail('There is nothing to appeal on that post'); end if;
  if exists(select 1 from hub.appeals where post=p.id and closed_at is null) then perform hub.fail('Your appeal is already being looked at'); end if;
  insert into hub.appeals(post,body,proof) values (p.id,hub.txt(q,'b',10,600,'Your appeal'),hub.txt(q,'p',0,200,'Proof')); return '{"ok":true}'; end $$;
create function public.hub_appeal_ban(p_body text) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
begin update hub.bans set appeal=hub.txt(jsonb_build_object('b',p_body),'b',10,600,'Your appeal') where user_id=auth.uid() and lifted_at is null and appeal is null; if not found then perform hub.fail('Your appeal was already sent'); end if; return '{"ok":true}'; end $$;

create function public.hub_wait(p_city text) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); begin insert into hub.waitlist(city,user_id) select id,m.id from hub.cities where id=p_city and not open on conflict do nothing; return '{"ok":true}'; end $$;
create function public.hub_ask_city(p_country text, p_region text, p_name text, p_snow boolean) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); q jsonb := jsonb_build_object('g',replace(p_region,'|',' '),'n',replace(p_name,'|',' ')); k text; g text := hub.txt(q,'g',2,40,'Region'); n text := hub.txt(q,'n',2,40,'City'); begin
  if p_country !~ '^[A-Z]{2}$' then perform hub.fail('Choose a country'); end if;
  if (select count(*) from hub.waitlist where user_id=m.id)>=10 then perform hub.fail('You are already on ten waitlists'); end if;
  select id into k from hub.cities where country=p_country and lower(name)=lower(n) and lower(region)=lower(g);
  if k is null then k := p_country||'|'||g||'|'||n; insert into hub.cities(id,country,region,name,snow) values (k,p_country,g,n,coalesce(p_snow,false)); end if;
  insert into hub.waitlist(city,user_id) select id,m.id from hub.cities where id=k and not open on conflict do nothing; return jsonb_build_object('id',k); end $$;

-- ---------- moderators ----------
create function public.hub_admin() returns jsonb language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare a hub.profiles := hub.admin(); begin return jsonb_build_object(
 'reports',coalesce((select jsonb_agg(j order by (j->>'lvl'='hid') desc,(j->>'rp')::int desc) from (select hub.post_json(p,null)||jsonb_build_object('warned',p.warned_at is not null,'em',(select email from auth.users where id=p.author),
    'ev',(select jsonb_agg(jsonb_build_object('rs',r.reason,'x',r.note,'at',r.created_at) order by r.created_at) from hub.reports r where r.post=p.id and (p.cleared_at is null or r.created_at>p.cleared_at)),
    'appeal',(select jsonb_build_object('t',body,'p',proof) from hub.appeals where post=p.id and closed_at is null limit 1)) j
   from hub.posts p where p.status='active' and exists(select 1 from hub.reports r where r.post=p.id and (p.cleared_at is null or r.created_at>p.cleared_at)) limit 200) z),'[]'),
 'cases',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'n',f.name,'em',(select email from auth.users where id=f.id),'ev',t.evidence,'st',t.strike,'act',t.action,'done',t.resolution,'at',t.created_at) order by t.created_at desc) from (select * from hub.attempts order by created_at desc limit 100) t join hub.profiles f on f.id=t.user_id),'[]'),
 'bans',coalesce((select jsonb_agg(jsonb_build_object('id',id,'n',name,'why',reason,'ap',appeal,'at',created_at) order by (appeal is not null) desc,created_at desc) from hub.bans where lifted_at is null),'[]'),
 'log',coalesce((select jsonb_agg(jsonb_build_object('who',actor,'x',body,'at',created_at) order by id desc) from (select * from hub.log order by id desc limit 80) l),'[]'),
 'settings',(select jsonb_object_agg(key,value) from hub.settings),'people',(select count(*) from hub.profiles where status='active'),'live',(select count(*) from hub.posts where status='active' and expires_at>now())); end $$;

create function public.hub_admin_do(p_act text, p_id text, p_arg text) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare a hub.profiles := hub.admin(); p hub.posts; t hub.attempts; b hub.bans; msg text; begin
  if p_act in ('clear','warn','remove','remove_ban') then
    select * into p from hub.posts where id=p_id::uuid and status='active' for update; if p.id is null then perform hub.fail('That post is already gone'); end if;
    if p_act='clear' then update hub.posts set cleared_at=clock_timestamp() where id=p.id; msg := 'Cleared "'||p.title||'"';
    elsif p_act='warn' then update hub.posts set warned_at=now() where id=p.id; update hub.profiles set notice='A moderator reviewed your post "'||p.title||'" and it breaks our rules. Please remove it or post a corrected one.' where id=p.author; msg := 'Warned the poster of "'||p.title||'"';
    else update hub.posts set status='removed' where id=p.id; msg := 'Removed "'||p.title||'"'; if p_act='remove_ban' then perform hub.ban(p.author,'Broke the rules with "'||p.title||'"',a.name); end if; end if;
    update hub.appeals set closed_at=now() where post=p.id and closed_at is null;
  elsif p_act in ('case_ok','case_undo') then
    update hub.attempts set resolution=case p_act when 'case_ok' then 'Confirmed' else 'Reversed as a mistake' end where id=p_id::uuid and resolution is null returning * into t; if t.id is null then perform hub.fail('Already decided'); end if;
    if p_act='case_undo' then update hub.profiles set strikes=greatest(0,strikes-1),notice='' where id=t.user_id; select * into b from hub.bans where attempt=t.id and lifted_at is null; end if;
    msg := case p_act when 'case_ok' then 'Confirmed: ' else 'Reversed: ' end||t.action;
  elsif p_act='lift' then select * into b from hub.bans where id=p_id::uuid and lifted_at is null; if b.id is null then perform hub.fail('Already lifted'); end if;
  elsif p_act='section' then if not (select value?p_id from hub.settings where key='sections') then perform hub.fail('Unknown section'); end if;
    update hub.settings set value=value||jsonb_build_object(p_id,p_arg='true') where key='sections'; msg := 'Turned '||p_id||case when p_arg='true' then ' on' else ' off' end;
  elsif p_act='videos' then update hub.settings set value=to_jsonb(p_arg='true') where key='videos'; msg := 'Turned videos '||case when p_arg='true' then 'on' else 'off' end;
  elsif p_act='city' then update hub.cities set open=(p_arg='true') where id=p_id; if not found then perform hub.fail('Unknown city'); end if; msg := case when p_arg='true' then 'Opened ' else 'Closed ' end||p_id;
  else perform hub.fail('Unknown action'); end if;
  if b.id is not null then update hub.bans set lifted_at=now() where id=b.id; update hub.profiles set status='active',strikes=0,notice='' where id=b.user_id; update hub.posts set status='active' where author=b.user_id and status='banned'; msg := coalesce(msg||'. ','')||'Lifted the ban on '||b.name; end if;
  insert into hub.log(actor,body) values (a.name,msg); return '{"ok":true}'; end $$;

-- Files left behind when a post is deleted. An admin's browser empties this list whenever the admin page is opened.
create function hub.bin() returns trigger language plpgsql security definer set search_path=hub,pg_temp as $$ begin
  if old.image is not null then insert into hub.trash values ('photos',old.image) on conflict do nothing; end if;
  if old.video is not null then insert into hub.trash values ('videos',old.video) on conflict do nothing; end if; return old; end $$;
create trigger bin after delete on hub.posts for each row execute function hub.bin();
create function public.hub_is_admin() returns boolean language sql stable security definer set search_path=hub,pg_temp as $$ select exists(select 1 from hub.profiles where id=auth.uid() and role='admin' and status='active') $$;
create function public.hub_trash() returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$ begin perform hub.admin(); return coalesce((select jsonb_agg(jsonb_build_array(bucket,path)) from (select * from hub.trash order by at limit 200) x),'[]'); end $$;
create function public.hub_trash_done(p_paths jsonb) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$ begin perform hub.admin(); delete from hub.trash where path in (select jsonb_array_elements_text(p_paths)); return '{"ok":true}'; end $$;

-- Deletes old posts with their chats 90 days after they end, and history after two years. Schedule daily (see README).
create function hub.tidy() returns void language sql security definer set search_path=hub,pg_temp as $$
  delete from hub.posts where expires_at < now()-interval '90 days'; delete from hub.log where created_at < now()-interval '2 years'; delete from hub.attempts where created_at < now()-interval '2 years'; $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure sig, n.nspname s, p.proname nm from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hub' or (n.nspname='public' and p.proname like 'hub\_%') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.s='public' then execute format('grant execute on function %s to authenticated', f.sig); end if;
    if f.nm in ('hub_me','hub_cities','hub_board') and f.s='public' then execute format('grant execute on function %s to anon', f.sig); end if;
  end loop; end $$;
