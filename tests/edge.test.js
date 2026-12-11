const test = require('node:test');
const assert = require('node:assert/strict');
let handler;
const env = {SUPABASE_URL:'https://unit.invalid',SUPABASE_ANON_KEY:'public',SUPABASE_SERVICE_ROLE_KEY:'private',GEMINI_API_KEY:'test-key'};
global.Deno = {env:{get:key=>env[key]},serve:fn=>{handler=fn;}};
require('../supabase/functions/generate-feed/index.ts');
const base = {name:'Алия',world:'Город',scenario:'Тайна'};
let providerOutput, claimed = true, userAllowed = true, providerStatus = 200, lastPrompt = '', providerSequence = [], providerCalls = 0, claimCalls = 0;
global.fetch = async (url,opt={}) => {
  if (url.endsWith('/auth/v1/user')) return userAllowed ? Response.json({id:'abc',is_anonymous:false}) : new Response(null,{status:401});
  if (url.includes('/rpc/')) { claimCalls++; return Response.json(claimed); }
  if (url.includes('generativelanguage')) { providerCalls++; const status=providerSequence.length ? providerSequence.shift() : providerStatus; lastPrompt=JSON.parse(opt.body).contents[0].parts[0].text; if(status!==200) return Response.json({error:{message:'secret should not leak'}},{status}); return Response.json({candidates:[{content:{parts:[{text:JSON.stringify(providerOutput)}]}}]}); }
  throw Error('Unexpected network call');
};
async function invoke(body, token = 'Bearer abc') { return handler(new Request('https://unit.invalid',{method:'POST',headers:{Authorization:token},body:JSON.stringify(body)})); }
test('auth, limit and validation are enforced', async () => {
  assert.equal((await invoke(base,'')).status,401);
  userAllowed=false; assert.equal((await invoke(base)).status,401); userAllowed=true;
  assert.equal((await invoke({...base,mode:'post'})).status,400);
  claimed=false; assert.equal((await invoke({...base,mode:'event'})).status,429); claimed=true;
});
test('feed does not include comments, which are generated separately', async () => {
  providerOutput = {posts:[{name:'Ada',username:'ada',text:'Welcome',comments:[{name:'B',username:'b',text:'Hi'}]}]};
  const r = await invoke({...base,mode:'start'}); assert.equal(r.status,200); const data=await r.json(); assert.equal(data.posts[0].comments,undefined);
  providerOutput = {comments:[{name:'B',username:'@b',text:'Hi'}]}; const comments=await (await invoke({...base,mode:'comments',text:'Post'})).json(); assert.equal(comments.comments[0].username,'b');
});
test('plot goals and goal checks are validated',async()=>{
  providerOutput={goals:[{title:'Найти ключ',description:'Отыскать ключ в городе'}]}; const data=await (await invoke({...base,mode:'goals'})).json(); assert.equal(data.goals[0].title,'Найти ключ');
  providerOutput={completed:true,reason:'Ключ найден'}; assert.equal((await (await invoke({...base,mode:'goal_check',text:'Нашёл ключ',target_goal:{id:'g',title:'ключ',description:'найти'}})).json()).completed,true);
  providerOutput={completed:'yes'}; assert.equal((await invoke({...base,mode:'goal_check',text:'ok',target_goal:{id:'g',title:'ключ',description:'найти'}})).status,502);
});
test('goal updates only contain known uncompleted goal ids',async()=>{
  providerOutput={posts:[{name:'A',username:'a',text:'Hi'}],goal_updates:[{id:'g1',completed:true,reason:'yes'},{id:'fake',completed:true}]};
  const data=await (await invoke({...base,mode:'post',text:'hello',goals:[{id:'g1',title:'find',description:'do'}]})).json(); assert.equal(data.goal_updates.length,1);assert.equal(data.goal_updates[0].id,'g1');
});
test('events and chat have separate schemas and bounded relationship changes', async () => {
  providerOutput = {event:{title:'Note',description:'What do you do?'}};
  assert.equal((await (await invoke({...base,mode:'event'})).json()).event.title,'Note');
  providerOutput = {reply:'Hello!',relationship_delta:200};
  assert.deepEqual(await (await invoke({...base,mode:'chat',text:'Hi'})).json(),{reply:'Hello!',relationship_delta:5});
});
test('legacy array posts and malformed model output are handled', async () => {
  providerOutput = [{name:'A',username:'a',text:'Hello'}]; assert.ok((await (await invoke({...base,text:'Hello'})).json()).posts.some(p=>p.username==='a'));
  providerOutput = {posts:[]}; assert.equal((await invoke({...base,text:'Hello'})).status,502);
});

