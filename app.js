const KEY = 'kazahstagram-demo-v1';
const $ = (s) => document.querySelector(s);
const escapeHtml = (value = '') => String(value).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let state;
try { state = JSON.parse(localStorage.getItem(KEY)) || {}; } catch { state = {}; }
let view = 'feed';
const save = () => { try { localStorage.setItem(KEY, JSON.stringify(state)); return true; } catch { alert('Не удалось сохранить данные в браузере. Попробуйте выбрать аватарку меньшего размера.'); return false; } };
const initials = () => escapeHtml((state.name || 'К').trim().charAt(0).toUpperCase());
const avatar = () => state.avatar ? `<img src="${escapeHtml(state.avatar)}" alt="">` : initials();
const demoPosts = [
  { name:'город говорит', username:'city.talks', color:'#e6d9c8', text:'Кажется, сегодня в воздухе что-то необычное. А может, это просто начало новой истории? ✨' },
  { name:'наблюдатель', username:'observer', color:'#dce8d7', text:'Люблю моменты, когда ещё ничего не произошло, но уже чувствуешь: впереди что-то интересное.' },
  { name:'тихое место', username:'quiet.place', color:'#e9e4d4', text:'Каждый мир начинается с одной маленькой истории. Какой будет твоя?' }
];
function post(p, isUser = false) { return `<article class="post"><div class="post-head"><div class="avatar" style="background:${isUser ? '#e9c8ab' : p.color}">${isUser ? avatar() : escapeHtml(p.name[0].toUpperCase())}</div><div><strong>${escapeHtml(p.name)}</strong><small>@${escapeHtml(p.username)} · ${isUser ? 'только что' : 'пример поста'}</small></div><span class="dots">···</span></div><p class="post-text">${escapeHtml(p.text)}</p><div class="post-actions"><div><span>♡</span> Нравится</div><div><span>♧</span> Комментарии</div><div class="post-tag">${isUser ? 'ТВОЯ ИСТОРИЯ' : 'ДЕМО'}</div></div></article>`; }
function header(title, subtitle) { return `<div class="main-header"><div><div class="eyebrow">ТВОЙ МИР, ТВОИ ПРАВИЛА</div><h1>${title}</h1><p>${subtitle}</p></div><span class="date">✳ &nbsp; ИСТОРИЯ НАЧИНАЕТСЯ ЗДЕСЬ</span></div>`; }
function render() {
  $('#top-avatar').innerHTML = avatar();
  $('#world-title').textContent = state.world || 'Новый мир';
  $('#world-desc').textContent = state.scenario || 'История только начинается. Каким будет этот мир?';
  document.querySelectorAll('.nav').forEach(el => el.classList.toggle('active', el.dataset.view === view));
  let html = '';
  if (view === 'feed') {
    html = header('Главная', 'Здесь начинается твоя история.') + `<section class="hero"><div class="eyebrow">✦ &nbsp; МИР ЖДЁТ ТЕБЯ</div><h2>${state.name ? `Привет, ${escapeHtml(state.name)}!` : 'Привет, это Kazahstagram'}</h2><p>${state.name ? 'Твоя история уже началась. Поделись мыслями с миром.' : 'Создай персонажа, придумай свой мир и посмотри, куда приведёт тебя история.'}</p><button class="primary" id="open-setup">${state.name ? 'Изменить историю' : 'Создать свою историю'} <span>↗</span></button></section><div class="section-heading"><h2>Лента <span style="color:#9db18c">✳</span></h2><small>Новые истории и события</small></div><section class="composer"><div class="compose-row"><div class="avatar">${avatar()}</div><textarea id="post-input" maxlength="2000" aria-label="Текст поста" placeholder="Что у тебя нового?"></textarea></div><div class="composer-bottom"><span>✎ &nbsp; Поделись своей историей</span><button class="primary" id="publish">Опубликовать &nbsp; ↗</button></div></section>` + (state.posts || []).map(p=>post(p,true)).join('') + demoPosts.map(p=>post(p)).join('') + '<p class="notice">Это примеры постов, а не ответы нейросети. Настоящие реакции появятся после подключения AI.</p>';
  } else if (view === 'goals') {
    html = header('Цели', 'Маленькие шаги к большой истории.') + `<div class="panel"><h3>Всё только начинается ✧</h3><p>Здесь появятся сюжетные цели и новые персонажи. Пока эта часть игры находится в разработке.</p><div class="event-box"><strong>✦ &nbsp; Первое событие</strong><p>Ты находишь записку: «Сегодня произойдёт кое-что важное. Будь готов». Что ты сделаешь?</p><textarea id="event-answer" maxlength="2000" placeholder="Напиши своё решение...">${escapeHtml(state.eventAnswer || '')}</textarea><button class="primary" id="save-event">Сохранить ответ ↗</button><p>Это пример события: реакции персонажей пока не генерируются.</p></div></div>`;
  } else if (view === 'messages') {
    html = header('Сообщения', 'Для разговоров, которые меняют всё.') + '<div class="panel"><h3>Пока здесь тихо ✉</h3><p>Личные чаты с персонажами появятся позже, когда мы подключим нейросеть и сюжет.</p></div>';
  } else {
    html = header('Мой профиль', 'Персонаж, с которого всё началось.') + `<div class="panel"><div class="avatar profile-avatar">${avatar()}</div><h3>${escapeHtml(state.name || 'Твой персонаж')}</h3><div class="status">@${escapeHtml(state.username || 'username')}</div><p class="profile-bio">${escapeHtml(state.bio || 'Здесь будет описание твоего персонажа.')}</p><button class="primary" id="open-setup">${state.name ? 'Изменить профиль и мир' : 'Создать персонажа'} ↗</button></div>`;
  }
  $('#main').innerHTML = html;
  $('#open-setup')?.addEventListener('click', openSetup);
  $('#publish')?.addEventListener('click', () => { if (!state.name) return openSetup(); const input = $('#post-input'); const text = input.value.trim(); if (!text) { input.focus(); return; } state.posts = [{name:state.name,username:state.username,text}, ...(state.posts || [])]; if (save()) render(); });
  $('#save-event')?.addEventListener('click', () => { state.eventAnswer = $('#event-answer').value.trim(); if (save()) { const btn = $('#save-event'); btn.textContent = 'Сохранено ✓'; } });
}
function openSetup() { const form = $('#setup-form'); for (const key of ['name','username','bio','world','scenario']) form.elements[key].value = state[key] || ''; form.elements.avatar.value = ''; $('#setup').showModal(); }
$('#navigation').addEventListener('click', e => { const btn = e.target.closest('[data-view]'); if (btn) { view = btn.dataset.view; render(); window.scrollTo(0,0); } });
$('#top-avatar').addEventListener('click', () => { view = 'profile'; render(); });
$('#close-setup').addEventListener('click', () => $('#setup').close());
$('#setup-form').addEventListener('submit', async e => { e.preventDefault(); const form = e.currentTarget; const file = form.elements.avatar.files[0]; if (file && (!['image/jpeg','image/png','image/webp'].includes(file.type) || file.size > 500_000)) { alert('Выбери PNG, JPEG или WebP размером до 500 КБ.'); return; } const previous = {...state}; for (const key of ['name','username','bio','world','scenario']) state[key] = form.elements[key].value.trim(); state.username = state.username.replace(/^@+/, ''); if (!state.name || !state.username || !state.world || !state.scenario) { state = previous; alert('Заполни имя, юзернейм, название и сценарий мира.'); return; } if (file) state.avatar = await new Promise((resolve, reject) => { const reader = new FileReader(); reader.onload = () => resolve(reader.result); reader.onerror = reject; reader.readAsDataURL(file); }); if (!save()) { state = previous; return; } $('#setup').close(); view = 'feed'; render(); });
$('#reset').addEventListener('click', () => { if (confirm('Удалить персонажа, мир и посты из этого браузера? Это нельзя отменить.')) { localStorage.removeItem(KEY); state = {}; view = 'feed'; render(); } });
render();
