const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const {JSDOM} = require('jsdom');
const html = fs.readFileSync('index.html','utf8');
const script = fs.readFileSync('app.js','utf8');
const tick = () => new Promise(r=>setTimeout(r,20));
function harness() {
  const dom = new JSDOM(html,{url:'https://mambarelos-0.github.io/kazahstagram/',runScripts:'outside-only'}); const w = dom.window;
  w.HTMLDialogElement.prototype.showModal = function(){this.open = true}; w.HTMLDialogElement.prototype.close = function(){this.open = false}; w.scrollTo=()=>{}; w.alert=()=>{}; w.confirm=()=>true; w.prompt=()=> 'Нашёл ключ и поговорил с жителем';
  const db = {rows:[], failSave:false, generateCalls:0, modes:[], autoGoal:false};
  w.fetch = async (url,opt={}) => {
    if (url.includes('/auth/v1/token?grant_type=password')) return Response.json({access_token:'token',refresh_token:'refresh',expires_in:3600,user:{id:'user1'}});
    if (url.includes('kazahstagram_worlds') && !opt.method) return Response.json(db.rows);
    if (url.includes('kazahstagram_worlds') && opt.method === 'POST') {const x=JSON.parse(opt.body); const row={id:'00000000-0000-4000-8000-000000000001',updated_at:'2026-01-01T00:00:00.000Z',...x}; db.rows.push(row); return Response.json([row],{status:201});}
    if (url.includes('kazahstagram_worlds') && opt.method === 'PATCH') { if(db.failSave) return Response.json({message:'offline'},{status:503}); const expected = new URL(url).searchParams.get('updated_at'); if (expected !== `eq.${db.rows[0].updated_at}`) return Response.json([]); const x=JSON.parse(opt.body); Object.assign(db.rows[0],x); return Response.json([{id:db.rows[0].id,updated_at:x.updated_at}]); }
    if (url.includes('generate-feed')) { db.generateCalls++; const d=JSON.parse(opt.body); db.modes.push(d.mode); if (d.mode==='start') return Response.json({posts:[{name:'Bot',username:'bot',text:'hello',generated:true}]}); if(d.mode==='comments') return Response.json({comments:[{name:'B',username:'b',text:'Hi'}]}); if(d.mode==='goals') return Response.json({goals:Array.from({length:5},(_,i)=>({title:`Goal ${i}`,description:'Find something'}))}); if(d.mode==='goal_check') return Response.json({completed:true,reason:'Выполнено'}); if(d.mode==='event') return Response.json({event:{title:'Событие',description:'Что случилось?'}}); if(d.mode==='chat') return Response.json({reply:'Привет!',relationship_delta:3}); return Response.json({posts:[{name:'Bot',username:'bot',text:'response',generated:true}], goal_updates:db.autoGoal && d.goals?.length ? [{id:d.goals[0].id,completed:true,reason:'Действие соответствует цели'}] : []}); }

    throw Error('unexpected '+url);
  };
  return {w,db,load(){w.eval(script)}};
}
async function login(w) { w.document.querySelector('#landing-login').click();const f=w.document.querySelector('#login-form'); f.elements.email.value='test@example.com';f.elements.password.value='pw'; f.dispatchEvent(new w.Event('submit',{bubbles:true,cancelable:true})); await tick(); }
test('on-demand comments, story goals, character rewards, chat and events', async () => {
  const {w,db,load} = harness(); w.localStorage.setItem('kazahstagram-demo-v1',JSON.stringify({name:'Old',username:'old',world:'world',scenario:'story',feed:[{text:'old'}]}));load(); assert.equal(JSON.parse(w.localStorage.getItem('kazahstagram-demo-v1')).feed,undefined);
  await login(w); w.document.querySelector('#import-world').click(); await tick(); assert.equal(db.rows[0].data.feed,undefined);
  w.document.querySelector('#start-story').click(); await tick(); await tick(); assert.equal(db.rows[0].data.feed[0].comments,undefined); assert.deepEqual(db.modes,['start']);
  w.document.querySelector('[data-open-post]').click(); await tick(); await tick(); assert.equal(db.rows[0].data.feed[0].comments[0].text,'Hi'); assert.equal(db.modes.filter(m=>m==='comments').length,1); assert.match(w.document.querySelector('#main').textContent,/Комментарии/);
  w.document.querySelector('#post-back').click(); w.document.querySelector('[data-open-post]').click(); await tick(); assert.equal(db.modes.filter(m=>m==='comments').length,1); w.document.querySelector('#post-back').click();
  w.document.querySelector('[data-view=goals]').click(); w.document.querySelector('#generate-goals').click(); await tick();await tick(); assert.equal(db.rows[0].data.storyGoals.length,5);
  for(let i=0;i<5;i++){ w.document.querySelector('[data-check-goal]').click(); await tick();await tick(); }
  assert.equal(db.rows[0].data.storyGoals.filter(g=>g.completed).length,5); w.document.querySelector('#create-character').click(); const f=w.document.querySelector('#character-form');f.elements.name.value='Bot';f.elements.username.value='bot';f.elements.description.value='friend';f.elements.personality.value='kind';f.dispatchEvent(new w.Event('submit',{bubbles:true,cancelable:true}));await tick(); assert.equal(db.rows[0].data.characters[0].createdByPlayer,true);assert.ok(w.document.querySelector('#create-character')); // first character is free, five goals earned another slot
  w.document.querySelector('[data-view=messages]').click();w.document.querySelector('[data-character="0"]').click();w.document.querySelector('#chat-input').value='Привет';w.document.querySelector('#send-chat').click();await tick();await tick();assert.equal(db.rows[0].data.characters[0].relationship,3);
  w.document.querySelector('[data-view=event]').click();w.document.querySelector('#new-event').click();await tick(); assert.equal(db.rows[0].data.currentEvent.title,'Событие');w.document.querySelector('#event-answer').value='Иду';w.document.querySelector('#save-event').click();await tick();await tick();assert.equal(db.rows[0].data.eventAnswer,'Иду');assert.ok(db.rows[0].data.feed.some(p=>p.isEvent)); assert.equal(w.document.querySelector('.event-post [data-open-post]'),null); assert.ok(db.rows[0].data.followers > 0);
});
test('failed cloud write preserves local backup and does not call AI',async()=>{
  const {w,db,load}=harness();w.localStorage.setItem('kazahstagram-demo-v1',JSON.stringify({name:'Old',username:'old',world:'world',scenario:'story'}));load();await login(w);w.document.querySelector('#import-world').click();await tick();db.failSave=true;w.document.querySelector('#post-input').value='Please save me';w.document.querySelector('#publish').click();await tick();await tick();const backup=JSON.parse(w.localStorage.getItem('kazahstagram-unsaved:user1:00000000-0000-4000-8000-000000000001'));assert.equal(backup.data.feed[0].text,'Please save me');assert.equal(db.generateCalls,0);assert.match(w.document.querySelector('#sync-status').textContent,/Не удалось сохранить/);
});