test('only known characters can affect relationships or write first', async () => {
  providerOutput = {posts:[{name:'A',username:'a',text:'Hi'}],relationship_changes:[{username:'ada',delta:-900},{username:'unknown',delta:5}],direct_message:{username:'unknown',text:'unsafe'}};
  const data = await (await invoke({...base,mode:'post',text:'hello',characters:[{name:'Ada',username:'ada',description:'friend'}]})).json();
  assert.deepEqual(data.relationship_changes,[{username:'ada',delta:-5}]); assert.equal(data.direct_message,null);
});
test('scenario mode requires a valid scenario response',async()=>{
  providerOutput={title:'Новый мир',scenario:'Сценарий'};const data=await (await invoke({...base,mode:'scenario',bio:'популярная певица ходит на показы'})).json();assert.equal(data.title,'Новый мир');assert.match(lastPrompt,/популярная певица ходит на показы/);assert.match(lastPrompt,/Построй мир вокруг player_description/);
});
test('requested comments and initial character are supported',async()=>{
  providerOutput={posts:[{name:'News',username:'news',text:'News',comment_count:20}],characters:[{name:'Ada',username:'ada',description:'Friend',personality:'brave'}]};
  const start=await (await invoke({...base,mode:'start'})).json();assert.equal(start.posts[0].comment_count,20);assert.equal(start.characters.length,1);
  providerOutput={comments:Array.from({length:20},(_,i)=>({name:`N${i}`,username:`n${i}`,text:'@other спор'}))};
  const data=await (await invoke({...base,mode:'comments',text:'News',comment_count:20})).json();assert.equal(data.comments.length,20);
});
test('comment follow-ups and optional delayed character message',async()=>{
  providerOutput={comments:[{name:'A',username:'a',text:'@aliya Привет',bio:'читатель',followers:200}]}; const reply=await (await invoke({...base,mode:'comment_reply',text:'комментарий'})).json();assert.equal(reply.comments[0].followers,200);
  providerOutput={reply:'Привет',relationship_delta:1,follow_up:'Я кое-что вспомнил'}; const chat=await (await invoke({...base,mode:'chat',text:'привет'})).json();assert.equal(chat.follow_up,'Я кое-что вспомнил');
});

test('virality is bounded for follower growth',async()=>{
 providerOutput={posts:[{name:'A',username:'a',text:'News'}],virality:99};const r=await (await invoke({...base,mode:'post',text:'hello'})).json();assert.equal(r.virality,1.5);
});

test('social events are restricted to known accounts',async()=>{
 providerOutput={posts:[{name:'A',username:'a',text:'Hello'}],new_followers:['friend','unknown'],liked_by:['friend','unknown']};const r=await (await invoke({...base,mode:'post',text:'hello',accounts:[{name:'Friend',username:'friend',memory:['hello']}]})).json();assert.deepEqual(r.new_followers,['friend']);assert.deepEqual(r.liked_by,['friend']);
});

test('news channels have explicit badges and a fallback for old worlds',async()=>{
 providerOutput={posts:[{name:'A',username:'a',text:'Hi'}]};let r=await (await invoke({...base,mode:'start'})).json();assert.ok(r.posts.some(p=>p.is_news && p.username==='world_news'));
 providerOutput={posts:[{name:'Газета',username:'gazeta',text:'Новость',is_news:true}]};r=await (await invoke({...base,mode:'start'})).json();assert.equal(r.posts.length,1);assert.equal(r.posts[0].is_news,true);
});

