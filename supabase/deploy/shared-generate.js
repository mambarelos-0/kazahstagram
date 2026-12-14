// Story context is loaded through membership-checked RPC; private conversations are never included.
const origin='https://mambarelos-0.github.io';
const cors={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info','Access-Control-Allow-Methods':'POST, OPTIONS','Vary':'Origin'};
function reply(status       , data        ){return new Response(JSON.stringify(data),{status,headers:{...cors,'Content-Type':'application/json','Cache-Control':'no-store'}});}
const uuid=(value        )=>typeof value==='string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
Deno.serve(async (req        )=>{
 if(req.method==='OPTIONS')return new Response('ok',{headers:cors});
 if(req.method!=='POST')return reply(405,{error:'Метод не поддерживается.'});
 const url=Deno.env.get('SUPABASE_URL'),anon=Deno.env.get('SUPABASE_ANON_KEY'),service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
 if(!url||!anon||!service)return reply(503,{error:'Сервер не настроен.'});
 const authorization=req.headers.get('Authorization')||'';if(!/^Bearer [\w.-]+$/.test(authorization))return reply(401,{error:'Войди в аккаунт.'});
 let actor='', world='', client='', attempt='', relAttempt='', postId='', responseComment='', eventJob='', goalTask=false, commentTask=false;
 const serviceRpc=async(name       ,body        )=>{const r=await fetch(`${url}/rest/v1/rpc/${name}`,{method:'POST',headers:{apikey:service,Authorization:`Bearer ${service}`,'Content-Type':'application/json'},body:JSON.stringify(body)});if(!r.ok)throw new Error('Не удалось сохранить результат нейросети.');return r.status===204?null:r.json();};
 try{
   const userRes=await fetch(`${url}/auth/v1/user`,{headers:{apikey:anon,Authorization:authorization}});if(!userRes.ok)return reply(401,{error:'Вход истёк.'});
   const user=await userRes.json();if(!uuid(user.id)||user.is_anonymous)return reply(403,{error:'Нужен аккаунт игрока.'});actor=user.id;
   const text=await req.text();if(new TextEncoder().encode(text).length>12000)return reply(413,{error:'Слишком большой запрос.'});
   let data;try{data=JSON.parse(text);}catch{return reply(400,{error:'Неверный запрос.'});}
   if(!uuid(data?.world_id)||!uuid(data?.client_id))return reply(400,{error:'Неверный идентификатор мира или запроса.'});world=data.world_id;client=data.client_id;
   const ctxRes=await fetch(`${url}/rest/v1/rpc/kazahstagram_shared_ai_context`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({p_world_id:world})});
   if(!ctxRes.ok)return reply(503,{error:'Не удалось проверить общий мир.'});const context=await ctxRes.json();if(context?.error)return reply(403,{error:context.error});
   const params={p_world_id:world,p_actor_id:actor,p_client_id:client};
   const loadProgress=async()=>{const headers={apikey:anon,Authorization:authorization,'Content-Type':'application/json'};const body=JSON.stringify({p_world_id:world});const [a,b]=await Promise.all([fetch(`${url}/rest/v1/rpc/kazahstagram_shared_goals_list`,{method:'POST',headers,body}),fetch(`${url}/rest/v1/rpc/kazahstagram_shared_goal_actions_by_goal`,{method:'POST',headers,body})]);if(!a.ok||!b.ok)throw Error('Не удалось загрузить действия.');const g=await a.json(),activity=await b.json();if(!Array.isArray(g?.current)||!activity||Array.isArray(activity)||typeof activity!=='object'||activity.error)throw Error('Не удалось загрузить цели.');return {goals:g.current,goal_activity_by_goal:activity};};
   const evaluateProgress=async(progress    )=>{const eligible=progress.goals.filter((g    )=>!g.completed&&Array.isArray(progress.goal_activity_by_goal[g.id])&&progress.goal_activity_by_goal[g.id].length);if(!eligible.length)return [];try{const r=await fetch(`${url}/functions/v1/generate-feed`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({name:context.name,world:context.world,scenario:context.scenario,mode:'goal_progress',...progress})});if(!r.ok)return [];const o=await r.json();return Array.isArray(o.goal_updates)?o.goal_updates.filter((g    )=>eligible.some((known    )=>known.id===g?.id&&typeof g?.evidence==='string'&&progress.goal_activity_by_goal[known.id].includes(g.evidence))):[];}catch{return [];}};
   if(data.task==='event_outcome'){
     if(!uuid(data.event_id))return reply(400,{error:'Неверное событие.'});eventJob=data.event_id;
     const eventParams={p_world_id:world,p_event_id:eventJob,p_actor_id:actor};const job=await serviceRpc('kazahstagram_shared_event_relationship_claim',eventParams);
     if(job?.error)return reply(403,{error:job.error});if(job?.status==='done')return reply(200,{status:'done'});if(job?.status==='processing')return reply(409,{error:'Оценка отношений уже выполняется. Попробуй позже.'});
     if(job?.status!=='claimed'||!uuid(job.attempt_id))throw Error('Не удалось оценить отношения.');attempt=job.attempt_id;
     const charsRes=await fetch(`${url}/rest/v1/rpc/kazahstagram_shared_ai_characters_list`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({p_world_id:world})});
     if(!charsRes.ok)throw Error('Не удалось загрузить персонажей.');const characters=await charsRes.json();if(!Array.isArray(characters))throw Error('Не удалось загрузить персонажей.');
     let changes=[];
     if(characters.length){const generated=await fetch(`${url}/functions/v1/generate-feed`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({...context,mode:'event_outcome',characters,event:`${String(job.title).slice(0,100)}: ${String(job.description).slice(0,570)}`,text:String(job.answer).slice(0,1800)})});const output=await generated.json();if(!generated.ok||!Array.isArray(output.relationship_changes)){await serviceRpc('kazahstagram_shared_event_relationship_fail',{...eventParams,p_attempt_id:attempt});attempt='';return reply(generated.status===429?429:502,{error:typeof output?.error==='string'?output.error:'Не удалось оценить отношения.'});}changes=output.relationship_changes;}
     const result=await serviceRpc('kazahstagram_shared_event_relationship_finish',{...eventParams,p_attempt_id:attempt,p_changes:changes});if(result?.status!=='done'){await serviceRpc('kazahstagram_shared_event_relationship_fail',{...eventParams,p_attempt_id:attempt});attempt='';return reply(502,{error:result?.error||'Не удалось сохранить отношения.'});}attempt='';return reply(200,{status:'done'});
   }
   if(data.task==='avatars'){
     const r=await fetch(`${url}/rest/v1/rpc/kazahstagram_shared_avatar_candidates`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({p_world_id:world})});
     if(!r.ok)return reply(503,{error:'Не удалось загрузить аккаунты.'});const candidates=await r.json();if(!Array.isArray(candidates))return reply(403,{error:candidates?.error||'Мир недоступен.'});
     if(!candidates.length)return reply(200,{status:'done',processed:0,remaining:false});
     const generated=await fetch(`${url}/functions/v1/generate-feed`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({...context,mode:'avatar_selection',accounts:candidates,characters:[]})});
     const output=await generated.json();if(!generated.ok||!Array.isArray(output.avatars))return reply(generated.status===429?429:502,{error:typeof output?.error==='string'?output.error:'Не удалось подобрать аватары.'});
     const allowed=new Set(candidates.map((a    )=>String(a.username).toLowerCase()));const choices=output.avatars.filter((a    )=>allowed.has(String(a?.username||'').toLowerCase()));
     const result=await serviceRpc('kazahstagram_shared_avatar_finish',{p_world_id:world,p_actor_id:actor,p_avatars:choices});if(result?.status!=='done')return reply(502,{error:result?.error||'Не удалось сохранить аватары.'});
     return reply(200,{status:'done',processed:result.processed,remaining:candidates.length===20 || choices.length<candidates.length});
   }
   if(data.task==='pinned_comments'){
     if(!uuid(data.post_id))return reply(400,{error:'Неверный пост.'});const pinParams={p_world_id:world,p_actor_id:actor,p_source_id:data.post_id};const job=await serviceRpc('kazahstagram_pinned_reply_claim',pinParams);if(job?.error)return reply(403,{error:job.error});if(job?.status!=='claimed')return reply(200,{status:job?.status||'skipped'});
     let photoDescription='';try{const r=await fetch(`${url}/functions/v1/post-image`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({action:'describe',world_type:'shared',world_id:world,post_id:job.post_id}),signal:AbortSignal.timeout(30000)});if(r.ok)photoDescription=String((await r.json())?.description||'').slice(0,1000);}catch{}
     let comments=[];try{const r=await fetch(`${url}/functions/v1/generate-feed`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({...context,mode:'comments',photo_description:photoDescription,post_author:{name:job.name,username:job.username,is_player:true},text:String(job.text||'').slice(0,1800),comment_count:job.count})});const output=await r.json();if(r.ok&&Array.isArray(output.comments))comments=output.comments.slice(0,job.count);}catch{}
     await serviceRpc('kazahstagram_pinned_reply_finish',{...pinParams,p_comments:comments});return reply(200,{status:'done'});
   }
   if(data.task==='comments'){
     commentTask=true;if(!uuid(data.post_id))return reply(400,{error:'Неверный пост.'});postId=data.post_id;
     const postRes=await fetch(`${url}/rest/v1/rpc/kazahstagram_shared_comment_context`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({p_world_id:world,p_post_id:postId})});
     if(!postRes.ok)return reply(503,{error:'Не удалось загрузить пост.'});const post=await postRes.json();if(post?.error)return reply(403,{error:post.error});
     const commentParams={p_world_id:world,p_post_id:postId,p_actor_id:actor};const job=await serviceRpc('kazahstagram_shared_comment_ai_claim',commentParams);
     if(job?.error)return reply(403,{error:job.error});if(job?.status==='done')return reply(200,{status:'done'});if(job?.status==='processing')return reply(409,{error:'Комментарии уже создаются. Обнови обсуждение немного позже.'});
     if(job?.status!=='claimed'||!uuid(job.attempt_id))throw new Error('Не удалось начать создание комментариев.');attempt=job.attempt_id;
     const content=`${String(post.name||'').slice(0,60)} @${String(post.username||'').slice(0,40)}: ${String(post.text||'').slice(0,1800)}`;
     let photoDescription='';try{const photo=await fetch(`${url}/functions/v1/post-image`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({action:'describe',world_type:'shared',world_id:world,post_id:postId}),signal:AbortSignal.timeout(30000)});if(photo.ok)photoDescription=String((await photo.json())?.description||'').slice(0,1000);}catch{/* Comments remain available if vision is unavailable. */}
     const generated=await fetch(`${url}/functions/v1/generate-feed`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({...context,photo_description:photoDescription,mode:'comments',post_author:{name:post.name,username:post.username,is_player:String(post.username||'').toLowerCase()===String(context.username||'').toLowerCase()},text:content,comment_count:Math.max(1,Math.min(25,Number(post.comment_target)||5))})});
     const output=await generated.json();if(!generated.ok || !Array.isArray(output.comments)){await serviceRpc('kazahstagram_shared_comment_ai_fail',{...commentParams,p_attempt_id:attempt});attempt='';return reply(generated.status===429?429:502,{error:typeof output?.error==='string'?output.error:'Не удалось создать комментарии.'});}
     const result=await serviceRpc('kazahstagram_shared_comment_ai_finish',{...commentParams,p_attempt_id:attempt,p_comments:output.comments});
     if(result?.error){await serviceRpc('kazahstagram_shared_comment_ai_fail',{...commentParams,p_attempt_id:attempt});attempt='';return reply(502,{error:result.error});}attempt='';
     if(result?.status!=='done')return reply(502,{error:'Сохранение не подтверждено.'});return reply(200,{status:'done'});
   }
   if(data.task==='comment_reply'){
     if(!uuid(data.comment_id))return reply(400,{error:'Неверный комментарий.'});responseComment=data.comment_id;
     const responseParams={p_world_id:world,p_comment_id:responseComment,p_actor_id:actor};const job=await serviceRpc('kazahstagram_shared_comment_response_claim',responseParams);
     if(job?.error)return reply(403,{error:job.error});if(job?.status==='done')return reply(200,{status:'done'});if(job?.status==='processing')return reply(409,{error:'Ответы уже создаются. Попробуй повторить позже.'});
     if(job?.status!=='claimed'||!uuid(job.attempt_id)||!uuid(job.post_id))throw new Error('Не удалось начать создание ответов.');attempt=job.attempt_id;
     const userRpc=async(name       ,body        )=>{const r=await fetch(`${url}/rest/v1/rpc/${name}`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify(body)});if(!r.ok)throw new Error('Не удалось загрузить обсуждение.');const result=await r.json();if(result?.error)throw new Error('Обсуждение недоступно.');return result;};
     const [post,history,progress]=await Promise.all([userRpc('kazahstagram_shared_comment_context',{p_world_id:world,p_post_id:job.post_id}),userRpc('kazahstagram_shared_comments_list',{p_world_id:world,p_post_id:job.post_id}),loadProgress()]);if(!Array.isArray(history))throw new Error('Не удалось загрузить обсуждение.');
     const content=`Пост @${String(post.username||'').slice(0,40)}: ${String(post.text||'').slice(0,1300)}. Комментарий @${String(context.username||'').slice(0,40)}: ${String(job.text||'').slice(0,600)}`.slice(0,2000);
     const generated=await fetch(`${url}/functions/v1/generate-feed`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({...context,goals:[],goal_activity:[],mode:'comment_reply',post_author:{name:post.name,username:post.username,is_player:String(post.username||'').toLowerCase()===String(context.username||'').toLowerCase()},text:content,comment_history:history.slice(-12)})});
     const output=await generated.json();if(!generated.ok||!Array.isArray(output.comments)){await serviceRpc('kazahstagram_shared_comment_response_fail',{...responseParams,p_attempt_id:attempt});attempt='';return reply(generated.status===429?429:502,{error:typeof output?.error==='string'?output.error:'Не удалось создать ответы.'});}
     const autoUpdates=await evaluateProgress(progress);const result=await serviceRpc('kazahstagram_shared_comment_finish_progress',{...responseParams,p_attempt_id:attempt,p_comments:output.comments,p_goal_updates:autoUpdates});if(result?.error){await serviceRpc('kazahstagram_shared_comment_response_fail',{...responseParams,p_attempt_id:attempt});attempt='';return reply(502,{error:result.error});}attempt='';return result?.status==='done'?reply(200,{status:'done'}):reply(502,{error:'Сохранение не подтверждено.'});
   }
   if(data.task==='goals' || data.task==='goal_check'){
     goalTask=true;
     if(typeof data.replace !== 'boolean' || (data.task==='goal_check' && (!uuid(data.target_id) || typeof data.evidence!=='string' || data.evidence.length>2000)) || (data.task==='goals' && (data.target_id!=null || data.evidence))) return reply(400,{error:'Неверный запрос цели.'});
     const goalParams={...params,p_kind:data.task==='goals'?'generate':'check',p_target_id:data.task==='goal_check'?data.target_id:null,p_evidence:data.task==='goal_check'?(data.evidence.trim()||'Проверь сохранённые действия.'):'',p_replace:data.replace};
     const job=await serviceRpc('kazahstagram_shared_goal_claim',goalParams);
     if(job?.error)return reply(400,{error:job.error});if(job?.status==='done')return reply(200,{status:'done'});if(job?.status==='processing')return reply(409,{error:'Запрос ещё выполняется. Попробуй повторить через полторы минуты.'});
     if(job?.status!=='claimed'||!uuid(job.attempt_id))throw new Error('Не удалось начать проверку целей.');attempt=job.attempt_id;
     const goalRes=await fetch(`${url}/rest/v1/rpc/kazahstagram_shared_goals_list`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({p_world_id:world})});
     if(!goalRes.ok)throw new Error('Не удалось загрузить цели.');const goalData=await goalRes.json();if(!Array.isArray(goalData?.current))throw new Error('Не удалось загрузить цели.');
     // These RPCs return only this member's events and characters. Human DMs
     // never enter the model context. Limit personal history to recent answers.
     const personalRpc=async(name       )=>{const r=await fetch(`${url}/rest/v1/rpc/${name}`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({p_world_id:world})});if(!r.ok)throw new Error('Не удалось загрузить личную историю.');const result=await r.json();if(!Array.isArray(result))throw new Error('Не удалось загрузить личную историю.');return result;};
     const [events,characters,progress]=await Promise.all([personalRpc('kazahstagram_shared_events'),personalRpc('kazahstagram_shared_ai_characters_list'),loadProgress()]);const goal_activity=data.task==='goal_check'?(progress.goal_activity_by_goal[data.target_id]||[]):[];
     const personalRecent=events.filter((e    )=>typeof e.answer==='string' && e.answer.trim()).slice(0,3).map((e    )=>({name:'Личное событие',text:`${String(e.title||'').slice(0,100)}: ${String(e.answer).slice(0,350)}`}));
     const recent=[...personalRecent,...(Array.isArray(context.recent)?context.recent:[])].slice(0,6);
     if(data.task==='goal_check'&&!goal_activity.length){const result=await serviceRpc('kazahstagram_shared_goal_finish',{...params,p_attempt_id:attempt,p_result:{completed:false,reason:'Пока нет сохранённых действий после появления цели.'}});attempt='';return result?.status==='done'?reply(200,{status:'done'}):reply(502,{error:'Не удалось сохранить проверку.'});}
     const goalRequest=data.task==='goals'?{mode:'goals',goal_count:job.goal_count}:{mode:'goal_check',target_goal:job.target_goal,text:job.evidence,require_evidence:true};
     const generated=await fetch(`${url}/functions/v1/generate-feed`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({...context,recent:data.task==='goal_check'?[]:recent,characters,goal_activity,goals:goalData.current,...goalRequest})});
     const output=await generated.json();if(!generated.ok){await serviceRpc('kazahstagram_shared_goal_fail',{...params,p_attempt_id:attempt});attempt='';return reply(generated.status===429?429:502,{error:typeof output?.error==='string'?output.error:'Не удалось обработать цель.'});}
     const result=await serviceRpc('kazahstagram_shared_goal_finish',{...params,p_attempt_id:attempt,p_result:output});
     if(result?.error){await serviceRpc('kazahstagram_shared_goal_fail',{...params,p_attempt_id:attempt});attempt='';return reply(502,{error:result.error});}
     attempt='';if(result?.status!=='done')return reply(502,{error:'Сохранение не подтверждено. Повтори запрос.'});return reply(200,{status:'done'});
   }
   if(data.task != null && data.task!=='feed')return reply(400,{error:'Неверный тип запроса.'});
   let action=context.own_action || '', fromEvent=false;
   if(data.event_id!=null){
     if(!uuid(data.event_id)||data.event_id!==client)return reply(400,{error:'Неверный идентификатор события.'});
     const eventRes=await fetch(`${url}/rest/v1/rpc/kazahstagram_shared_event_for_feed`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({p_world_id:world,p_event_id:data.event_id})});
     const event=await eventRes.json();
     if(!eventRes.ok||!event?.published||!event?.answer)return reply(403,{error:'Сначала опубликуй ответ на событие.'});
     action=`Событие «${String(event.title).slice(0,100)}»: ${String(event.description).slice(0,650)}. Решение игрока: ${String(event.answer).slice(0,1100)}`;fromEvent=true;
   }
   const charsRes=await fetch(`${url}/rest/v1/rpc/kazahstagram_shared_ai_characters_list`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({p_world_id:world})});
   if(!charsRes.ok)throw Error('Не удалось загрузить персонажей.');const characters=await charsRes.json();if(!Array.isArray(characters))throw Error('Не удалось загрузить персонажей.');
   // Put less recently seen characters first so authorship rotates naturally.
   const recentAuthors=Array.isArray(context.recent)?context.recent:[];characters.sort((a    ,b    )=>recentAuthors.filter((p    )=>String(p?.username||'').toLowerCase()===String(a.username||'').toLowerCase()).length-recentAuthors.filter((p    )=>String(p?.username||'').toLowerCase()===String(b.username||'').toLowerCase()).length || Math.random()-.5);
   const historyRes=await fetch(`${url}/rest/v1/rpc/kazahstagram_shared_history`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({p_world_id:world})});
   if(!historyRes.ok)throw Error('Не удалось загрузить историю мира.');const history=await historyRes.json();if(!Array.isArray(history))throw Error('Не удалось загрузить историю мира.');
   // Only previously published answers can influence the shared public feed.
   const story_memory=history.filter((e    )=>e.published===true).slice(0,8).map((e    )=>`${String(e.author).slice(0,60)}: ${e.is_public_event ? String(e.title||'').slice(0,80)+': '+String(e.description||'').slice(0,100)+' · ' : ''}${String(e.answer).slice(0,150)}`);
   const progress=await loadProgress();
   // Vary the visible candidates without altering the stored chronological feed.
   if(Array.isArray(context.accounts))context.accounts.sort(()=>Math.random()-.5);
   const claim=await serviceRpc('kazahstagram_shared_ai_claim',params);
   if(claim?.error)return reply(403,{error:claim.error});if(claim?.status==='done')return reply(200,{status:'done'});if(claim?.status==='processing')return reply(409,{error:'Генерация ещё выполняется. Попробуй повторить через полторы минуты.'});
   if(claim?.status!=='claimed'||!uuid(claim.attempt_id))throw new Error('Не удалось начать генерацию.');attempt=claim.attempt_id;
   if(fromEvent){const relation=await serviceRpc('kazahstagram_shared_event_relationship_claim',{p_world_id:world,p_event_id:client,p_actor_id:actor});if(relation?.status==='processing')throw Error('Оценка отношений ещё выполняется.');if(relation?.status==='claimed'&&uuid(relation.attempt_id))relAttempt=relation.attempt_id;else if(relation?.status!=='done')throw Error('Не удалось оценить отношения.');}
   const generated=await fetch(`${url}/functions/v1/generate-feed`,{method:'POST',headers:{apikey:anon,Authorization:authorization,'Content-Type':'application/json'},body:JSON.stringify({...context,goals:[],goal_activity:[],characters,story_memory,mode:action?'post':'start',text:action,fromEvent})});
   const output=await generated.json();if(!generated.ok || !Array.isArray(output.posts)){
     if(relAttempt){await serviceRpc('kazahstagram_shared_event_relationship_fail',{p_world_id:world,p_event_id:client,p_actor_id:actor,p_attempt_id:relAttempt});relAttempt='';}await serviceRpc('kazahstagram_shared_ai_fail',{...params,p_attempt_id:attempt});attempt='';
     return reply(generated.status===429?429:502,{error:typeof output?.error==='string'?output.error:'Не удалось создать посты.'});
   }
   const virality=Number.isFinite(Number(output.virality))?Number(output.virality):1;const first=Array.isArray(output.new_followers)?String(output.new_followers[0]||'').toLowerCase():'';const named=[...(Array.isArray(context.accounts)?context.accounts:[]),...characters].find((a    )=>!a.is_player&&String(a.username||'').toLowerCase()===first);const followerName=first&&named?String(named.name||'').slice(0,60):null;const updates=await evaluateProgress(progress);const result=fromEvent?await serviceRpc('kazahstagram_shared_event_finish_progress',{p_world_id:world,p_actor_id:actor,p_event_id:client,p_attempt_id:attempt,p_relationship_attempt:relAttempt||null,p_posts:output.posts,p_changes:Array.isArray(output.relationship_changes)?output.relationship_changes:[],p_virality:virality,p_goal_updates:updates,p_follower_name:followerName}):await serviceRpc('kazahstagram_shared_feed_finish_with_initiative',{...params,p_attempt_id:attempt,p_posts:output.posts,p_virality:virality,p_award:!!action,p_goal_updates:updates,p_follower_name:followerName,p_changes:Array.isArray(output.relationship_changes)?output.relationship_changes:[],p_message:output.direct_message||null});attempt='';relAttempt='';
   if(result?.error)return reply(502,{error:result.error});if(result?.status!=='done')return reply(502,{error:'Сохранение не подтверждено. Повтори запрос.'});return reply(200,{status:'done',post_ids:Array.isArray(result.post_ids)?result.post_ids:[]});
 }catch(e){
   if(relAttempt)try{await serviceRpc('kazahstagram_shared_event_relationship_fail',{p_world_id:world,p_event_id:client,p_actor_id:actor,p_attempt_id:relAttempt});}catch{}
   if(attempt)try{if(eventJob)await serviceRpc('kazahstagram_shared_event_relationship_fail',{p_world_id:world,p_event_id:eventJob,p_actor_id:actor,p_attempt_id:attempt});else if(responseComment)await serviceRpc('kazahstagram_shared_comment_response_fail',{p_world_id:world,p_comment_id:responseComment,p_actor_id:actor,p_attempt_id:attempt});else if(commentTask)await serviceRpc('kazahstagram_shared_comment_ai_fail',{p_world_id:world,p_post_id:postId,p_actor_id:actor,p_attempt_id:attempt});else await serviceRpc(goalTask?'kazahstagram_shared_goal_fail':'kazahstagram_shared_ai_fail',{p_world_id:world,p_actor_id:actor,p_client_id:client,p_attempt_id:attempt});}catch{}
   console.error('Shared generation failed');return reply(502,{error:'Не удалось завершить генерацию. Повтори запрос: уже сохранённые посты не продублируются.'});
 }
});
