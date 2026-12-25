-- Friends, private chats, saved posts and sharing. Run once, after schema.sql.
alter table hub.threads alter column post drop not null;
alter table hub.threads add column host uuid references hub.profiles(id) on delete cascade;
alter table hub.threads add constraint post_or_friends check (post is not null or (host is not null and guest is not null and host<guest));
create unique index one_chat_per_pair on hub.threads (host,guest) where post is null;
alter table hub.messages add column share uuid references hub.posts(id) on delete set null;
alter table hub.profiles add column code text not null unique default substr(replace(gen_random_uuid()::text,'-',''),1,12);
create table hub.saves (user_id uuid references hub.profiles(id) on delete cascade, post uuid references hub.posts(id) on delete cascade, created_at timestamptz not null default now(), primary key (user_id,post));
-- One row per pair, smaller id first. asker is who sent the latest request.
create table hub.friends (a uuid references hub.profiles(id) on delete cascade, b uuid references hub.profiles(id) on delete cascade, asker uuid not null, state text not null check (state in ('asked','yes','no')), at timestamptz not null default now(), primary key (a,b), check (a<b));
create index on hub.friends (b);
create table hub.person_reports (id uuid primary key default gen_random_uuid(), subject uuid not null references hub.profiles(id) on delete cascade, reporter uuid not null references hub.profiles(id) on delete cascade, reason text not null, note text not null, evidence jsonb not null default '[]', created_at timestamptz not null default now(), closed_at timestamptz);

create function hub.blocked(x uuid, y uuid) returns boolean language sql stable security definer set search_path=hub,pg_temp as $$ select exists(select 1 from hub.blocks where (blocker=x and blocked=y) or (blocker=y and blocked=x)) $$;
-- none, asked (I asked), wants (they asked me) or friend. A declined request still looks like "asked" to the person who sent it.
create function hub.rel(me uuid, o uuid) returns text language sql stable security definer set search_path=hub,pg_temp as $$
  select coalesce((select case when state='yes' then 'friend' when asker=me then 'asked' when state='asked' then 'wants' else 'none' end from hub.friends where a=least(me,o) and b=greatest(me,o)),'none') $$;
create function hub.shown(p hub.posts, u uuid) returns boolean language sql stable security definer set search_path=hub,pg_temp as $$
  select p.id is not null and p.status='active' and (p.expires_at>now() or p.author=u) and (select open from hub.cities where id=p.city) and (p.author=u or hub.level(p) not in ('hid','gone'))
   and coalesce((select (value->>(case p.kind when 'want' then 'rent' else p.kind end))::boolean from hub.settings where key='sections'),false) and (u is null or not hub.blocked(u,p.author)) $$;

-- Existing answers, with the new details added.
alter function hub.post_json(hub.posts,uuid) rename to post_core;
create function hub.post_json(p hub.posts, u uuid) returns jsonb language sql stable security definer set search_path=hub,pg_temp as $$ select hub.post_core(p,u) || jsonb_build_object('city',p.city,'saved',exists(select 1 from hub.saves where user_id=u and post=p.id)) $$;
alter function hub.my_profile(uuid) rename to my_core;
create function hub.my_profile(u uuid) returns jsonb language sql stable security definer set search_path=hub,pg_temp as $$
  select hub.my_core(u) || case when exists(select 1 from hub.profiles where id=u and status='active') then jsonb_build_object('reqs',(select count(*) from hub.friends f join hub.profiles p on p.id=f.asker and p.status='active' where u in (f.a,f.b) and f.asker<>u and f.state='asked')) else '{}' end $$;
alter function public.hub_my_data() rename to my_data_core; alter function public.my_data_core() set schema hub;
create function public.hub_my_data() returns jsonb language sql stable security definer set search_path=hub,pg_temp as $$
  select hub.my_data_core() || jsonb_build_object('friends',(select jsonb_agg(p.name) from hub.friends f join hub.profiles p on p.id=case when f.a=auth.uid() then f.b else f.a end where auth.uid() in (f.a,f.b) and f.state='yes'),'saved',(select jsonb_agg(p.title) from hub.saves s join hub.posts p on p.id=s.post where s.user_id=auth.uid())) $$;

