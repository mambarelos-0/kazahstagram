const KEY = 'kazahstagram-demo-v1';
const $ = (s) => document.querySelector(s);
const escapeHtml = (value = '') => String(value).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let state;
try { state = JSON.parse(localStorage.getItem(KEY)) || {}; } catch { state = {}; }
let view = 'feed';
let generating = false;
let pendingLoginRetry = false;
let generationNotice = '';
const SUPABASE_URL = 'https://uavhshsfxhielvkarsff.supabase.co';
// Publishable key is public by design; never put a Supabase secret or Gemini key here.
const SUPABASE_PUBLIC_KEY = 'sb_publishable_evx2ZlXghfXOqWIZpxV9OQ_UCFEsObE';
const useSupabase = location.hostname === 'mambarelos-0.github.io';
let accessToken = sessionStorage.getItem('kazahstagram-access-token') || '';
 
const save = () => { try { localStorage.setItem(KEY, JSON.stringify(state)); return true; } catch { alert('Не удалось сохранить данные в браузере. Попробуйте выбрать аватарку меньшего размера.'); return false; } };
const initials = () => escapeHtml((state.name || 'К').trim().charAt(0).toUpperCase());
const avatar = () => state.avatar ? `<img src="${escapeHtml(state.avatar)}" alt="">` : initials();
const demoPosts = [
  { name:'город говорит', username:'city.talks', color:'#e6d9c8', text:'Кажется, сегодня в воздухе что-то необычное. А может, это просто начало новой истории? ✨' },
  { name:'наблюдатель', username:'observer', color:'#dce8d7', text:'Люблю моменты, когда ещё ничего не произошло, но уже чувствуешь: впереди что-то интересное.' },
  { name:'тихое место', username:'quiet.place', color:'#e9e4d4', text:'Каждый мир начинается с одной маленькой истории. Какой будет твоя?' }
];
function post(p, isUser = false) { return `<article class="post"><div class="post-head"><div class="avatar" style="background:${isUser ? '#e9c8ab' : p.color}">${isUser ? avatar() : escapeHtml(p.name[0].toUpperCase())}</div><div><strong>${escapeHtml(p.name)}</strong><small>@${escapeHtml(p.username)} · ${isUser ? 'твой пост' : p.generated ? 'ответ нейросети' : 'пример поста'}</small></div><span class="dots">···</span></div><p class="post-text">${escapeHtml(p.text)}</p><div class="post-actions"><div><span>♡</span> История</div><div class="post-tag">${isUser ? 'ТВОЯ ИСТОРИЯ' : p.generated ? 'AI' : 'ДЕМО'}</div></div></article>`; }
function header(title, subtitle) { return `<div class="main-header"><div><div class="eyebrow">ТВОЙ МИР, ТВОИ ПРАВИЛА</div><h1>${title}</h1><p>${subtitle}</p></div><span class="date">✳ &nbsp; ИСТОРИЯ НАЧИНАЕТСЯ ЗДЕСЬ</span></div>`; }
function render() {
  $('#top-avatar').innerHTML = avatar();
  $('#world-title').textContent = state.world || 'Новый мир';
  $('#world-desc').textContent = state.scenario || 'История только начинается. Каким будет этот мир?';
  document.querySelectorAll('.nav').forEach(el => el.classList.toggle('active', el.dataset.view === view));
  let html = '';
  if (view === 'feed') {
    html = header('Главная', 'Здесь начинается твоя история.') + `<section class="hero"><div class="hero-badge">✦ &nbsp; ТВОЯ ИСТОРИЯ НАЧИНАЕТСЯ ЗДЕСЬ</div><div class="eyebrow">✦ &nbsp; МИР ЖДЁТ ТЕБЯ</div><h2>${state.name ? `Привет, ${escapeHtml(state.name)}!` : 'Привет, это Kazahstagram'}</h2><p>${state.name ? 'Твоя история уже началась. Поделись мыслями с миром.' : 'Один персонаж. Целый мир историй. Что случится дальше — решать тебе.'}</p><button class="primary" id="open-setup">${state.name ? 'Изменить историю' : 'Создать свою историю'} <span>↗</span></button></section><div class="section-heading"><h2>Лента <span style="color:#9db18c">✳</span></h2><small>Новые истории и события</small></div><section class="composer"><div class="compose-row"><div class="avatar">${avatar()}</div><textarea id="post-input" maxlength="2000" aria-label="Текст поста" placeholder="Что у тебя нового?"></textarea></div><div class="composer-bottom"><span>✎ &nbsp; Поделись своей историей</span><button class="primary" id="publish" ${generating ? 'disabled' : ''}>${generating ? 'Мир отвечает...' : 'Опубликовать &nbsp; ↗'}</button></div></section>` + (generationNotice ? `<p class="notice" role="status">${escapeHtml(generationNotice)}</p>` : '') + (state.pendingReaction && !generating ? `<div class="retry-card"><strong>Мир ещё не ответил на пост</strong><p>Сам пост сохранён. Можно повторить запрос, не публикуя его снова.</p><button class="primary" id="retry-reaction">Повторить запрос ↗</button><button class="retry-dismiss" id="dismiss-reaction">Оставить без ответа</button></div>` : '') + (state.feed || []).map(p=>post(p, !!p.isUser)).join('') + (state.posts || []).map(p=>post(p,true)).join('') + demoPosts.map(p=>post(p)).join('') + '<p class="notice">Посты с пометкой «ДЕМО» — заранее написанные примеры. Посты с пометкой «AI» созданы нейросетью.</p>';
  } else if (view === 'goals') {
    const tasks = [
      { done: !!state.name, title: 'Создай своего персонажа', description: 'Дай имя и историю своему герою.' },
      { done: !!(state.feed || []).some(p => p.isUser) || !!(state.posts || []).length, title: 'Поделись первой мыслью', description: 'Опубликуй свой первый пост в ленте.' },
      { done: !!state.eventAnswer, title: 'Ответь на первое событие', description: 'Твоё решение станет частью истории.' }
    ];
    html = header('Цели', 'Каждая история начинается с первого шага.') + `<div class="progress-card"><div><div class="eyebrow">ТВОЙ ПРОГРЕСС</div><h2>Первые шаги</h2><p>Познакомься с миром и начни свою историю.</p></div><div class="progress-number">${tasks.filter(t=>t.done).length}<small> / ${tasks.length}</small></div></div><div class="goal-list">${tasks.map((t,i)=>`<div class="goal-item"><div class="goal-check ${t.done ? 'done' : ''}">${t.done ? '✓' : String(i+1).padStart(2,'0')}</div><div><strong>${t.title}</strong><p>${t.description}</p></div><span>${t.done ? 'ВЫПОЛНЕНО' : 'ВПЕРЕДИ'}</span></div>`).join('')}</div><p class="notice">Это стартовые цели бета-версии. Сюжетные цели и персонажи появятся позже.</p>`;
  } else if (view === 'event') {
    html = header('Событие', 'История ждёт твоего решения.') + `<section class="event-hero"><div class="eyebrow">✦ &nbsp; ПЕРВОЕ СОБЫТИЕ</div><h2>Неожиданная записка</h2><p>Ты находишь записку: «Сегодня произойдёт кое-что важное. Будь готов». Подписи нет. Что ты сделаешь?</p><span>ТВОЙ ХОД &nbsp; ↗</span></section><div class="panel event-panel"><h3>Твоё решение</h3><p>Опиши, как поступит твой персонаж.</p><textarea id="event-answer" maxlength="2000" placeholder="Я решаю...">${escapeHtml(state.eventAnswer || '')}</textarea><button class="primary" id="save-event">Сохранить ответ ↗</button><p class="event-disclaimer">Это пример события: сюжетные последствия и реакции пока не подключены.</p></div>`;
  } else if (view === 'messages') {
    html = header('Сообщения', 'Для разговоров, которые меняют всё.') + '<div class="panel"><h3>Пока здесь тихо ✉</h3><p>Личные чаты с персонажами появятся позже, когда мы подключим нейросеть и сюжет.</p></div>';
  } else {
    html = header('Мой профиль', 'Персонаж, с которого всё началось.') + `<div class="panel"><div class="avatar profile-avatar">${avatar()}</div><h3>${escapeHtml(state.name || 'Твой персонаж')}</h3><div class="status">@${escapeHtml(state.username || 'username')}</div><p class="profile-bio">${escapeHtml(state.profileBio || 'Здесь будет описание твоего профиля.')}</p><div class="profile-detail"><strong>О ПЕРСОНАЖЕ</strong><p class="profile-bio">${escapeHtml(state.bio || 'История персонажа ещё не написана.')}</p></div><button class="primary" id="open-setup">${state.name ? 'Изменить профиль и мир' : 'Создать персонажа'} ↗</button>${useSupabase ? `<div class="account-info"><strong>ДОСТУП К НЕЙРОСЕТИ</strong><p>${accessToken ? 'Вход выполнен в этой вкладке.' : 'Войди, чтобы получать ответы нейросети.'}</p><button class="retry-dismiss" id="account-action">${accessToken ? 'Выйти из аккаунта' : 'Войти в аккаунт'}</button></div>` : ''}<button class="reset profile-reset" id="profile-reset">↺ &nbsp; Начать заново</button></div>`;
  }
  $('#main').innerHTML = html;
  if (view === 'feed' && $('#post-input')) $('#post-input').value = sessionStorage.getItem('kazahstagram-post-draft') || ''; 
  $('#open-setup')?.addEventListener('click', openSetup);
  $('#publish')?.addEventListener('click', () => {
    if (!state.name) return openSetup();
    const input = $('#post-input'); const text = input.value.trim();
    if (!text) { input.focus(); return; }
    if (state.pendingReaction) { generationNotice = 'Сначала повтори предыдущий запрос или оставь его без ответа.'; sessionStorage.setItem('kazahstagram-post-draft', text); render(); return; }
    if (useSupabase && !accessToken) { sessionStorage.setItem('kazahstagram-post-draft', text); pendingLoginRetry = false; $('#login').showModal(); return; }
    const previousFeed = state.feed;
    const pending = { id: crypto.randomUUID(), name: state.name, world: state.world, scenario: state.scenario, text };
    state.feed = [{name:state.name,username:state.username,text,isUser:true}, ...(state.feed || [])];
    state.pendingReaction = pending;
    if (!save()) { state.feed = previousFeed; delete state.pendingReaction; return; }
    sessionStorage.removeItem('kazahstagram-post-draft');
    generateReaction(pending);
  });
  $('#retry-reaction')?.addEventListener('click', () => {
    if (useSupabase && !accessToken) { pendingLoginRetry = true; $('#login').showModal(); return; }
    generateReaction(state.pendingReaction);
  });
  $('#dismiss-reaction')?.addEventListener('click', () => { delete state.pendingReaction; save(); generationNotice = ''; render(); });
  $('#account-action')?.addEventListener('click', () => { if (accessToken) { accessToken = ''; sessionStorage.removeItem('kazahstagram-access-token'); render(); } else { pendingLoginRetry = false; $('#login').showModal(); } });
  $('#profile-reset')?.addEventListener('click', resetWorld);
  $('#save-event')?.addEventListener('click', () => { state.eventAnswer = $('#event-answer').value.trim(); if (save()) { const btn = $('#save-event'); btn.textContent = 'Сохранено ✓'; } });
}
async function generateReaction(pending) {
  if (!pending || generating) return;
  generating = true; generationNotice = 'Нейросеть придумывает реакцию мира...'; render();
  try {
    const endpoint = useSupabase ? `${SUPABASE_URL}/functions/v1/generate-feed` : './api/generate';
    const headers = {'Content-Type':'application/json'};
    if (useSupabase) { headers.apikey = SUPABASE_PUBLIC_KEY; headers.Authorization = `Bearer ${accessToken}`; }
    const response = await fetch(endpoint, {method:'POST', headers, body:JSON.stringify(pending)});
    let data; try { data = await response.json(); } catch { throw new Error('Сервер вернул непонятный ответ. Проверь, что функция Supabase развёрнута.'); }
    if (!response.ok) { if (response.status === 401 && useSupabase) { accessToken = ''; sessionStorage.removeItem('kazahstagram-access-token'); } throw new Error(data.error || 'Ошибка генерации.'); }
    if (!Array.isArray(data.posts)) throw new Error('Нейросеть вернула некорректный ответ.');
    if (state.pendingReaction?.id === pending.id) { state.feed = [...data.posts, ...(state.feed || [])]; delete state.pendingReaction; save(); generationNotice = 'Мир ответил на твой пост.'; }
  } catch (error) { if (state.pendingReaction?.id === pending.id) generationNotice = `${error.message} Твой пост сохранён — запрос можно повторить.`; }
  finally { generating = false; render(); }
}
function openSetup() { const form = $('#setup-form'); for (const key of ['name','username','profileBio','bio','world','scenario']) form.elements[key].value = state[key] || ''; form.elements.avatar.value = ''; $('#setup').showModal(); }
$('#navigation').addEventListener('click', e => { const btn = e.target.closest('[data-view]'); if (btn) { view = btn.dataset.view; render(); window.scrollTo(0,0); } });
$('#close-login').addEventListener('click', () => $('#login').close());
$('#login-form').addEventListener('submit', async e => {
  e.preventDefault(); const form = e.currentTarget; const button = form.querySelector('[type=submit]'); const message = $('#login-error'); button.disabled = true; message.textContent = 'Входим...';
  try {
    const response = await fetch(`${SUPABASE_URL}/auth/v1/token?grant_type=password`, { method:'POST', headers: { apikey: SUPABASE_PUBLIC_KEY, 'Content-Type':'application/json' }, body:JSON.stringify({ email:form.elements.email.value.trim(), password:form.elements.password.value }) });
    const data = await response.json();
    if (!response.ok || !data.access_token) throw new Error('Не удалось войти. Проверь почту и пароль, а также создан ли твой аккаунт в Supabase.');
    accessToken = data.access_token; sessionStorage.setItem('kazahstagram-access-token', accessToken); form.elements.password.value = ''; message.textContent = ''; $('#login').close(); generationNotice = 'Вход выполнен.'; render(); if (pendingLoginRetry && state.pendingReaction) { pendingLoginRetry = false; generateReaction(state.pendingReaction); }
  } catch (err) { message.textContent = err.message || 'Не удалось связаться с Supabase.'; } finally { button.disabled = false; }
});
$('#top-avatar').addEventListener('click', () => { view = 'profile'; render(); });
$('#close-setup').addEventListener('click', () => $('#setup').close());
$('#setup-form').addEventListener('submit', async e => { e.preventDefault(); const form = e.currentTarget; const file = form.elements.avatar.files[0]; if (file && (!['image/jpeg','image/png','image/webp'].includes(file.type) || file.size > 500_000)) { alert('Выбери PNG, JPEG или WebP размером до 500 КБ.'); return; } const previous = {...state}; for (const key of ['name','username','profileBio','bio','world','scenario']) state[key] = form.elements[key].value.trim(); state.username = state.username.replace(/^@+/, ''); if (!state.name || !state.username || !state.world || !state.scenario) { state = previous; alert('Заполни имя, юзернейм, название и сценарий мира.'); return; } if (file) state.avatar = await new Promise((resolve, reject) => { const reader = new FileReader(); reader.onload = () => resolve(reader.result); reader.onerror = reject; reader.readAsDataURL(file); }); if (!save()) { state = previous; return; } $('#setup').close(); view = 'feed'; render(); });
const scenarioIdeas = {
  mystery: ['Город после полуночи', 'В современном городе начинают происходить странные события: люди получают загадочные сообщения, а новости противоречат друг другу. Герою предстоит понять, что происходит, и решить, кому доверять.'],
  drama: ['Соседи и секреты', 'В оживлённом городе каждый занят своей жизнью, но за красивыми профилями скрываются секреты, дружба, ревность и неожиданные знакомства. Один пост может всё изменить.'],
  fantasy: ['Город между мирами', 'В современном городе тайно существует магия. Необычные происшествия постепенно раскрывают существование другого мира, а его обитатели следят за жизнью людей в соцсетях.']
};
document.querySelectorAll('[data-scenario]').forEach(button => button.addEventListener('click', () => { const [world, scenario] = scenarioIdeas[button.dataset.scenario]; const form = $('#setup-form'); if ((form.elements.world.value || form.elements.scenario.value) && !confirm('Заменить название и сценарий мира выбранной идеей?')) return; form.elements.world.value = world; form.elements.scenario.value = scenario; }));
function resetWorld() { if (confirm('Удалить персонажа, мир и посты из этого браузера? Это нельзя отменить.')) { localStorage.removeItem(KEY); state = {}; generationNotice = ''; view = 'feed'; render(); } }
$('#reset').addEventListener('click', resetWorld);
render();
