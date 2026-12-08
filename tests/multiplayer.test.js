const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { PGlite } = require('@electric-sql/pglite');

const ids = ['11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222222','33333333-3333-4333-8333-333333333333','44444444-4444-4444-8444-444444444444'];
async function database() {
 const db = new PGlite();
 await db.exec(`create role anon; create role authenticated; create schema auth;
 create table auth.users(id uuid primary key);
 create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid',true),'')::uuid $$;
 create function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('test.jwt',true),''),'{}')::jsonb $$;
 grant usage on schema auth to authenticated,anon;
 insert into auth.users(id) values ${ids.map(x=>`('${x}')`).join(',')};`);
 await db.exec(fs.readFileSync('supabase/migrations/20261209000000_multiplayer_foundation.sql','utf8'));
 await db.exec("set role authenticated; set test.jwt = '{}'");
 return db;
}
async function who(db,id){ await db.query("select set_config('test.uid',$1,false)",[id]); }
async function call(db,name,args=[]){ const sql=`select public.${name}(${args.map((_,i)=>'$'+(i+1)).join(',')}) as result`; return (await db.query(sql,args)).rows[0].result; }
const create=(db,code='FRIENDS',max=2)=>call(db,'kazahstagram_create_shared_world',['Мир','История',max,code,'Алия','aliya','певица']);
const join=(db,code='friends',user='bob')=>call(db,'kazahstagram_join_shared_world',[code,'Друг',user,'описание']);

test('shared worlds enforce membership, capacity, code visibility and isolate private tables',async()=>{
 const db=await database();try{
  await who(db,ids[0]);const world=await create(db);assert.equal(world.code,'FRIENDS');assert.ok(world.id);
  let list=await call(db,'kazahstagram_list_shared_worlds');assert.equal(list[0].code,'FRIENDS');assert.equal(list[0].players,1);
  await assert.rejects(db.query('select * from public.kazahstagram_shared_codes'),/permission denied/);
  await assert.rejects(db.query('select * from public.kazahstagram_shared_members'),/permission denied/);
  await who(db,ids[1]);assert.deepEqual(await call(db,'kazahstagram_list_shared_worlds'),[]);
  assert.equal((await join(db,'friends','ALIYA')).error,'Этот юзернейм уже занят в мире.');
  assert.equal((await join(db)).id,world.id);assert.equal((await join(db)).already_member,true);
  list=await call(db,'kazahstagram_list_shared_worlds');assert.equal(list[0].code,null);assert.equal(list[0].players,2);assert.equal(list[0].character.username,'bob');
  await who(db,ids[2]);assert.match((await join(db)).error,/нет свободных мест/);assert.deepEqual(await call(db,'kazahstagram_list_shared_worlds'),[]);
  await who(db,ids[3]);assert.match((await create(db)).error,/другой/);assert.deepEqual(await call(db,'kazahstagram_list_shared_worlds'),[]);
 }finally{await db.close();}
});
test('validation, anonymous access, random codes and persisted join rate limit',async()=>{
 const db=await database();try{
  await who(db,ids[0]);assert.match((await create(db,'short')).error,/Код/);assert.match((await create(db,'FRIENDS',4)).error,/Проверь/);
  let world=await create(db,'',3);assert.match(world.code,/^[A-F0-9]{32}$/);
  await db.exec("set test.jwt = '{\"is_anonymous\":true}'");assert.match((await call(db,'kazahstagram_list_shared_worlds')).error,/вход/);assert.match((await join(db,world.code)).error,/вход/);
  await db.exec("set test.jwt = '{}'");await who(db,ids[1]);
  for(let i=0;i<10;i++) assert.match((await join(db,'INVALID')).error,/Код не найден/);
  assert.match((await join(db,world.code)).error,/Слишком много/);
  await assert.rejects(db.query('select * from public.kazahstagram_join_attempts'),/permission denied/);
 }finally{await db.close();}
});

test('anonymous role cannot execute privileged operations and migration is repeatable',async()=>{
 const db=await database();try{
  await db.exec('reset role');await db.exec(fs.readFileSync('supabase/migrations/20261209000000_multiplayer_foundation.sql','utf8'));
  await db.exec('set role anon');await assert.rejects(call(db,'kazahstagram_list_shared_worlds'),/permission denied/);
  await db.exec('set role authenticated');await who(db,'');assert.match((await call(db,'kazahstagram_list_shared_worlds')).error,/вход/);
 }finally{await db.close();}
});