-- ---------- one post, saving ----------
create function public.hub_post(p_id uuid) returns jsonb language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare u uuid := (select id from hub.profiles where id=auth.uid() and status='active'); p hub.posts; begin select * into p from hub.posts where id=p_id; if not hub.shown(p,u) then return null; end if; return hub.post_json(p,u); end $$;
create function public.hub_save(p_id uuid) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); p hub.posts; begin
  delete from hub.saves where user_id=m.id and post=p_id; if found then return '{"saved":false}'; end if;
  select * into p from hub.posts where id=p_id; if not hub.shown(p,m.id) then perform hub.fail('That post is no longer available'); end if;
  if (select count(*) from hub.saves where user_id=m.id)>=300 then perform hub.fail('You have 300 saved posts. Remove a few first.'); end if;
  insert into hub.saves(user_id,post) values (m.id,p_id); return '{"saved":true}'; end $$;
create function public.hub_saved() returns jsonb language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); begin return coalesce((select jsonb_agg(hub.post_json(p,m.id) order by s.created_at desc) from hub.saves s join hub.posts p on p.id=s.post where s.user_id=m.id and hub.shown(p,m.id)),'[]'); end $$;

-- ---------- friends ----------
create function public.hub_friends() returns jsonb language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); begin return (with l as (select p.id,p.name,p.type,hub.rel(m.id,p.id) r from hub.friends f join hub.profiles p on p.id=case when f.a=m.id then f.b else f.a end and p.status='active' where m.id in (f.a,f.b))
  select jsonb_build_object('code',m.code,'friends',coalesce(jsonb_agg(jsonb_build_object('id',id,'n',name,'biz',type='biz') order by lower(name)) filter (where r='friend'),'[]'),'wants',coalesce(jsonb_agg(jsonb_build_object('id',id,'n',name)) filter (where r='wants'),'[]'),
   'asked',coalesce(jsonb_agg(jsonb_build_object('id',id,'n',name)) filter (where r='asked'),'[]'),'blocked',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'n',p.name)),'[]') from hub.blocks b join hub.profiles p on p.id=b.blocked where b.blocker=m.id)) from l); end $$;
create function public.hub_person(p_id uuid, p_code text) returns jsonb language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); o hub.profiles; begin select * into o from hub.profiles where status='active' and case when p_id is not null then id=p_id else code=lower(trim(p_code)) end;
  if o.id is null or hub.blocked(m.id,o.id) then return null; end if;
  return jsonb_build_object('id',o.id,'n',o.name,'bio',o.bio,'biz',o.type='biz','since',o.created_at,'mine',o.id=m.id,'rel',hub.rel(m.id,o.id)); end $$;
create function public.hub_friend_ask(p_id uuid) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); r text := hub.rel(m.id,p_id); begin
  if p_id=m.id then perform hub.fail('That is you'); end if;
  if not exists(select 1 from hub.profiles where id=p_id and status='active') or hub.blocked(m.id,p_id) then perform hub.fail('That person is not available'); end if;
  if r in ('friend','asked') then return jsonb_build_object('rel',r); end if;
  if r='wants' then update hub.friends set state='yes',at=now() where a=least(m.id,p_id) and b=greatest(m.id,p_id); return '{"rel":"friend"}'; end if;
  if (select count(*) from hub.friends where asker=m.id and at>now()-interval '1 day')>=30 then perform hub.fail('That is a lot of requests today. Please try again tomorrow.'); end if;
  insert into hub.friends(a,b,asker,state) values (least(m.id,p_id),greatest(m.id,p_id),m.id,'asked') on conflict (a,b) do update set asker=m.id,state='asked',at=now(); return '{"rel":"asked"}'; end $$;
