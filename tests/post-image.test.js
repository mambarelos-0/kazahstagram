const test=require('node:test');const assert=require('node:assert/strict');
let handler,mode='ok',requests=[];
const actor='11111111-1111-4111-8111-111111111111',world='22222222-2222-4222-8222-222222222222',post='33333333-3333-4333-8333-333333333333',job='44444444-4444-4444-8444-444444444444',path=`single/${world}/${job}.jpg`;
const env={SUPABASE_URL:'https://unit.invalid',SUPABASE_ANON_KEY:'anon',SUPABASE_SERVICE_ROLE_KEY:'service',GEMINI_API_KEY:'gemini',CLOUDFLARE_API_TOKEN:'cloudflare-secret',CLOUDFLARE_ACCOUNT_ID:'0123456789abcdef0123456789abcdef',GEMINI_MODEL:'gemini-test',IMAGE_CLEANUP_TOKEN:'this-is-a-long-random-cleanup-token-12345'};
global.Deno={env:{get:k=>env[k]},serve:fn=>handler=fn};require('../supabase/functions/post-image/index.ts');
global.fetch=async(url,opt={})=>{const data=typeof opt.body==='string'?JSON.parse(opt.body):null;requests.push({url,opt,data});
 if(url.endsWith('/auth/v1/user'))return mode==='unauthorized'?new Response(null,{status:401}):Response.json({id:actor,is_anonymous:false});
 if(url.endsWith('/kazahstagram_upload_claim'))return Response.json(mode==='forbidden'?{error:'Пост недоступен.'}:{status:'claimed',id:job,path});
 if(url.endsWith('/kazahstagram_upload_finish')||url.endsWith('/kazahstagram_image_describe_set'))return new Response(null,{status:204});
 if(url.endsWith('/kazahstagram_image_describe_claim'))return Response.json(true);
 if(url.endsWith('/kazahstagram_image_claim'))return Response.json(mode==='limit'?{status:'limit'}:mode==='forbidden'?{error:'Пост недоступен.'}:{status:'claimed',id:job,path,text:'Кот на прогулке'});
 if(url.endsWith('/kazahstagram_image_finish_outcome'))return new Response(null,{status:204});
 if(url.endsWith('/kazahstagram_image_list'))return Response.json(mode==='forbidden'?{error:'Мир недоступен.'}:[{id:job,post_id:post,path}]);
 if(url.endsWith('/kazahstagram_image_cleanup_candidates')||url.endsWith('/kazahstagram_image_gc_candidates'))return Response.json([]);
 if(url.includes('/storage/v1/object/sign/'))return Response.json({signedURL:`/object/sign/kazahstagram-post-images/${path}?token=short`});
 if(url.includes('/storage/v1/object/kazahstagram-post-images/')&&opt.method!=='POST')return new Response(Uint8Array.from([255,216,255,0,0,0,0,0,0,0,0,1]),{status:200});
 if(url.includes('/storage/v1/object/kazahstagram-post-images/'))return Response.json({Key:path});
 if(url.includes('generativelanguage.googleapis.com'))return Response.json({candidates:[{content:{parts:[{text:JSON.stringify({prompt:'Кот гуляет в парке'})}]}}]});
 if(url.includes('api.cloudflare.com')&&mode==='auth-fail')return Response.json({secret:'hidden'},{status:403});
 if(url.includes('api.cloudflare.com')&&mode==='network-fail')throw Error('secret in network error');
 if(url.includes('api.cloudflare.com')&&mode==='invalid-image')return Response.json({secret:'must not leak',data:[]});
 if(url.includes('api.cloudflare.com'))return mode==='provider-fail'?Response.json({secret:'must not leak'},{status:503}):Response.json({result:{image:Buffer.from([255,216,255,0,0,0,0,0,0,0,0,0,1]).toString('base64')}});
 throw Error('Unexpected '+url);
};
async function run(body,token='user'){requests=[];return handler(new Request('https://unit.invalid',{method:'POST',headers:{Authorization:'Bearer '+token},body:JSON.stringify(body)}));}
test('photo generation uses stored post, private service credentials, and no retries',async()=>{
 mode='ok';const r=await run({action:'start',world_type:'single',world_id:world,post_id:post,text:'FAKE'});assert.equal(r.status,200);assert.equal((await r.json()).status,'done');const prompt=requests.find(x=>x.url.includes('generativelanguage'));assert.match(prompt.data.contents[0].parts[0].text,/Кот на прогулке/);assert.doesNotMatch(prompt.data.contents[0].parts[0].text,/FAKE/);const ya=requests.filter(x=>x.url.includes('api.cloudflare.com'));assert.equal(ya.length,1);assert.equal(ya[0].opt.headers.Authorization,'Bearer cloudflare-secret');assert.match(ya[0].data.prompt,/Кот гуляет в парке/);assert.match(ya[0].data.prompt,/no plastic or waxy skin/);assert.match(prompt.data.contents[0].parts[0].text,/сам автор поста/);assert.equal(requests.find(x=>x.url.endsWith('kazahstagram_image_finish_outcome')).data.p_success,true);
 mode='provider-fail';const bad=await run({action:'start',world_type:'single',world_id:world,post_id:post});assert.equal(bad.status,502);assert.doesNotMatch(await bad.text(),/secret|cloudflare-secret/);assert.equal(requests.filter(x=>x.url.includes('api.cloudflare.com')).length,1);assert.equal(requests.find(x=>x.url.endsWith('kazahstagram_image_finish_outcome')).data.p_success,false);
});
test('photo listing is authorized, signs private images, and respects quota and disabled config',async()=>{
 mode='ok';let r=await run({action:'list',world_type:'single',world_id:world});assert.equal(r.status,200);let result=await r.json();assert.match(result.images[0].url,/\/storage\/v1\/object\/sign\//);assert.equal(requests.find(x=>x.url.endsWith('kazahstagram_image_list')).opt.headers.Authorization,'Bearer user');
 mode='forbidden';assert.equal((await run({action:'list',world_type:'single',world_id:world})).status,403);mode='limit';assert.equal((await (await run({action:'start',world_type:'single',world_id:world,post_id:post})).json()).status,'limit');assert.equal(requests.some(x=>x.url.includes('api.cloudflare.com')),false);
 mode='ok';delete env.CLOUDFLARE_API_TOKEN;assert.equal((await (await run({action:'start',world_type:'single',world_id:world,post_id:post})).json()).status,'disabled');env.CLOUDFLARE_API_TOKEN='cloudflare-secret';mode='unauthorized';assert.equal((await run({action:'list',world_type:'single',world_id:world})).status,401);
});
test('global image cleanup is only reachable with service credential',async()=>{
 mode='ok';const r=await run({},env.IMAGE_CLEANUP_TOKEN);assert.equal(r.status,200);assert.equal((await r.json()).deleted,0);assert.ok(requests.some(x=>x.url.endsWith('kazahstagram_image_gc_candidates')));assert.equal(requests.some(x=>x.url.endsWith('/auth/v1/user')),false);
});
test('diagnostics identify the failed provider without exposing credentials',async()=>{
 mode='provider-fail';const r=await run({action:'start',world_type:'single',world_id:world,post_id:post});const data=await r.json();assert.equal(data.stage,'image');assert.equal(data.category,'http_error');assert.equal(data.provider_status,503);assert.match(data.error,/Cloudflare.*503/);assert.doesNotMatch(JSON.stringify(data),/cloudflare-secret/);
});

test('image diagnostic distinguishes absent response from invalid HTTP 200 without secrets',async()=>{
 for(const [m,category,status] of [['network-fail','no_response',undefined],['invalid-image','invalid_response',200]]){mode=m;const r=await run({action:'start',world_type:'single',world_id:world,post_id:post});const data=await r.json();assert.equal(data.category,category);assert.equal(data.provider_status,status);assert.doesNotMatch(JSON.stringify(data),/secret|Кот|cloudflare-secret/);assert.equal(requests.filter(x=>x.url.includes('api.cloudflare.com')).length,1);assert.equal(requests.find(x=>x.url.endsWith('kazahstagram_image_finish_outcome')).data.p_success,false);}
});

test('only certain failures release photo quota; timeouts and server errors remain reserved',async()=>{
 for(const [m,definite] of [['auth-fail',true],['provider-fail',false],['network-fail',false],['invalid-image',false]]){mode=m;await run({action:'start',world_type:'single',world_id:world,post_id:post});const finish=requests.find(x=>x.url.endsWith('kazahstagram_image_finish_outcome'));assert.equal(finish.data.p_definite_failure,definite,m);}
});
test('player upload validates JPEG and uses ownership claim without spending generation quota',async()=>{
 mode='ok';const image=Buffer.from([255,216,255,0,0,0,0,0,0,0,0,1]).toString('base64');const r=await run({action:'upload',world_type:'single',world_id:world,post_id:post,image});assert.equal(r.status,200);assert.equal((await r.json()).status,'done');assert.ok(requests.some(x=>x.url.endsWith('kazahstagram_upload_claim')));assert.ok(requests.some(x=>x.url.endsWith('kazahstagram_upload_finish')&&x.data.p_success));assert.equal(requests.some(x=>x.url.endsWith('kazahstagram_image_claim')),false);assert.equal(requests.some(x=>x.url.includes('api.cloudflare.com')),false);
 assert.equal((await run({action:'upload',world_type:'single',world_id:world,post_id:post,image:Buffer.from('not a jpeg!').toString('base64')})).status,400);mode='forbidden';assert.equal((await run({action:'upload',world_type:'single',world_id:world,post_id:post,image})).status,403);assert.equal(requests.some(x=>x.url.includes('/storage/v1/object/')),false);
});
test('recognition requires world access and a bounded server-side claim',async()=>{
 mode='ok';const r=await run({action:'describe',world_type:'single',world_id:world,post_id:post});assert.equal(r.status,200);assert.equal(requests.find(x=>x.url.endsWith('kazahstagram_image_list')).opt.headers.Authorization,'Bearer user');assert.ok(requests.some(x=>x.url.endsWith('kazahstagram_image_describe_claim')));const vision=requests.find(x=>x.url.includes('generativelanguage'));assert.equal(vision.data.contents[0].parts[1].inline_data.mime_type,'image/jpeg');assert.ok(requests.some(x=>x.url.endsWith('kazahstagram_image_describe_set')));mode='forbidden';assert.equal((await run({action:'describe',world_type:'single',world_id:world,post_id:post})).status,403);assert.equal(requests.some(x=>x.url.includes('generativelanguage')),false);
});
