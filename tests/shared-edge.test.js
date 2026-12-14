const test=require('node:test');const assert=require('node:assert/strict');
let handler,mode='ok',requests=[];
const actor='11111111-1111-4111-8111-111111111111',world='22222222-2222-4222-8222-222222222222',client='33333333-3333-4333-8333-333333333333',attempt='44444444-4444-4444-8444-444444444444';
global.Deno={env:{get:k=>({SUPABASE_URL:'https://unit.invalid',SUPABASE_ANON_KEY:'public',SUPABASE_SERVICE_ROLE_KEY:'service'})[k]},serve:fn=>handler=fn};
require('../supabase/functions/shared-generate/index.ts');
global.fetch=async(url,opt={})=>{const data=opt.body?JSON.parse(opt.body):null;requests.push({url,data,headers:opt.headers});
 if(url.endsWith('/auth/v1/user'))return mode==='unauthorized'?new Response(null,{status:401}):Response.json({id:actor,is_anonymous:false});
 if(url.endsWith('/kazahstagram_shared_ai_context'))return Response.json(mode==='outsider'?{error:'Мир недоступен.'}:{name:'Алия',username:'aliya',bio:'звезда',world:'Мир',scenario:'История',own_action:'Недавний пост',recent:[],accounts:[]});
 if(url.endsWith('/kazahstagram_shared_event_relationship_claim'))return Response.json(mode==='done'?{status:'done'}:mode==='outsiderEvent'?{error:'Событие недоступно.'}:{status:'claimed',attempt_id:attempt,title:'Случай',description:'Мира ошиблась',answer:'Я помог'});
 if(url.endsWith('/kazahstagram_shared_event_finish_progress'))return Response.json({status:'done'});
 if(url.endsWith('/kazahstagram_shared_event_relationship_finish'))return Response.json({status:'done'});
 if(url.endsWith('/kazahstagram_shared_event_relationship_fail'))return new Response(null,{status:204});
 if(url.endsWith('/kazahstagram_shared_avatar_candidates'))return Response.json(mode==='empty'?[]:[{name:'Кот',username:'cat',bio:'Кошка'}]);
 if(url.endsWith('/kazahstagram_shared_avatar_finish'))return Response.json({status:'done',processed:data.p_avatars.length});
 if(url.endsWith('/kazahstagram_shared_history'))return Response.json([{is_mine:true,published:false,title:'Секрет',description:'Тайное',answer:'Личное',author:'Алия'},{is_mine:false,published:true,answer:'Опубликовано',author:'Друг'}]);
 if(url.endsWith('/kazahstagram_shared_event_for_feed'))return Response.json(mode==='privateEvent'?{error:'Недоступно'}:{id:attempt,title:'Тайна',description:'Секрет',answer:'Нашла ключ',published:true});
 if(url.endsWith('/kazahstagram_shared_events'))return Response.json([{id:attempt,title:'Тайна',description:'Секрет',answer:'Нашла ключ',published:mode!=='privateEvent'}]);
 if(url.endsWith('/kazahstagram_shared_ai_characters_list'))return Response.json([{name:'Мира',username:'mira',description:'Подруга',personality:'Добрая'}]);
 if(url.endsWith('/kazahstagram_shared_comment_response_claim'))return Response.json(mode==='done'?{status:'done'}:mode==='outsiderComment'?{error:'Комментарий недоступен.'}:{status:'claimed',attempt_id:attempt,post_id:client,text:'Мой комментарий'});
 if(url.endsWith('/kazahstagram_shared_comment_finish_progress'))return Response.json({status:'done'});
 if(url.endsWith('/kazahstagram_shared_comment_response_fail'))return new Response(null,{status:204});
 if(url.endsWith('/kazahstagram_shared_comments_list'))return Response.json([{name:'Мира',username:'mira',text:'Привет'}]);
 if(url.endsWith('/kazahstagram_shared_comment_context'))return Response.json({name:'Мира',username:'mira',text:'Исходный пост'});
 if(url.endsWith('/kazahstagram_pinned_reply_claim'))return Response.json(mode==='done'?{status:'skipped'}:{status:'claimed',post_id:attempt,text:'Закреплённый текст',name:'Алия',username:'aliya',count:2});
 if(url.endsWith('/kazahstagram_pinned_reply_finish'))return Response.json({status:'done'});
 if(url.endsWith('/functions/v1/post-image'))return Response.json({description:'Рыжий кот на диване'});
 if(url.endsWith('/kazahstagram_shared_comment_ai_claim'))return Response.json(mode==='done'?{status:'done'}:{status:'claimed',attempt_id:attempt});
 if(url.endsWith('/kazahstagram_shared_comment_ai_finish'))return Response.json({status:'done'});
 if(url.endsWith('/kazahstagram_shared_comment_ai_fail'))return new Response(null,{status:204});
 if(url.endsWith('/kazahstagram_shared_goal_actions_by_goal'))return Response.json({[client]:mode==='noActivity'?[]:['Публикация игрока: привет','приватная деталь'],[attempt]:mode==='noActivity'?[]:['Публикация игрока: привет']});
 if(url.endsWith('/kazahstagram_shared_goals_list'))return Response.json({completed:0,current:[{id:client,title:'Цель',description:'Условие',completed:false}]});
 if(url.endsWith('/kazahstagram_shared_goal_claim'))return Response.json({status:'claimed',attempt_id:attempt,goal_count:5,target_goal:{id:client,title:'Цель',description:'Условие'},evidence:data.p_evidence});
 if(url.endsWith('/kazahstagram_shared_goal_finish'))return Response.json({status:'done'});
 if(url.endsWith('/kazahstagram_shared_goal_fail'))return new Response(null,{status:204});
 if(url.endsWith('/kazahstagram_shared_ai_claim'))return Response.json(mode==='done'?{status:'done'}:mode==='running'?{status:'processing'}:{status:'claimed',attempt_id:attempt});
 if(url.endsWith('/functions/v1/generate-feed'))return mode==='quota'?Response.json({error:'Лимит'},{status:429}):Response.json(data.mode==='goal_progress'?{goal_updates:[]}:data.mode==='event_outcome'?{relationship_changes:[{username:'mira',delta:3}]}:data.mode==='avatar_selection'?{avatars:[{username:'cat',avatar_id:'05'},{username:'forged',avatar_id:'01'}]}:(data.mode==='comments'||data.mode==='comment_reply')?{comments:[{name:'Бот',username:'bot',text:'Привет'}]}:data.mode==='goals'?{goals:[{title:'Цель',description:'Условие'}]}:data.mode==='goal_check'?{completed:true,reason:'Доказано'}:{posts:[{name:'Бот',username:'bot',text:'Пост'}],relationship_changes:[{username:'mira',delta:3}],direct_message:{username:'mira',text:'Привет сама'}});
 if(url.endsWith('/kazahstagram_shared_feed_finish_with_initiative'))return Response.json({status:'done',post_ids:[client]});
 if(url.endsWith('/kazahstagram_shared_ai_fail'))return new Response(null,{status:204});throw Error('Unexpected network '+url);
};
async function run(body={world_id:world,client_id:client}){requests=[];return handler(new Request('https://unit.invalid',{method:'POST',headers:{Authorization:'Bearer token'},body:JSON.stringify(body)}));}
test('shared AI authenticates and retrieves context from server, not client private data',async()=>{
 mode='outsider';assert.equal((await run()).status,403);assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);
 mode='ok';assert.equal((await run({world_id:world,client_id:client,scenario:'FAKE',private:'secret'})).status,200);
 const generated=requests.find(r=>r.url.endsWith('generate-feed'));assert.equal(generated.data.scenario,'История');assert.equal(generated.data.mode,'post');assert.equal(generated.data.text,'Недавний пост');assert.equal(generated.data.private,undefined);assert.equal(generated.headers.Authorization,'Bearer token');
 const finish=requests.find(r=>r.url.endsWith('shared_feed_finish_with_initiative'));assert.equal(finish.data.p_actor_id,actor);assert.equal(finish.data.p_attempt_id,attempt);assert.deepEqual(finish.data.p_changes,[{username:'mira',delta:3}]);assert.deepEqual(finish.data.p_message,{username:'mira',text:'Привет сама'});assert.equal(finish.headers.Authorization,'Bearer service');
});
test('shared AI avoids repeat generation for completed or running batches and releases quota failures',async()=>{
 mode='done';assert.equal((await run()).status,200);assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);
 mode='running';assert.equal((await run()).status,409);assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);
 mode='quota';assert.equal((await run()).status,429);assert.ok(requests.some(r=>r.url.endsWith('shared_ai_fail')));
 mode='unauthorized';assert.equal((await run()).status,401);
});
test('private goals use authenticated server context and service-only completion',async()=>{
 mode='ok';const result=await run({world_id:world,client_id:client,task:'goal_check',replace:false,target_id:attempt,evidence:'Нашла ключ',scenario:'FAKE'});assert.equal(result.status,200);
 const request=requests.find(r=>r.url.endsWith('generate-feed'));assert.equal(request.data.mode,'goal_check');assert.equal(request.data.scenario,'История');assert.equal(request.data.text,'Нашла ключ');assert.equal(request.data.target_goal.title,'Цель');assert.deepEqual(request.data.recent,[]);assert.deepEqual(request.data.goal_activity,['Публикация игрока: привет']);assert.equal(request.data.characters[0].username,'mira');const finish=requests.find(r=>r.url.endsWith('shared_goal_finish'));assert.equal(finish.headers.Authorization,'Bearer service');assert.equal(finish.data.p_result.completed,true);
 assert.equal((await run({world_id:world,client_id:client,task:'goal_check',replace:false,target_id:'fake',evidence:'x'})).status,400);
});
test('comments generation uses server post, avoids repeats and saves via service',async()=>{
 mode='ok';assert.equal((await run({world_id:world,client_id:client,task:'comments',post_id:attempt,text:'FAKE'})).status,200);const generated=requests.find(r=>r.url.endsWith('generate-feed'));assert.equal(generated.data.mode,'comments');assert.match(generated.data.text,/Исходный пост/);assert.equal(generated.data.text.includes('FAKE'),false);assert.deepEqual(generated.data.post_author,{name:'Мира',username:'mira',is_player:false});assert.equal(requests.find(r=>r.url.endsWith('shared_comment_ai_finish')).headers.Authorization,'Bearer service');
 mode='done';assert.equal((await run({world_id:world,client_id:client,task:'comments',post_id:attempt})).status,200);assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);
});