create function public.hub_friend_answer(p_id uuid, p_yes boolean) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); begin update hub.friends set state=case when p_yes then 'yes' else 'no' end,at=now() where a=least(m.id,p_id) and b=greatest(m.id,p_id) and asker=p_id and state='asked';
  if not found then perform hub.fail('That request is gone'); end if; return '{"ok":true}'; end $$;
-- Ends the friendship and deletes the private chat. Blocking also closes any chats about posts.
create function public.hub_friend_remove(p_id uuid, p_block boolean) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); begin
  if p_id=m.id or not exists(select 1 from hub.profiles where id=p_id) then perform hub.fail('That person is not available'); end if;
  delete from hub.friends where a=least(m.id,p_id) and b=greatest(m.id,p_id) and (state<>'no' or p_block);
  delete from hub.threads where post is null and host=least(m.id,p_id) and guest=greatest(m.id,p_id);
  if p_block then insert into hub.blocks values (m.id,p_id) on conflict do nothing;
    delete from hub.joins j using hub.posts q where q.id=j.post and ((q.author=m.id and j.user_id=p_id) or (q.author=p_id and j.user_id=m.id));
    delete from hub.members x using hub.threads t, hub.posts q where x.thread=t.id and q.id=t.post and not t.is_group and ((q.author=m.id and t.guest=p_id) or (q.author=p_id and t.guest=m.id)); end if;
  return '{"ok":true}'; end $$;
create function public.hub_unblock(p_id uuid) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$ declare m hub.profiles := hub.me(); begin delete from hub.blocks where blocker=m.id and blocked=p_id; return '{"ok":true}'; end $$;
create function public.hub_new_code() returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$ declare m hub.profiles := hub.me(); begin update hub.profiles set code=substr(replace(gen_random_uuid()::text,'-',''),1,12) where id=m.id; return '{"ok":true}'; end $$;

create function hub.pair_thread(me uuid, o uuid) returns uuid language plpgsql security definer set search_path=hub,pg_temp as $$
declare t uuid; begin
  if hub.rel(me,o)<>'friend' or hub.blocked(me,o) or not exists(select 1 from hub.profiles where id=o and status='active') then perform hub.fail('You can only message friends'); end if;
  insert into hub.threads(host,guest) values (least(me,o),greatest(me,o)) on conflict do nothing; select id into t from hub.threads where post is null and host=least(me,o) and guest=greatest(me,o);
  insert into hub.members(thread,user_id) values (t,me),(t,o) on conflict do nothing; return t; end $$;
create function public.hub_dm(p_id uuid) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$ declare m hub.profiles := hub.me(); begin return jsonb_build_object('thread',hub.pair_thread(m.id,p_id)); end $$;
create function public.hub_share(p_id uuid, p_to jsonb, p_note text) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); p hub.posts; n text := hub.txt(jsonb_build_object('n',p_note),'n',0,300,'Message'); hit text; o text; c int; begin
  select * into p from hub.posts where id=p_id; if not hub.shown(p,m.id) then perform hub.fail('That post is no longer available'); end if;
  c := jsonb_array_length(p_to); if c<1 then perform hub.fail('Choose a friend'); end if; if c>10 then perform hub.fail('Choose up to 10 friends at a time'); end if;
  if (select count(*) from hub.messages where author=m.id and created_at>now()-interval '1 minute')+c>20 then perform hub.fail('Slow down a little and try again in a minute'); end if;
  if p.kind='free' then hit := hub.money(n); if hit is not null then if p.author=m.id then return hub.strike(m.id,jsonb_build_array(jsonb_build_array('Shared',p.title),jsonb_build_array('Message',n)),hit); end if; return '{"blocked":true}'; end if; end if;
  for o in select distinct jsonb_array_elements_text(p_to) loop insert into hub.messages(thread,author,body,share) values (hub.pair_thread(m.id,o::uuid),m.id,coalesce(nullif(n,''),'Shared "'||p.title||'"'),p.id); end loop;
  return jsonb_build_object('sent',c); end $$;

