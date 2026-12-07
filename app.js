const SUPABASE_URL = 'https://uavhshsfxhielvkarsff.supabase.co';
// This is the public project key, not a service key.
const SUPABASE_PUBLIC_KEY = 'sb_publishable_evx2ZlXghfXOqWIZpxV9OQ_UCFEsObE';
const SESSION_KEY = 'kazahstagram-session-v1';
const LEGACY_KEY = 'kazahstagram-demo-v1';
const LEGACY_RESET = 'kazahstagram-post-reset-v1';
const $ = s => document.querySelector(s);
const esc = value => String(value ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let session = null, state = {}, activeWorld = null, worlds = [], view = 'feed';
let busy = false, generating = false, notice = '', syncNotice = '', refreshPromise = null;
let saveQueue = Promise.resolve(true), saveFailed = false, writeRevision = 0;
let loginMode = 'password';
try { session = JSON.parse(localStorage.getItem(SESSION_KEY)); } catch { localStorage.removeItem(SESSION_KEY); }
// One-time cleanup of old local posts, as requested. This runs separately in each browser.
try {
  if (!localStorage.getItem(LEGACY_RESET)) {
    const old = JSON.parse(localStorage.getItem(LEGACY_KEY) || '{}');
    delete old.posts; delete old.feed; delete old.pendingReaction;
    if (old.name) localStorage.setItem(LEGACY_KEY, JSON.stringify(old));
    localStorage.setItem(LEGACY_RESET, '1');
  }
} catch { /* Invalid legacy data is not imported. */ }
function rememberSession(value) {
  session = value;
  if (value) localStorage.setItem(SESSION_KEY, JSON.stringify(value));
  else localStorage.removeItem(SESSION_KEY);
}
async function getToken() {
  if (!session?.access_token) throw new Error('Войди в аккаунт ещё раз.');
  if ((session.expires_at || 0) > Date.now() / 1000 + 60) return session.access_token;
  if (!session.refresh_token) { rememberSession(null); throw new Error('Сессия истекла. Войди снова.'); }
  if (!refreshPromise) refreshPromise = (async () => {
    const response = await fetch(`${SUPABASE_URL}/auth/v1/token?grant_type=refresh_token`, { method:'POST', headers:{apikey:SUPABASE_PUBLIC_KEY,'Content-Type':'application/json'}, body:JSON.stringify({refresh_token:session.refresh_token}) });
    if (!response.ok) { if ([400,401,403].includes(response.status)) rememberSession(null); throw new Error('Не удалось обновить вход. Проверь интернет или войди снова.'); }
    const data = await response.json();
    data.expires_at = Math.floor(Date.now()/1000) + (data.expires_in || 3600);
    rememberSession(data); return data.access_token;
  })().finally(() => { refreshPromise = null; });
  return refreshPromise;
}
async function api(path, options = {}) {
  const token = await getToken();
  const response = await fetch(`${SUPABASE_URL}${path}`, { ...options, headers: {apikey: SUPABASE_PUBLIC_KEY, Authorization:`Bearer ${token}`, 'Content-Type':'application/json', ...(options.headers || {})} });
  if (!response.ok) {
    let detail = {}; try { detail = await response.json(); } catch {}
    if (response.status === 401) throw new Error('Вход истёк. Войди в аккаунт ещё раз.');
    if (response.status === 404 || detail.code === 'PGRST205' || detail.code === '42P01') throw new Error('Хранилище миров ещё не настроено. Выполни SQL для миров в Supabase.');
    throw new Error(detail.error || detail.message || 'Не удалось связаться с Supabase. Проверь подключение и настройки.');
  }
  return response.status === 204 ? null : response.json();
}
function queueSave() {
  if (!activeWorld) return Promise.resolve(false);
  const worldId = activeWorld.id;
  const snapshot = JSON.stringify({title:state.world, data:state, updated_at:new Date().toISOString()});
  const revision = ++writeRevision;
  syncNotice = 'Сохраняем мир…';
  saveQueue = saveQueue.catch(() => false).then(async () => {
    try {
      const result = await api(`/rest/v1/kazahstagram_worlds?id=eq.${encodeURIComponent(worldId)}&select=id`, {method:'PATCH', headers:{Prefer:'return=representation'}, body:snapshot});
      if (!Array.isArray(result) || !result.length) throw new Error('Мир не найден или доступ к нему потерян.');
      if (revision === writeRevision) { saveFailed = false; syncNotice = 'Мир сохранён'; }
      return true;
    } catch (error) {
      if (revision === writeRevision) { saveFailed = true; syncNotice = `Не удалось сохранить: ${error.message}`; }
      return false;
    } finally { if (activeWorld?.id === worldId) updateSync(); }
  });
  updateSync(); return saveQueue;
}
function updateSync() { const el = $('#sync-status'); if (el) el.textContent = syncNotice; }
async function flushWorld() {
  await saveQueue;
  if (saveFailed && !await queueSave()) { notice = 'Изменения ещё не сохранены. Проверь интернет и попробуй снова.'; renderGame(); return false; }
  return true;
}
function initials() { return esc((state.name || 'К').trim().charAt(0).toUpperCase()); }
function avatar() { return state.avatar && /^data:image\/(png|jpeg|webp);base64,/.test(state.avatar) ? `<img src="${esc(state.avatar)}" alt="">` : initials(); }
function showScreen(screen) {
  $('#landing').hidden = screen !== 'landing'; $('#worlds-screen').hidden = screen !== 'worlds'; $('#game-layout').hidden = screen !== 'game';
  $('.topbar').hidden = screen === 'landing';
  window.scrollTo(0,0);
}
function renderLanding() {
  showScreen('landing');
  $('#landing').innerHTML = `<div class="landing-nav"><span class="landing-brand"><span class="brand-icon">✳</span> kazahstagram<span class="brand-dot">.</span></span><span class="landing-version">БЕТА 0.2</span></div><section class="landing-hero"><div class="landing-copy"><div class="landing-kicker">✦ &nbsp; ТВОЯ ИСТОРИЯ УЖЕ ЖДЁТ</div><h1>Целый мир.<br><em>Твоя история.</em></h1><p>Создай своего персонажа и окажись в мире, который оживает от каждого твоего слова.</p><button class="primary landing-button" id="landing-login">Войти в аккаунт <span>↗</span></button><div class="landing-hint">✳ &nbsp; Твой мир доступен с разных устройств после входа</div></div><div class="landing-visual"><div class="landing-overlay"><span>ЭТО ТВОЯ ИСТОРИЯ</span><strong>Каким будет<br>твой мир?</strong><small>01 / БЕСКОНЕЧНОСТЬ</small></div></div></section><div class="landing-foot"><span>СОЗДАВАЙ. ИССЛЕДУЙ. ЖИВИ.</span><span>СДЕЛАНО ДЛЯ ИСТОРИЙ ✳</span></div>`;
  $('#landing-login').onclick = openLogin;
}
function openLogin() { loginMode = 'password'; $('#login-error').textContent = ''; $('#login-form').reset(); $('#login').showModal(); }
async function loadWorlds() {
  showScreen('worlds'); $('#worlds-screen').innerHTML = '<div class="screen-loading">Загружаем твои миры…</div>';
  try { worlds = await api('/rest/v1/kazahstagram_worlds?select=id,title,data,updated_at&order=updated_at.desc'); renderWorlds(); }
  catch (error) { $('#worlds-screen').innerHTML = `<div class="worlds-heading"><div><div class="eyebrow">ТВОИ ИСТОРИИ</div><h1>Мои миры</h1></div><button class="quiet-button" id="worlds-logout">Выйти</button></div><div class="error-panel"><strong>Не получилось загрузить миры</strong><p>${esc(error.message)}</p><button class="primary" id="reload-worlds">Попробовать снова ↗</button></div>`; $('#reload-worlds').onclick = loadWorlds; $('#worlds-logout').onclick = logout; }
}
function renderWorlds() {
  showScreen('worlds');
  let legacy = null; try { legacy = JSON.parse(localStorage.getItem(LEGACY_KEY) || 'null'); } catch {}
  const cards = worlds.map(w => `<button class="world-tile" data-world-id="${esc(w.id)}"><div class="world-tile-art"><span>✳</span><small>ТВОЯ ИСТОРИЯ</small></div><div class="world-tile-body"><span class="world-status">● &nbsp; ПРОДОЛЖИТЬ ИСТОРИЮ</span><h3>${esc(w.title)}</h3><p>${esc(w.data?.name || 'Твой персонаж')} · @${esc(w.data?.username || 'player')}</p><span class="world-arrow">↗</span></div></button>`).join('');
  $('#worlds-screen').innerHTML = `<div class="worlds-heading"><div><div class="eyebrow">✦ &nbsp; С РАДОСТЬЮ ЖДАЛИ ТЕБЯ</div><h1>Твои миры<span class="brand-dot">.</span></h1><p>Каждая история ждёт своего продолжения.</p></div><button class="quiet-button" id="worlds-logout">Выйти из аккаунта ↗</button></div><div class="worlds-subheading"><div><strong>Мои истории</strong><span>${worlds.length} ${worlds.length === 1 ? 'мир' : 'миров'}</span></div><button class="primary" id="new-world">＋ &nbsp; Новый мир</button></div>${legacy?.name ? '<div class="legacy-card"><div><strong>Нашли твою прежнюю историю ✨</strong><p>Перенеси персонажа и мир в аккаунт. Старые посты очищены.</p></div><button class="quiet-button" id="import-world">Перенести ↗</button></div>' : ''}<div class="world-grid">${cards}<button class="world-tile new-world-tile" id="new-world-card"><span>＋</span><strong>Создать новый мир</strong><small>Твоя следующая история</small></button></div>${worlds.length ? '' : '<p class="empty-worlds">Здесь появятся созданные тобой миры. Начни с первого ✨</p>'}<p class="worlds-footer">✳ &nbsp; KAZAHSTAGRAM &nbsp; · &nbsp; СОЗДАНО ДЛЯ ТВОИХ ИСТОРИЙ</p>`;
  $('#worlds-logout').onclick = logout; $('#new-world').onclick = () => openSetup(true); $('#new-world-card').onclick = () => openSetup(true);
  $('#import-world')?.addEventListener('click', async () => { if (busy) return; busy = true; const button = $('#import-world'); button.disabled = true; try { const data = {...legacy}; delete data.posts; delete data.feed; delete data.pendingReaction; await createWorld(data); localStorage.removeItem(LEGACY_KEY); } catch(e) { alert(e.message); button.disabled = false; } finally { busy = false; } });
  document.querySelectorAll('[data-world-id]').forEach(btn => btn.addEventListener('click', () => { const found = worlds.find(w => w.id === btn.dataset.worldId); if (!found) return; activeWorld = found; state = found.data || {}; view = 'feed'; notice = ''; saveFailed = false; syncNotice = 'Мир сохранён'; renderGame(); }));
}
async function createWorld(data) {
  const result = await api('/rest/v1/kazahstagram_worlds?select=id,title,data,updated_at', {method:'POST', headers:{Prefer:'return=representation'}, body:JSON.stringify({title:data.world,data})});
  if (!Array.isArray(result) || !result[0]) throw new Error('Не удалось создать мир.');
  activeWorld = result[0]; state = result[0].data; view = 'feed'; notice = ''; saveFailed = false; syncNotice = 'Мир сохранён'; renderGame();
}
async function logout() { if (activeWorld && !await flushWorld()) return; rememberSession(null); activeWorld = null; state = {}; renderLanding(); }
function post(p) { const own = !!p.isUser; return `<article class="post"><div class="post-head"><div class="avatar" style="background:${own ? '#e9c8ab' : '#dce8d7'}">${own ? avatar() : esc((p.name || '?')[0].toUpperCase())}</div><div><strong>${esc(p.name)}</strong><small>@${esc(p.username)} · ${own ? 'твой пост' : 'ответ нейросети'}</small></div><span class="dots">···</span></div><p class="post-text">${esc(p.text)}</p><div class="post-actions"><div><span>♡</span> История</div><div class="post-tag">${own ? 'ТВОЯ ИСТОРИЯ' : 'AI'}</div></div></article>`; }
function header(title, subtitle) { return `<div class="main-header"><div><div class="eyebrow">ТВОЙ МИР, ТВОИ ПРАВИЛА</div><h1>${title}</h1><p>${subtitle}</p></div><span class="date">✳ &nbsp; ИСТОРИЯ НАЧИНАЕТСЯ ЗДЕСЬ</span></div>`; }
function renderGame() {
  if (!activeWorld) return;
  showScreen('game'); $('#top-avatar').innerHTML = avatar(); $('#world-title').textContent = state.world || 'Новый мир'; $('#world-desc').textContent = state.scenario || '';
  document.querySelectorAll('.nav').forEach(el => el.classList.toggle('active', el.dataset.view === view));
  let html = '';
  if (view === 'feed') {
    html = header('Лента', 'Всё, что происходит в твоём мире.') + `<section class="hero"><div class="hero-badge">✦ &nbsp; ТВОЙ МИР</div><div class="eyebrow">✦ &nbsp; ИСТОРИЯ ПРОДОЛЖАЕТСЯ</div><h2>Привет, ${esc(state.name)}!</h2><p>Твоя история уже началась. Поделись мыслями с миром.</p><button class="primary" id="open-setup">Изменить историю <span>↗</span></button></section><div class="section-heading"><h2>Лента <span style="color:#9db18c">✳</span></h2><small>Новые истории и события</small></div><section class="composer"><div class="compose-row"><div class="avatar">${avatar()}</div><textarea id="post-input" maxlength="2000" aria-label="Текст поста" placeholder="Что у тебя нового?"></textarea></div><div class="composer-bottom"><span>✎ &nbsp; Поделись своей историей</span><button class="primary" id="publish" ${generating ? 'disabled' : ''}>${generating ? 'Мир отвечает...' : 'Опубликовать ↗'}</button></div></section>${notice ? `<p class="notice" role="status">${esc(notice)}</p>` : ''}${state.pendingReaction && !generating ? '<div class="retry-card"><strong>Мир ещё не ответил на пост</strong><p>Пост сохранён. Можно повторить запрос, не публикуя его снова.</p><button class="primary" id="retry-reaction">Повторить запрос ↗</button><button class="retry-dismiss" id="dismiss-reaction">Оставить без ответа</button></div>' : ''}${(state.feed || []).map(post).join('')}${!(state.feed || []).length ? '<div class="empty-feed"><span>✳</span><strong>Здесь пока тихо</strong><p>Напиши первый пост, и мир сможет на него ответить.</p></div>' : ''}`;
  } else if (view === 'goals') {
    const tasks = [{done:!!state.name,title:'Создай своего персонажа',description:'Дай имя и историю своему герою.'},{done:!!(state.feed || []).some(p=>p.isUser),title:'Поделись первой мыслью',description:'Опубликуй свой первый пост в ленте.'},{done:!!state.eventAnswer,title:'Ответь на первое событие',description:'Твоё решение станет частью истории.'}];
    html = header('Цели','Каждая история начинается с первого шага.') + `<div class="progress-card"><div><div class="eyebrow">ТВОЙ ПРОГРЕСС</div><h2>Первые шаги</h2><p>Познакомься с миром и начни свою историю.</p></div><div class="progress-number">${tasks.filter(t=>t.done).length}<small> / ${tasks.length}</small></div></div><div class="goal-list">${tasks.map((t,i)=>`<div class="goal-item"><div class="goal-check ${t.done ? 'done' : ''}">${t.done ? '✓' : String(i+1).padStart(2,'0')}</div><div><strong>${t.title}</strong><p>${t.description}</p></div><span>${t.done ? 'ВЫПОЛНЕНО' : 'ВПЕРЕДИ'}</span></div>`).join('')}</div><p class="notice">Сюжетные цели и персонажи появятся позже.</p>`;
  } else if (view === 'event') {
    html = header('Событие','История ждёт твоего решения.') + `<section class="event-hero"><div class="eyebrow">✦ &nbsp; ПЕРВОЕ СОБЫТИЕ</div><h2>Неожиданная записка</h2><p>Ты находишь записку: «Сегодня произойдёт кое-что важное. Будь готов». Подписи нет. Что ты сделаешь?</p><span>ТВОЙ ХОД &nbsp; ↗</span></section><div class="panel event-panel"><h3>Твоё решение</h3><p>Опиши, как поступит твой персонаж.</p><textarea id="event-answer" maxlength="2000" placeholder="Я решаю...">${esc(state.eventAnswer || '')}</textarea><button class="primary" id="save-event">Сохранить ответ ↗</button><p class="event-disclaimer">Это пример события: сюжетные последствия и реакции пока не подключены.</p></div>`;
  } else if (view === 'messages') html = header('Сообщения','Для разговоров, которые меняют всё.') + '<div class="panel"><h3>Пока здесь тихо ✉</h3><p>Личные чаты с персонажами появятся позже.</p></div>';
  else html = header('Профиль','Персонаж, с которого всё началось.') + `<div class="panel"><div class="avatar profile-avatar">${avatar()}</div><h3>${esc(state.name)}</h3><div class="status">@${esc(state.username)}</div><p class="profile-bio">${esc(state.profileBio || 'Здесь будет описание твоего профиля.')}</p><div class="profile-detail"><strong>О ПЕРСОНАЖЕ</strong><p class="profile-bio">${esc(state.bio || 'История персонажа ещё не написана.')}</p></div><button class="primary" id="open-setup">Изменить профиль и мир ↗</button><button class="reset profile-reset" id="profile-worlds">← &nbsp; Мои миры</button></div>`;
  $('#main').innerHTML = `<div class="sync-line" id="sync-status" role="status">${esc(syncNotice)}</div>` + html;
  $('#open-setup')?.addEventListener('click', () => openSetup(false));
  $('#profile-worlds')?.addEventListener('click', backToWorlds);
  $('#publish')?.addEventListener('click', async () => { const text = $('#post-input').value.trim(); if (!text) return $('#post-input').focus(); if (state.pendingReaction) { notice = 'Сначала повтори предыдущий запрос или оставь его без ответа.'; renderGame(); return; } const pending = {id:crypto.randomUUID(),name:state.name,world:state.world,scenario:state.scenario,text}; state.feed = [{name:state.name,username:state.username,text,isUser:true}, ...(state.feed || [])]; state.pendingReaction = pending; notice = ''; renderGame(); if (await queueSave()) generateReaction(pending); else { notice = 'Пост ещё не сохранён. Повтори запрос после восстановления связи.'; renderGame(); } });
  $('#retry-reaction')?.addEventListener('click', async () => { if (await flushWorld()) generateReaction(state.pendingReaction); });
  $('#dismiss-reaction')?.addEventListener('click', () => { delete state.pendingReaction; notice = ''; queueSave(); renderGame(); });
  $('#save-event')?.addEventListener('click', () => { state.eventAnswer = $('#event-answer').value.trim(); queueSave(); $('#save-event').textContent = 'Сохранение…'; });
}
async function generateReaction(pending) {
  if (!pending || generating) return; const worldId = activeWorld.id;
  generating = true; notice = 'Нейросеть придумывает реакцию мира…'; renderGame();
  try {
    const data = await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify(pending)});
    if (!Array.isArray(data.posts)) throw new Error('Нейросеть вернула некорректный ответ.');
    if (activeWorld?.id === worldId && state.pendingReaction?.id === pending.id) { state.feed = [...data.posts, ...(state.feed || [])]; delete state.pendingReaction; notice = 'Мир ответил на твой пост.'; await queueSave(); }
  } catch(error) { if (activeWorld?.id === worldId && state.pendingReaction?.id === pending.id) notice = `${error.message} Твой пост сохранён — запрос можно повторить.`; }
  finally { generating = false; renderGame(); }
}
async function backToWorlds() { if (generating) { notice = 'Подожди, пока мир ответит.'; renderGame(); return; } if (!await flushWorld()) return; activeWorld = null; state = {}; await loadWorlds(); }
$('#back-worlds').onclick = backToWorlds;
$('#top-avatar').onclick = () => { if (activeWorld) { view = 'profile'; renderGame(); } };
$('#navigation').onclick = e => { const btn = e.target.closest('[data-view]'); if (btn && activeWorld) { view = btn.dataset.view; renderGame(); } };
let creating = false;
function openSetup(isNew) { creating = isNew; const form = $('#setup-form'); for (const key of ['name','username','profileBio','bio','world','scenario']) form.elements[key].value = isNew ? '' : state[key] || ''; form.elements.avatar.value = ''; $('#setup').showModal(); }
$('#close-setup').onclick = () => $('#setup').close();
$('#setup-form').onsubmit = async e => {
  e.preventDefault(); if (busy) return; const form = e.currentTarget, file = form.elements.avatar.files[0];
  if (file && (!['image/jpeg','image/png','image/webp'].includes(file.type) || file.size > 500_000)) return alert('Выбери PNG, JPEG или WebP размером до 500 КБ.');
  const data = creating ? {} : {...state}; for (const key of ['name','username','profileBio','bio','world','scenario']) data[key] = form.elements[key].value.trim(); data.username = data.username.replace(/^@+/, '');
  if (!data.name || !data.username || !data.world || !data.scenario) return alert('Заполни имя, юзернейм, название и сценарий мира.');
  busy = true; const button = form.querySelector('[type=submit]'); button.disabled = true;
  try {
    if (file) data.avatar = await new Promise((resolve, reject) => {const r = new FileReader(); r.onload=()=>resolve(r.result); r.onerror=reject; r.readAsDataURL(file);});
    if (creating) await createWorld(data); else { state = data; await queueSave(); renderGame(); }
    $('#setup').close();
  } catch (error) { alert(error.message || 'Не удалось сохранить мир.'); }
  finally { busy = false; button.disabled = false; }
};
$('#close-login').onclick = () => $('#login').close();
$('#login-form').onsubmit = async e => {
  e.preventDefault(); const form = e.currentTarget, button = form.querySelector('[type=submit]'), message = $('#login-error'); button.disabled = true; message.textContent = 'Входим…';
  try {
    const response = await fetch(`${SUPABASE_URL}/auth/v1/token?grant_type=password`, {method:'POST',headers:{apikey:SUPABASE_PUBLIC_KEY,'Content-Type':'application/json'},body:JSON.stringify({email:form.elements.email.value.trim(),password:form.elements.password.value})});
    const data = await response.json(); if (!response.ok || !data.access_token) throw new Error('Не удалось войти. Проверь почту и пароль аккаунта Supabase.');
    data.expires_at = Math.floor(Date.now()/1000) + (data.expires_in || 3600); rememberSession(data); form.elements.password.value = ''; message.textContent = ''; $('#login').close(); await loadWorlds();
  } catch(error) { message.textContent = error.message || 'Не удалось связаться с Supabase.'; }
  finally { button.disabled = false; }
};
const scenarioIdeas = {
  mystery:['Город после полуночи','В современном городе начинают происходить странные события: люди получают загадочные сообщения, а новости противоречат друг другу. Герою предстоит понять, что происходит, и решить, кому доверять.'],
  drama:['Соседи и секреты','В оживлённом городе каждый занят своей жизнью, но за красивыми профилями скрываются секреты, дружба, ревность и неожиданные знакомства. Один пост может всё изменить.'],
  fantasy:['Город между мирами','В современном городе тайно существует магия. Необычные происшествия постепенно раскрывают существование другого мира, а его обитатели следят за жизнью людей в соцсетях.']
};
document.querySelectorAll('[data-scenario]').forEach(button => button.onclick = () => { const [world, scenario] = scenarioIdeas[button.dataset.scenario], form = $('#setup-form'); if ((form.elements.world.value || form.elements.scenario.value) && !confirm('Заменить название и сценарий мира выбранной идеей?')) return; form.elements.world.value = world; form.elements.scenario.value = scenario; });
$('#reset').onclick = () => { if (confirm('Очистить посты в этом мире? Другие данные сохранятся.')) { state.feed = []; delete state.pendingReaction; notice = ''; queueSave(); renderGame(); } };
if (session?.access_token) loadWorlds(); else renderLanding();