test('character profile validates account and model response',async()=>{
 assert.equal((await invoke({...base,mode:'character_profile'})).status,400);providerOutput={description:'Горожанин',personality:'Смелый'};let r=await (await invoke({...base,mode:'character_profile',account:{name:'A',username:'a',posts:['Привет']}})).json();assert.equal(r.description,'Горожанин');providerOutput={description:'Только описание'};assert.equal((await invoke({...base,mode:'character_profile',account:{name:'A',username:'a'}})).status,502);
});

test('event prompt contains bounded relationship and recent chat',async()=>{
 providerOutput={event:{title:'Event',description:'Story'}};const r=await invoke({...base,mode:'event',characters:[{name:'Friend',username:'friend',description:'Friend',relationship:42,recent_chat:[{role:'player',text:'Наш секрет'}]}]});assert.equal(r.status,200);assert.match(lastPrompt,/Наш секрет/);assert.match(lastPrompt,/\"relationship\":42/);
});
test('Gemini upstream status is reported without response secrets',async()=>{
 providerStatus=503;const r=await invoke({...base,mode:'event'});providerStatus=200;const d=await r.json();assert.equal(r.status,502);assert.match(d.error,/503/);assert.doesNotMatch(d.error,/secret/);
});

test('20 characters are included in context and relationship changes',async()=>{
 const chars=Array.from({length:20},(_,i)=>({name:'C'+i,username:'u'+i,description:'friend',relationship:i}));providerOutput={posts:[{name:'A',username:'a',text:'Hi'}],relationship_changes:[{username:'u19',delta:2}]};const r=await (await invoke({...base,mode:'post',text:'Hello',characters:chars})).json();assert.equal(r.relationship_changes[0].username,'u19');assert.match(lastPrompt,/\"username\":\"u19\"/);assert.match(lastPrompt,/Мир живёт самостоятельно/);assert.match(lastPrompt,/Упоминать или адресовать пост персонажу не обязательно/);assert.match(lastPrompt,/равнодушным, delta равен 0/);
});

test('temporary 503 retries once while claiming the application quota only once',async()=>{
 providerCalls=0;claimCalls=0;providerSequence=[503,200];providerOutput={posts:[{name:'A',username:'a',text:'Hi'}]};const result=await invoke({...base,mode:'post',text:'Hello'});assert.equal(result.status,200);assert.equal(providerCalls,2);assert.equal(claimCalls,1);
});
test('429 is not retried and persistent 503 is attempted at most twice',async()=>{
 providerCalls=0;providerSequence=[429];let result=await invoke({...base,mode:'comments',text:'Post'});assert.equal(result.status,429);assert.equal(providerCalls,1);providerCalls=0;providerSequence=[503,503,200];result=await invoke({...base,mode:'comments',text:'Post'});assert.equal(result.status,502);assert.equal(providerCalls,2);assert.match((await result.json()).error,/повторная попытка/);providerSequence=[];
});

test('real player username is passed to Gemini and model placeholder is corrected without touching real accounts',async()=>{
 providerOutput={posts:[{name:'Ada',username:'ada',text:'Привет @player и @player.more. Снова @player.'}]};let r=await (await invoke({...base,username:'aliya',mode:'post',text:'hi'})).json();assert.match(lastPrompt,/\"player_username\":\"aliya\"/);const p=r.posts.find(p=>p.username==='ada');assert.equal(p.text,'Привет @aliya и @player.more. Снова @aliya.');
 providerOutput={comments:[{name:'Ada',username:'ada',text:'@player привет'}]};r=await (await invoke({...base,username:'aliya',mode:'comments',text:'hi',accounts:[{name:'Player',username:'player'}]})).json();assert.equal(r.comments[0].text,'@player привет');
 providerOutput={comments:[{name:'Ada',username:'ada',text:'@player привет'}]};r=await (await invoke({...base,username:'aliya',mode:'comments',text:'hi'})).json();assert.equal(r.comments[0].text,'@aliya привет');
});

test('generation distinguishes independent world stories and the author of a commented post',async()=>{
 providerOutput={posts:[{name:'A',username:'a',text:'Дела города'}]};await invoke({...base,username:'aliya',mode:'post',text:'Мой пост'});assert.match(lastPrompt,/2–4 разных автора обсуждают одно конкретное общественное событие/);assert.match(lastPrompt,/2–3 поста от разных авторов/);assert.match(lastPrompt,/не перефразируй недавние посты/i);assert.match(lastPrompt,/не группируй их по шаблону/);
 providerOutput={comments:[{name:'B',username:'b',text:'Обсуждаю тему'}]};await invoke({...base,username:'aliya',mode:'comments',text:'Пост @mira: Концерт',post_author:{name:'Мира',username:'mira',is_player:false}});assert.match(lastPrompt,/автор поста, player — читатель/);assert.match(lastPrompt,/"post_author":\{"name":"Мира","username":"mira","is_player":false\}/);
 await invoke({...base,username:'aliya',mode:'comment_reply',text:'Ответ',post_author:{name:'Мира',username:'mira',is_player:false}});assert.match(lastPrompt,/остальные продолжают обсуждать тему поста/);
});

test('a post author actually named player is not rewritten to the reader',async()=>{
 providerOutput={comments:[{name:'Ada',username:'ada',text:'@player отличная идея'}]};const response=await invoke({...base,username:'aliya',mode:'comments',text:'Пост @player',post_author:{name:'Автор',username:'player',is_player:false}});assert.equal((await response.json()).comments[0].text,'@player отличная идея');
});

test('AI gets bounded recent world history and can distinguish human and bot accounts',async()=>{
 providerOutput={posts:[{name:'B',username:'b',text:'Пост'}]};const recent=Array.from({length:20},(_,i)=>({name:'Автор',username:'u'+i,text:'Сюжет '+i}));const response=await invoke({...base,mode:'post',username:'aliya',text:'Мой пост',recent,accounts:[{name:'Боб',username:'bob',is_player:true},{name:'Мира',username:'mira',is_player:false}]});assert.equal(response.status,200);assert.match(lastPrompt,/"username":"u15"/);assert.doesNotMatch(lastPrompt,/"username":"u16"/);assert.match(lastPrompt,/"username":"bob"[^}]*"is_player":true/);assert.match(lastPrompt,/"username":"mira"[^}]*"is_player":false/);assert.match(lastPrompt,/не создавай посты от их имени/);
});

test('news is not forced to the top and no generic channel is created after a post',async()=>{
 providerOutput={posts:[{name:'Новости',username:'news',text:'Объявление',is_news:true},{name:'Мира',username:'mira',text:'Привет'},{name:'Друг',username:'other',text:'Дела'}]};for(let i=0;i<10;i++){const r=await (await invoke({...base,mode:'post',text:'Привет'})).json();assert.equal(r.posts.length,3);assert.equal(r.posts[0].is_news,false);assert.ok(r.posts.some(p=>p.username==='news'));}
 providerOutput={posts:[{name:'A',username:'a',text:'Обычный пост'}]};const r=await (await invoke({...base,mode:'post',text:'Привет'})).json();assert.equal(r.posts.length,1);assert.equal(r.posts[0].is_news,false);
});
test('generated usernames reuse only unambiguous matching AI accounts',async()=>{
 providerOutput={posts:[{name:'Мира',username:'mira_1',text:'Мой пост'},{name:'Друг',username:'drugg',text:'Привет @mira_1'}]};let r=await (await invoke({...base,mode:'post',text:'hi',accounts:[{name:'Мира',username:'mira',bio:'Автор'}]})).json();assert.equal(r.posts[0].username,'mira');assert.match(r.posts[1].text,/@mira\b/);
 providerOutput={posts:[{name:'Мира',username:'mira_1',text:'Один'},{name:'Мира',username:'mira',text:'Другой'}]};r=await (await invoke({...base,mode:'post',text:'hi',accounts:[{name:'Мира',username:'mira'},{name:'Мира',username:'mira_1'}]})).json();assert.deepEqual(r.posts.map(p=>p.username),['mira_1','mira']);
 providerOutput={posts:[{name:'Мира',username:'mira_1',text:'Один'}]};r=await (await invoke({...base,mode:'post',text:'hi',accounts:[{name:'Мира',username:'mira',is_player:true}]})).json();assert.equal(r.posts[0].username,'mira_1');
 providerOutput={comments:[{name:'Мира',username:'mira_1',text:'Привет'}]};r=await (await invoke({...base,mode:'comments',text:'Пост',accounts:[{name:'Мира',username:'mira'}]})).json();assert.equal(r.comments[0].username,'mira');
});
test('feed instructions discourage conversational mentions while retaining reactions',async()=>{
 providerOutput={posts:[{name:'A',username:'aa',text:'История'}]};await invoke({...base,mode:'post',text:'Пост игрока'});assert.match(lastPrompt,/публичный пост для своей аудитории/);assert.match(lastPrompt,/не обращайся к игроку на «ты»/);assert.match(lastPrompt,/2–3 поста от разных авторов/);assert.match(lastPrompt,/не добавляй цифры/);
});

test('new batch aliases are reconciled, while ambiguous identical names stay separate',async()=>{
 providerOutput={posts:[{name:'Мира',username:'mira',text:'Первый'},{name:'Мира',username:'mira_2',text:'Второй'}]};let r=await (await invoke({...base,mode:'post',text:'Пост'})).json();assert.deepEqual(r.posts.map(p=>p.username),['mira','mira']);
 providerOutput={posts:[{name:'Мира',username:'mira_2',text:'Третий'}]};r=await (await invoke({...base,mode:'post',text:'Пост',accounts:[{name:'Мира',username:'mira'},{name:'Мира',username:'other_mira'}]})).json();assert.equal(r.posts[0].username,'mira_2');
});
test('catalog avatars are validated and excluded for players and main characters', async () => {
 providerOutput={characters:[{name:'Главная',username:'hero',description:'Друг',personality:'Добрая'}],posts:[{name:'Главная',username:'hero',text:'Привет',avatar_id:'01'},{name:'Кошка',username:'cat',text:'Мяу',avatar_id:'05'},{name:'Друг',username:'other',text:'Привет',avatar_id:'../evil'}]};
 let r=await (await invoke({...base,username:'player1',mode:'start'})).json();assert.equal(r.posts.find(p=>p.username==='hero').avatar_id,null);assert.equal(r.posts.find(p=>p.username==='cat').avatar_id,'05');assert.equal(r.posts.find(p=>p.username==='other').avatar_id,null);assert.match(lastPrompt,/Каталог:/);assert.match(lastPrompt,/avatar_id/);
 providerOutput={comments:[{name:'Герой',username:'hero',text:'Привет',avatar_id:'02'},{name:'Гость',username:'guest',text:'Привет',avatar_id:'67'}]};r=await (await invoke({...base,username:'player1',mode:'comments',text:'Пост',characters:[{name:'Герой',username:'hero',description:'Друг',personality:'Добрый'}]})).json();assert.equal(r.comments[0].avatar_id,null);assert.equal(r.comments[1].avatar_id,'67');
});
test('human handles cannot be generated as posts or comments, including case variants',async()=>{
 providerOutput={posts:[{name:'Игрок',username:'@AlIYa',text:'Подделка'},{name:'Другой игрок',username:'BoB',text:'Подделка'},{name:'Бот',username:'bot',text:'Привет'}]};let r=await (await invoke({...base,username:'aliya',mode:'post',text:'Пост',accounts:[{name:'Боб',username:'bob',is_player:true}]})).json();assert.deepEqual(r.posts.map(p=>p.username),['bot']);
 providerOutput={comments:[{name:'Игрок',username:'ALIYA',text:'Подделка'},{name:'Бот',username:'bot',text:'Привет'}]};r=await (await invoke({...base,username:'aliya',mode:'comments',text:'Пост'})).json();assert.deepEqual(r.comments.map(c=>c.username),['bot']);
 providerOutput={posts:[{name:'Игрок',username:'aliya',text:'Подделка'}]};assert.equal((await invoke({...base,username:'aliya',mode:'start'})).status,502);
});
test('reaction prompt distinguishes events from ordinary posts',async()=>{
 providerOutput={posts:[{name:'А',username:'a',text:'Пост'}]};await invoke({...base,mode:'post',text:'Выбор',fromEvent:true});assert.match(lastPrompt,/После события 4–6 постов/);assert.match(lastPrompt,/Часть постов должна быть самостоятельной/);await invoke({...base,mode:'post',text:'Пост'});assert.match(lastPrompt,/После обычного поста 2–3 поста/);assert.doesNotMatch(lastPrompt,/После события 4–6 постов/);
});
test('bulk avatar selection accepts only valid selections for requested non-human non-main accounts',async()=>{
 providerOutput={avatars:[{username:'CAT',avatar_id:'05'},{username:'cat',avatar_id:'06'},{username:'hero',avatar_id:'02'},{username:'human',avatar_id:'03'},{username:'aliya',avatar_id:'04'},{username:'unknown',avatar_id:'01'},{username:'bad',avatar_id:'../x'}]};const r=await (await invoke({...base,mode:'avatar_selection',username:'aliya',accounts:[{name:'Кошка',username:'cat'},{name:'Герой',username:'hero'},{name:'Игрок',username:'human',is_player:true},{name:'Я',username:'aliya'},{name:'Бот',username:'bad'}],characters:[{name:'Герой',username:'hero'}]})).json();assert.deepEqual(r.avatars,[{username:'cat',avatar_id:'05'}]);assert.match(lastPrompt,/Для каждого аккаунта из accounts/);
});
test('event prompt sometimes includes relationship dilemmas, outcome only changes known characters',async()=>{
 providerOutput={event:{title:'Случай',description:'Описание'}};await invoke({...base,mode:'event'});assert.match(lastPrompt,/Лишь иногда предлагай личную ситуацию/);assert.match(lastPrompt,/Не превращай каждое событие в конфликт/);
 providerOutput={relationship_changes:[{username:'mira',delta:20},{username:'MIRA',delta:2},{username:'unknown',delta:-4}]};const r=await (await invoke({...base,mode:'event_outcome',text:'Я помог',event:'Ситуация',characters:[{name:'Мира',username:'mira'}]})).json();assert.deepEqual(r.relationship_changes,[{username:'mira',delta:5}]);
});

test('addressed bot reacts to direct post and comment mentions without impersonating players',async()=>{
 providerOutput={posts:[{name:'Bot',username:'bot',text:'Мне неприятно'}]};
 await invoke({...base,mode:'post',username:'aliya',text:'@BoT ты меня обидел',accounts:[{name:'Bot',username:'bot'},{name:'Human',username:'human',is_player:true}]});assert.match(lastPrompt,/игрок прямо обратился к AI-аккаунтам/);assert.match(lastPrompt,/обида, несогласие/);assert.match(lastPrompt,/\"username\":\"bot\"/);
 await invoke({...base,mode:'post',username:'aliya',text:'@human привет',accounts:[{name:'Human',username:'human',is_player:true}]});assert.doesNotMatch(lastPrompt,/игрок прямо обратился к AI-аккаунтам/);
 providerOutput={comments:[{name:'Bot',username:'bot',text:'Не согласен'}]};
 await invoke({...base,mode:'comment_reply',username:'aliya',text:'Пост @other: обычный текст. Комментарий @aliya: @bot грубо',accounts:[{name:'Bot',username:'bot'}],comment_history:[{name:'Алия',username:'aliya',text:'@bot грубо'}]});assert.match(lastPrompt,/игрок прямо обратился к AI-аккаунтам/);assert.match(lastPrompt,/ответит ПО СУЩЕСТВУ/);
 await invoke({...base,mode:'comment_reply',username:'aliya',text:'Пост @bot: текст. Комментарий @aliya: здравствуйте',accounts:[{name:'Bot',username:'bot'}],comment_history:[{name:'Алия',username:'aliya',text:'здравствуйте'}]});assert.doesNotMatch(lastPrompt,/игрок прямо обратился к AI-аккаунтам/);
});


test('chat prompt excludes post schema and rejects serialized post data',async()=>{
 providerOutput={reply:'name»:»В.В Путин»,»username»:»putin»,»text»:»Привет»'};const bad=await invoke({...base,mode:'chat',text:'Привет'});assert.equal(bad.status,502);assert.doesNotMatch(lastPrompt,/Формат поста:/);
 providerOutput={reply:'Привет!'};const ok=await invoke({...base,mode:'chat',text:'Привет'});assert.equal(ok.status,200);assert.equal((await ok.json()).reply,'Привет!');
});

test('event memory is bounded and passed to the model as story context',async()=>{
 providerOutput={reply:'Помню.'};const res=await invoke({...base,mode:'chat',text:'Привет',story_memory:['Старое решение: помог другу',...Array.from({length:10},()=> 'x'.repeat(500))]});assert.equal(res.status,200);assert.match(lastPrompt,/Старое решение: помог другу/);const ctx=JSON.parse(lastPrompt.split('Контекст: ')[1]);assert.equal(ctx.story_memory.length,8);assert.equal(ctx.story_memory[1].length,350);
});
test('private automatic goal evaluation uses saved activity and only known incomplete goals',async()=>{
 providerOutput={goal_updates:[{id:'g',completed:true,reason:'Комментарий оставлен',evidence:'Мой комментарий: спасибо'},{id:'fake',completed:true},{id:'done',completed:true}]};const response=await invoke({...base,mode:'goal_progress',goal_activity_by_goal:{g:['Мой комментарий: спасибо']},goals:[{id:'g',title:'Комментарий',description:'Оставь комментарий'},{id:'done',title:'Готово',description:'Уже сделано',completed:true}]});assert.equal(response.status,200);assert.deepEqual((await response.json()).goal_updates.map(x=>x.id),['g']);assert.match(lastPrompt,/Мой комментарий/);
});
test('optional story threads are occasional and do not require extra provider calls',async()=>{
 const random=Math.random;try{providerOutput={posts:[{name:'Бот',username:'bot',text:'Новости'}]};const start=providerCalls;Math.random=()=>0.99;await invoke({...base,mode:'post',text:'Привет'});assert.match(lastPrompt,/Не навязывай дополнительные сюжетные линии/);assert.doesNotMatch(lastPrompt,/Редкий необязательный сюжетный штрих/);let values=[0.01,0.3];Math.random=()=>values.shift()??0.99;await invoke({...base,mode:'post',text:'Привет'});assert.match(lastPrompt,/Редкий необязательный сюжетный штрих/);assert.match(lastPrompt,/неподтверждённый слух/);assert.match(lastPrompt,/не придумывай поступки живых игроков/);assert.equal(providerCalls-start,2);}finally{Math.random=random;}
});

test('goal evidence must be an exact action for that goal',async()=>{
 const goals=[{id:'g',title:'Написать',description:'Новый комментарий'}];providerOutput={goal_updates:[{id:'g',completed:true,reason:'сделано',evidence:'выдумка'}]};let r=await invoke({...base,mode:'goal_progress',goals,goal_activity_by_goal:{g:['Другой пост']}});assert.deepEqual((await r.json()).goal_updates,[]);providerOutput={completed:true,reason:'готово',evidence:'выдумка'};r=await invoke({...base,mode:'goal_check',text:'Я сделал',target_goal:goals[0],goal_activity:['Другой пост'],require_evidence:true});assert.equal((await r.json()).completed,false);
});
test('post initiative is sometimes requested without daily caps, only for known characters',async()=>{
 const random=Math.random;try{
  Math.random=()=>0.1;providerOutput={posts:[{name:'A',username:'a',text:'Пост'}],direct_message:{username:'mira',text:'Привет! Как ты?'}};
  let out=await (await invoke({...base,mode:'post',text:'Сегодня у меня концерт',characters:[{name:'Мира',username:'mira'}]})).json();assert.match(lastPrompt,/В этот раз выбери одного заинтересованного/);assert.equal(out.direct_message.username,'mira');
  Math.random=()=>0.9;out=await (await invoke({...base,mode:'post',text:'Привет',characters:[{name:'Мира',username:'mira'}]})).json();assert.match(lastPrompt,/direct_message верни null/);assert.equal(out.direct_message,null);
 }finally{Math.random=random;}
});
