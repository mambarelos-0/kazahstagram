const test = require('node:test');
const assert = require('node:assert/strict');
let handler;
const env = {SUPABASE_URL:'https://unit.invalid',SUPABASE_ANON_KEY:'public',SUPABASE_SERVICE_ROLE_KEY:'private',GEMINI_API_KEY:'test-key'};
global.Deno = {env:{get:key=>env[key]},serve:fn=>{handler=fn;}};
require('../supabase/functions/generate-feed/index.ts');
const base = {name:'Алия',world:'Город',scenario:'Тайна'};
let providerOutput, claimed = true, userAllowed = true;
global.fetch = async (url) => {
  if (url.endsWith('/auth/v1/user')) return userAllowed ? Response.json({id:'abc',is_anonymous:false}) : new Response(null,{status:401});
  if (url.includes('/rpc/')) return Response.json(claimed);
  if (url.includes('generativelanguage')) return Response.json({candidates:[{content:{parts:[{text:JSON.stringify(providerOutput)}]}}]});
  throw Error('Unexpected network call');
};
async function invoke(body, token = 'Bearer abc') { return handler(new Request('https://unit.invalid',{method:'POST',headers:{Authorization:token},body:JSON.stringify(body)})); }
test('auth, limit and validation are enforced', async () => {
  assert.equal((await invoke(base,'')).status,401);
  userAllowed=false; assert.equal((await invoke(base)).status,401); userAllowed=true;
  assert.equal((await invoke({...base,mode:'post'})).status,400);
  claimed=false; assert.equal((await invoke({...base,mode:'event'})).status,429); claimed=true;
});
test('start returns bounded characters and comments', async () => {
  providerOutput = {characters:[{name:'Ada',username:'@ada',description:'test',personality:'brave'}],posts:[{name:'Ada',username:'ada',text:'Welcome',comments:[{name:'B',username:'b',text:'Hi'}]}]};
  const r = await invoke({...base,mode:'start'}); assert.equal(r.status,200); const data=await r.json(); assert.equal(data.characters[0].username,'ada'); assert.equal(data.posts[0].comments[0].text,'Hi');
});
test('events and chat have separate schemas and bounded relationship changes', async () => {
  providerOutput = {event:{title:'Note',description:'What do you do?'}};
  assert.equal((await (await invoke({...base,mode:'event'})).json()).event.title,'Note');
  providerOutput = {reply:'Hello!',relationship_delta:200};
  assert.deepEqual(await (await invoke({...base,mode:'chat',text:'Hi'})).json(),{reply:'Hello!',relationship_delta:5});
});
test('legacy array posts and malformed model output are handled', async () => {
  providerOutput = [{name:'A',username:'a',text:'Hello'}]; assert.equal((await (await invoke({...base,text:'Hello'})).json()).posts.length,1);
  providerOutput = {posts:[]}; assert.equal((await invoke({...base,text:'Hello'})).status,502);
});

test('only known characters can affect relationships or write first', async () => {
  providerOutput = {posts:[{name:'A',username:'a',text:'Hi'}],relationship_changes:[{username:'ada',delta:-900},{username:'unknown',delta:5}],direct_message:{username:'unknown',text:'unsafe'}};
  const data = await (await invoke({...base,mode:'post',text:'hello',characters:[{name:'Ada',username:'ada',description:'friend'}]})).json();
  assert.deepEqual(data.relationship_changes,[{username:'ada',delta:-5}]); assert.equal(data.direct_message,null);
});
test('scenario mode requires a valid scenario response',async()=>{
  providerOutput={title:'Новый мир',scenario:'Сценарий'};const data=await (await invoke({...base,mode:'scenario'})).json();assert.equal(data.title,'Новый мир');
});
