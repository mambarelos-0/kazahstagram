// The browser supplies only world and request IDs. Story context comes from
// membership-checked RPC; private conversations are never included.
const origin='https://mambarelos-0.github.io';
const cors={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info','Access-Control-Allow-Methods':'POST, OPTIONS','Vary':'Origin'};
function reply(status:number, data:unknown){return new Response(JSON.stringify(data),{status,headers:{...cors,'Content-Type':'application/json','Cache-Control':'no-store'}});}
const uuid=(value:unknown)=>typeof value==='string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
Deno.serve(async (req:Request)=>{
 if(req.method==='OPTIONS')return new Response('ok',{headers:cors});
 if(req.method!=='POST')return reply(405,{error:'Метод не поддерживается.'});
 const url=Deno.env.get('SUPABASE_URL'),anon=Deno.env.get('SUPABASE_ANON_KEY'),service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
 if(!url||!anon||!service)return reply(503,{error:'Сервер не настроен.'});
 const authorization=req.headers.get('Authorization')||'';if(!/^Bearer [\w.-]+$/.test(authorization))return reply(401,{error:'Войди в аккаунт.'});
 let actor='', world='', client='', attempt='';
 const serviceRpc=async(name:string,body:unknown)=>{const r=await fetch(`${url}/rest/v1/rpc/${name}`,{method:'POST',headers:{apikey:service,Authorization:`Bearer ${service}`,'Content-Type':'application/json'},body:JSON.stringify(body)});if(!r.ok)throw new Error('Не удалось сохранить результат нейросети.');return r.status===204?null:r.json();};
 try{
   const userRes=await fetch(`${url}/auth/v1/user`,{headers:{apikey:anon,Authorization:authorization}});if(!userRes.ok)return reply(401,{error:'Вход истёк.'});
   const user=await userRes.json();if(!uuid(user.id)||user.is_anonymous)return reply(403,{error:'Нужен аккаунт игрока.'});actor=user.id;
   const text=await req.text();if(new TextEncoder().encode(text).length>1024)return reply(413,{error:'Слишком большой запрос.'});
   let data;try{data=JSON.parse(text);}catch{return reply(400,{error:'Неверный запрос.'});}
   if(!uuid(data?.world_id)||!uuid(data?.client_id))return reply(400,{error:'Неверный идентификатор мира или запроса.'});world=data.world_id;client=data.client_id;
   const ctxRes=await fetch(`${url}/rest/v1/rpc/kazahstagram_shared_ai_context`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({p_world_id:world})});
   if(!ctxRes.ok)return reply(503,{error:'Не удалось проверить общий мир.'});const context=await ctxRes.json();if(context?.error)return reply(403,{error:context.error});
   const params={p_world_id:world,p_actor_id:actor,p_client_id:client};const claim=await serviceRpc('kazahstagram_shared_ai_claim',params);
   if(claim?.error)return reply(403,{error:claim.error});if(claim?.status==='done')return reply(200,{status:'done'});if(claim?.status==='processing')return reply(409,{error:'Генерация ещё выполняется. Попробуй повторить через полторы минуты.'});
   if(claim?.status!=='claimed'||!uuid(claim.attempt_id))throw new Error('Не удалось начать генерацию.');attempt=claim.attempt_id;
   const generated=await fetch(`${url}/functions/v1/generate-feed`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({...context,mode:context.own_action?'post':'start',text:context.own_action || ''})});
   const output=await generated.json();if(!generated.ok || !Array.isArray(output.posts)){
     await serviceRpc('kazahstagram_shared_ai_fail',{...params,p_attempt_id:attempt});attempt='';
     return reply(generated.status===429?429:502,{error:typeof output?.error==='string'?output.error:'Не удалось создать посты.'});
   }
   const result=await serviceRpc('kazahstagram_shared_ai_finish',{...params,p_attempt_id:attempt,p_posts:output.posts});attempt='';
   if(result?.error)return reply(502,{error:result.error});if(result?.status!=='done')return reply(502,{error:'Сохранение не подтверждено. Повтори запрос.'});return reply(200,{status:'done'});
 }catch(e){
   if(attempt)try{await serviceRpc('kazahstagram_shared_ai_fail',{p_world_id:world,p_actor_id:actor,p_client_id:client,p_attempt_id:attempt});}catch{}
   console.error('Shared generation failed');return reply(502,{error:'Не удалось завершить генерацию. Повтори запрос: уже сохранённые посты не продублируются.'});
 }
});