test('shared comment replies use server comment and cannot be regenerated or requested by another player',async()=>{
 mode='ok';assert.equal((await run({world_id:world,client_id:client,task:'comment_reply',comment_id:attempt,text:'FAKE'})).status,200);const generated=requests.find(r=>r.url.endsWith('generate-feed'));assert.equal(generated.data.mode,'comment_reply');assert.match(generated.data.text,/Мой комментарий/);assert.equal(generated.data.text.includes('FAKE'),false);assert.equal(generated.data.post_author.username,'mira');assert.equal(requests.find(r=>r.url.endsWith('shared_comment_finish_progress')).headers.Authorization,'Bearer service');mode='done';assert.equal((await run({world_id:world,client_id:client,task:'comment_reply',comment_id:attempt})).status,200);assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);mode='outsiderComment';assert.equal((await run({world_id:world,client_id:client,task:'comment_reply',comment_id:attempt})).status,403);mode='quota';assert.equal((await run({world_id:world,client_id:client,task:'comment_reply',comment_id:attempt})).status,429);assert.ok(requests.some(r=>r.url.endsWith('shared_comment_response_fail')));
});
test('shared avatar backfill uses server candidates and service-only save',async()=>{
 mode='ok';let res=await run({world_id:world,client_id:client,task:'avatars',accounts:[{name:'FAKE',username:'forged'}]});assert.equal(res.status,200);let generated=requests.find(r=>r.url.endsWith('generate-feed'));assert.equal(generated.data.mode,'avatar_selection');assert.deepEqual(generated.data.accounts.map(a=>a.username),['cat']);const finish=requests.find(r=>r.url.endsWith('shared_avatar_finish'));assert.equal(finish.headers.Authorization,'Bearer service');assert.deepEqual(finish.data.p_avatars,[{username:'cat',avatar_id:'05'}]);
 mode='empty';res=await run({world_id:world,client_id:client,task:'avatars'});assert.equal((await res.json()).processed,0);assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);mode='outsider';assert.equal((await run({world_id:world,client_id:client,task:'avatars'})).status,403);
});
test('private event outcome uses server event and characters and can be retried safely',async()=>{
 mode='ok';let res=await run({world_id:world,client_id:client,task:'event_outcome',event_id:attempt,text:'FAKE'});assert.equal(res.status,200);const generated=requests.find(r=>r.url.endsWith('generate-feed'));assert.equal(generated.data.text,'Я помог');assert.match(generated.data.event,/Мира ошиблась/);assert.equal(generated.data.characters[0].username,'mira');assert.equal(requests.find(r=>r.url.endsWith('shared_event_relationship_finish')).headers.Authorization,'Bearer service');
 mode='done';assert.equal((await run({world_id:world,client_id:client,task:'event_outcome',event_id:attempt})).status,200);assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);mode='outsiderEvent';assert.equal((await run({world_id:world,client_id:client,task:'event_outcome',event_id:attempt})).status,403);mode='quota';assert.equal((await run({world_id:world,client_id:client,task:'event_outcome',event_id:attempt})).status,429);assert.ok(requests.some(r=>r.url.endsWith('shared_event_relationship_fail')));
});