test('conflicting changes are not silently overwritten',async()=>{
  const {w,db,load}=harness();w.localStorage.setItem('kazahstagram-demo-v1',JSON.stringify({name:'Old',username:'old',world:'world',scenario:'story'}));load();await login(w);w.document.querySelector('#import-world').click();await tick();db.rows[0].updated_at='2030-01-01T00:00:00.000Z';db.rows[0].data={...db.rows[0].data,otherDevice:true};w.document.querySelector('#post-input').value='Local post';w.document.querySelector('#publish').click();await tick();await tick();assert.equal(db.rows[0].data.otherDevice,true);assert.equal(db.rows[0].data.feed,undefined);assert.match(w.document.querySelector('#sync-status').textContent,/другом устройстве/);assert.ok(w.localStorage.getItem('kazahstagram-unsaved:user1:00000000-0000-4000-8000-000000000001'));assert.equal(db.generateCalls,0);
});

test('a failed write can be retried without losing or duplicating the post',async()=>{
  const {w,db,load}=harness();w.localStorage.setItem('kazahstagram-demo-v1',JSON.stringify({name:'Old',username:'old',world:'world',scenario:'story'}));load();await login(w);w.document.querySelector('#import-world').click();await tick();db.failSave=true;w.document.querySelector('#post-input').value='Retry';w.document.querySelector('#publish').click();await tick();assert.equal(w.document.querySelector('#retry-save').hidden,false);db.failSave=false;w.document.querySelector('#retry-save').click();await tick();assert.equal(db.rows[0].data.feed.filter(p=>p.isUser).length,1);assert.equal(w.localStorage.getItem('kazahstagram-unsaved:user1:00000000-0000-4000-8000-000000000001'),null);w.document.querySelector('#retry-reaction').click();await tick();await tick();assert.equal(db.rows[0].data.feed.filter(p=>p.isUser).length,1);assert.equal(db.rows[0].data.feed[0].text,'response');
});

test('post reactions can complete matching plot goals and keep old characters unlocked',async()=>{
  const {w,db,load}=harness();w.localStorage.setItem('kazahstagram-demo-v1',JSON.stringify({name:'Old',username:'old',world:'world',scenario:'story',characters:[{id:'legacy',name:'Legacy',username:'legacy',description:'friend'}]}));load();await login(w);w.document.querySelector('#import-world').click();await tick();w.document.querySelector('[data-view=messages]').click();assert.equal(w.document.querySelector('[data-character="0"]').disabled,false);w.document.querySelector('[data-view=goals]').click();w.document.querySelector('#generate-goals').click();await tick();await tick();db.autoGoal=true;w.document.querySelector('[data-view=feed]').click();w.document.querySelector('#post-input').value='Нашёл ключ';w.document.querySelector('#publish').click();await tick();await tick();assert.equal(db.rows[0].data.storyGoals.filter(g=>g.completed).length,1);assert.equal(db.rows[0].data.legacyUnlockedCount,1);
});