-- ---------- chats, now including friends ----------
create or replace function public.hub_chats() returns jsonb language plpgsql stable security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); begin return coalesce((select jsonb_agg(j order by j->>'at' desc) from (
  select jsonb_build_object('id',t.id,'k',p.kind,'t',p.title,'grp',t.is_group,'dm',t.post is null,'w',case when t.post is null then (case when t.host=m.id then g.name else h.name end) when p.author=m.id then coalesce(g.name,p.title) else a.name end,'last',l.body,'last_me',l.author=m.id,'at',coalesce(l.created_at,t.created_at),
   'un',(select count(*) from hub.messages x where x.thread=t.id and x.created_at>mb.last_read and x.author is distinct from m.id)) j
  from hub.members mb join hub.threads t on t.id=mb.thread left join hub.posts p on p.id=t.post left join hub.profiles a on a.id=p.author left join hub.profiles g on g.id=t.guest left join hub.profiles h on h.id=t.host
  left join lateral (select * from hub.messages x where x.thread=t.id order by x.id desc limit 1) l on true
  where mb.user_id=m.id and (l.body is not null or (t.post is not null and (p.author<>m.id or not t.is_group)))) z),'[]'); end $$;
create or replace function public.hub_chat(p_thread uuid) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); t hub.threads; p hub.posts; o hub.profiles; begin
  update hub.members set last_read=clock_timestamp() where thread=p_thread and user_id=m.id; if not found then perform hub.fail('That chat is closed'); end if;
  select * into t from hub.threads where id=p_thread; select * into p from hub.posts where id=t.post;
  select * into o from hub.profiles where id=case when t.post is null then (case when t.host=m.id then t.guest else t.host end) when p.author=m.id then t.guest else p.author end;
  return jsonb_build_object('id',t.id,'post',p.id,'k',p.kind,'t',p.title,'grp',t.is_group,'dm',t.post is null,'host',coalesce(p.author=m.id,false),'sum',concat_ws(' · ',p.area,nullif(p.when_text,'')),'w',o.name,'who',o.id,'rel',hub.rel(m.id,o.id),
   'closed',not t.is_group and ((select count(*) from hub.members where thread=t.id)<2 or o.status<>'active'),'people',(select count(*) from hub.members where thread=t.id),
   'ms',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'me',x.author=m.id,'n',f.name,'x',x.body,'at',x.created_at,'sh',(select jsonb_build_object('id',q.id,'k',q.kind,'t',q.title,'a',q.area) from hub.posts q where q.id=x.share and hub.shown(q,m.id))) order by x.id) from (select * from hub.messages where thread=t.id order by id desc limit 200) x join hub.profiles f on f.id=x.author),'[]'));
end $$;
alter function public.hub_leave(uuid,boolean) rename to leave_core; alter function public.leave_core(uuid,boolean) set schema hub;
create function public.hub_leave(p_thread uuid, p_block boolean) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); o uuid; begin
  select case when t.host=m.id then t.guest else t.host end into o from hub.threads t join hub.members x on x.thread=t.id and x.user_id=m.id where t.id=p_thread and t.post is null;
  if o is null and p_block then select case when p.author=m.id then t.guest else p.author end into o from hub.threads t join hub.posts p on p.id=t.post join hub.members x on x.thread=t.id and x.user_id=m.id where t.id=p_thread and not t.is_group; end if;
  if o is not null then return public.hub_friend_remove(o,p_block); end if;
  return hub.leave_core(p_thread,p_block); end $$;