test('feed uses main characters and reacts only to a published event answer',async()=>{
 mode='ok';assert.equal((await run()).status,200);assert.equal(requests.find(r=>r.url.endsWith('generate-feed')).data.characters[0].username,'mira');
 let res=await run({world_id:world,client_id:attempt,event_id:attempt,text:'FAKE'});assert.equal(res.status,200);let body=requests.find(r=>r.url.endsWith('generate-feed')).data;assert.match(body.text,/Нашла ключ/);assert.match(body.text,/Секрет/);assert.equal(body.fromEvent,true);assert.equal(body.event,undefined);assert.equal(requests.find(r=>r.url.endsWith('shared_event_finish_progress')).data.p_relationship_attempt,attempt);
 assert.equal((await run({world_id:world,client_id:client,event_id:attempt})).status,400);mode='privateEvent';assert.equal((await run({world_id:world,client_id:attempt,event_id:attempt})).status,403);assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);
});

test('public feed receives only published memories, not private event details',async()=>{
 mode='ok';assert.equal((await run()).status,200);const data=requests.find(r=>r.url.endsWith('generate-feed')).data;assert.deepEqual(data.story_memory,['Друг: Опубликовано']);assert.equal(JSON.stringify(data).includes('Тайное'),false);assert.equal(JSON.stringify(data).includes('Личное'),false);assert.equal(JSON.stringify(data).includes('приватная деталь'),false);const evaluation=requests.find(r=>r.url.endsWith('generate-feed')&&r.data.mode==='goal_progress');assert.match(JSON.stringify(evaluation.data),/приватная деталь/);
});