test('shared feed is member-only, identifies authors and safely deduplicates retries',async()=>{
 const db=await database();try{
  await db.exec('reset role');await db.exec(fs.readFileSync('supabase/migrations/20261210000000_shared_feed.sql','utf8'));await db.exec('set role authenticated');
  await who(db,ids[0]);const world=await create(db);const token='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const one=await call(db,'kazahstagram_shared_publish',[world.id,token,'Привет!']);assert.ok(one.id);
  assert.equal((await call(db,'kazahstagram_shared_publish',[world.id,token,'Привет!'])).id,one.id);
  assert.match((await call(db,'kazahstagram_shared_publish',[world.id,token,'другое'])).error,/уже использован/);
  await who(db,ids[1]);assert.match((await call(db,'kazahstagram_shared_feed',[world.id])).error,/недоступен/);
  assert.match((await call(db,'kazahstagram_shared_publish',[world.id,token,'чужой'])).error,/недоступен/);
  await join(db);const feed=await call(db,'kazahstagram_shared_feed',[world.id]);assert.equal(feed.length,1);assert.equal(feed[0].username,'aliya');assert.equal(feed[0].is_mine,false);
  await assert.rejects(db.query('select * from public.kazahstagram_shared_posts'),/permission denied/);
  await call(db,'kazahstagram_shared_publish',[world.id,token,'Ответ']);const updated=await call(db,'kazahstagram_shared_feed',[world.id]);assert.equal(updated.length,2);assert.ok(updated.find(p=>p.text==='Ответ').is_mine);
 }finally{await db.close();}
});

test('shared likes and comments are isolated, attributed and idempotent',async()=>{
 const db=await database();try{
  await db.exec('reset role');for(const file of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+file,'utf8'));await db.exec('set role authenticated');
  await who(db,ids[0]);const world=await create(db), token='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';const post=(await call(db,'kazahstagram_shared_publish',[world.id,token,'Пост'])).id;
  await who(db,ids[1]);assert.match((await call(db,'kazahstagram_shared_set_like',[world.id,post,true])).error,/недоступен/);assert.match((await call(db,'kazahstagram_shared_comments_list',[world.id,post])).error,/недоступен/);assert.match((await call(db,'kazahstagram_shared_comment',[world.id,post,token,'Текст'])).error,/недоступен/);
  await join(db);assert.equal((await call(db,'kazahstagram_shared_set_like',[world.id,post,true])).liked,true);await call(db,'kazahstagram_shared_set_like',[world.id,post,true]);
  const first=await call(db,'kazahstagram_shared_comment',[world.id,post,token,'Привет']);assert.ok(first.id);assert.equal((await call(db,'kazahstagram_shared_comment',[world.id,post,token,'Привет'])).id,first.id);assert.match((await call(db,'kazahstagram_shared_comment',[world.id,post,token,'другое'])).error,/другого/);
  let feed=await call(db,'kazahstagram_shared_feed',[world.id]);assert.equal(feed[0].likes,1);assert.equal(feed[0].comments,1);assert.equal(feed[0].liked,true);
  let comments=await call(db,'kazahstagram_shared_comments_list',[world.id,post]);assert.equal(comments[0].username,'bob');assert.equal(comments[0].is_mine,true);
  await call(db,'kazahstagram_shared_set_like',[world.id,post,false]);await call(db,'kazahstagram_shared_set_like',[world.id,post,false]);feed=await call(db,'kazahstagram_shared_feed',[world.id]);assert.equal(feed[0].likes,0);
  await assert.rejects(db.query('select * from public.kazahstagram_shared_comments'),/permission denied/);await assert.rejects(db.query('select * from public.kazahstagram_shared_likes'),/permission denied/);
  await who(db,ids[0]);const other=(await create(db,'OTHER123')).id;assert.match((await call(db,'kazahstagram_shared_comment',[other,post,token,'no'])).error,/недоступен/);
 }finally{await db.close();}
});