-- ---------- reporting a person ----------
create function public.hub_report_person(p_id uuid, p_reason text, p_note text) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare m hub.profiles := hub.me(); q jsonb := jsonb_build_object('r',p_reason,'n',p_note); begin
  if p_id=m.id or not exists(select 1 from hub.profiles where id=p_id and status='active') then perform hub.fail('That person is not available'); end if;
  perform hub.pick(q,'r',array['Harassment or threats','Scam or fraud','Sexual or hateful messages','Under 18','Spam','Something else'],'a reason');
  if exists(select 1 from hub.person_reports where subject=p_id and reporter=m.id and closed_at is null) then perform hub.fail('You already reported this person'); end if;
  if (select count(*) from hub.person_reports where reporter=m.id and created_at>now()-interval '1 day')>=20 then perform hub.fail('You have reached the daily limit for reports'); end if;
  insert into hub.person_reports(subject,reporter,reason,note,evidence) values (p_id,m.id,p_reason,hub.txt(q,'n',3,300,'What happened'),
   coalesce((select jsonb_agg(jsonb_build_array(f.name,x.body) order by x.id) from (select z.* from hub.messages z join hub.threads t on t.id=z.thread left join hub.posts p on p.id=t.post where not t.is_group and ((t.post is null and t.host=least(m.id,p_id) and t.guest=greatest(m.id,p_id)) or (p.author=m.id and t.guest=p_id) or (p.author=p_id and t.guest=m.id)) order by z.id desc limit 20) x join hub.profiles f on f.id=x.author),'[]')); return '{"ok":true}'; end $$;
alter function public.hub_admin() rename to admin_core; alter function public.admin_core() set schema hub;
create function public.hub_admin() returns jsonb language plpgsql stable security definer set search_path=hub,pg_temp as $$ begin
  return hub.admin_core() || jsonb_build_object('persons',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'n',p.name,'em',(select email from auth.users where id=p.id),'rs',r.reason,'x',r.note,'ev',r.evidence,'at',r.created_at,'more',(select count(distinct reporter) from hub.person_reports where subject=r.subject)) order by r.created_at) from hub.person_reports r join hub.profiles p on p.id=r.subject where r.closed_at is null),'[]')); end $$;
alter function public.hub_admin_do(text,text,text) rename to admin_do_core; alter function public.admin_do_core(text,text,text) set schema hub;
create function public.hub_admin_do(p_act text, p_id text, p_arg text) returns jsonb language plpgsql security definer set search_path=hub,pg_temp as $$
declare a hub.profiles := hub.admin(); r hub.person_reports; n text; begin
  if p_act not in ('p_ok','p_warn','p_ban') then return hub.admin_do_core(p_act,p_id,p_arg); end if;
  select * into r from hub.person_reports where id=p_id::uuid and closed_at is null; if r.id is null then perform hub.fail('Already decided'); end if; select name into n from hub.profiles where id=r.subject;
  if p_act='p_warn' then update hub.profiles set notice='A moderator reviewed a report about how you treated someone ('||lower(r.reason)||'). Please follow the community rules. If it happens again, your account may be banned.' where id=r.subject;
  elsif p_act='p_ban' then perform hub.ban(r.subject,'Broke the rules: '||lower(r.reason),a.name); end if;
  update hub.person_reports set closed_at=now() where case when p_act='p_ok' then id=r.id else subject=r.subject end and closed_at is null;
  insert into hub.log(actor,body) values (a.name,case p_act when 'p_ok' then 'Dismissed a report about ' when 'p_warn' then 'Warned ' else 'Acted on a report about ' end||n); return '{"ok":true}'; end $$;

create or replace function hub.tidy() returns void language sql security definer set search_path=hub,pg_temp as $$
  delete from hub.posts where expires_at < now()-interval '90 days'; delete from hub.log where created_at < now()-interval '2 years'; delete from hub.attempts where created_at < now()-interval '2 years';
  delete from hub.person_reports where created_at < now()-interval '2 years'; delete from hub.messages x using hub.threads t where t.id=x.thread and t.post is null and x.created_at < now()-interval '1 year'; $$;

do $$ declare t text; f record; begin
  foreach t in array array['saves','friends','person_reports'] loop execute format('alter table hub.%I enable row level security', t); execute format('revoke all on hub.%I from anon, authenticated', t); end loop;
  for f in select p.oid::regprocedure sig, n.nspname s, p.proname nm from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hub' or (n.nspname='public' and p.proname like 'hub\_%') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.s='public' then execute format('grant execute on function %s to authenticated', f.sig); end if;
    if f.nm in ('hub_me','hub_cities','hub_board','hub_post') and f.s='public' then execute format('grant execute on function %s to anon', f.sig); end if;
  end loop; end $$;