test('event feed saves relationships and posts together and releases both claims on failure',async()=>{
 mode='ok';let res=await run({world_id:world,client_id:attempt,event_id:attempt});assert.equal(res.status,200);const gen=requests.filter(r=>r.url.endsWith('generate-feed'));assert.equal(gen.length,2);assert.equal(gen[0].data.fromEvent,true);const save=requests.find(r=>r.url.endsWith('shared_event_finish_progress'));assert.equal(save.data.p_relationship_attempt,attempt);assert.equal(save.data.p_event_id,attempt);assert.equal(save.headers.Authorization,'Bearer service');mode='quota';res=await run({world_id:world,client_id:attempt,event_id:attempt});assert.equal(res.status,429);assert.ok(requests.some(r=>r.url.endsWith('shared_ai_fail')));assert.ok(requests.some(r=>r.url.endsWith('shared_event_relationship_fail')));
});

test('goal checks cannot use old actions or user evidence without later saved activity',async()=>{
 mode='noActivity';let r=await run({world_id:world,client_id:client,task:'goal_check',replace:false,target_id:attempt,evidence:'Я это сделал раньше'});assert.equal(r.status,200);assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);assert.equal(requests.find(r=>r.url.endsWith('shared_goal_finish')).data.p_result.completed,false);r=await run();assert.equal(r.status,200);assert.equal(requests.filter(r=>r.url.endsWith('generate-feed')&&r.data.mode==='goal_progress').length,0);assert.deepEqual(requests.find(r=>r.url.endsWith('shared_feed_finish_with_initiative')).data.p_goal_updates,[]);
});

test('pinned replies use the server post and photo description with at most two comments',async()=>{
 mode='ok';assert.equal((await run({world_id:world,client_id:client,task:'pinned_comments',post_id:client,text:'подмена'})).status,200);const generated=requests.find(r=>r.url.endsWith('generate-feed'));assert.equal(generated.data.text,'Закреплённый текст');assert.equal(generated.data.photo_description,'Рыжий кот на диване');assert.equal(generated.data.comment_count,2);const finish=requests.find(r=>r.url.endsWith('pinned_reply_finish'));assert.equal(finish.headers.Authorization,'Bearer service');assert.ok(finish.data.p_comments.length<=2);mode='done';await run({world_id:world,client_id:client,task:'pinned_comments',post_id:client});assert.equal(requests.some(r=>r.url.endsWith('generate-feed')),false);
});
