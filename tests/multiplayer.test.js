const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { PGlite } = require('@electric-sql/pglite');

const ids = ['11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222222','33333333-3333-4333-8333-333333333333','44444444-4444-4444-8444-444444444444'];
async function database() {
 const db = new PGlite();
 await db.exec(`create role anon; create role authenticated; create role service_role; create schema auth;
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

test('shared profiles, subscriptions and conversations protect private messages from other members',async()=>{
 const db=await database();try{
  await db.exec('reset role');await db.exec(fs.readFileSync('supabase/migrations/20261212000000_shared_players.sql','utf8'));await db.exec('set role authenticated');
  await who(db,ids[0]);const world=await create(db,'FRIENDS',3);
  await who(db,ids[1]);await join(db,'FRIENDS','bob');await who(db,ids[2]);await join(db,'FRIENDS','carl');
  await who(db,ids[3]);assert.match((await call(db,'kazahstagram_shared_players',[world.id])).error,/недоступен/);assert.match((await call(db,'kazahstagram_shared_conversation',[world.id,'aliya'])).error,/недоступен/);
  await who(db,ids[0]);assert.equal((await call(db,'kazahstagram_shared_follow',[world.id,'bob',true])).following,true);await call(db,'kazahstagram_shared_follow',[world.id,'bob',true]);
  await who(db,ids[1]);assert.equal((await call(db,'kazahstagram_shared_follow',[world.id,'aliya',true])).following,true);let players=await call(db,'kazahstagram_shared_players',[world.id]);assert.equal(players.find(p=>p.username==='aliya').follows_me,true);assert.equal(players.find(p=>p.username==='aliya').following,true);assert.equal(players.find(p=>p.username==='aliya').followers,1);
  const token='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';const sent=await call(db,'kazahstagram_shared_send_message',[world.id,'aliya',token,'Секрет']);assert.ok(sent.id);assert.equal((await call(db,'kazahstagram_shared_send_message',[world.id,'aliya',token,'Секрет'])).id,sent.id);assert.match((await call(db,'kazahstagram_shared_send_message',[world.id,'carl',token,'Секрет'])).error,/другого/);
  await who(db,ids[0]);assert.equal((await call(db,'kazahstagram_shared_conversation',[world.id,'bob']))[0].text,'Секрет');
  await who(db,ids[2]);assert.deepEqual(await call(db,'kazahstagram_shared_conversation',[world.id,'bob']),[]);assert.deepEqual(await call(db,'kazahstagram_shared_conversation',[world.id,'aliya']),[]);await assert.rejects(db.query('select * from public.kazahstagram_shared_messages'),/permission denied/);
  await who(db,ids[1]);await call(db,'kazahstagram_shared_follow',[world.id,'aliya',false]);await call(db,'kazahstagram_shared_follow',[world.id,'aliya',false]);players=await call(db,'kazahstagram_shared_players',[world.id]);assert.equal(players.find(p=>p.username==='aliya').following,false);
 }finally{await db.close();}
});

test('AI batches are service-only, member-checked, idempotent and do not impersonate players',async()=>{
 const db=await database();try{
  await db.exec('reset role');for(const file of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261213000000_shared_ai.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+file,'utf8'));await db.exec('set role authenticated');
  await who(db,ids[0]);const world=await create(db);const batch='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  await call(db,'kazahstagram_shared_publish',[world.id,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Привет']);
  const context=await call(db,'kazahstagram_shared_ai_context',[world.id]);assert.equal(context.name,'Алия');assert.equal(context.own_action,'Привет');assert.equal(context.recent[0].text,'Привет');assert.equal(context.messages,undefined);
  await assert.rejects(call(db,'kazahstagram_shared_ai_claim',[world.id,ids[0],batch]),/permission denied/);
  await who(db,ids[1]);assert.match((await call(db,'kazahstagram_shared_ai_context',[world.id])).error,/недоступен/);
  await db.exec('reset role; set role service_role');assert.match((await call(db,'kazahstagram_shared_ai_claim',[world.id,ids[1],batch])).error,/недоступен/);
  const claim=await call(db,'kazahstagram_shared_ai_claim',[world.id,ids[0],batch]);assert.equal(claim.status,'claimed');assert.equal((await call(db,'kazahstagram_shared_ai_claim',[world.id,ids[0],batch])).status,'processing');
  const posts=JSON.stringify([{name:'Подделка',username:'aliya',text:'fake'},{name:'Бот',username:'bot',text:'Новости'}]);const args=[world.id,ids[0],batch,claim.attempt_id,posts];
  assert.equal((await call(db,'kazahstagram_shared_ai_finish',args)).count,1);assert.equal((await call(db,'kazahstagram_shared_ai_finish',args)).status,'done');assert.equal((await call(db,'kazahstagram_shared_ai_claim',[world.id,ids[0],batch])).status,'done');
  await db.exec('reset role; set role authenticated');await who(db,ids[0]);const feed=await call(db,'kazahstagram_shared_feed',[world.id]);assert.equal(feed.length,2);assert.equal(feed.find(p=>p.is_ai).username,'bot');assert.equal(feed.find(p=>p.is_ai).is_mine,false);await who(db,ids[1]);assert.match((await join(db,'FRIENDS','bot')).error,/занят/);assert.equal((await join(db,'FRIENDS','friend')).id,world.id);
 }finally{await db.close();}
});

test('shared world events remain private and publish only an explicitly chosen response',async()=>{
 const db=await database();try{
  await db.exec('reset role');for(const file of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261214000000_shared_events.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+file,'utf8'));await db.exec('set role authenticated');
  await who(db,ids[0]);const world=await create(db);const token='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';const event=await call(db,'kazahstagram_shared_event_save',[world.id,token,'Тайная встреча','Личный сюжет']);assert.ok(event.id);assert.equal((await call(db,'kazahstagram_shared_event_save',[world.id,token,'Тайная встреча','Личный сюжет'])).id,event.id);
  await who(db,ids[1]);await join(db);assert.deepEqual(await call(db,'kazahstagram_shared_events',[world.id]),[]);assert.match((await call(db,'kazahstagram_shared_event_answer',[world.id,event.id,'Присвоить',true])).error,/недоступно/);await assert.rejects(db.query('select * from public.kazahstagram_shared_private_events'),/permission denied/);
  await who(db,ids[0]);assert.equal((await call(db,'kazahstagram_shared_event_answer',[world.id,event.id,'Я пошла на встречу',true])).status,'done');assert.equal((await call(db,'kazahstagram_shared_event_answer',[world.id,event.id,'Я пошла на встречу',true])).status,'done');
  await who(db,ids[1]);const feed=await call(db,'kazahstagram_shared_feed',[world.id]);assert.equal(feed.length,1);assert.equal(feed[0].text,'Я пошла на встречу');assert.equal(JSON.stringify(feed).includes('Тайная встреча'),false);
  await who(db,ids[0]);const second=await call(db,'kazahstagram_shared_event_save',[world.id,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Приватно','Секрет']);await call(db,'kazahstagram_shared_event_answer',[world.id,second.id,'Не публикую',false]);
  await who(db,ids[1]);assert.equal((await call(db,'kazahstagram_shared_feed',[world.id])).length,1);
 }finally{await db.close();}
});

test('superseded AI attempts cannot write over a retried batch',async()=>{
 const db=await database();try{
  await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261213000000_shared_ai.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);const client='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  await db.exec('reset role; set role service_role');const old=await call(db,'kazahstagram_shared_ai_claim',[world.id,ids[0],client]);await call(db,'kazahstagram_shared_ai_fail',[world.id,ids[0],client,old.attempt_id]);const current=await call(db,'kazahstagram_shared_ai_claim',[world.id,ids[0],client]);assert.notEqual(current.attempt_id,old.attempt_id);const posts=JSON.stringify([{name:'Бот',username:'bot',text:'Новый пост'}]);assert.match((await call(db,'kazahstagram_shared_ai_finish',[world.id,ids[0],client,old.attempt_id,posts])).error,/повторяется/);assert.equal((await call(db,'kazahstagram_shared_ai_finish',[world.id,ids[0],client,current.attempt_id,posts])).status,'done');await call(db,'kazahstagram_shared_ai_fail',[world.id,ids[0],client,old.attempt_id]);assert.equal((await call(db,'kazahstagram_shared_ai_claim',[world.id,ids[0],client])).status,'done');
 }finally{await db.close();}
});

test('private AI chats isolate players and keep one recoverable, idempotent turn',async()=>{
 const db=await database();try{
  await db.exec('reset role');await db.exec(fs.readFileSync('supabase/migrations/20261215000000_shared_ai_chats.sql','utf8'));await db.exec('set role authenticated');
  await who(db,ids[0]);const world=await create(db);const character=await call(db,'kazahstagram_shared_ai_character_add',[world.id,'Мира','mira','Подруга','Добрая']);assert.ok(character.id);assert.match((await call(db,'kazahstagram_shared_ai_character_add',[world.id,'Второй','two','друг','хороший'])).error,/один/);
  const token='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';assert.equal((await call(db,'kazahstagram_shared_ai_chat_begin',[world.id,character.id,token,'Привет'])).status,'pending');assert.equal((await call(db,'kazahstagram_shared_ai_chat_begin',[world.id,character.id,token,'Привет'])).status,'pending');
  assert.match((await call(db,'kazahstagram_shared_ai_chat_begin',[world.id,character.id,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Другое'])).error,/предыдущее/);
  await who(db,ids[1]);await join(db);assert.deepEqual(await call(db,'kazahstagram_shared_ai_characters_list',[world.id]),[]);assert.match((await call(db,'kazahstagram_shared_ai_chat',[world.id,character.id])).error,/недоступен/);assert.match((await call(db,'kazahstagram_shared_ai_chat_finish',[world.id,character.id,token,'Перехват',5])).error,/недоступен/);await assert.rejects(db.query('select * from public.kazahstagram_shared_ai_turns'),/permission denied/);
  await who(db,ids[0]);assert.equal((await call(db,'kazahstagram_shared_ai_chat',[world.id,character.id]))[0].reply,null);assert.equal((await call(db,'kazahstagram_shared_ai_chat_finish',[world.id,character.id,token,'Привет!',3])).reply,'Привет!');assert.equal((await call(db,'kazahstagram_shared_ai_chat_finish',[world.id,character.id,token,'Другой ответ',3])).reply,'Привет!');assert.equal((await call(db,'kazahstagram_shared_ai_characters_list',[world.id]))[0].relationship,3);
 }finally{await db.close();}
});

test('combined multiplayer SQL matches migrations and can be applied twice',async()=>{
 const files=['20261212000000_shared_players.sql','20261213000000_shared_ai.sql','20261214000000_shared_events.sql','20261215000000_shared_ai_chats.sql'];const header='-- Combined multiplayer update. Requires foundation, shared feed, and interactions migrations already applied.\n';const expected=header+files.map(f=>'\n-- Source: '+f+'\n'+fs.readFileSync('supabase/migrations/'+f,'utf8')).join('');
 const bundle=fs.readFileSync('supabase/bundles/20261215_multiplayer_update.sql','utf8');assert.equal(bundle,expected);
 const db=await database();try{await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec(bundle);await db.exec(bundle);await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);assert.deepEqual(await call(db,'kazahstagram_shared_players',[world.id]).then(x=>x.map(p=>p.username)),['aliya']);}finally{await db.close();}
});

test('shared notifications are private, limited to relevant actions, and mark read only for their owner',async()=>{
 const db=await database();try{
  await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261212000000_shared_players.sql','20261213000000_shared_ai.sql','20261216000000_shared_notifications.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');
  await who(db,ids[0]);const world=await create(db,'FRIENDS',3);const tok='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';const post=await call(db,'kazahstagram_shared_publish',[world.id,tok,'Привет @bob и @bobby!']);
  await who(db,ids[1]);await join(db,'FRIENDS','bob');await who(db,ids[2]);await join(db,'FRIENDS','bobby');await who(db,ids[0]);const post2=await call(db,'kazahstagram_shared_publish',[world.id,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Привет @bob, не @bobbyx']);
  await who(db,ids[1]);assert.equal((await call(db,'kazahstagram_shared_notifications_list',[world.id])).filter(n=>n.kind==='mention_post').length,1);await call(db,'kazahstagram_shared_follow',[world.id,'aliya',true]);await call(db,'kazahstagram_shared_set_like',[world.id,post2.id,true]);await call(db,'kazahstagram_shared_send_message',[world.id,'aliya','cccccccc-cccc-4ccc-8ccc-cccccccccccc','секрет']);await call(db,'kazahstagram_shared_comment',[world.id,post.id,'dddddddd-dddd-4ddd-8ddd-dddddddddddd','@aliya привет']);
  await who(db,ids[2]);assert.equal((await call(db,'kazahstagram_shared_notifications_list',[world.id])).length,0);await assert.rejects(db.query('select * from public.kazahstagram_shared_notifications'),/permission denied/);
  await who(db,ids[0]);const list=await call(db,'kazahstagram_shared_notifications_list',[world.id]);assert.deepEqual(list.map(n=>n.kind).sort(),['follow','like','mention_comment','message']);assert.equal(JSON.stringify(list).includes('секрет'),false);await call(db,'kazahstagram_shared_notifications_read',[world.id]);assert.ok((await call(db,'kazahstagram_shared_notifications_list',[world.id])).every(n=>n.read));await who(db,ids[1]);assert.equal((await call(db,'kazahstagram_shared_notifications_list',[world.id]))[0].read,false);
 }finally{await db.close();}
});

test('private AI goals preserve completed goals on replacement and unlock characters only for their owner',async()=>{
 const db=await database();try{
  await db.exec('reset role');for(const f of ['20261215000000_shared_ai_chats.sql','20261217000000_shared_private_goals.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db,'FRIENDS',3);
  assert.ok((await call(db,'kazahstagram_shared_ai_character_add',[world.id,'Мира','mira','Подруга','Добрая'])).id);assert.match((await call(db,'kazahstagram_shared_ai_character_add',[world.id,'Вторая','second','Друг','Добрый'])).error,/пять/);
  await assert.rejects(call(db,'kazahstagram_shared_goal_claim',[world.id,ids[0],ids[3],'generate',null,'',false]),/permission denied/);
  await db.exec('reset role; set role service_role');let n=0;const newId=()=>`${String(++n).padStart(8,'0')}-aaaa-4aaa-8aaa-aaaaaaaaaaaa`;const start=newId();const claim=await call(db,'kazahstagram_shared_goal_claim',[world.id,ids[0],start,'generate',null,'',false]);assert.equal(claim.goal_count,5);
  const goals=JSON.stringify({goals:Array.from({length:5},(_,i)=>({title:'Цель '+i,description:'Сделать '+i}))});assert.equal((await call(db,'kazahstagram_shared_goal_finish',[world.id,ids[0],start,claim.attempt_id,goals])).status,'done');assert.equal((await call(db,'kazahstagram_shared_goal_finish',[world.id,ids[0],start,claim.attempt_id,goals])).status,'done');
  await db.exec('reset role; set role authenticated');await who(db,ids[0]);let own=await call(db,'kazahstagram_shared_goals_list',[world.id]);assert.equal(own.current.length,5);const first=own.current[0].id;
  await db.exec('reset role; set role service_role');let job=newId();let c=await call(db,'kazahstagram_shared_goal_claim',[world.id,ids[0],job,'check',first,'Нашёл',false]);const parallel=newId(),other=await call(db,'kazahstagram_shared_goal_claim',[world.id,ids[0],parallel,'check',first,'Нашёл',false]);assert.equal((await call(db,'kazahstagram_shared_goal_finish',[world.id,ids[0],job,c.attempt_id,JSON.stringify({completed:true,reason:'Да'})])).status,'done');assert.match((await call(db,'kazahstagram_shared_goal_finish',[world.id,ids[0],parallel,other.attempt_id,JSON.stringify({completed:true,reason:'Да'})])).error,/другом устройстве/);
  job=newId();c=await call(db,'kazahstagram_shared_goal_claim',[world.id,ids[0],job,'generate',null,'',true]);assert.equal(c.goal_count,4);assert.match((await call(db,'kazahstagram_shared_goal_finish',[world.id,ids[0],job,c.attempt_id,JSON.stringify({goals:[{title:'Только одна',description:'Текст'}]})])).error,/недостаточно/);
  await db.exec('reset role; set role authenticated');await who(db,ids[0]);own=await call(db,'kazahstagram_shared_goals_list',[world.id]);assert.equal(own.current.length,5);assert.equal(own.completed,1);
  await db.exec('reset role; set role service_role');c=await call(db,'kazahstagram_shared_goal_claim',[world.id,ids[0],job,'generate',null,'',true]);assert.match((await call(db,'kazahstagram_shared_goal_finish',[world.id,ids[0],job,c.attempt_id,JSON.stringify({goals:Array.from({length:5},()=>({title:'Повтор',description:'Одинаково'}))})])).error,/недостаточно/);c=await call(db,'kazahstagram_shared_goal_claim',[world.id,ids[0],job,'generate',null,'',true]);assert.equal((await call(db,'kazahstagram_shared_goal_finish',[world.id,ids[0],job,c.attempt_id,goals])).status,'done');
  await db.exec('reset role; set role authenticated');await who(db,ids[0]);own=await call(db,'kazahstagram_shared_goals_list',[world.id]);assert.equal(own.current.length,5);assert.equal(own.current.find(g=>g.id===first).completed,true);
  await who(db,ids[1]);await join(db);assert.equal((await call(db,'kazahstagram_shared_goals_list',[world.id])).completed,0);assert.deepEqual((await call(db,'kazahstagram_shared_goals_list',[world.id])).current,[]);await assert.rejects(db.query('select * from public.kazahstagram_shared_goals'),/permission denied/);
  await who(db,ids[0]);for(const goal of own.current.filter(g=>!g.completed)){await db.exec('reset role; set role service_role');job=newId();c=await call(db,'kazahstagram_shared_goal_claim',[world.id,ids[0],job,'check',goal.id,'Действие',false]);assert.equal((await call(db,'kazahstagram_shared_goal_finish',[world.id,ids[0],job,c.attempt_id,JSON.stringify({completed:true,reason:'Да'})])).status,'done');}
  await db.exec('reset role; set role authenticated');await who(db,ids[0]);assert.equal((await call(db,'kazahstagram_shared_goals_list',[world.id])).completed,5);assert.ok((await call(db,'kazahstagram_shared_ai_character_add',[world.id,'Вторая','second','Друг','Добрый'])).id);
 }finally{await db.close();}
});

test('AI mentions notify the mentioned member but likes on AI posts do not notify their generator',async()=>{
 const db=await database();try{
  await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261212000000_shared_players.sql','20261213000000_shared_ai.sql','20261216000000_shared_notifications.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);await who(db,ids[1]);await join(db);
  await db.exec('reset role; set role service_role');const batch='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',claim=await call(db,'kazahstagram_shared_ai_claim',[world.id,ids[0],batch]);await call(db,'kazahstagram_shared_ai_finish',[world.id,ids[0],batch,claim.attempt_id,JSON.stringify([{name:'Новости',username:'news',text:'@aliya и @bob, важное событие'}])]);
  await db.exec('reset role; set role authenticated');await who(db,ids[0]);let notices=await call(db,'kazahstagram_shared_notifications_list',[world.id]);assert.equal(notices.length,1);assert.equal(notices[0].username,'news');await call(db,'kazahstagram_shared_notifications_read',[world.id]);await who(db,ids[1]);const feed=await call(db,'kazahstagram_shared_feed',[world.id]);await call(db,'kazahstagram_shared_set_like',[world.id,feed[0].id,true]);assert.equal((await call(db,'kazahstagram_shared_notifications_list',[world.id])).length,1);await who(db,ids[0]);notices=await call(db,'kazahstagram_shared_notifications_list',[world.id]);assert.equal(notices.length,1);assert.equal(notices[0].read,true);
 }finally{await db.close();}
});

test('combined private goals and notifications SQL matches sources and applies safely twice',async()=>{
 const names=['20261216000000_shared_notifications.sql','20261217000000_shared_private_goals.sql'],header='-- Private notifications and goals; requires earlier shared-world migrations through 20261215000000.\n';const bundle=fs.readFileSync('supabase/bundles/20261217_private_goals_notifications.sql','utf8');assert.equal(bundle,header+names.map(f=>'\n-- Source: '+f+'\n'+fs.readFileSync('supabase/migrations/'+f,'utf8')).join(''));
 const db=await database();try{await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec(fs.readFileSync('supabase/bundles/20261215_multiplayer_update.sql','utf8'));await db.exec(bundle);await db.exec(bundle);await db.exec('set role authenticated');await who(db,ids[0]);const w=await create(db);assert.equal((await call(db,'kazahstagram_shared_goals_list',[w.id])).completed,0);assert.deepEqual(await call(db,'kazahstagram_shared_notifications_list',[w.id]),[]);}finally{await db.close();}
});

test('AI comments are generated once per post and never impersonate players',async()=>{
 const db=await database();try{
  await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261212000000_shared_players.sql','20261213000000_shared_ai.sql','20261216000000_shared_notifications.sql','20261218000000_shared_ai_comments.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db,'FRIENDS',3);await who(db,ids[1]);await join(db);await who(db,ids[0]);const post=await call(db,'kazahstagram_shared_publish',[world.id,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Пост']);
  await assert.rejects(call(db,'kazahstagram_shared_comment_ai_claim',[world.id,post.id,ids[0]]),/permission denied/);await who(db,ids[2]);assert.match((await call(db,'kazahstagram_shared_comment_context',[world.id,post.id])).error,/недоступен/);
  await db.exec('reset role; set role service_role');const claim=await call(db,'kazahstagram_shared_comment_ai_claim',[world.id,post.id,ids[0]]);assert.equal(claim.status,'claimed');assert.equal((await call(db,'kazahstagram_shared_comment_ai_claim',[world.id,post.id,ids[1]])).status,'processing');
  const comments=JSON.stringify([{name:'Подделка',username:'bob',text:'x'},{name:'Бот',username:'bot',text:'@bob привет'}]);const args=[world.id,post.id,ids[0],claim.attempt_id,comments];assert.equal((await call(db,'kazahstagram_shared_comment_ai_finish',args)).count,1);assert.equal((await call(db,'kazahstagram_shared_comment_ai_finish',args)).status,'done');assert.equal((await call(db,'kazahstagram_shared_comment_ai_claim',[world.id,post.id,ids[1]])).status,'done');
  await db.exec('reset role; set role authenticated');await who(db,ids[1]);const list=await call(db,'kazahstagram_shared_comments_list',[world.id,post.id]);assert.equal(list.length,1);assert.equal(list[0].username,'bot');assert.equal(list[0].is_ai,true);assert.equal(list[0].is_mine,false);const alerts=await call(db,'kazahstagram_shared_notifications_list',[world.id]);assert.equal(alerts[0].username,'bot');assert.equal(alerts[0].post_id,post.id);await who(db,ids[2]);assert.match((await join(db,'FRIENDS','bot')).error,/занят/);assert.equal((await join(db,'FRIENDS','friend2')).id,world.id);
 }finally{await db.close();}
});

test('forwarded shared posts and comments are verified, private and idempotent',async()=>{
 const db=await database();try{
  await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261212000000_shared_players.sql','20261213000000_shared_ai.sql','20261215000000_shared_ai_chats.sql','20261216000000_shared_notifications.sql','20261218000000_shared_ai_comments.sql','20261219000000_shared_forwarding.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db,'FRIENDS',3);await who(db,ids[1]);await join(db);await who(db,ids[2]);await join(db,'FRIENDS','carl');await who(db,ids[0]);const post=await call(db,'kazahstagram_shared_publish',[world.id,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Пост']);const comment=await call(db,'kazahstagram_shared_comment',[world.id,post.id,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Комментарий']);
  const id='cccccccc-cccc-4ccc-8ccc-cccccccccccc',args=[world.id,'bob',id,'comment',comment.id,''];const sent=await call(db,'kazahstagram_shared_send_forward',args);assert.ok(sent.id);assert.equal((await call(db,'kazahstagram_shared_send_forward',args)).id,sent.id);assert.match((await call(db,'kazahstagram_shared_send_forward',[world.id,'carl',id,'comment',comment.id,''])).error,/другого/);
  await who(db,ids[1]);const messages=await call(db,'kazahstagram_shared_conversation',[world.id,'aliya']);assert.equal(messages.length,1);assert.equal(messages[0].forward.text,'Комментарий');assert.equal(messages[0].forward.post_id,post.id);assert.equal(messages[0].text,'');
  await who(db,ids[2]);assert.deepEqual(await call(db,'kazahstagram_shared_conversation',[world.id,'aliya']),[]);assert.match((await call(db,'kazahstagram_shared_send_forward',[world.id,'bob',id,'post','dddddddd-dddd-4ddd-8ddd-dddddddddddd',''])).error,/недоступна/);
 }finally{await db.close();}
});

test('AI forwards are private, recoverable and provide the post as model context',async()=>{
 const db=await database();try{
  await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261212000000_shared_players.sql','20261213000000_shared_ai.sql','20261215000000_shared_ai_chats.sql','20261216000000_shared_notifications.sql','20261218000000_shared_ai_comments.sql','20261219000000_shared_forwarding.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);const post=await call(db,'kazahstagram_shared_publish',[world.id,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Новости']);const bot=await call(db,'kazahstagram_shared_ai_character_add',[world.id,'Мира','mira','Подруга','Добрая']);const id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',args=[world.id,bot.id,id,'post',post.id,'Что думаешь?'];assert.equal((await call(db,'kazahstagram_shared_ai_forward_begin',args)).status,'pending');assert.equal((await call(db,'kazahstagram_shared_ai_forward_begin',args)).status,'pending');const turns=await call(db,'kazahstagram_shared_ai_chat',[world.id,bot.id]);assert.equal(turns[0].forward.text,'Новости');assert.match(turns[0].text,/Что думаешь/);assert.equal((await call(db,'kazahstagram_shared_ai_chat_begin',[world.id,bot.id,id,turns[0].text])).status,'pending');await who(db,ids[1]);await join(db);assert.match((await call(db,'kazahstagram_shared_ai_chat',[world.id,bot.id])).error,/недоступен/);
 }finally{await db.close();}
});

test('combined AI comments and forwarding migration matches sources and can be reapplied',async()=>{
 const names=['20261218000000_shared_ai_comments.sql','20261219000000_shared_forwarding.sql','20261220000000_shared_bot_profiles.sql','20261221000000_shared_bookmarks.sql','20261222000000_shared_comment_likes.sql'],header='-- Shared AI comments, forwarding, profiles, bookmarks and comment likes; requires migrations through 20261217000000.\n';const bundle=fs.readFileSync('supabase/bundles/20261219_comments_forwarding.sql','utf8');assert.equal(bundle,header+names.map(f=>'\n-- Source: '+f+'\n'+fs.readFileSync('supabase/migrations/'+f,'utf8')).join(''));
 const db=await database();try{await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec(fs.readFileSync('supabase/bundles/20261215_multiplayer_update.sql','utf8'));await db.exec(fs.readFileSync('supabase/bundles/20261217_private_goals_notifications.sql','utf8'));await db.exec(bundle);await db.exec(bundle);await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);const post=await call(db,'kazahstagram_shared_publish',[world.id,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Проверка']);assert.deepEqual(await call(db,'kazahstagram_shared_comments_list',[world.id,post.id]),[]);}finally{await db.close();}
});

test('shared AI profiles use generated metadata and subscriptions are private',async()=>{
 const db=await database();try{
  await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261212000000_shared_players.sql','20261213000000_shared_ai.sql','20261216000000_shared_notifications.sql','20261218000000_shared_ai_comments.sql','20261220000000_shared_bot_profiles.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);await who(db,ids[1]);await join(db);
  await db.exec('reset role; set role service_role');const token='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',c=await call(db,'kazahstagram_shared_ai_claim',[world.id,ids[0],token]);await call(db,'kazahstagram_shared_ai_finish',[world.id,ids[0],token,c.attempt_id,JSON.stringify([{name:'Новости',username:'news',text:'Новость',bio:'Канал',followers:100,is_news:true}])]);
  await db.exec('reset role; set role authenticated');await who(db,ids[1]);let profile=await call(db,'kazahstagram_shared_bot_profile',[world.id,'NEWS']);assert.equal(profile.bio,'Канал');assert.equal(profile.followers,100);assert.equal(profile.is_news,true);assert.equal(profile.posts[0].text,'Новость');assert.equal(profile.following,false);await call(db,'kazahstagram_shared_bot_follow',[world.id,'news',true]);await call(db,'kazahstagram_shared_bot_follow',[world.id,'NEWS',true]);profile=await call(db,'kazahstagram_shared_bot_profile',[world.id,'news']);assert.equal(profile.followers,101);assert.equal(profile.following,true);assert.deepEqual(await call(db,'kazahstagram_shared_following',[world.id]),['news']);await who(db,ids[0]);assert.equal((await call(db,'kazahstagram_shared_bot_profile',[world.id,'news'])).following,false);await who(db,ids[2]);assert.match((await call(db,'kazahstagram_shared_bot_profile',[world.id,'news'])).error,/недоступен/);
 }finally{await db.close();}
});

test('shared bookmarks are private, idempotent and restricted to their world',async()=>{
 const db=await database();try{await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261212000000_shared_players.sql','20261213000000_shared_ai.sql','20261216000000_shared_notifications.sql','20261218000000_shared_ai_comments.sql','20261220000000_shared_bot_profiles.sql','20261221000000_shared_bookmarks.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);const post=await call(db,'kazahstagram_shared_publish',[world.id,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Пост']);await who(db,ids[1]);await join(db);const comment=await call(db,'kazahstagram_shared_comment',[world.id,post.id,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Комментарий']);await call(db,'kazahstagram_shared_bookmark_set',[world.id,'post',post.id,true]);await call(db,'kazahstagram_shared_bookmark_set',[world.id,'post',post.id,true]);await call(db,'kazahstagram_shared_bookmark_set',[world.id,'comment',comment.id,true]);let list=await call(db,'kazahstagram_shared_bookmarks_list',[world.id]);assert.equal(list.length,2);assert.equal(list.find(x=>x.kind==='comment').post.id,post.id);await who(db,ids[0]);assert.equal((await call(db,'kazahstagram_shared_bookmarks_list',[world.id])).length,0);await who(db,ids[2]);assert.match((await call(db,'kazahstagram_shared_bookmarks_list',[world.id])).error,/недоступен/);await who(db,ids[1]);await call(db,'kazahstagram_shared_bookmark_set',[world.id,'comment',comment.id,false]);assert.equal((await call(db,'kazahstagram_shared_bookmarks_list',[world.id])).length,1);
 }finally{await db.close();}
});

test('shared comment likes are idempotent, visible to members, and scoped to the world',async()=>{
 const db=await database();try{await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261212000000_shared_players.sql','20261213000000_shared_ai.sql','20261216000000_shared_notifications.sql','20261218000000_shared_ai_comments.sql','20261222000000_shared_comment_likes.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);const post=await call(db,'kazahstagram_shared_publish',[world.id,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Пост']);const comment=await call(db,'kazahstagram_shared_comment',[world.id,post.id,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Привет']);await who(db,ids[1]);await join(db);await call(db,'kazahstagram_shared_comment_like',[world.id,comment.id,true]);await call(db,'kazahstagram_shared_comment_like',[world.id,comment.id,true]);let list=await call(db,'kazahstagram_shared_comments_list',[world.id,post.id]);assert.equal(list[0].likes,1);assert.equal(list[0].liked,true);await who(db,ids[0]);list=await call(db,'kazahstagram_shared_comments_list',[world.id,post.id]);assert.equal(list[0].likes,1);assert.equal(list[0].liked,false);await who(db,ids[2]);assert.match((await call(db,'kazahstagram_shared_comment_like',[world.id,comment.id,true])).error,/недоступен/);await who(db,ids[1]);await call(db,'kazahstagram_shared_comment_like',[world.id,comment.id,false]);assert.equal((await call(db,'kazahstagram_shared_comments_list',[world.id,post.id]))[0].likes,0);
 }finally{await db.close();}
});

test('shared post replies preserve source and safely deduplicate',async()=>{
 const db=await database();try{await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261212000000_shared_players.sql','20261213000000_shared_ai.sql','20261216000000_shared_notifications.sql','20261218000000_shared_ai_comments.sql','20261220000000_shared_bot_profiles.sql','20261223000000_shared_reply_posts.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);const a='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',b='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';const original=await call(db,'kazahstagram_shared_publish',[world.id,a,'Первый']);await who(db,ids[1]);await join(db);const reply=await call(db,'kazahstagram_shared_publish_reply',[world.id,b,'Ответ',original.id]);assert.ok(reply.id);assert.equal((await call(db,'kazahstagram_shared_publish_reply',[world.id,b,'Ответ',original.id])).id,reply.id);assert.match((await call(db,'kazahstagram_shared_publish',[world.id,b,'Ответ'])).error,/уже использован/);const feed=await call(db,'kazahstagram_shared_feed',[world.id]);assert.equal(feed.find(p=>p.id===reply.id).reply_to.text,'Первый');await who(db,ids[2]);assert.match((await call(db,'kazahstagram_shared_publish_reply',[world.id,b,'Ответ',original.id])).error,/недоступен/);
 }finally{await db.close();}
});

test('private AI follow-up appears after its due time, is idempotent and private',async()=>{
 const db=await database();try{await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261212000000_shared_players.sql','20261213000000_shared_ai.sql','20261214000000_shared_events.sql','20261215000000_shared_ai_chats.sql','20261216000000_shared_notifications.sql','20261217000000_shared_private_goals.sql','20261218000000_shared_ai_comments.sql','20261219000000_shared_forwarding.sql','20261224000000_shared_ai_followups.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);const character=await call(db,'kazahstagram_shared_ai_character_add',[world.id,'Мира','mira','Друг','Добрая']);const token='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';await call(db,'kazahstagram_shared_ai_chat_begin',[world.id,character.id,token,'Привет']);await call(db,'kazahstagram_shared_ai_chat_finish_followup',[world.id,character.id,token,'Ответ',1,'Ещё сообщение']);await call(db,'kazahstagram_shared_ai_chat_finish_followup',[world.id,character.id,token,'Другой ответ',5,'Дубликат']);let chat=await call(db,'kazahstagram_shared_ai_chat',[world.id,character.id]);assert.equal(chat[0].follow_up,null);await db.exec("reset role; update public.kazahstagram_shared_ai_turns set follow_up_due=now()-interval '1 second'; set role authenticated");chat=await call(db,'kazahstagram_shared_ai_chat',[world.id,character.id]);assert.equal(chat[0].follow_up,'Ещё сообщение');assert.equal((await call(db,'kazahstagram_shared_ai_characters_list',[world.id]))[0].relationship,1);await who(db,ids[1]);await join(db);assert.match((await call(db,'kazahstagram_shared_ai_chat',[world.id,character.id])).error,/недоступен/);
 }finally{await db.close();}
});

test('comment AI response job authorizes owner, fences retries and cannot impersonate players',async()=>{
 const db=await database();try{await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql','20261212000000_shared_players.sql','20261213000000_shared_ai.sql','20261216000000_shared_notifications.sql','20261218000000_shared_ai_comments.sql','20261220000000_shared_bot_profiles.sql','20261225000000_shared_comment_responses.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);const post=await call(db,'kazahstagram_shared_publish',[world.id,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Пост']);const comment=await call(db,'kazahstagram_shared_comment',[world.id,post.id,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Привет']);await who(db,ids[1]);await join(db);await assert.rejects(call(db,'kazahstagram_shared_comment_response_claim',[world.id,comment.id,ids[1]]),/permission denied/);await db.exec('reset role; set role service_role');assert.match((await call(db,'kazahstagram_shared_comment_response_claim',[world.id,comment.id,ids[1]])).error,/недоступен/);const claim=await call(db,'kazahstagram_shared_comment_response_claim',[world.id,comment.id,ids[0]]);assert.equal(claim.text,'Привет');assert.equal((await call(db,'kazahstagram_shared_comment_response_claim',[world.id,comment.id,ids[0]])).status,'processing');const entries=JSON.stringify([{name:'Ложный игрок',username:'bob',text:'Привет'},{name:'Бот',username:'bot',text:'Привет'}]);assert.equal((await call(db,'kazahstagram_shared_comment_response_finish',[world.id,comment.id,ids[0],claim.attempt_id,entries])).count,1);assert.equal((await call(db,'kazahstagram_shared_comment_response_claim',[world.id,comment.id,ids[0]])).status,'done');assert.equal((await call(db,'kazahstagram_shared_comment_response_finish',[world.id,comment.id,ids[0],claim.attempt_id,entries])).status,'done');await db.exec('reset role; set role authenticated');await who(db,ids[1]);const comments=await call(db,'kazahstagram_shared_comments_list',[world.id,post.id]);assert.equal(comments.length,2);assert.equal(comments.filter(c=>c.is_ai)[0].username,'bot');
 }finally{await db.close();}
});

test('consolidated shared-world update matches migrations and is repeatable',async()=>{
 const names=['20261218000000_shared_ai_comments.sql','20261219000000_shared_forwarding.sql','20261220000000_shared_bot_profiles.sql','20261221000000_shared_bookmarks.sql','20261222000000_shared_comment_likes.sql','20261223000000_shared_reply_posts.sql','20261224000000_shared_ai_followups.sql','20261225000000_shared_comment_responses.sql'];const header='-- Shared-world update through 20261225000000; requires migrations through 20261217000000.\n';const bundle=fs.readFileSync('supabase/bundles/20261225_multiplayer_update.sql','utf8');assert.equal(bundle,header+names.map(f=>'\n-- Source: '+f+'\n'+fs.readFileSync('supabase/migrations/'+f,'utf8')).join(''));const db=await database();try{await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec(fs.readFileSync('supabase/bundles/20261215_multiplayer_update.sql','utf8'));await db.exec(fs.readFileSync('supabase/bundles/20261217_private_goals_notifications.sql','utf8'));await db.exec(bundle);await db.exec(bundle);await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);const post=await call(db,'kazahstagram_shared_publish',[world.id,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Пост']);const reply=await call(db,'kazahstagram_shared_publish_reply',[world.id,'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Ответ',post.id]);assert.equal((await call(db,'kazahstagram_shared_feed',[world.id])).find(p=>p.id===reply.id).reply_to.id,post.id);}finally{await db.close();}
});

test('shared AI story context includes recent authors and bots but no private data',async()=>{
 const db=await database();try{await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec(fs.readFileSync('supabase/bundles/20261215_multiplayer_update.sql','utf8'));await db.exec(fs.readFileSync('supabase/bundles/20261217_private_goals_notifications.sql','utf8'));await db.exec(fs.readFileSync('supabase/bundles/20261225_multiplayer_update.sql','utf8'));await db.exec(fs.readFileSync('supabase/migrations/20261226000000_shared_story_context.sql','utf8'));await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);await who(db,ids[1]);await join(db);await who(db,ids[0]);for(let i=0;i<8;i++)await call(db,'kazahstagram_shared_publish',[world.id,`aaaaaaaa-aaaa-4aaa-8aaa-${String(i).padStart(12,'0')}`,'Пост '+i]);await db.exec('reset role; set role service_role');const token='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',job=await call(db,'kazahstagram_shared_ai_claim',[world.id,ids[0],token]);await call(db,'kazahstagram_shared_ai_finish',[world.id,ids[0],token,job.attempt_id,JSON.stringify([{name:'Мира',username:'mira',text:'Идея',bio:'Музыкант'}])]);await db.exec('reset role; set role authenticated');await who(db,ids[0]);const ctx=await call(db,'kazahstagram_shared_ai_context',[world.id]);assert.equal(ctx.recent.length,9);assert.equal(ctx.recent.find(p=>p.username==='mira').text,'Идея');assert.equal(ctx.accounts.find(a=>a.username==='mira').is_player,false);assert.equal(ctx.accounts.find(a=>a.username==='bob').is_player,true);assert.equal(ctx.messages,undefined);await who(db,ids[2]);assert.match((await call(db,'kazahstagram_shared_ai_context',[world.id])).error,/недоступен/);
 }finally{await db.close();}
});

test('updated combined SQL matches migrations and can be applied twice',async()=>{
 const names=['20261218000000_shared_ai_comments.sql','20261219000000_shared_forwarding.sql','20261220000000_shared_bot_profiles.sql','20261221000000_shared_bookmarks.sql','20261222000000_shared_comment_likes.sql','20261223000000_shared_reply_posts.sql','20261224000000_shared_ai_followups.sql','20261225000000_shared_comment_responses.sql','20261226000000_shared_story_context.sql'];const header='-- Shared-world update through 20261226000000; requires migrations through 20261217000000.\n';const bundle=fs.readFileSync('supabase/bundles/20261226_multiplayer_update.sql','utf8');assert.equal(bundle,header+names.map(f=>'\n-- Source: '+f+'\n'+fs.readFileSync('supabase/migrations/'+f,'utf8')).join(''));const db=await database();try{await db.exec('reset role');for(const f of ['20261210000000_shared_feed.sql','20261211000000_shared_interactions.sql'])await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));await db.exec(fs.readFileSync('supabase/bundles/20261215_multiplayer_update.sql','utf8'));await db.exec(fs.readFileSync('supabase/bundles/20261217_private_goals_notifications.sql','utf8'));await db.exec(bundle);await db.exec(bundle);await db.exec('set role authenticated');await who(db,ids[0]);const world=await create(db);assert.equal((await call(db,'kazahstagram_shared_ai_context',[world.id])).accounts[0].is_player,true);}finally{await db.close();}
});
