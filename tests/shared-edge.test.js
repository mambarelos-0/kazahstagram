const test=require('node:test');const assert=require('node:assert/strict');
let handler,mode='ok',requests=[];
const actor='11111111-1111-4111-8111-111111111111',world='22222222-2222-4222-8222-222222222222',client='33333333-3333-4333-8333-333333333333',attempt='44444444-4444-4444-8444-444444444444';
global.Deno={env:{get:k=>({SUPABASE_URL:'https://unit.invalid',SUPABASE_ANON_KEY:'public',SUPABASE_SERVICE_ROLE_KEY:'service'})[k]},serve:fn=>handler=fn};
require('../supabase/functions/shared-generate/index.ts');
global.fetch=async(url,opt={})=>{const data=opt.body?JSON.parse(opt.body):null;requests.push({url,data,headers:opt.headers});
 if(url.endsWith('/auth/v1/user'))return mode==='unauthorized'?new Response(null,{status:401}):Response.json({id:actor,is_anonymous:false});
 if(url.endsWith('/kazahstagram_shared_ai_context'))return Response.json(mode==='outsider'?{error:'Мир недоступен.'}:{name:'Алия',username:'aliya',bio:'звезда',world:'Мир',scenario:'История',own_action:'Недавний пост',recent:[],accounts:[]});
 if(url.endsWith('/kazahstagram_shared_ai_claim'))return Response.json(mode==='done'?{status:'done'}:mode==='running'?{status:'processing'}:{status:'claimed',attempt_id:attempt});
 if(url.endsWith('/functions/v1/generate-feed'))return mode==='quota'?Response.json({error:'Лимит'},{status:429}):Response.json({posts:[{name:'Бот',username:'bot',text:'Пост'}]});
 if(url.endsWith('/kazahstagram_shared_ai_finish'))return Response.json({status:'done'});
 if(url.endsWith('/kazahstagram_shared_ai_fail'))return new Response(null,{status:204});throw Error('Unexpected network '+url);
};
async function run(body={world_id:world,client_id:client}){requests=[];return handler(new Request('https://unit.invalid',{method:'POST',headers:{Authorization:'Bearer token'},body:JSON.stringify(body)}));}
test('shared AI authenticates and retrieves context from server, not client private data',async()=>{
 mode='outsider';assert.equal((await run()).status,403);assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);
 mode='ok';assert.equal((await run({world_id:world,client_id:client,scenario:'FAKE',private:'secret'})).status,200);
 const generated=requests.find(r=>r.url.endsWith('generate-feed'));assert.equal(generated.data.scenario,'История');assert.equal(generated.data.mode,'post');assert.equal(generated.data.text,'Недавний пост');assert.equal(generated.data.private,undefined);assert.equal(generated.headers.Authorization,'Bearer token');
 const finish=requests.find(r=>r.url.endsWith('shared_ai_finish'));assert.equal(finish.data.p_actor_id,actor);assert.equal(finish.data.p_attempt_id,attempt);assert.equal(finish.headers.Authorization,'Bearer service');
});
test('shared AI avoids repeat generation for completed or running batches and releases quota failures',async()=>{
 mode='done';assert.equal((await run()).status,200);assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);
 mode='running';assert.equal((await run()).status,409);assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);
 mode='quota';assert.equal((await run()).status,429);assert.ok(requests.some(r=>r.url.endsWith('shared_ai_fail')));
 mode='unauthorized';assert.equal((await run()).status,401);
});
