const SUPABASE_URL = 'https://uavhshsfxhielvkarsff.supabase.co';
// This is the public project key, not a service key.
const SUPABASE_PUBLIC_KEY = 'sb_publishable_evx2ZlXghfXOqWIZpxV9OQ_UCFEsObE';
const SESSION_KEY = 'kazahstagram-session-v1';
const LEGACY_KEY = 'kazahstagram-demo-v1';
const LEGACY_RESET = 'kazahstagram-post-reset-v1';
const $ = s => document.querySelector(s);
const esc = value => String(value ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
// Appearance is a device preference shared by all worlds, not part of story data.
const THEME_KEY='kazahstagram-appearance-v1';
const PALETTES=[['classic','Классика · оранжевый и фиолетовый','#f26a21','#6938c7'],['lime','Жёлтый и зелёный','#be8a00','#347d49'],['ruby','Красный и синий','#d84a50','#355bb8'],['iris','Фиолетовый и синий','#8d54cb','#416bbd'],['peach','Персиковый и жёлтый','#e47758','#a97b00'],['garden','Красный и зелёный','#c95156','#377e67'],['sky','Синий и небесный','#3d6ec6','#21809d'],['rose','Розовый и сливовый','#c45483','#7650a6'],['sea','Бирюзовый и коралловый','#258777','#c45c50']];
let appearance={mode:'light',palette:'classic'};
try{const saved=JSON.parse(localStorage.getItem(THEME_KEY)||'null');if(saved && ['light','dark'].includes(saved.mode) && PALETTES.some(p=>p[0]===saved.palette))appearance=saved;}catch{}
function applyAppearance(){document.documentElement.dataset.theme=appearance.mode;document.documentElement.dataset.palette=appearance.palette;document.documentElement.style.colorScheme=appearance.mode;const meta=document.querySelector('meta[name="theme-color"]');if(meta)meta.content=appearance.mode==='dark'?'#15131b':'#fcfaf7';try{localStorage.setItem(THEME_KEY,JSON.stringify(appearance));}catch{}}
applyAppearance();
function openSettings(avatarAction){
 const dialog=$('#settings-dialog'), content=$('#settings-content');let tab='settings';
 const render=()=>{content.innerHTML=`<div class="settings-head"><div><span class="eyebrow">ТВОЁ ПРОСТРАНСТВО</span><h2 id="settings-title">${tab==='theme'?'Тема оформления':'Настройки'}</h2><p>${tab==='theme'?'Выбери фон и любимое сочетание цветов.':'Настрой внешний вид и аватары в этом мире.'}</p></div><button class="close" id="settings-close" aria-label="Закрыть">×</button></div>${tab==='settings'?`<button class="settings-action" id="settings-theme"><span>◐</span><span><strong>Тема оформления</strong><small>Светлая, тёмная и цветовые сочетания</small></span><b>↗</b></button><button class="settings-action" id="settings-avatars"><span>✧</span><span><strong>Подобрать аватары</strong><small>Для обычных аккаунтов без картинки</small></span><b>↗</b></button><p class="settings-note">Главные персонажи и игроки не изменятся. Некоторым аккаунтам можно остаться без аватара.</p>`:`<button class="quiet-button settings-back" id="settings-back">← Назад к настройкам</button><div class="settings-label">ФОН</div><div class="theme-modes"><button data-theme-mode="light" aria-pressed="${appearance.mode==='light'}"><span>☀</span> Светлый</button><button data-theme-mode="dark" aria-pressed="${appearance.mode==='dark'}"><span>☾</span> Тёмный</button></div><div class="settings-label">АКЦЕНТНЫЕ ЦВЕТА</div><div class="palette-grid">${PALETTES.map(([id,label,a,b])=>`<button data-palette="${id}" aria-pressed="${appearance.palette===id}" title="${label}"><span class="palette-swatches"><i style="background:${a}"></i><i style="background:${b}"></i></span><span>${label}</span><b>${appearance.palette===id?'✓':''}</b></button>`).join('')}</div><p class="settings-note">Тема сохраняется на этом устройстве и применяется ко всем мирам.</p>`}`;
  $('#settings-close').onclick=()=>dialog.close();$('#settings-theme')?.addEventListener('click',()=>{tab='theme';render();});$('#settings-back')?.addEventListener('click',()=>{tab='settings';render();});$('#settings-avatars')?.addEventListener('click',()=>{dialog.close();avatarAction();});content.querySelectorAll('[data-theme-mode]').forEach(b=>b.onclick=()=>{appearance.mode=b.dataset.themeMode;applyAppearance();render();});content.querySelectorAll('[data-palette]').forEach(b=>b.onclick=()=>{appearance.palette=b.dataset.palette;applyAppearance();render();});
 };render();if(!dialog.open)dialog.showModal();
}
let session = null, state = {}, activeWorld = null, worlds = [], view = 'feed';
let busy = false, generating = false, actionLoading = '', actionError = '', lastRenderedView = '', notice = '', syncNotice = '', refreshPromise = null;
let saveQueue = Promise.resolve(true), saveFailed = false, writeRevision = 0;
let selectedCharacter = null, selectedPostId = null, followerNotice = '', selectedAccount = null, replyToPost = null, forwardDraft = null, promotionKey = null, deliveryTimer = null;
let feedMode = 'all', profileTab = 'posts', searchQuery = '', heroUntil = 0, heroTimer = null, postReturnView = 'feed', accountReturnView = 'feed';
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
    if (response.status === 404 && path.startsWith('/functions/')) throw new Error('Функция нейросети не найдена. Проверь развёртывание generate-feed в Supabase.');
    if (response.status === 404 || detail.code === 'PGRST205' || detail.code === '42P01') throw new Error('Хранилище миров ещё не настроено. Выполни SQL для миров в Supabase.');
    if (detail.error === 'Не хватает данных для генерации.' && (path.startsWith('/functions/'))) throw new Error('Функция Supabase не приняла запрос. Проверь, что обновлена generate-feed и поля персонажа и мира заполнены.');
    const error = new Error(detail.error || detail.message || 'Не удалось связаться с Supabase. Проверь подключение и настройки.'); error.code = detail.code; error.status = response.status; throw error;
  }
  return response.status === 204 ? null : response.json();
}
function recoveryKey(id) { return session?.user?.id ? `kazahstagram-unsaved:${session.user.id}:${id}` : null; }
function recoverWorld(world) {
  const key = recoveryKey(world.id); if (!key) return world.data || {};
  try {
    const backup = JSON.parse(localStorage.getItem(key) || 'null');
    if (backup?.data) {
      if (confirm('Найдены несохранённые изменения на этом устройстве. Восстановить их? При следующем сохранении они заменят текущую облачную версию.')) { saveFailed = true; syncNotice = 'Восстановлена локальная копия; сохранение ожидает повтора'; return backup.data; }
      if (confirm('Удалить локальную копию и открыть облачную версию? Несохранённые изменения будут потеряны.')) localStorage.removeItem(key);
      else return null;
    }
  } catch {}
  return world.data || {};
}
// PostgREST rejects lone UTF-16 surrogates, which can arise when truncating
// text containing emoji. PostgreSQL jsonb also cannot store NUL characters.
// Only repair those invalid code units in the outgoing snapshot; never mutate
// the in-memory world or the local recovery copy.
function storageString(value) {
  return value.replace(/[\uD800-\uDBFF][\uDC00-\uDFFF]|[\uD800-\uDFFF\u0000]/g, match=>match.length === 2 ? match : '\uFFFD');
}
function storageSafe(value) {
  if (typeof value === 'string') return storageString(value);
  if (Array.isArray(value)) return value.map(storageSafe);
  if (value && typeof value === 'object') {
    const entries = Object.entries(value).map(([key,val])=>[storageString(key),storageSafe(val)]);
    if (new Set(entries.map(([key])=>key)).size !== entries.length) throw new Error('Не удалось безопасно подготовить данные мира: совпали исправленные имена полей. Локальная копия сохранена.');
    return Object.fromEntries(entries);
  }
  return value;
}
function queueSave() {
  if (!activeWorld) return Promise.resolve(false);
  const worldId = activeWorld.id;
  const dataSnapshot = JSON.parse(JSON.stringify({title:state.world, data:state}));
  const revision = ++writeRevision;
  const backupKey = recoveryKey(worldId);
  let backupSaved = false;
  if (backupKey) { try { localStorage.setItem(backupKey, JSON.stringify({data:state, at:Date.now()})); backupSaved = true; } catch {} }
  syncNotice = 'Сохраняем мир…';
  saveQueue = saveQueue.catch(() => false).then(async () => {
    try {
      if (!activeWorld || activeWorld.id !== worldId || !activeWorld.updated_at) throw new Error('Нет актуальной версии мира. Вернись к списку миров.');
      const expected = activeWorld.updated_at;
      // Optimistic concurrency prevents silently overwriting another device's changes.
      const nextTime = new Date(Math.max(Date.now(), new Date(expected).getTime() + 1)).toISOString();
      const path = `/rest/v1/kazahstagram_worlds?id=eq.${encodeURIComponent(worldId)}&updated_at=eq.${encodeURIComponent(expected)}&select=id,updated_at`;
      const options = {method:'PATCH', headers:{Prefer:'return=representation'}, body:JSON.stringify({...storageSafe(dataSnapshot),updated_at:nextTime})};
      let result;
      try { result = await api(path, options); }
      catch (error) {
        // PGRST102 is a rejected request: retry only this definite parse error,
        // using PostgREST's documented explicit-column JSON processing path.
        // Reuse the same optimistic version and payload; never retry ambiguous
        // network errors that might have committed on the server.
        if (error.status !== 400 || error.code !== 'PGRST102') throw error;
        result = await api(`${path}&columns=title%2Cdata%2Cupdated_at`, options);
      }
      if (!Array.isArray(result) || !result.length) throw new Error('Мир изменился на другом устройстве или доступ потерян. Локальная копия сохранена; обнови список миров и выбери, какую версию восстановить.');
      activeWorld.updated_at = result[0].updated_at || nextTime;
      if (activeWorld?.id===worldId) scheduleImageSync('single',worldId);
      if (revision === writeRevision) { saveFailed = false; syncNotice = 'Мир сохранён'; if (backupKey) localStorage.removeItem(backupKey); }
      return true;
    } catch (error) {
      if (revision === writeRevision) { saveFailed = true; const detail = /Empty or invalid json/i.test(error.message || '') ? 'Supabase не принял данные мира (Empty or invalid json). Попробуй обновить сайт и повторить сохранение.' : error.message; syncNotice = `Не удалось сохранить: ${detail} ${backupSaved ? 'Есть копия на этом устройстве.' : 'Копию на устройстве создать не удалось — не закрывай страницу.'}`; }
      return false;
    } finally { if (activeWorld?.id === worldId) updateSync(); }
  });
  updateSync(); return saveQueue;
}
function downloadBackup() {
  if (!activeWorld) return;
  const key = recoveryKey(activeWorld.id); let data;
  try { const backup = key && JSON.parse(localStorage.getItem(key) || 'null'); data = backup?.data || state; }
  catch { data = state; }
  const blob = new Blob([JSON.stringify({format:'kazahstagram-world-backup-v1',savedAt:new Date().toISOString(),data},null,2)], {type:'application/json'});
  const url = URL.createObjectURL(blob); const link = document.createElement('a'); link.href = url; link.download = 'kazahstagram-world-backup.json'; document.body.appendChild(link); link.click(); link.remove(); setTimeout(()=>URL.revokeObjectURL(url),1000);
}
function updateSync() { const el = $('#sync-status'); if (el) { el.textContent = syncNotice; el.classList.toggle('sync-error', saveFailed); } const retry = $('#retry-save'); if (retry) retry.hidden = !saveFailed; const download = $('#download-backup'); if (download) download.hidden = !saveFailed; }
async function flushWorld(allowExit = false) {
  await saveQueue;
  if (saveFailed && !await queueSave()) { const key = recoveryKey(activeWorld.id); if (allowExit && key && localStorage.getItem(key) && confirm('Облачное сохранение не удалось. Вернуться к списку миров? Несохранённая копия останется на этом устройстве.')) return true; notice = 'Изменения ещё не сохранены. Проверь интернет и попробуй снова.'; renderGame(); return false; }
  return true;
}
function initials() { return esc((state.name || 'К').trim().charAt(0).toUpperCase()); }
function avatar() { return state.avatar && /^data:image\/(png|jpeg|webp);base64,/.test(state.avatar) ? `<img src="${esc(state.avatar)}" alt="">` : initials(); }
// ---- Дизайн: декоративные SVG (цель, звезда) ----
const STAR_PATH = 'M50 0C53 30 70 47 100 50 70 53 53 70 50 100 47 70 30 53 0 50 30 47 47 30 50 0Z';
function starArt(shine = true) {
  return `<svg class="star main" viewBox="0 0 100 100" aria-hidden="true"><defs><clipPath id="star-clip"><path d="${STAR_PATH}"/></clipPath><linearGradient id="star-glint" x1="0" x2="1"><stop offset="0" stop-color="#fff" stop-opacity="0"/><stop offset=".5" stop-color="#fff" stop-opacity=".85"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient></defs><path d="${STAR_PATH}" fill="currentColor"/>${shine ? '<g clip-path="url(#star-clip)"><g class="glint"><rect x="-30" y="-20" width="26" height="140" fill="url(#star-glint)" transform="skewX(-18)"/></g></g>' : ''}</svg>`;
}
function targetArt(done) {
  const n = done % 5;
  const dots = [0,1,2,3,4].map(i => { const a = (-90 + i * 72) * Math.PI / 180; const x = (220 + Math.cos(a) * 205).toFixed(1), y = (220 + Math.sin(a) * 205).toFixed(1); return `<circle class="t-dot ${i < n ? 'on' : ''}" cx="${x}" cy="${y}" r="${i < n ? 9 : 5.5}"/>`; }).join('');
  const arcs = 'cx="220" cy="220" r="170" fill="none" pathLength="100" stroke-dasharray="13 37" stroke-dashoffset="-6"';
  return `<svg class="target" viewBox="0 0 440 440" role="img" aria-label="Выполнено ${n} из 5 целей"><defs><filter id="t-blur" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="8"/></filter><filter id="t-edge" x="0" y="0" width="440" height="440" filterUnits="userSpaceOnUse"><feGaussianBlur stdDeviation="9"/></filter><mask id="t-keep"><rect width="440" height="440" fill="#fff"/><circle ${arcs} stroke="#000" stroke-width="64" filter="url(#t-edge)"/></mask><mask id="t-soft"><circle ${arcs} stroke="#fff" stroke-width="64" filter="url(#t-edge)"/></mask></defs><g class="t-spin"><g mask="url(#t-keep)"><circle class="t-ring" cx="220" cy="220" r="170"/></g><g mask="url(#t-soft)" filter="url(#t-blur)"><circle class="t-ring" cx="220" cy="220" r="170"/></g></g><circle class="t-ring t-mid" cx="220" cy="220" r="94"/><circle class="t-core" cx="220" cy="220" r="36"/><g class="t-dots">${dots}</g></svg>`;
}
function showScreen(screen) {
  if(screen!=='game') restoreSharedShell();
  const alreadyVisible = !$('#' + (screen === 'game' ? 'game-layout' : screen === 'worlds' ? 'worlds-screen' : 'landing')).hidden;
  $('#reset').hidden = false;
  $('#landing').hidden = screen !== 'landing'; $('#worlds-screen').hidden = screen !== 'worlds'; $('#game-layout').hidden = screen !== 'game';
  $('.topbar').hidden = screen === 'landing'; $('#open-notifications').hidden = screen !== 'game';
  if (!alreadyVisible) window.scrollTo(0,0);
}
function renderLanding() {
  showScreen('landing');
  $('#landing').innerHTML = `<div class="landing-nav"><span class="landing-brand"><span class="brand-icon">✦</span><span class="brand-word">kazahstagram<span class="brand-dot">.</span></span></span><span class="landing-version">БЕТА 0.2</span></div><section class="landing-hero"><div class="landing-copy"><div class="landing-kicker">✦ &nbsp; ТВОЯ ИСТОРИЯ УЖЕ ЖДЁТ</div><h1>Целый мир.<br><em>Твоя история.</em></h1><p>Создай своего персонажа и окажись в мире, который оживает от каждого твоего слова.</p><button class="primary landing-button" id="landing-login">Войти в аккаунт <span>↗</span></button><div class="landing-hint">✳ &nbsp; Твой мир доступен с разных устройств после входа</div></div><div class="landing-visual"><i class="blob b1"></i><i class="blob b2"></i><div class="lv-star">${starArt()}</div><div class="landing-overlay"><span>ЭТО ТВОЯ ИСТОРИЯ</span><strong>Каким будет<br>твой мир?</strong><small>01 / БЕСКОНЕЧНОСТЬ</small></div></div></section><div class="landing-foot"><span>СОЗДАВАЙ. ИССЛЕДУЙ. ЖИВИ.</span><span>СДЕЛАНО ДЛЯ ИСТОРИЙ ✳</span></div>`;
  $('#landing-login').onclick = openLogin;
}
function openLogin() { $('#login-error').textContent = ''; $('#login-form').reset(); $('#login').showModal(); }
async function loadWorlds() {
  sharedCurrent = null; sharedWorldDetails=null; sharedWatchGeneration++;
  showScreen('worlds'); $('#worlds-screen').innerHTML = '<div class="screen-loading">Загружаем твои миры…</div>';
  try { worlds = await api('/rest/v1/kazahstagram_worlds?select=id,title,data,updated_at&order=updated_at.desc'); renderWorlds(); }
  catch (error) { $('#worlds-screen').innerHTML = `<div class="worlds-heading"><div><div class="eyebrow">ТВОИ ИСТОРИИ</div><h1>Мои миры</h1></div><button class="quiet-button" id="worlds-logout">Выйти</button></div><div class="error-panel"><strong>Не получилось загрузить миры</strong><p>${esc(error.message)}</p><button class="primary" id="reload-worlds">Попробовать снова ↗</button></div>`; $('#reload-worlds').onclick = loadWorlds; $('#worlds-logout').onclick = logout; }
}
function startHeroTimer() { clearTimeout(heroTimer); heroUntil=Date.now()+60000; const id=activeWorld?.id; heroTimer=setTimeout(()=>{ if (activeWorld?.id === id && view === 'feed') renderGame(); },60000); }
// A backup is imported as a new world, never over an existing cloud save.
function validateBackup(text) {
  let backup; try { backup = JSON.parse(text); } catch { throw new Error('Не удалось прочитать JSON-файл.'); }
  const data = backup?.data;
  const object = x => x && typeof x === 'object' && !Array.isArray(x);
  if (backup?.format !== 'kazahstagram-world-backup-v1' || !object(data) || !['name','username','world','scenario'].every(k=>typeof data[k] === 'string' && data[k].trim()) || data.world.length > 60) throw new Error('Это не подходящая резервная копия Kazahstagram.');
  for (const key of ['feed','storyGoals','currentGoalIds','characters','notifications']) if (data[key] != null && !Array.isArray(data[key])) throw new Error('Резервная копия повреждена.');
  for (const key of ['feed','storyGoals','characters','notifications']) if (data[key]?.some(x=>!object(x))) throw new Error('Резервная копия повреждена.');
  if (data.accounts != null && (!object(data.accounts) || Object.values(data.accounts).some(x=>!object(x)))) throw new Error('Резервная копия повреждена.');
  if (data.feed?.some(p=>p.comments != null && (!Array.isArray(p.comments) || p.comments.some(x=>!object(x))))) throw new Error('Резервная копия повреждена.');
  return storageSafe(data);
}
function readBackup(file) {
  return new Promise((resolve,reject)=>{ const reader = new FileReader(); reader.onload=()=>resolve(reader.result); reader.onerror=()=>reject(new Error('Не удалось прочитать файл.')); reader.readAsText(file); });
}
async function restoreBackup(input) {
  const file = input.files?.[0]; if (!file || busy) return;
  busy = true;
  try {
    if (file.size > 2000000) throw new Error('Файл слишком большой.');
    const data = validateBackup(await readBackup(file));
    if (!confirm(`Создать отдельный мир «${data.world}» из резервной копии? Существующие миры не изменятся.`)) return;
    await createWorld(data);
  } catch (error) { alert(error.message || 'Не удалось восстановить мир.'); }
  finally { busy = false; input.value = ''; }
}
function renderWorlds() {
  showScreen('worlds');
  let legacy = null; try { legacy = JSON.parse(localStorage.getItem(LEGACY_KEY) || 'null'); } catch {}
  const cards = worlds.map(w => `<button class="world-tile" data-world-id="${esc(w.id)}"><div class="world-tile-art"><span>✳</span><small>ТВОЯ ИСТОРИЯ</small></div><div class="world-tile-body"><span class="world-status">● &nbsp; ПРОДОЛЖИТЬ ИСТОРИЮ</span><h3>${esc(w.title)}</h3><p>${esc(w.data?.name || 'Твой персонаж')} · @${esc(w.data?.username || 'player')}</p><span class="world-arrow">↗</span></div></button>`).join('');
  $('#worlds-screen').innerHTML = `<div class="worlds-heading"><div><div class="eyebrow">✦ &nbsp; С РАДОСТЬЮ ЖДАЛИ ТЕБЯ</div><h1>Твои миры<span class="brand-dot">.</span></h1><p>Каждая история ждёт своего продолжения. Редкие изображения AI-постов создаются через Yandex: описание сцены передаётся его сервису.</p></div><button class="quiet-button" id="worlds-logout">Выйти из аккаунта ↗</button></div><div class="worlds-subheading"><div><strong>Мои истории</strong><span>${worlds.length} ${worlds.length === 1 ? 'мир' : 'миров'}</span></div><button class="primary" id="new-world">＋ &nbsp; Новый мир</button></div>${legacy?.name ? '<div class="legacy-card"><div><strong>Нашли твою прежнюю историю ✨</strong><p>Перенеси персонажа и мир в аккаунт. Старые посты очищены.</p></div><button class="quiet-button" id="import-world">Перенести ↗</button></div>' : ''}<div class="world-grid">${cards}<button class="world-tile new-world-tile" id="new-world-card"><span>＋</span><strong>Создать новый мир</strong><small>Твоя следующая история</small></button></div>${worlds.length ? '' : '<p class="empty-worlds">Здесь появятся созданные тобой миры. Начни с первого ✨</p>'}<section id="shared-worlds" class="shared-worlds"><p class="status">Загружаем общие миры…</p></section><div class="world-restore"><button class="quiet-button" id="restore-backup">Восстановить из файла ↥</button><input id="backup-file" type="file" accept=".json,application/json" hidden></div><p class="worlds-footer">✳ &nbsp; KAZAHSTAGRAM &nbsp; · &nbsp; СОЗДАНО ДЛЯ ТВОИХ ИСТОРИЙ <button class="admin-entry" id="admin-entry">Администратор</button></p>`;
  $('#admin-entry').onclick=openAdminLogin;
  loadSharedWorlds($('#shared-worlds'));
  $('#restore-backup').onclick = () => $('#backup-file').click(); $('#backup-file').onchange = event => restoreBackup(event.currentTarget);
  $('#worlds-logout').onclick = logout; $('#new-world').onclick = () => openSetup(true); $('#new-world-card').onclick = () => openSetup(true);
  $('#import-world')?.addEventListener('click', async () => { if (busy) return; busy = true; const button = $('#import-world'); button.disabled = true; try { const data = {...legacy}; delete data.posts; delete data.feed; delete data.pendingReaction; await createWorld(data); localStorage.removeItem(LEGACY_KEY); } catch(e) { alert(e.message); button.disabled = false; } finally { busy = false; } });
  document.querySelectorAll('[data-world-id]').forEach(btn => btn.addEventListener('click', () => { const found = worlds.find(w => w.id === btn.dataset.worldId); if (!found) return; activeWorld = found; forwardDraft = null; saveFailed = false; syncNotice = 'Мир сохранён'; const recovered = recoverWorld(found); if (!recovered) { activeWorld = null; return; } state = recovered; prepareWorld(); scheduleDelivery(); startHeroTimer(); feedMode='all'; profileTab='posts'; searchQuery=''; view = 'feed'; notice = ''; selectedCharacter = null; renderGame(); scheduleImageSync('single',found.id,0); }));
}
// Image URLs are short-lived, world-scoped and never stored in save files.
const postImageCaches=new Map(), imageSyncTimers=new Map();
function postImageMarkup(url){try{const u=new URL(url),base=new URL(SUPABASE_URL);if(u.origin!==base.origin||!u.pathname.startsWith('/storage/v1/object/sign/kazahstagram-post-images/'))return '';return `<img src="${esc(u.href)}" alt="Сгенерированная иллюстрация к посту" loading="lazy">`;}catch{return '';}}
function postImageSlot(type,worldId,postId){const key=type+':'+worldId,url=postImageCaches.get(key)?.[postId];return `<div class="post-image-slot" data-image-world="${esc(key)}" data-image-post="${esc(postId)}">${url?postImageMarkup(url):''}</div>`;}
async function syncPostImages(type,worldId){if(!worldId||!session)return;const actor=session?.user?.id,key=type+':'+worldId;try{const result=await api('/functions/v1/post-image',{method:'POST',body:JSON.stringify({action:'list',world_type:type,world_id:worldId})});if(!Array.isArray(result?.images)||session?.user?.id!==actor||(type==='single'?activeWorld?.id!==worldId:sharedCurrent!==worldId))return;const map=Object.create(null);for(const x of result.images)if(typeof x?.post_id==='string'&&postImageMarkup(x.url))map[x.post_id]=x.url;postImageCaches.set(key,map);document.querySelectorAll('[data-image-world]').forEach(slot=>{if(slot.dataset.imageWorld===key){const url=map[slot.dataset.imagePost];slot.innerHTML=url?postImageMarkup(url):'';}});if(type==='single'&&activeWorld?.id===worldId)scheduleImageSync(type,worldId,240000);}catch{/* Image service is optional; text feeds must still work. */}}
function scheduleImageSync(type,worldId,delay=1200){const key=type+':'+worldId;clearTimeout(imageSyncTimers.get(key));imageSyncTimers.set(key,setTimeout(()=>{imageSyncTimers.delete(key);syncPostImages(type,worldId);},delay));}
function maybeCreatePostImage(type,worldId,ids){if(!Array.isArray(ids)||!ids.length||Math.random()>=0.1)return;const postId=ids[Math.floor(Math.random()*ids.length)];api('/functions/v1/post-image',{method:'POST',body:JSON.stringify({action:'start',world_type:type,world_id:worldId,post_id:postId})}).then(result=>{if(result?.status==='done')scheduleImageSync(type,worldId,0);}).catch(()=>{});}
// A report is resolved from the stored world on the server; the browser never
// supplies the content or author that an administrator will see.
function reportMenu(mode,postId,index=null,commentId=null){return `<details class="report-menu"><summary aria-label="Действия с публикацией или комментарием">···</summary><button type="button" data-report-mode="${mode}" data-report-post="${esc(postId)}" ${index===null?'':`data-report-index="${Number(index)}"`} ${commentId?`data-report-comment="${esc(commentId)}"`:''}><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 21V4m0 1c4-3 7 3 14 0v10c-7 3-10-3-14 0"/></svg><span>Пожаловаться</span></button></details>`;}
let reportTarget=null,adminToken=null;
document.addEventListener('click',event=>{const b=event.target.closest('[data-report-mode]');if(!b)return;reportTarget={p_world_type:b.dataset.reportMode,p_world_id:b.dataset.reportMode==='single'?activeWorld?.id:sharedCurrent,p_post_id:b.dataset.reportPost,p_comment_index:b.dataset.reportIndex===undefined?null:Number(b.dataset.reportIndex),p_comment_id:b.dataset.reportComment||null};b.closest('details')?.removeAttribute('open');$('#report-form').reset();$('#report-form').querySelector('[type=submit]').disabled=false;$('#report-status').textContent='';$('#report-dialog').showModal();});
$('#close-report').onclick=()=>{reportTarget=null;$('#report-dialog').close();};
$('#report-form').onsubmit=async event=>{event.preventDefault();if(!reportTarget)return;const form=event.currentTarget,button=form.querySelector('[type=submit]'),status=$('#report-status'),target={...reportTarget};button.disabled=true;status.textContent='Отправляем…';try{if(target.p_world_type==='single' && (!activeWorld || activeWorld.id!==target.p_world_id || !await flushWorld()))throw Error('Сначала сохрани мир и повтори отправку.');const result=await sharedRpc('kazahstagram_report',{...target,p_reason:form.elements.reason.value.trim()});if(result.status!=='sent')throw Error('Не удалось отправить жалобу.');status.textContent='Жалоба отправлена.';reportTarget=null;}catch(e){status.textContent=e.message;button.disabled=false;}};
async function adminRpc(name,payload){if(!adminToken)throw Error('Войди снова.');const r=await fetch(`${SUPABASE_URL}/rest/v1/rpc/${name}`,{method:'POST',headers:{apikey:SUPABASE_PUBLIC_KEY,Authorization:`Bearer ${adminToken}`,'Content-Type':'application/json'},body:JSON.stringify(payload)});if(!r.ok)throw Error(r.status===401?'Вход истёк. Войди снова.':'Не удалось загрузить панель.');const data=await r.json();if(data?.error)throw Error(data.error);return data;}
function openAdminLogin(){adminToken=null;const screen=$('#worlds-screen');screen.innerHTML=`<div class="worlds-heading"><h1>Администратор<span class="brand-dot">.</span></h1><button class="quiet-button" id="admin-back">← Мои миры</button></div><form id="admin-login-form" class="panel shared-form"><h2>Вход в панель</h2><p>Используй почту и пароль своего аккаунта Supabase, которому владелец выдал права администратора.</p><label>Электронная почта<input type="email" name="email" autocomplete="username" required></label><label>Пароль<input type="password" name="password" autocomplete="current-password" required></label><p id="admin-login-status" class="form-hint" role="status"></p><button class="primary" type="submit">Войти ↗</button></form>`;$('#admin-back').onclick=renderWorlds;$('#admin-login-form').onsubmit=async event=>{event.preventDefault();const form=event.currentTarget,button=form.querySelector('[type=submit]'),status=$('#admin-login-status');button.disabled=true;try{const r=await fetch(`${SUPABASE_URL}/auth/v1/token?grant_type=password`,{method:'POST',headers:{apikey:SUPABASE_PUBLIC_KEY,'Content-Type':'application/json'},body:JSON.stringify({email:form.elements.email.value.trim(),password:form.elements.password.value})});const data=await r.json();form.elements.password.value='';if(!r.ok||!data.access_token)throw Error('Не удалось войти. Проверь почту и пароль.');if(!form.isConnected)return;adminToken=data.access_token;const reports=await adminRpc('kazahstagram_admin_reports',{p_status:'open'});if(!Array.isArray(reports))throw Error('Не удалось загрузить жалобы.');if(form.isConnected)renderAdmin('open',reports);else adminToken=null;}catch(e){adminToken=null;if(status.isConnected)status.textContent=e.message;}finally{form.elements.password.value='';button.disabled=false;}};}
async function renderAdmin(status='open',loaded=null){const screen=$('#worlds-screen');screen.innerHTML=`<div class="worlds-heading"><h1>Админ-панель<span class="brand-dot">.</span></h1><button class="quiet-button" id="admin-exit">← Мои миры</button></div><div class="feed-tabs"><button id="admin-open" aria-pressed="${status==='open'}">Жалобы</button><button id="admin-resolved" aria-pressed="${status==='resolved'}">Рассмотренные</button></div><p class="shared-hint">Показаны последние 100 жалоб выбранного статуса. При отметке жалобы содержимое мира не удаляется.</p><p id="admin-status" class="form-hint" role="status"></p><div id="admin-reports">Загружаем…</div>`;$('#admin-exit').onclick=()=>{adminToken=null;renderWorlds();};for(const tab of ['open','resolved'])$('#admin-'+tab).onclick=()=>renderAdmin(tab);const list=$('#admin-reports');try{const reports=loaded||await adminRpc('kazahstagram_admin_reports',{p_status:status});if(!list.isConnected)return;if(!Array.isArray(reports))throw Error('Не удалось загрузить жалобы.');list.innerHTML=reports.map(r=>`<article class="panel admin-report"><span class="eyebrow">${r.world_type==='shared'?'ОБЩИЙ МИР':'ОДИНОЧНЫЙ МИР'} · ${r.item_type==='comment'?'КОММЕНТАРИЙ':'ПОСТ'}</span><h3>${esc(r.world_title)}</h3><p><strong>${esc(r.author_name)}</strong> · @${esc(r.author_username)}</p><p class="report-content">${esc(r.content)}</p>${r.post_context?`<p class="report-content"><small>Публикация: </small>${esc(r.post_context)}</p>`:''}<p><strong>Причина:</strong> ${esc(r.reason)}</p><small>${esc(r.created_at)} · Отправитель: ${esc(r.reporter_id)}</small><div class="shared-actions"><button class="quiet-button" data-review="${esc(r.id)}">${status==='open'?'Отметить рассмотренной':'Вернуть в жалобы'}</button></div></article>`).join('')||'<div class="panel">Жалоб пока нет.</div>';list.querySelectorAll('[data-review]').forEach(b=>b.onclick=async()=>{b.disabled=true;try{await adminRpc('kazahstagram_admin_report_status',{p_id:b.dataset.review,p_status:status==='open'?'resolved':'open'});if(b.isConnected)await renderAdmin(status);}catch(e){if(b.isConnected){$('#admin-status').textContent=e.message;b.disabled=false;}}});}catch(e){if(list.isConnected)list.textContent=e.message;}}
// Multiplayer is intentionally separate from the single-player save pipeline.
let sharedAvatarMap = Object.create(null), sharedPlayerProfiles = Object.create(null), sharedHeroUntil=0;
let sharedCurrent = null, sharedFeedRequest = 0, sharedWorldDetails = null, sharedDiscussion = null, sharedDiscussionPost = null, sharedCommentsRequest = 0;
// Shared worlds use the same game shell and bottom navigation as solo worlds.
function restoreSharedShell(){const screen=$('#worlds-screen'),layout=$('#game-layout');if(screen && screen.parentElement===$('#main'))layout.parentNode.insertBefore(screen,layout);layout.classList.remove('shared-layout','shared-chat-layout','stage-layout','chat-layout');}
function enterSharedShell(world){const screen=$('#worlds-screen'),main=$('#main'),layout=$('#game-layout');if(screen.parentElement!==main)main.replaceChildren(screen);layout.classList.remove('stage-layout','chat-layout','shared-chat-layout');layout.classList.add('shared-layout');showScreen('game');$('#reset').hidden=true;screen.hidden=false;$('#world-title').textContent=world.title;$('#world-desc').textContent=world.scenario;}
function setSharedView(name,chat=false){const layout=$('#game-layout');layout.classList.toggle('shared-chat-layout',chat);layout.classList.toggle('stage-layout',!chat && (name==='goals'||name==='event'));document.querySelectorAll('#navigation [data-view]').forEach(b=>b.classList.toggle('active',b.dataset.view===name));}
const sharedLikesPending = new Set();
let sharedFeedMode='all', sharedReplyTo=null;
let sharedWatchGeneration=0;
// Poll only the visible shared screen. It never runs in a hidden tab or while
// an action is being sent and does not touch the user's composer or draft.
function watchSharedScreen(container, callback){
  const generation=++sharedWatchGeneration;let running=false;
  const tick=async()=>{if(generation!==sharedWatchGeneration||!container.isConnected)return;
    if(!document.hidden&&!busy&&!running){running=true;try{await callback();}catch{}finally{running=false;}}
    if(generation===sharedWatchGeneration&&container.isConnected)setTimeout(tick,5000);
  };
  setTimeout(tick,5000);
}

async function sharedRpc(name, payload = {}) {
  const result = await api('/rest/v1/rpc/' + name, {method:'POST',body:JSON.stringify(payload)});
  if (result?.error) throw new Error(result.error);
  return result;
}
let presenceTimer=null,presenceGeneration=0;
function startPresence(){if(presenceTimer||!session)return;const gen=++presenceGeneration;const tick=async()=>{if(gen!==presenceGeneration||!session)return;try{await sharedRpc('kazahstagram_shared_presence_ping_all');}catch{/* Other features remain usable during network errors. */}if(gen===presenceGeneration&&session)presenceTimer=setTimeout(tick,30000);};presenceTimer=setTimeout(tick,0);}
document.addEventListener('visibilitychange',()=>{if(!document.hidden&&session)sharedRpc('kazahstagram_shared_presence_ping_all').catch(()=>{});});
async function loadSharedWorlds(container) {
  try {
    const list = await sharedRpc('kazahstagram_list_shared_worlds');
    if (!container.isConnected) return;
    if (!Array.isArray(list)) throw new Error('Не удалось загрузить общие миры.');startPresence();
    container.innerHTML = `<div class="worlds-subheading"><div><strong>Общие миры</strong><span>${list.length}</span></div><div class="shared-actions"><button class="quiet-button" id="shared-join">Ввести код ↗</button><button class="primary" id="shared-create">＋ Общий мир</button></div></div><p class="shared-hint">Общая лента, посты нейросети и общение игроков. AI-персонажи и их чаты личные для каждого игрока.</p><div class="world-grid">${list.map(w=>`<button class="world-tile" data-shared-id="${esc(w.id)}"><div class="world-tile-art"><span>✳</span><small>ОБЩАЯ ИСТОРИЯ</small></div><div class="world-tile-body"><span class="world-status">${Number(w.players)} / ${Number(w.max_players)} ИГРОКОВ</span><h3>${esc(w.title)}</h3><p>${esc(w.character?.name)} · @${esc(w.character?.username)}</p><span class="world-arrow">↗</span></div></button>`).join('')}</div>`;
    container.querySelector('#shared-create').onclick=()=>renderSharedForm('create');
    container.querySelector('#shared-join').onclick=()=>renderSharedForm('join');
    container.querySelectorAll('[data-shared-id]').forEach(button=>button.onclick=()=>{ const world=list.find(w=>w.id===button.dataset.sharedId); if(world) openSharedWorld(world); });
  } catch(error) {
    if (container.isConnected) container.innerHTML = `<div class="worlds-subheading"><div><strong>Общие миры</strong></div></div><p class="status">Общие миры пока недоступны. Проверь настройки Supabase и обнови страницу. ${esc(error.message)}</p>`;
  }
}
function renderSharedForm(mode) {
  sharedCurrent=null;
  const create=mode==='create', screen=$('#worlds-screen');
  screen.innerHTML=`<div class="worlds-heading"><div><div class="eyebrow">✦ &nbsp; ОБЩАЯ ИСТОРИЯ</div><h1>${create?'Создать общий мир':'Войти по коду'}<span class="brand-dot">.</span></h1><p>${create?'Сценарий выбирает создатель мира.':'Сначала придумай своего персонажа.'}</p></div><button class="quiet-button" id="shared-back">← Мои миры</button></div><form class="panel shared-form" id="shared-form"><div class="form-grid">${create?`<label>Название мира<input name="title" maxlength="60" required></label><label>Всего игроков<select name="capacity"><option value="2">2 игрока</option><option value="3">3 игрока</option></select></label><label class="wide">Описание мира<textarea name="scenario" maxlength="2000" required></textarea></label><label class="wide">Код для друзей <span class="optional">необязательно — оставь пустым для случайного кода</span><input name="code" maxlength="32" autocomplete="off" placeholder="6–32 латинские буквы, цифры, _ или -"></label>`:`<label class="wide">Код приглашения<input name="code" maxlength="32" required autocomplete="off"></label>`}<label>Имя персонажа<input name="name" maxlength="60" required></label><label>Юзернейм<input name="username" maxlength="40" required></label><label class="wide">О персонаже<textarea name="description" maxlength="1000" placeholder="Кто он, чем занимается, какой у него характер?"></textarea></label></div>${create?'<button type="button" class="quiet-button" id="shared-suggest">✧ Предложить мир по персонажу</button>':''}<p id="shared-form-status" class="form-hint" role="status"></p><button class="primary" type="submit">${create?'Создать мир':'Войти в мир'} ↗</button><p class="shared-hint">Общая лента, посты нейросети и сообщения игроков уже доступны. AI-персонажи и их чаты личные для каждого игрока.</p></form>`;
  $('#shared-back').onclick=loadWorlds;
  const form=$('#shared-form'), status=$('#shared-form-status');
  if(create) $('#shared-suggest').onclick=async()=>{
    const name=form.elements.name.value.trim(); if(!name){status.textContent='Сначала укажи имя и опиши персонажа.';return;}
    if ((form.elements.title.value || form.elements.scenario.value) && !confirm('Заменить название и описание предложением нейросети?')) return;
    const oldTitle=form.elements.title.value, oldScenario=form.elements.scenario.value, button=$('#shared-suggest');button.disabled=true;status.textContent='Придумываем мир…';
    try{const result=await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({mode:'scenario',name,username:form.elements.username.value.trim(),bio:form.elements.description.value.trim(),world:oldTitle.trim() || 'Новый мир',scenario:oldScenario.trim() || 'Новый вымышленный мир'})});
      if(!result.title || !result.scenario) throw new Error('Не удалось придумать мир.');
      if(form.elements.title.value!==oldTitle || form.elements.scenario.value!==oldScenario){status.textContent='Поля изменились, поэтому предложение не заменило их.';return;}
      form.elements.title.value=result.title;form.elements.scenario.value=result.scenario;status.textContent='Готово! Можешь изменить предложение.';
    }catch(e){status.textContent=e.message;}finally{button.disabled=false;}
  };
  form.onsubmit=async event=>{
    event.preventDefault();if(busy)return;busy=true;const button=form.querySelector('[type=submit]');button.disabled=true;status.textContent='Сохраняем…';
    const payload={p_code:form.elements.code.value.trim(),p_name:form.elements.name.value.trim(),p_username:form.elements.username.value.trim().replace(/^@+/,''),p_description:form.elements.description.value.trim()};
    if(create) Object.assign(payload,{p_title:form.elements.title.value.trim(),p_scenario:form.elements.scenario.value.trim(),p_max_players:Number(form.elements.capacity.value)});
    try{await sharedRpc(create?'kazahstagram_create_shared_world':'kazahstagram_join_shared_world',payload);if(form.isConnected)await loadWorlds();}
    catch(e){status.textContent=e.message+' Если соединение оборвалось, проверь список миров перед повтором.';}
    finally{busy=false;button.disabled=false;}
  };
}
async function assignSharedAvatars(world,status){
 if(busy)return;busy=true;if(status)status.textContent='Подбираем аватары для существующих аккаунтов…';
 try{const result=await api('/functions/v1/shared-generate',{method:'POST',body:JSON.stringify({world_id:world.id,client_id:crypto.randomUUID(),task:'avatars'})});if(status?.isConnected)status.textContent=result.remaining?`Обработано аккаунтов: ${Number(result.processed)||0}. Нажми ещё раз для остальных.`:`Обработано аккаунтов: ${Number(result.processed)||0}. Некоторые могут остаться без картинки.`;if(sharedCurrent===world.id && $('#shared-feed'))await refreshSharedFeed(world.id);}
 catch(e){if(status?.isConnected)status.textContent=e.message+' Можно повторить позже.';}finally{busy=false;}
}
async function getSharedProfiles(id){const rows=await sharedRpc('kazahstagram_shared_profiles',{p_world_id:id});if(!Array.isArray(rows))throw Error('Профили недоступны.');const map=Object.create(null);for(const p of rows)if(typeof p?.username==='string')map[authorKey(p.username)]=p;return map;}
function openSharedProfileEditor(world,me){
 const dialog=$('#shared-profile-dialog'),form=$('#shared-profile-form');form.reset();form.elements.name.value=me.name||'';form.elements.username.value=me.username||'';form.elements.description.value=me.description||'';form.elements.profileBio.value=me.profile_bio||'';form.elements.title.value=world.title||'';form.elements.scenario.value=world.scenario||'';$('#shared-world-edit-fields').hidden=!world.is_owner;$('#shared-profile-error').textContent='';dialog.showModal();
 form.onsubmit=async event=>{event.preventDefault();if(busy)return;const file=form.elements.avatar.files[0],status=$('#shared-profile-error'),button=form.querySelector('[type=submit]');if(file&&(!['image/png','image/jpeg','image/webp'].includes(file.type)||file.size>200000)){status.textContent='Выбери PNG, JPEG или WebP до 200 КБ.';return;}if(file&&form.elements.removeAvatar.checked){status.textContent='Выбери: загрузить новую аватарку или удалить старую.';return;}busy=true;button.disabled=true;status.textContent='Сохраняем…';try{const image=file?await new Promise((resolve,reject)=>{const r=new FileReader();r.onload=()=>resolve(r.result);r.onerror=()=>reject(Error('Не удалось прочитать аватарку.'));r.readAsDataURL(file);}):form.elements.removeAvatar.checked?'':null;const result=await sharedRpc('kazahstagram_shared_profile_update',{p_world_id:world.id,p_name:form.elements.name.value.trim(),p_description:form.elements.description.value,p_profile_bio:form.elements.profileBio.value,p_avatar:image,p_title:world.is_owner?form.elements.title.value.trim():null,p_scenario:world.is_owner?form.elements.scenario.value.trim():null});if(result?.status!=='done')throw Error(result?.error||'Сохранение не подтверждено.');if(world.is_owner){world.title=form.elements.title.value.trim();world.scenario=form.elements.scenario.value.trim();}world.character={...world.character,name:form.elements.name.value.trim(),description:form.elements.description.value,profile_bio:form.elements.profileBio.value,avatar:image===null?me.avatar:image||null};sharedPlayerProfiles[authorKey(me.username)]=world.character;$('#world-title').textContent=world.title;$('#world-desc').textContent=world.scenario;dialog.close();if(sharedCurrent===world.id)await openSharedProfile(world);}catch(e){status.textContent=e.message+' Если соединение оборвалось, проверь профиль перед повтором.';}finally{busy=false;button.disabled=false;}};
}
$('#close-shared-profile').onclick=()=>$('#shared-profile-dialog').close();
async function chosenSharedAvatar(input){const file=input?.files?.[0];if(!file)return null;if(!['image/png','image/jpeg','image/webp'].includes(file.type)||file.size>200000)throw Error('Выбери PNG, JPEG или WebP до 200 КБ.');return await new Promise((resolve,reject)=>{const r=new FileReader();r.onload=()=>resolve(r.result);r.onerror=()=>reject(Error('Не удалось прочитать аватарку.'));r.readAsDataURL(file);});}
async function createSharedCharacter(world,form,extra={}){const followers=Number(form.elements.followers.value);if(!Number.isInteger(followers)||followers<0||followers>100000000)throw Error('Укажи число подписчиков от 0 до 100 000 000.');const avatar=await chosenSharedAvatar(form.elements.avatar);const result=await sharedRpc('kazahstagram_shared_character_create',{p_world_id:world.id,p_name:extra.name||form.elements.name.value.trim(),p_username:extra.username||form.elements.username.value.trim().replace(/^@+/,''),p_description:form.elements.description.value.trim(),p_personality:form.elements.personality.value.trim(),p_followers:followers,p_avatar:avatar});customAvatarCache.delete(world.id);return result;}
function avatarEditor(world,username,container,refresh){container.innerHTML=`<form class="shared-form" id="bot-avatar-form"><label>Новый аватар<input name="avatar" type="file" accept="image/png,image/jpeg,image/webp"></label><p class="shared-hint">PNG, JPEG или WebP до 200 КБ. Аватар увидят участники мира.</p><p class="form-hint" role="status"></p><button class="primary" type="submit">Сохранить аватар ↗</button> <button class="quiet-button" type="button" id="remove-bot-avatar">Убрать загруженный аватар</button></form>`;const f=container.querySelector('form'),status=f.querySelector('[role=status]');const save=async remove=>{if(busy)return;busy=true;try{const image=remove?'':await chosenSharedAvatar(f.elements.avatar);if(image===null)throw Error('Сначала выбери файл.');await sharedRpc('kazahstagram_shared_custom_avatar_set',{p_world_id:world.id,p_username:username,p_avatar:image});customAvatarCache.delete(world.id);if(container.isConnected)await refresh();}catch(e){if(status.isConnected)status.textContent=e.message;}finally{busy=false;}};f.onsubmit=e=>{e.preventDefault();save(false);};f.querySelector('#remove-bot-avatar').onclick=()=>save(true);}
function openSharedCharacterDialog(world){const dialog=$('#shared-character-dialog'),form=$('#shared-character-form');form.reset();$('#shared-character-error').textContent='';dialog.showModal();form.onsubmit=async event=>{event.preventDefault();if(busy)return;busy=true;const button=form.querySelector('[type=submit]'),status=$('#shared-character-error');button.disabled=true;status.textContent='Сохраняем…';try{const result=await createSharedCharacter(world,form);if(result?.error)throw Error(result.error);dialog.close();if(sharedCurrent===world.id)await openSharedGoals(world,'Персонаж добавлен! Найди его в чатах.');}catch(e){status.textContent=e.message+' Если соединение оборвалось, проверь чаты перед повтором.';}finally{busy=false;button.disabled=false;}};}
$('#close-shared-character').onclick=()=>$('#shared-character-dialog').close();
async function openSharedProfile(world){
 setSharedView('profile');sharedDiscussion=null;const screen=$('#worlds-screen');screen.innerHTML=header('Профиль','Персонаж, с которого всё началось.')+'<div id="shared-profile-content"><div class="panel">Загружаем профиль…</div></div>';const content=$('#shared-profile-content');
 try{const [profiles,players,following,characters,goals]=await Promise.all([getSharedProfiles(world.id),sharedRpc('kazahstagram_shared_players',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_following',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_ai_characters_list',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_goals_list',{p_world_id:world.id})]);if(!content.isConnected||sharedCurrent!==world.id)return;if(!Array.isArray(players)||!Array.isArray(following)||!Array.isArray(characters)||!Array.isArray(goals?.current))throw Error('Не удалось загрузить профиль.');sharedPlayerProfiles=profiles;const me=profiles[authorKey(world.character?.username)]||world.character||{},self=players.find(p=>p.is_mine)||{};world.character={...world.character,...me};const subscriptions=following.length,done=Number(goals.completed)||0;
 content.innerHTML=`<div class="panel profile-card"><div class="pc-cover"><i class="blob b1"></i><i class="blob b2"></i><i class="blob b3"></i></div><div class="avatar profile-avatar own">${sharedAvatar({...me,is_ai:false})}</div><h3>${esc(me.name||'Игрок')}</h3><div class="status">${sharedMentionText('@'+(me.username||''))}</div><div class="pc-stats"><div><b>${Number(self.followers)||0}</b><span>подписчиков</span></div><div><b>${subscriptions}</b><span>подписок</span></div><div><b>${characters.length}</b><span>героев</span></div><div><b>${done}</b><span>целей</span></div></div><p class="profile-bio">${sharedMentionText(me.profile_bio||'Здесь будет описание твоего профиля.')}</p><div class="profile-detail"><strong>ПОДПИСКИ · ${subscriptions}</strong>${subscriptions?following.map(u=>`<p>${sharedMentionText('@'+u)}</p>`).join(''):'<p>Ты пока ни на кого не подписан.</p>'}</div><div class="profile-detail"><strong>ОТНОШЕНИЯ</strong>${characters.length?characters.map(c=>`<p>${esc(c.name)} · ${sharedMentionText('@'+c.username)} <b>${Number(c.relationship)||0}</b></p>`).join(''):'<p>Пока нет знакомых персонажей.</p>'}</div><div class="profile-detail"><strong>О ПЕРСОНАЖЕ</strong><p class="profile-bio">${sharedMentionText(me.description||'История персонажа ещё не написана.')}</p></div><button class="quiet-button" id="shared-profile-settings">⚙ Настройки</button> <button class="quiet-button history-link" id="shared-history">История мира ↗</button>${world.is_owner?`<details class="shared-invite"><summary>Код для друзей</summary><p>${esc(world.code||'')}</p><small>Поделись кодом только с теми, кого хочешь пригласить.</small></details>`:''}<p id="shared-profile-status" class="form-hint" role="status"></p><button class="primary" id="shared-profile-edit">Изменить профиль и мир ↗</button><button class="reset profile-reset" id="shared-profile-worlds">← &nbsp; Мои миры</button></div><div class="profile-tabs"><button class="active">Посты</button><button id="shared-profile-saved-tab">Сохранения</button></div><div id="shared-profile-posts">Загружаем публикации…</div>`;
 $('#shared-history').onclick=()=>openSharedHistory(world);$('#shared-profile-settings').onclick=()=>openSettings(()=>assignSharedAvatars(world,$('#shared-profile-status')));$('#shared-profile-saved-tab').onclick=()=>openSharedSaved(world);$('#shared-profile-edit').onclick=()=>openSharedProfileEditor(world,me);$('#shared-profile-worlds').onclick=loadWorlds;
 const list=$('#shared-profile-posts');try{const posts=await sharedRpc('kazahstagram_shared_feed',{p_world_id:world.id});if(!list.isConnected||sharedCurrent!==world.id)return;if(!Array.isArray(posts))throw Error('Не удалось загрузить публикации.');const own=posts.filter(p=>p.is_mine);list.innerHTML=own.map(p=>`<article class="post"><div class="post-head"><div class="avatar own">${sharedAvatar(p)}</div><div><strong>${esc(p.name)}</strong><small>@${esc(p.username)} · твой пост</small></div>${reportMenu('shared',p.id)}</div><p class="post-text">${sharedMentionText(p.text)}</p><div class="post-actions"><button class="post-comments-button" data-own-post="${esc(p.id)}">${p.is_event?'Открыть событие':'Комментарии'} ↗</button><div class="post-tag">ТВОЯ ИСТОРИЯ</div></div></article>`).join('')||'<div class="panel">Ты ещё не публиковал посты.</div>';list.querySelectorAll('[data-own-post]').forEach(b=>b.onclick=()=>{const post=own.find(p=>p.id===b.dataset.ownPost);if(post)openSharedDiscussion(world,post);});}catch(e){if(list.isConnected)list.textContent=e.message;}
 }catch(e){if(content.isConnected)content.innerHTML=`<div class="error-panel">${esc(e.message)} <button class="quiet-button" id="shared-profile-retry">Повторить ↻</button></div>`;$('#shared-profile-retry')?.addEventListener('click',()=>openSharedProfile(world));}
}
async function openSharedMessages(world){
 setSharedView('messages');sharedDiscussion=null;const screen=$('#worlds-screen');screen.innerHTML=header('Сообщения','Персонажи, с которыми тебя свела история.')+`<div class="section-heading"><h2>Твои чаты</h2></div><div id="shared-chat-list" class="character-list">Загружаем…</div>`;
 const list=$('#shared-chat-list');
 try{const [players,characters,avatars]=await Promise.all([sharedRpc('kazahstagram_shared_players',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_ai_characters_list',{p_world_id:world.id}),getSharedAvatars(world.id)]);if(!list.isConnected)return;sharedAvatarMap=avatars;if(!Array.isArray(players)||!Array.isArray(characters))throw Error('Не удалось загрузить чаты.');const others=players.filter(p=>!p.is_mine);list.innerHTML=characters.map(c=>`<button class="character-row" data-chat-ai="${esc(c.id)}"><div class="avatar">${sharedAvatar({...c,is_ai:true})}</div><div><strong>${esc(c.name)}</strong><p>@${esc(c.username)} · AI · отношения ${Number(c.relationship)||0}</p></div><span>Написать ↗</span></button>`).join('')+others.map(p=>`<button class="character-row" data-chat-player="${esc(p.username)}"><div class="avatar">${sharedAvatar({...p,is_ai:false})}</div><div><strong>${esc(p.name)}</strong><p>@${esc(p.username)} · игрок</p></div><span class="chat-player-end"><i class="online-dot" hidden aria-label="В сети" title="В сети"></i> Написать ↗</span></button>`).join('')||'<div class="panel">Здесь появятся твои собеседники. Добавь AI-персонажа или пригласи друга в мир.</div>';list.querySelectorAll('[data-chat-ai]').forEach(b=>b.onclick=()=>{const c=characters.find(c=>c.id===b.dataset.chatAi);if(c)openPrivateAIChat(world,c);});list.querySelectorAll('[data-chat-player]').forEach(b=>b.onclick=()=>{const p=others.find(p=>p.username===b.dataset.chatPlayer);if(p)openSharedChat(world,p);});const refreshOnline=async()=>{try{const online=await sharedRpc('kazahstagram_shared_presence_list',{p_world_id:world.id});if(!list.isConnected||!Array.isArray(online))return;const names=new Set(online.map(authorKey));list.querySelectorAll('[data-chat-player]').forEach(b=>{const dot=b.querySelector('.online-dot');if(dot)dot.hidden=!names.has(authorKey(b.dataset.chatPlayer));});}catch{/* Presence is optional; do not mislabel offline users as online. */}};refreshOnline();watchSharedScreen(list,refreshOnline);}catch(e){if(list.isConnected)list.innerHTML=`<div class="error-panel">${esc(e.message)} <button class="quiet-button" id="shared-chats-retry">Повторить ↻</button></div>`;$('#shared-chats-retry')?.addEventListener('click',()=>openSharedMessages(world));}
}
function sharedPendingKey(id){return `kazahstagram-shared-pending:${session?.user?.id}:${id}`;}
function getSharedPending(id){try{return JSON.parse(sessionStorage.getItem(sharedPendingKey(id)) || 'null');}catch{return null;}}
function sharedAIKey(id){return `kazahstagram-shared-ai:${session?.user?.id}:${id}`;}
function sharedDraftKey(id){return `kazahstagram-shared-draft:${session?.user?.id}:${id}`;}
function loadSharedDraft(key){try{return sessionStorage.getItem(key)||'';}catch{return '';}}
function saveSharedDraft(key,text){try{if(text)sessionStorage.setItem(key,text);else sessionStorage.removeItem(key);}catch{}}
function openSharedWorld(world){
  if(sharedCurrent!==world.id)$('#notification-count').textContent='';
  enterSharedShell(world);setSharedView('feed');
  $('#worlds-screen').onclick=event=>{const mention=event.target.closest('[data-shared-mention]');if(mention&&sharedWorldDetails)openSharedAccount(sharedWorldDetails,mention.dataset.sharedMention);};
  if(sharedCurrent!==world.id){startSharedAlerts(world);sharedFeedMode='all';sharedReplyTo=null;sharedAvatarMap=Object.create(null);sharedPlayerProfiles=Object.create(null);sharedHeroUntil=Date.now()+60000;}sharedCurrent=world.id;sharedWorldDetails=world;sharedDiscussion=null;const screen=$('#worlds-screen');const pending=getSharedPending(world.id);
  const me=world.character || {};
  screen.innerHTML=`${Date.now()<sharedHeroUntil?`<section class="hero" id="shared-welcome"><div class="hero-badge">✦ &nbsp; ТВОЙ МИР</div><div class="eyebrow">✦ &nbsp; ИСТОРИЯ ПРОДОЛЖАЕТСЯ</div><h2>Привет, ${esc(me.name||'друг')}!</h2><p>Твоя история уже началась. Поделись мыслями с миром.</p><button class="primary" id="shared-edit-welcome">Изменить историю ↗</button></section>`:''}<div class="section-heading feed-title"><div><span class="eyebrow">${esc(world.title)} · ОБЩИЙ МИР</span><h1>Лента</h1></div><button id="shared-search" class="search-trigger" aria-label="Поиск аккаунтов" title="Поиск"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="10" cy="10" r="6"/><path d="m15 15 6 6"/></svg></button></div><div class="feed-tabs"><button type="button" id="shared-feed-all" class="${sharedFeedMode==='all'?'active':''}" aria-pressed="${sharedFeedMode==='all'}">Для тебя</button><button type="button" id="shared-feed-following" class="${sharedFeedMode==='following'?'active':''}" aria-pressed="${sharedFeedMode==='following'}">Подписки</button></div><section class="composer"><form id="shared-post-form"><div class="compose-row"><div class="avatar own" id="shared-compose-avatar">${sharedAvatar({name:me.name,username:me.username,is_ai:false})}</div><textarea id="shared-post-text" maxlength="2000" required aria-label="Текст поста" placeholder="Что у тебя нового?">${esc(pending?.text || loadSharedDraft(sharedDraftKey(world.id)))}</textarea></div><p id="shared-reply-preview" class="reply-reference" ${pending?.replyTo||sharedReplyTo?'':'hidden'}>${esc((pending?.replyTo||sharedReplyTo)?.username?'Ответ на @'+(pending?.replyTo||sharedReplyTo).username:'')} <button type="button" id="shared-reply-cancel" ${pending?'disabled':''}>×</button></p><p id="shared-post-status" class="form-hint" role="status">${pending?'Предыдущая отправка не подтверждена. Повтори её, чтобы не создать дубликат.':''}</p><div class="composer-bottom"><span>✎ &nbsp; Поделись своей историей</span><div><button type="button" class="quiet-button" id="shared-discard" ${pending?'':'hidden'}>Отменить повтор</button><button class="primary" type="submit">${pending?'Повторить отправку':'Опубликовать'} ↗</button></div></div></form></section><div id="shared-ai-retry-area"></div><div id="shared-event-retry-area"></div><p id="shared-ai-status" class="form-hint" role="status"></p><p id="shared-interaction-status" class="form-hint" role="status"></p><div id="shared-feed" aria-live="polite">Загружаем ленту…</div><div hidden><button id="shared-ai">Создать посты</button><button id="shared-refresh">Обновить</button><button id="shared-back">Миры</button><button id="shared-alerts">Уведомления <span id="shared-alert-count"></span></button><button id="shared-people">Персонажи</button><button id="shared-saved">Сохранения</button><button id="shared-events">События</button><button id="shared-goals">Цели</button><button id="shared-ai-characters">AI-персонажи</button><button id="shared-settings">Настройки</button><button id="shared-avatars">Аватары</button></div>`;
  $('#shared-edit-welcome')?.addEventListener('click',async()=>{try{const profiles=await getSharedProfiles(world.id);if(sharedCurrent===world.id)openSharedProfileEditor(world,profiles[authorKey(world.character?.username)]||world.character||{});}catch(e){const status=$('#shared-ai-status');if(status)status.textContent=e.message;}});
  if(Date.now()<sharedHeroUntil){const welcome=$('#shared-welcome');setTimeout(()=>{if(welcome?.isConnected)welcome.remove();},60000);}
  $('#shared-avatars').onclick=()=>assignSharedAvatars(world,$('#shared-ai-status'));
  $('#shared-settings').onclick=()=>openSettings(()=>$('#shared-avatars')?.click());
  $('#shared-back').onclick=loadWorlds;$('#shared-refresh').onclick=()=>refreshSharedFeed(world.id);$('#shared-alerts').onclick=()=>openSharedNotifications(world);loadSharedNotificationCount(world);$('#shared-people').onclick=()=>openSharedPeople(world);$('#shared-saved').onclick=()=>openSharedSaved(world);$('#shared-search').onclick=()=>openSharedSearch(world);$('#shared-events').onclick=()=>openSharedEvents(world);$('#shared-goals').onclick=()=>openSharedGoals(world);$('#shared-ai-characters').onclick=()=>openSharedAICharacters(world);setupSharedAI(world);if(loadSharedDraft(sharedEventReactionKey(world.id)))showSharedEventRetry(world);
  for(const mode of ['all','following'])$('#shared-feed-'+mode).onclick=()=>{sharedFeedMode=mode;$('#shared-feed-all').setAttribute('aria-pressed',String(mode==='all'));$('#shared-feed-following').setAttribute('aria-pressed',String(mode==='following'));$('#shared-feed-all').classList.toggle('active',mode==='all');$('#shared-feed-following').classList.toggle('active',mode==='following');refreshSharedFeed(world.id);};
  $('#shared-reply-cancel').onclick=()=>{sharedReplyTo=null;$('#shared-reply-preview').hidden=true;};
  if(pending) $('#shared-post-text').readOnly=true;
  $('#shared-post-text').oninput=event=>saveSharedDraft(sharedDraftKey(world.id),event.target.value);
  $('#shared-discard').onclick=()=>{if(confirm('Пост мог уже сохраниться. Отменить повтор и проверить ленту?')){sessionStorage.removeItem(sharedPendingKey(world.id));openSharedWorld(world);}};
  $('#shared-post-form').onsubmit=async event=>{
    event.preventDefault();if(busy)return;const field=$('#shared-post-text'), status=$('#shared-post-status');const old=getSharedPending(world.id);const text=old?.text || field.value.trim();if(!text)return;
    const item=old || {id:crypto.randomUUID(),text,replyTo:sharedReplyTo};
    try{sessionStorage.setItem(sharedPendingKey(world.id),JSON.stringify(item));}catch{status.textContent='Не удалось сохранить черновик для безопасного повтора. Публикация отменена.';return;}
    busy=true;let triggerAI=false;const submit=event.currentTarget.querySelector('[type=submit]');submit.disabled=true;field.readOnly=true;status.textContent='Отправляем…';
    try{await sharedRpc(item.replyTo?'kazahstagram_shared_publish_reply':'kazahstagram_shared_publish',{p_world_id:world.id,p_client_id:item.id,p_text:item.text,...(item.replyTo?{p_reply_to:item.replyTo.id}:{})});sharedReplyTo=null;sessionStorage.removeItem(sharedPendingKey(world.id));saveSharedDraft(sharedDraftKey(world.id),'');if(sharedCurrent===world.id && field.isConnected){field.value='';field.readOnly=false;$('#shared-reply-preview').hidden=true;submit.textContent='Опубликовать ↗';$('#shared-discard').hidden=true;status.textContent='Пост опубликован.';triggerAI=!loadSharedDraft(sharedAIKey(world.id));await refreshSharedFeed(world.id);}}
    catch(e){if(sharedCurrent===world.id && field.isConnected){status.textContent=e.message+' Отправка не подтверждена: повтори её тем же текстом.';submit.textContent='Повторить отправку ↗';$('#shared-discard').hidden=false;}}
    finally{busy=false;submit.disabled=false;if(triggerAI&&field.isConnected)$('#shared-ai')?.click();}
  };
  refreshSharedFeed(world.id);watchSharedScreen($('#shared-feed'),()=>refreshSharedFeed(world.id,true));
}
function setupSharedAI(world){
  const button=$('#shared-ai'),status=$('#shared-ai-status'),key=sharedAIKey(world.id);const pending=loadSharedDraft(key);
  const retryArea=$('#shared-ai-retry-area');const showRetry=()=>{if(retryArea?.isConnected){retryArea.innerHTML='<div class="retry-card"><strong>Мир ещё не ответил</strong><p>Можно повторить запрос без повторной публикации поста.</p><button class="primary" id="shared-ai-retry">Повторить запрос ↗</button></div>';$('#shared-ai-retry').onclick=()=>button.click();}};if(pending){showRetry();status.textContent='Предыдущий запрос не подтверждён. Повтор безопасен: посты не продублируются.';}
  button.onclick=async()=>{
    if(busy)return;const id=loadSharedDraft(key)||crypto.randomUUID();
    try{sessionStorage.setItem(key,id);}catch{status.textContent='Не удалось сохранить запрос для безопасного повтора. Генерация отменена.';return;}
    busy=true;button.disabled=true;status.textContent='Нейросеть создаёт общие посты…';
    try{const generated=await api('/functions/v1/shared-generate',{method:'POST',body:JSON.stringify({world_id:world.id,client_id:id})});sessionStorage.removeItem(key);if(retryArea?.isConnected)retryArea.innerHTML='';maybeCreatePostImage('shared',world.id,generated?.post_ids);if(button.isConnected){button.textContent='✧ Посты от нейросети';status.textContent='Посты добавлены в общую ленту.';await refreshSharedFeed(world.id);}}
    catch(e){if(button.isConnected){showRetry();button.textContent='✧ Повторить запрос AI';status.textContent=e.message+' Повтори этот же запрос; сохранённые посты не продублируются.';}}
    finally{busy=false;button.disabled=false;}
  };
}
const customAvatarCache=new Map();
async function getSharedAvatars(worldId){const cached=customAvatarCache.get(worldId),customPromise=cached&&Date.now()-cached.at<30000?Promise.resolve(cached.rows):sharedRpc('kazahstagram_shared_custom_avatars',{p_world_id:worldId}).then(rows=>{if(Array.isArray(rows))customAvatarCache.set(worldId,{at:Date.now(),rows});return rows;});const [rows,custom]=await Promise.all([sharedRpc('kazahstagram_shared_avatars',{p_world_id:worldId}),customPromise]);if(!Array.isArray(rows)||!Array.isArray(custom))throw Error('Не удалось загрузить аватары.');const map=Object.create(null);for(const row of rows)map[authorKey(row.username)]=row.avatar_id;for(const row of custom)if(typeof row.avatar==='string'&&/^data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$/.test(row.avatar))map[authorKey(row.username)]=row.avatar;return map;}
function sharedAvatar(item,map=sharedAvatarMap){if(item.is_ai){const custom=map[authorKey(item.username)];return typeof custom==='string'&&/^data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$/.test(custom)?`<img src="${esc(custom)}" alt="">`:catalogAvatar(custom,item.name);}const img=sharedPlayerProfiles[authorKey(item.username)]?.avatar;return typeof img==='string'&&/^data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$/.test(img)?`<img src="${esc(img)}" alt="">`:esc((item.name||'?')[0].toUpperCase());}
async function refreshSharedFeed(id,silent=false){
  const request=++sharedFeedRequest;
  scheduleImageSync('shared',id,0);
  try{let [posts,saved,avatars,profiles]=await Promise.all([sharedRpc('kazahstagram_shared_feed',{p_world_id:id}),sharedRpc('kazahstagram_shared_bookmarks_list',{p_world_id:id}),getSharedAvatars(id),getSharedProfiles(id).catch(()=>null)]);if(!Array.isArray(saved))throw new Error('Не удалось загрузить сохранения.');if(sharedFeedMode==='following'){const following=await sharedRpc('kazahstagram_shared_following',{p_world_id:id});if(!Array.isArray(following))throw new Error('Не удалось загрузить подписки.');const handles=new Set(following.map(x=>String(x).toLowerCase()));if(Array.isArray(posts))posts=posts.filter(p=>handles.has(String(p.username).toLowerCase()));}if(request!==sharedFeedRequest || sharedCurrent!==id || !$('#shared-feed'))return;
    if(!Array.isArray(posts))throw new Error('Не удалось загрузить ленту.');
    if(profiles)sharedPlayerProfiles=profiles;sharedAvatarMap=avatars;const own=$('#shared-compose-avatar');if(own)own.innerHTML=sharedAvatar({name:sharedWorldDetails?.character?.name,username:sharedWorldDetails?.character?.username,is_ai:false});const feed=$('#shared-feed'),signature=JSON.stringify([posts,saved,avatars]);if(silent && (feed.dataset.signature===signature || feed.contains(document.activeElement)))return;feed.dataset.signature=signature;
    feed.innerHTML=posts.map(p=>p.is_event?`<article class="post event-post"><div class="event-post-label">✦ СОБЫТИЕ</div><div class="post-head"><div class="avatar">${sharedAvatar(p,avatars)}</div><div><strong>${esc(p.name)}</strong><small>${sharedMentionText('@'+p.username)}${p.is_mine?' · ты':''}</small></div>${reportMenu('shared',p.id)}</div><p class="post-text">${sharedMentionText('Событие «'+(p.event_title||'')+'»: '+(p.event_description||'')+'\nМой выбор: '+p.text)}</p><div class="post-actions"><button class="bookmark-button" data-shared-save-post="${esc(p.id)}" aria-pressed="${saved.some(x=>x.kind==='post'&&x.id===p.id)}" aria-label="Сохранить пост">${bookmarkIcon(saved.some(x=>x.kind==='post'&&x.id===p.id))}</button><div class="post-tag">${p.is_mine?'ТВОЯ ИСТОРИЯ':'ИГРОК'}</div></div></article>`:`<article class="post"><div class="post-head"><div class="avatar">${sharedAvatar(p,avatars)}</div><div>${p.is_ai?`<button type="button" class="author-link" data-shared-bot="${esc(p.username)}">${esc(p.name)}${p.is_news?'<span class="news-badge" aria-label="Новостной канал">✓</span>':""}</button>`:`<button type="button" class="author-link" data-shared-mention="${esc(p.username)}">${esc(p.name)}</button>`}<small>${sharedMentionText('@'+p.username)}${p.is_mine?' · Ты':p.is_ai?' · AI':''}</small></div>${reportMenu('shared',p.id)}</div>${p.reply_to?`<div class="reply-reference">Ответ на ${sharedMentionText('@'+p.reply_to.username)}: ${sharedMentionText(p.reply_to.text)}</div>`:''}<p class="post-text">${sharedMentionText(p.text)}</p>${p.is_ai?postImageSlot('shared',id,p.id):''}<div class="post-actions"><button class="post-comments-button" data-shared-like="${esc(p.id)}" aria-label="${p.liked?'Убрать лайк':'Поставить лайк'}" aria-pressed="${p.liked?'true':'false'}" ${sharedLikesPending.has(p.id)?'disabled':''}>${p.liked?'♥':'♡'} ${Number(p.likes)||0}</button><button class="post-comments-button comment-icon" data-shared-comments="${esc(p.id)}" aria-label="Открыть комментарии"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 4h16v12H9l-5 4z"/></svg> <span>${p.ai_comments_ready===false?`≈ ${(Number(p.comments)||0)+(Number(p.comment_target)||5)}`:Number(p.comments)||0}</span></button><button class="post-comments-button" data-shared-reply-post="${esc(p.id)}">↗ Ответить постом</button><button class="post-comments-button forward-icon" data-shared-forward-post="${esc(p.id)}" aria-label="Переслать пост">➤</button><button class="bookmark-button" data-shared-save-post="${esc(p.id)}" aria-pressed="${saved.some(x=>x.kind==='post'&&x.id===p.id)}" aria-label="Сохранить пост">${bookmarkIcon(saved.some(x=>x.kind==='post'&&x.id===p.id))}</button><div class="post-tag">${p.is_mine?'ТВОЯ ИСТОРИЯ':p.is_ai?'AI':'ИГРОК'}</div></div></article>`).join('') || (sharedFeedMode==='following'?'<div class="panel">Здесь будут посты аккаунтов, на которые ты подписан.</div>':'<div class="empty-feed"><span>✳</span><strong>Здесь пока тихо</strong><p>Попроси нейросеть создать первые посты или напиши свой пост.</p><button class="primary" id="shared-start-story">Оживить мир ✨</button></div>');
    $('#shared-start-story')?.addEventListener('click',()=>$('#shared-ai')?.click());
    $('#shared-feed').querySelectorAll('[data-shared-bot]').forEach(button=>button.onclick=()=>openSharedBotProfile(sharedWorldDetails,button.dataset.sharedBot));
    $('#shared-feed').querySelectorAll('[data-shared-like]').forEach(button=>button.onclick=async()=>{const postId=button.dataset.sharedLike;if(sharedLikesPending.has(postId))return;sharedLikesPending.add(postId);button.disabled=true;try{await sharedRpc('kazahstagram_shared_set_like',{p_world_id:id,p_post_id:postId,p_liked:button.getAttribute('aria-pressed')!=='true'});}catch(e){if($('#shared-interaction-status'))$('#shared-interaction-status').textContent=e.message+' Обнови ленту, чтобы проверить лайк.';}finally{sharedLikesPending.delete(postId);if(sharedCurrent===id && $('#shared-feed'))refreshSharedFeed(id);}});
    $('#shared-feed').querySelectorAll('[data-shared-comments]').forEach(button=>button.onclick=()=>{const post=posts.find(p=>p.id===button.dataset.sharedComments);if(post && sharedWorldDetails)openSharedDiscussion(sharedWorldDetails,post);});
    $('#shared-feed').querySelectorAll('[data-shared-reply-post]').forEach(button=>button.onclick=()=>{const post=posts.find(p=>p.id===button.dataset.sharedReplyPost);if(!post||getSharedPending(id))return;sharedReplyTo={id:post.id,username:post.username};const preview=$('#shared-reply-preview');preview.hidden=false;preview.firstChild.textContent='Ответ на @'+post.username+' ';$('#shared-post-text').focus();});
    $('#shared-feed').querySelectorAll('[data-shared-save-post]').forEach(button=>button.onclick=()=>setSharedBookmark(id,'post',button.dataset.sharedSavePost,button,()=>refreshSharedFeed(id)));
    $('#shared-feed').querySelectorAll('[data-shared-forward-post]').forEach(button=>button.onclick=()=>{const post=posts.find(p=>p.id===button.dataset.sharedForwardPost);if(post&&sharedWorldDetails)openSharedForward(sharedWorldDetails,post,'post',()=>openSharedWorld(sharedWorldDetails));});
  }catch(e){if(silent||request!==sharedFeedRequest)return;if(sharedCurrent===id && $('#shared-feed'))$('#shared-feed').innerHTML=`<div class="error-panel">${esc(e.message)} <button class="quiet-button" id="shared-feed-retry">Повторить ↻</button></div>`;$('#shared-feed-retry')?.addEventListener('click',()=>refreshSharedFeed(id));}
}
function sharedMentionText(value){return mentionText(value).replaceAll('data-mention=','data-shared-mention=');}
async function openSharedAccount(world,username){
  setSharedView('feed',false);
 const screen=$('#worlds-screen'),marker=screen.firstElementChild;try{const players=await sharedRpc('kazahstagram_shared_players',{p_world_id:world.id});if(!marker?.isConnected||sharedCurrent!==world.id)return;const person=Array.isArray(players)?players.find(p=>p.username.toLowerCase()===username.toLowerCase()):null;if(person)openSharedPlayerProfile(world,person);else openSharedBotProfile(world,username);}catch(e){alert(e.message);}
}
async function openSharedPlayerProfile(world,person,back=null){
 const screen=$('#worlds-screen');screen.innerHTML=`<div class="worlds-heading"><h1>Профиль<span class="brand-dot">.</span></h1><button class="quiet-button" id="player-profile-back">${back?'← К чату':'← К ленте'}</button></div><div class="panel profile-card"><div class="pc-cover"><i class="blob b1"></i><i class="blob b2"></i><i class="blob b3"></i></div><div class="avatar profile-avatar">${sharedAvatar({...person,is_ai:false})}</div><h3>${esc(person.name)}</h3><p>@${esc(person.username)}${person.is_mine?' · Ты':person.following&&person.follows_me?' · Друзья':''}</p><p>${esc(person.description||'Описание пока не добавлено.')}</p><p>Подписчиков: ${Number(person.followers)||0}</p>${person.is_mine?'':`<div class="shared-actions"><button class="quiet-button" id="profile-follow">${person.following?'Отписаться':'Подписаться'}</button><button class="primary" id="profile-message">Написать ↗</button></div>`}</div><h2>Публикации</h2><div id="player-profile-posts">Загружаем…</div>`;$('#player-profile-back').onclick=()=>back?back():openSharedWorld(world);$('#profile-message')?.addEventListener('click',()=>openSharedChat(world,person));$('#profile-follow')?.addEventListener('click',async e=>{const button=e.currentTarget;button.disabled=true;try{await sharedRpc('kazahstagram_shared_follow',{p_world_id:world.id,p_username:person.username,p_following:!person.following});if(button.isConnected){person.following=!person.following;person.followers=Math.max(0,Number(person.followers||0)+(person.following?1:-1));openSharedPlayerProfile(world,person);}}catch(err){if(button.isConnected){button.disabled=false;alert(err.message);}}});
 const list=$('#player-profile-posts');try{const posts=await sharedRpc('kazahstagram_shared_feed',{p_world_id:world.id});if(!list.isConnected)return;if(!Array.isArray(posts))throw Error('Не удалось загрузить публикации.');const own=posts.filter(p=>!p.is_ai&&p.username.toLowerCase()===person.username.toLowerCase());list.innerHTML=own.map(p=>`<article class="post"><p>${sharedMentionText(p.text)}</p><button class="quiet-button" data-profile-post="${esc(p.id)}">Открыть обсуждение ↗</button></article>`).join('')||'<div class="panel">Публикаций пока нет.</div>';list.querySelectorAll('[data-profile-post]').forEach(b=>b.onclick=()=>{const post=own.find(p=>p.id===b.dataset.profilePost);if(post)openSharedDiscussion(world,post);});}catch(e){if(list.isConnected)list.textContent=e.message;}
}
async function openSharedHistory(world){
 setSharedView('profile',false);const screen=$('#worlds-screen');screen.innerHTML=header('История мира','Важные решения, сохранённые в истории.')+`<button class="quiet-button post-back" id="history-back">← К профилю</button><p class="shared-hint">Завершённые события и решения, опубликованные в общей ленте, видны участникам мира. Старые неопубликованные события остаются личными.</p><div id="shared-history-list">Загружаем…</div>`;$('#history-back').onclick=()=>openSharedProfile(world);const list=$('#shared-history-list');try{const entries=await sharedRpc('kazahstagram_shared_history',{p_world_id:world.id});if(!list.isConnected)return;if(!Array.isArray(entries))throw Error('Не удалось загрузить историю.');list.innerHTML=entries.map(e=>`<article class="panel history-entry"><span class="eyebrow">${e.is_mine?'ЛИЧНОЕ СОБЫТИЕ':'ОБЩЕЕ СОБЫТИЕ'} · ${esc(e.author)}</span>${e.title?`<h3>${esc(e.title)}</h3>`:''}${e.description?`<p>${sharedMentionText(e.description)}</p>`:''}<p><strong>Решение:</strong> ${sharedMentionText(e.answer)}</p></article>`).join('')||'<div class="panel">Завершённые события появятся здесь.</div>';}catch(e){if(list.isConnected)list.innerHTML=`<div class="error-panel">${esc(e.message)} <button class="quiet-button" id="history-retry">Повторить ↻</button></div>`;$('#history-retry')?.addEventListener('click',()=>openSharedHistory(world));}
}
function eventMemory(entries,privateOnly=false){return (Array.isArray(entries)?entries:[]).filter(e=>!privateOnly||e.is_mine).slice(0,8).map(e=>`${e.title?String(e.title).slice(0,80)+': '+String(e.description||'').slice(0,100)+' · ':''}${String(e.answer||'').slice(0,150)}`);}
function soloHistory(){const history=Array.isArray(state.storyHistory)?state.storyHistory.filter(e=>e&&typeof e==='object'&&typeof e.answer==='string'):[];if(history.length)return history.slice(0,100);return (state.feed||[]).filter(p=>p.isEvent&&p.isUser).slice(0,100).map(p=>({id:p.id,title:'Прошлое событие',description:'',answer:p.text}));}
function openSharedSearch(world){
 setSharedView('feed',false);const screen=$('#worlds-screen');screen.innerHTML=header('Поиск','Найди аккаунты и публикации своего мира.')+`<button class="quiet-button post-back" id="shared-search-back">← Назад в ленту</button><div class="panel search-panel"><label for="shared-search-input">Имя, @username или текст поста</label><input id="shared-search-input" maxlength="100" type="search" placeholder="Поиск аккаунтов и постов"><div id="shared-search-results">Начни вводить запрос.</div></div>`;$('#shared-search-back').onclick=()=>openSharedWorld(world);const input=$('#shared-search-input'),list=$('#shared-search-results');let timer,sequence=0;
 input.oninput=()=>{clearTimeout(timer);const q=input.value.trim().replace(/^@/,'').trim(),request=++sequence;if(!q){list.textContent='Начни вводить запрос.';return;}list.textContent='Ищем…';timer=setTimeout(async()=>{try{const result=await sharedRpc('kazahstagram_shared_search',{p_world_id:world.id,p_query:q});if(!list.isConnected||request!==sequence)return;if(!Array.isArray(result?.accounts)||!Array.isArray(result?.posts))throw Error('Не удалось загрузить поиск.');list.innerHTML=result.accounts.map(a=>`<button class="character-row search-result" data-search-account="${esc(a.username)}"><div class="avatar">${sharedAvatar(a)}</div><div><strong>${esc(a.name)}</strong><p>@${esc(a.username)}${a.is_ai?' · AI':' · игрок'}</p></div><span>↗</span></button>`).join('')+result.posts.map(p=>`<article class="post"><strong>${esc(p.name)}</strong><p>${sharedMentionText(p.text)}</p><button class="quiet-button" data-search-post="${esc(p.id)}">${p.is_event?'Открыть событие':'Открыть обсуждение'} ↗</button></article>`).join('')||'<p>Ничего не найдено.</p>';list.querySelectorAll('[data-search-account]').forEach(b=>b.onclick=()=>openSharedAccount(world,b.dataset.searchAccount));list.querySelectorAll('[data-search-post]').forEach(b=>b.onclick=()=>{const post=result.posts.find(p=>p.id===b.dataset.searchPost);if(post)openSharedDiscussion(world,post);});}catch(e){if(list.isConnected&&request===sequence)list.textContent=e.message;}},250);};
}
async function openSharedCharacterProfile(world,character){
 setSharedView('messages',false);const screen=$('#worlds-screen');screen.innerHTML=header('Профиль','Персонаж твоей истории.')+`<button class="quiet-button post-back" id="character-profile-back">← К чату</button><div class="panel profile-card"><div class="pc-cover"><i class="blob b1"></i><i class="blob b2"></i><i class="blob b3"></i></div><div class="avatar profile-avatar">${sharedAvatar({...character,is_ai:true})}</div><h3>${esc(character.name)}</h3><div class="status">@${esc(character.username)}</div><p>${esc(character.description||'')}</p><p>${esc(character.personality||'')}</p><p>Отношения: ${Number(character.relationship)||0} · Подписчиков: ${Number(character.followers)||0}</p><button class="quiet-button" id="character-avatar-edit">Изменить аватар</button><div id="character-avatar-area"></div><button class="primary" id="character-profile-message">Написать ✉</button></div><h2>Публикации</h2><div id="character-profile-posts">Загружаем…</div>`;$('#character-profile-back').onclick=()=>openPrivateAIChat(world,character);$('#character-profile-message').onclick=()=>openPrivateAIChat(world,character);$('#character-avatar-edit').onclick=()=>avatarEditor(world,character.username,$('#character-avatar-area'),async()=>{sharedAvatarMap=await getSharedAvatars(world.id);await openSharedCharacterProfile(world,character);});const list=$('#character-profile-posts');try{const posts=await sharedRpc('kazahstagram_shared_feed',{p_world_id:world.id});if(!list.isConnected)return;if(!Array.isArray(posts))throw Error('Не удалось загрузить публикации.');list.innerHTML=posts.filter(p=>p.is_ai&&authorKey(p.username)===authorKey(character.username)).map(p=>`<article class="post"><p>${sharedMentionText(p.text)}</p></article>`).join('')||'<div class="panel">Публикаций пока нет.</div>';}catch(e){if(list.isConnected)list.textContent=e.message;}
}

async function openSharedBotProfile(world,username){
  setSharedView('feed',false);
  const screen=$('#worlds-screen');screen.innerHTML=`<div class="worlds-heading"><h1>Профиль<span class="brand-dot">.</span></h1><button class="quiet-button" id="bot-back">← К ленте</button></div><div id="shared-bot-profile" class="panel profile-card">Загружаем…</div>`;$('#bot-back').onclick=()=>openSharedWorld(world);const container=$('#shared-bot-profile');
  try{const [profile,characters,goals,avatars]=await Promise.all([sharedRpc('kazahstagram_shared_bot_profile',{p_world_id:world.id,p_username:username}),sharedRpc('kazahstagram_shared_ai_characters_list',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_goals_list',{p_world_id:world.id}),getSharedAvatars(world.id)]);if(!container.isConnected)return;if(!Array.isArray(characters)||!Array.isArray(profile.posts))throw Error('Не удалось загрузить профиль.');const exists=characters.some(c=>c.username.toLowerCase()===profile.username.toLowerCase()),canAdd=characters.length<20&&characters.length<1+Math.floor((Number(goals.completed)||0)/5);
    container.innerHTML=`<div class="pc-cover"><i class="blob b1"></i><i class="blob b2"></i><i class="blob b3"></i></div><div class="avatar profile-avatar">${sharedAvatar({...profile,is_ai:true},avatars)}</div><h3>${esc(profile.name)}${profile.is_news?'<span class="news-badge" aria-label="Новостной канал">✓</span>':''}</h3><p>@${esc(profile.username)}</p><p>${esc(profile.bio||'Описание пока не добавлено.')}</p><p>Подписчиков: ${Number(profile.followers)||0}</p><div class="shared-actions"><button class="quiet-button" id="bot-follow">${profile.following?'Отписаться':'Подписаться'}</button>${exists?'<span>Уже в твоих главных персонажах</span>':canAdd?'<button class="primary" id="bot-add">✧ Добавить в главные персонажи</button>':'<span>Новый персонаж откроется после пяти личных целей.</span>'}</div>${world.is_owner||exists?'<button class="quiet-button" id="bot-avatar-edit">Изменить аватар</button><div id="bot-avatar-area"></div>':''}<div id="bot-add-area"></div><h2>Публикации</h2>${profile.posts.map(p=>`<article class="post"><p>${sharedMentionText(p.text)}</p>${postImageSlot('shared',world.id,p.id)}</article>`).join('')||'<p>Публикаций пока нет.</p>'}`;
    $('#bot-avatar-edit')?.addEventListener('click',()=>avatarEditor(world,username,$('#bot-avatar-area'),()=>openSharedBotProfile(world,username)));
    $('#bot-follow').onclick=async e=>{const b=e.currentTarget;b.disabled=true;try{await sharedRpc('kazahstagram_shared_bot_follow',{p_world_id:world.id,p_username:profile.username,p_following:!profile.following});if(container.isConnected)await openSharedBotProfile(world,username);}catch(err){if(b.isConnected){b.disabled=false;alert(err.message);}}};
    $('#bot-add')?.addEventListener('click',async e=>{const button=e.currentTarget,area=$('#bot-add-area');if(busy)return;busy=true;button.disabled=true;area.textContent='Нейросеть готовит описание…';try{const context=await sharedRpc('kazahstagram_shared_ai_context',{p_world_id:world.id});const suggestion=await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({...context,mode:'character_profile',account:{name:profile.name,username:profile.username,bio:profile.bio,posts:profile.posts.map(p=>p.text)}})});if(!area.isConnected)return;area.innerHTML=`<form id="bot-add-form"><label>Описание<textarea name="description" maxlength="350" required>${esc(suggestion.description||'')}</textarea></label><label>Характер<textarea name="personality" maxlength="250" required>${esc(suggestion.personality||'')}</textarea></label><label>Подписчиков<input name="followers" type="number" min="0" max="100000000" value="${Number(profile.followers)||0}" required></label><label>Аватар (необязательно)<input name="avatar" type="file" accept="image/png,image/jpeg,image/webp"></label><p class="form-hint" role="status">Можно изменить описание перед сохранением.</p><button class="primary" type="submit">Сохранить персонажа</button></form>`;const form=$('#bot-add-form');form.onsubmit=async event=>{event.preventDefault();if(busy)return;busy=true;const submit=form.querySelector('[type=submit]'),status=form.querySelector('[role=status]');submit.disabled=true;try{await createSharedCharacter(world,form,{name:profile.name,username:profile.username});if(form.isConnected)await openSharedBotProfile(world,username);}catch(err){if(form.isConnected){status.textContent=err.message+' Если соединение оборвалось, проверь список персонажей.';submit.disabled=false;}}finally{busy=false;}};}catch(err){if(area.isConnected){area.textContent=err.message;button.disabled=false;}}finally{busy=false;}});
  }catch(e){if(container.isConnected)container.textContent=e.message;}
}
async function setSharedBookmark(worldId,kind,id,button,refresh){
 if(button.disabled)return;const desired=button.getAttribute('aria-pressed')!=='true';button.disabled=true;try{await sharedRpc('kazahstagram_shared_bookmark_set',{p_world_id:worldId,p_kind:kind,p_id:id,p_saved:desired});if(button.isConnected)await refresh();}catch(e){if(button.isConnected){button.disabled=false;alert(e.message+' Проверь сохранения после обновления.');}}
}
async function openSharedSaved(world){
  setSharedView('profile',false);
 const screen=$('#worlds-screen');screen.innerHTML=`<div class="worlds-heading"><h1>Сохранения<span class="brand-dot">.</span></h1><button class="quiet-button" id="saved-back">← К ленте</button></div><p class="shared-hint">Сохранения видны только тебе.</p><div id="shared-saved-list">Загружаем…</div>`;$('#saved-back').onclick=()=>openSharedWorld(world);const list=$('#shared-saved-list');
 try{const items=await sharedRpc('kazahstagram_shared_bookmarks_list',{p_world_id:world.id});if(!list.isConnected)return;if(!Array.isArray(items))throw Error('Не удалось загрузить сохранения.');list.innerHTML=items.map((x,i)=>`<article class="panel shared-comment"><div><strong>${esc(x.name)}</strong> <span>@${esc(x.username)} · ${x.kind==='post'?'пост':'комментарий'}</span><p>${esc(x.text)}</p><div class="shared-actions"><button class="quiet-button" data-open-saved="${i}">Открыть обсуждение</button><button class="quiet-button" data-remove-saved="${i}" aria-pressed="true">Убрать из сохранений</button></div></div></article>`).join('')||'<div class="panel">Пока ничего не сохранено.</div>';list.querySelectorAll('[data-open-saved]').forEach(b=>b.onclick=()=>openSharedDiscussion(world,items[Number(b.dataset.openSaved)].post));list.querySelectorAll('[data-remove-saved]').forEach(b=>b.onclick=()=>{const item=items[Number(b.dataset.removeSaved)];setSharedBookmark(world.id,item.kind,item.id,b,()=>openSharedSaved(world));});}catch(e){if(list.isConnected)list.textContent=e.message;}
}
function sharedCommentKey(worldId,postId){return `kazahstagram-shared-comment:${session?.user?.id}:${worldId}:${postId}`;}
function openSharedDiscussion(world,post){
  if(post.is_event){setSharedView('feed',false);const screen=$('#worlds-screen');screen.innerHTML=header('Событие','История и решение.')+`<button class="quiet-button post-back" id="event-post-back">← К ленте</button><article class="post event-post"><div class="event-post-label">✦ СОБЫТИЕ</div><strong>${esc(post.name)}</strong><p>${sharedMentionText('@'+post.username)}</p><p class="post-text">${sharedMentionText('Событие «'+(post.event_title||'')+'»: '+(post.event_description||'')+'\nМой выбор: '+post.text)}</p></article>`;$('#event-post-back').onclick=()=>openSharedWorld(world);return;}
  setSharedView('feed',false);
  sharedDiscussion=post.id;sharedDiscussionPost=post;const key=sharedCommentKey(world.id,post.id);let pending=null;try{pending=JSON.parse(sessionStorage.getItem(key)||'null');}catch{}
  const draftKey=key+':draft',responseKey=key+':ai-response';const screen=$('#worlds-screen');screen.innerHTML=`${header('Публикация','История и обсуждение.')}<button class="quiet-button post-back" id="discussion-back">← Назад</button><article class="post shared-discussion-post"><div class="post-head"><div class="avatar">${sharedAvatar(post)}</div><div><strong>${esc(post.name)}</strong><small>@${esc(post.username)}</small></div>${reportMenu('shared',post.id)}</div><p class="post-text">${sharedMentionText(post.text)}</p>${post.is_ai?postImageSlot('shared',world.id,post.id):''}</article><div class="shared-feed-heading"><h2>Комментарии</h2><button class="quiet-button" id="discussion-refresh">Обновить ↻</button></div><p id="shared-comments-ai-status" class="form-hint" role="status"></p><button type="button" class="quiet-button" id="shared-comments-ai-retry" hidden>Повторить загрузку комментариев ↻</button><div id="shared-comments" aria-live="polite">Загружаем комментарии…</div><form class="panel shared-composer" id="shared-comment-form"><label for="shared-comment-text">Твой комментарий</label><textarea id="shared-comment-text" maxlength="2000" required placeholder="Напиши комментарий…" ${pending?'readonly':''}>${esc(pending?.text||loadSharedDraft(draftKey))}</textarea><p id="shared-comment-ai-reply-status" class="form-hint" role="status"></p><div class="shared-actions"><button type="button" class="quiet-button" id="retry-comment-ai" hidden>Повторить ответы AI ↻</button><button type="button" class="quiet-button" id="discard-comment-ai" hidden>Оставить без AI-ответов</button></div><p id="shared-comment-status" class="form-hint" role="status">${pending?'Предыдущая отправка не подтверждена. Повтори её, чтобы не создать дубликат.':''}</p><div class="shared-actions"><button class="primary" type="submit">${pending?'Повторить отправку':'Отправить'} ↗</button><button class="quiet-button" type="button" id="comment-discard" ${pending?'':'hidden'}>Отменить повтор</button></div></form>`;
  const aiReplyStatus=$('#shared-comment-ai-reply-status'),retryAI=$('#retry-comment-ai'),discardAI=$('#discard-comment-ai');
  const updateAIStatus=()=>{const saved=readSessionObject(responseKey);retryAI.hidden=!saved;discardAI.hidden=!saved;if(saved)aiReplyStatus.textContent='Ответы AI ещё не получены. Повтори запрос или оставь комментарий без ответа.';};
  const requestReplies=async commentId=>{aiReplyStatus.textContent='Нейросеть готовит ответы…';try{await api('/functions/v1/shared-generate',{method:'POST',body:JSON.stringify({world_id:world.id,client_id:crypto.randomUUID(),task:'comment_reply',comment_id:commentId})});sessionStorage.removeItem(responseKey);if(aiReplyStatus.isConnected){retryAI.hidden=true;discardAI.hidden=true;aiReplyStatus.textContent='Ответы добавлены.';await refreshSharedComments(world.id,post.id);}}catch(e){if(aiReplyStatus.isConnected){retryAI.hidden=false;discardAI.hidden=false;aiReplyStatus.textContent=e.message+' Повтори запрос — ответы не продублируются.';}}};
  retryAI.onclick=async()=>{const item=readSessionObject(responseKey);if(!item||busy)return;busy=true;retryAI.disabled=true;try{await requestReplies(item.commentId);}finally{busy=false;retryAI.disabled=false;}};
  discardAI.onclick=()=>{sessionStorage.removeItem(responseKey);retryAI.hidden=true;discardAI.hidden=true;aiReplyStatus.textContent='';};updateAIStatus();
  $('#shared-comment-text').oninput=event=>saveSharedDraft(draftKey,event.target.value);
  $('#discussion-back').onclick=()=>openSharedWorld(world);$('#discussion-refresh').onclick=()=>refreshSharedComments(world.id,post.id);
  $('#comment-discard').onclick=()=>{if(confirm('Комментарий мог уже сохраниться. Отменить повтор и проверить обсуждение?')){sessionStorage.removeItem(key);openSharedDiscussion(world,post);}};
  $('#shared-comment-form').onsubmit=async event=>{
    event.preventDefault();if(busy)return;if(readSessionObject(responseKey)){aiReplyStatus.textContent='Сначала повтори предыдущий запрос AI или оставь его без ответа.';return;}const form=event.currentTarget,field=$('#shared-comment-text'),status=$('#shared-comment-status');let old=null;try{old=JSON.parse(sessionStorage.getItem(key)||'null');}catch{}const text=old?.text||field.value.trim();if(!text)return;
    const item=old||{id:crypto.randomUUID(),text};try{sessionStorage.setItem(key,JSON.stringify(item));}catch{status.textContent='Не удалось сохранить черновик для безопасного повтора. Отправка отменена.';return;}
    busy=true;const submit=form.querySelector('[type=submit]');submit.disabled=true;field.readOnly=true;status.textContent='Отправляем…';
    try{const saved=await sharedRpc('kazahstagram_shared_comment',{p_world_id:world.id,p_post_id:post.id,p_client_id:item.id,p_text:item.text});sessionStorage.removeItem(key);saveSharedDraft(draftKey,'');let canRespond=false;try{sessionStorage.setItem(responseKey,JSON.stringify({commentId:saved.id}));canRespond=true;}catch{}if(form.isConnected){field.value='';field.readOnly=false;submit.textContent='Отправить ↗';$('#comment-discard').hidden=true;status.textContent='Комментарий отправлен.';await refreshSharedComments(world.id,post.id);if(canRespond)await requestReplies(saved.id);else aiReplyStatus.textContent='Комментарий сохранён, но не удалось подготовить повтор ответов AI.';}}
    catch(e){if(form.isConnected){status.textContent=e.message+' Отправка не подтверждена: повтори её тем же текстом.';submit.textContent='Повторить отправку ↗';$('#comment-discard').hidden=false;}}
    finally{busy=false;submit.disabled=false;}
  };
  $('#shared-comments-ai-retry').onclick=()=>generateSharedComments(world,post);refreshSharedComments(world.id,post.id);generateSharedComments(world,post);watchSharedScreen($('#shared-comments'),()=>refreshSharedComments(world.id,post.id,true));
}
async function generateSharedComments(world,post){
  const status=$('#shared-comments-ai-status'),retry=$('#shared-comments-ai-retry');if(!status||!retry||retry.disabled)return;retry.hidden=true;retry.disabled=true;status.textContent='Загружаем комментарии…';
  try{await api('/functions/v1/shared-generate',{method:'POST',body:JSON.stringify({world_id:world.id,client_id:crypto.randomUUID(),task:'comments',post_id:post.id})});
    if(status.isConnected){status.textContent='';await refreshSharedComments(world.id,post.id);}
  }catch(e){if(status.isConnected){status.textContent=e.message+' Попробуй ещё раз.';retry.hidden=false;}}finally{retry.disabled=false;}
}
async function refreshSharedComments(worldId,postId,silent=false){
  const request=++sharedCommentsRequest;
  try{const [comments,saved,avatars]=await Promise.all([sharedRpc('kazahstagram_shared_comments_list',{p_world_id:worldId,p_post_id:postId}),sharedRpc('kazahstagram_shared_bookmarks_list',{p_world_id:worldId}),getSharedAvatars(worldId)]);if(!Array.isArray(saved))throw new Error('Не удалось загрузить сохранения.');if(request!==sharedCommentsRequest||sharedCurrent!==worldId||sharedDiscussion!==postId||!$('#shared-comments'))return;if(!Array.isArray(comments))throw new Error('Не удалось загрузить комментарии.');
    sharedAvatarMap=avatars;const postAvatar=document.querySelector('.shared-discussion-post .avatar');if(postAvatar && sharedDiscussionPost)postAvatar.innerHTML=sharedAvatar(sharedDiscussionPost,avatars);const list=$('#shared-comments'),signature=JSON.stringify([comments,saved,avatars]);if(comments.some(c=>c.is_ai)){const aiStatus=$('#shared-comments-ai-status');if(aiStatus)aiStatus.textContent='';}if(silent && (list.dataset.signature===signature||list.contains(document.activeElement)))return;list.dataset.signature=signature;
    list.innerHTML=comments.map(c=>`<article class="comment-card shared-comment"><div class="comment-avatar">${sharedAvatar(c,avatars)}</div><div class="comment-content"><div class="comment-header">${c.is_ai?`<button type="button" class="author-link" data-shared-comment-bot="${esc(c.username)}">${esc(c.name)}</button>`:`<button type="button" class="author-link" data-shared-mention="${esc(c.username)}">${esc(c.name)}</button>`}<span>${sharedMentionText('@'+c.username)}${c.is_mine?' · Ты':c.is_ai?' · AI':''}</span>${reportMenu('shared',postId,null,c.id)}</div><p>${sharedMentionText(c.text)}</p><div class="comment-tools"><button type="button" data-shared-reply="${esc(c.id)}">Ответить</button><button type="button" data-shared-comment-like="${esc(c.id)}" aria-pressed="${!!c.liked}">${c.liked?'♥':'♡'} ${Number(c.likes)||0}</button><button class="forward-icon" data-shared-forward-comment="${esc(c.id)}" aria-label="Переслать комментарий">➤</button><button class="bookmark-button" data-shared-save-comment="${esc(c.id)}" aria-pressed="${saved.some(x=>x.kind==='comment'&&x.id===c.id)}" aria-label="Сохранить комментарий">${bookmarkIcon(saved.some(x=>x.kind==='comment'&&x.id===c.id))}</button></div></div></article>`).join('')||'<div class="panel">Пока нет комментариев. Начни обсуждение ✨</div>';
    list.querySelectorAll('[data-shared-reply]').forEach(button=>button.onclick=()=>{const comment=comments.find(c=>c.id===button.dataset.sharedReply),field=$('#shared-comment-text');if(!comment||!field||field.readOnly)return;const mention='@'+comment.username+' ';if(!field.value.includes(mention))field.value=mention+field.value;field.dispatchEvent(new Event('input',{bubbles:true}));field.focus();});
    list.querySelectorAll('[data-shared-comment-like]').forEach(button=>button.onclick=async()=>{if(button.disabled)return;button.disabled=true;try{await sharedRpc('kazahstagram_shared_comment_like',{p_world_id:worldId,p_comment_id:button.dataset.sharedCommentLike,p_liked:button.getAttribute('aria-pressed')!=='true'});if(button.isConnected)await refreshSharedComments(worldId,postId);}catch(e){if(button.isConnected){button.disabled=false;alert(e.message+' Проверь лайк после обновления.');}}});
    list.querySelectorAll('[data-shared-save-comment]').forEach(button=>button.onclick=()=>setSharedBookmark(worldId,'comment',button.dataset.sharedSaveComment,button,()=>refreshSharedComments(worldId,postId)));
    list.querySelectorAll('[data-shared-comment-bot]').forEach(button=>button.onclick=()=>openSharedBotProfile(sharedWorldDetails,button.dataset.sharedCommentBot));
    list.querySelectorAll('[data-shared-forward-comment]').forEach(button=>button.onclick=()=>{const comment=comments.find(c=>c.id===button.dataset.sharedForwardComment);const world=sharedWorldDetails,post=sharedDiscussionPost;if(comment&&world&&post)openSharedForward(world,comment,'comment',()=>openSharedDiscussion(world,post));});
  }catch(e){if(silent||request!==sharedCommentsRequest)return;if(sharedCurrent===worldId&&sharedDiscussion===postId&&$('#shared-comments'))$('#shared-comments').innerHTML=`<div class="error-panel">${esc(e.message)} <button class="quiet-button" id="comments-retry">Повторить ↻</button></div>`;$('#comments-retry')?.addEventListener('click',()=>refreshSharedComments(worldId,postId));}
}
const sharedAlertSeen=new Map();let sharedAlertEpoch=0;
function startSharedAlerts(world){const epoch=++sharedAlertEpoch;const tick=async()=>{if(epoch!==sharedAlertEpoch||sharedCurrent!==world.id)return;if(!document.hidden&&!busy)await loadSharedNotificationCount(world);if(epoch===sharedAlertEpoch&&sharedCurrent===world.id)setTimeout(tick,5000);};setTimeout(tick,5000);}

function gameToast(text){
 if(!text)return;let box=document.getElementById('game-toast-stack');if(!box){box=document.createElement('div');box.id='game-toast-stack';box.setAttribute('aria-live','polite');document.body.appendChild(box);}const item=document.createElement('div');item.className='game-toast';const label=document.createElement('span');label.textContent=text;const close=document.createElement('button');close.type='button';close.textContent='×';close.setAttribute('aria-label','Закрыть');close.onclick=()=>item.remove();item.append(label,close);box.appendChild(item);setTimeout(()=>item.remove(),7000);
}
async function loadSharedNotificationCount(world){
 const badge=$('#shared-alert-count');try{const [list,awards]=await Promise.all([sharedRpc('kazahstagram_shared_notifications_list',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_award_notifications',{p_world_id:world.id}).catch(()=>[])]);if(sharedCurrent===world.id&&Array.isArray(list)){const all=[...list,...(Array.isArray(awards)?awards:[])],n=all.filter(x=>!x.read).length;if(badge?.isConnected)badge.textContent=n?String(n):'';$('#notification-count').textContent=n?String(n):'';const seen=sharedAlertSeen.get(world.id);if(seen){for(const x of all)if(!x.read&&!seen.has(x.kind+':'+x.id)&&(x.kind==='message'||x.kind==='audience'))gameToast(x.kind==='message'?`Новое сообщение от ${x.name}`:`${x.name?x.name+' и другие · ':''}+${Number(x.gain)||0} подписчиков за публикацию`);}sharedAlertSeen.set(world.id,new Set(all.map(x=>x.kind+':'+x.id)));}}catch{/* Other screens remain usable. */}
}
function sharedForwardKey(worldId,kind,id){return `kazahstagram-forward:${session?.user?.id}:${worldId}:${kind}:${id}`;}
async function openSharedForward(world,item,kind,back){
  const key=sharedForwardKey(world.id,kind,item.id),draftKey=key+':draft',pending=readSessionObject(key),draft=readSessionObject(draftKey),screen=$('#worlds-screen');
  screen.innerHTML=`<div class="worlds-heading"><div><div class="eyebrow">✦ &nbsp; ПОДЕЛИТЬСЯ</div><h1>Переслать<span class="brand-dot">.</span></h1><p>Выбери игрока или своего главного AI-персонажа и при желании добавь сообщение.</p></div><button class="quiet-button" id="shared-forward-back">← Назад</button></div><div class="forward-preview">${kind==='post'?'Пост':'Комментарий'} · @${esc(item.username)}<p>${sharedMentionText(item.text)}</p></div><form class="panel shared-form" id="shared-forward-form"><label>Получатель<select name="recipient" required><option value="">Загружаем…</option></select></label><label>Сообщение (необязательно)<textarea name="text" maxlength="800" placeholder="Добавь несколько слов…">${esc(pending?.text||draft?.text||'')}</textarea></label><p id="shared-forward-status" class="form-hint" role="status">${pending?'Отправка не подтверждена. Повтори её без дубликата.':''}</p><div class="shared-actions"><button class="primary" type="submit" disabled>${pending?'Повторить отправку':'Переслать'} ↗</button><button class="quiet-button" type="button" id="forward-discard" ${pending?'':'hidden'}>Отменить повтор</button></div></form>`;
  $('#shared-forward-back').onclick=back;const form=$('#shared-forward-form'),status=$('#shared-forward-status'),submit=form.querySelector('[type=submit]'),select=form.elements.recipient;
  $('#forward-discard').onclick=()=>{if(confirm('Пересылка могла уже сохраниться. Отменить повтор?')){sessionStorage.removeItem(key);openSharedForward(world,item,kind,back);}};
  try{const [players,characters]=await Promise.all([sharedRpc('kazahstagram_shared_players',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_ai_characters_list',{p_world_id:world.id})]);if(!form.isConnected)return;if(!Array.isArray(players)||!Array.isArray(characters))throw new Error('Не удалось загрузить получателей.');const options=[...players.filter(p=>!p.is_mine).map(p=>({target:'human|'+p.username,name:p.name,username:p.username})),...characters.map(c=>({target:'ai|'+c.id,name:c.name,username:c.username}))];
    select.innerHTML=options.map(p=>`<option value="${esc(p.target)}">${esc(p.name)} · @${esc(p.username)}${p.target.startsWith('ai|')?' · AI':''}</option>`).join('')||'<option value="">Пока нет доступных получателей</option>';
    if(pending||draft){const chosen=(pending||draft).target;if(options.some(p=>p.target===chosen))select.value=chosen;}if(pending){select.disabled=true;form.elements.text.readOnly=true;}submit.disabled=!select.value;
    const keepDraft=()=>{try{sessionStorage.setItem(draftKey,JSON.stringify({target:select.value,text:form.elements.text.value}));}catch{}};select.onchange=keepDraft;form.elements.text.oninput=keepDraft;
    form.onsubmit=async event=>{event.preventDefault();if(busy)return;const old=readSessionObject(key),value=old||{id:crypto.randomUUID(),target:select.value,text:form.elements.text.value.trim()};if(!value.target)return;
      try{sessionStorage.setItem(key,JSON.stringify(value));}catch{status.textContent='Не удалось сохранить копию для безопасного повтора.';return;}
      busy=true;submit.disabled=true;select.disabled=true;form.elements.text.readOnly=true;status.textContent='Отправляем…';
      try{const [type,id]=value.target.split('|');if(type==='human')await sharedRpc('kazahstagram_shared_send_forward',{p_world_id:world.id,p_username:id,p_client_id:value.id,p_kind:kind,p_source_id:item.id,p_text:value.text});else if(type==='ai')await sharedRpc('kazahstagram_shared_ai_forward_begin',{p_world_id:world.id,p_character_id:id,p_client_id:value.id,p_kind:kind,p_source_id:item.id,p_note:value.text});else throw new Error('Получатель недоступен.');
        sessionStorage.removeItem(key);sessionStorage.removeItem(draftKey);if(form.isConnected){if(type==='human'){const person=players.find(p=>p.username===id);if(person)openSharedChat(world,person);}else{const character=characters.find(c=>c.id===id);if(character)openPrivateAIChat(world,character,true);}}}
      catch(e){if(form.isConnected){status.textContent=e.message+' Повтори отправку без дубликата.';submit.textContent='Повторить отправку ↗';$('#forward-discard').hidden=false;}}
      finally{busy=false;submit.disabled=false;}
    };
  }catch(e){if(status.isConnected)status.textContent=e.message;}
}
async function openSharedNotifications(world){
 setSharedView('profile',false);
 const screen=$('#worlds-screen');screen.innerHTML=`${header('Уведомления','Важное в твоём мире.')}<button class="quiet-button post-back" id="shared-alert-back">← К ленте</button><div class="notifications-panel"><div class="notifications-title">✦ &nbsp; ЧТО ПРОИЗОШЛО <button class="quiet-button" id="shared-alert-read">Прочитать всё ✓</button></div><p id="shared-alert-status" class="form-hint" role="status"></p><div id="shared-alert-list">Загружаем…</div></div>`;
 $('#shared-alert-back').onclick=()=>openSharedWorld(world);const container=$('#shared-alert-list'),status=$('#shared-alert-status');
 $('#shared-alert-read').onclick=async event=>{event.currentTarget.disabled=true;try{await sharedRpc('kazahstagram_shared_notifications_read',{p_world_id:world.id});await sharedRpc('kazahstagram_shared_award_read',{p_world_id:world.id,p_id:null}).catch(()=>{});if(container.isConnected){await openSharedNotifications(world);loadSharedNotificationCount(world);}}catch(e){if(status.isConnected)status.textContent=e.message;}finally{event.target.disabled=false;}};
 try{const [normal,awards]=await Promise.all([sharedRpc('kazahstagram_shared_notifications_list',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_award_notifications',{p_world_id:world.id}).catch(()=>[])]);const list=[...(Array.isArray(normal)?normal:[]),...(Array.isArray(awards)?awards:[])].sort((a,b)=>String(b.created_at||'').localeCompare(String(a.created_at||'')));if(!container.isConnected)return;if(!Array.isArray(normal))throw new Error('Не удалось загрузить уведомления.');
 const labels={follow:'подписался(ась) на тебя',message:'написал(а) тебе',like:'отметил(а) твой пост',mention_post:'упомянул(а) тебя в посте',mention_comment:'упомянул(а) тебя в комментарии'};
 container.innerHTML=list.map(n=>`<div class="notification-row shared-alert ${n.read?'':'unread'}"><span class="notification-symbol">${n.kind==='follow'?'＋':n.kind==='like'?'♥':n.kind==='message'?'✉':'@'}</span><span>${n.kind==='audience'?esc((n.name?n.name+' и другие · ':'')+'+'+n.gain+' подписчиков за публикацию'):sharedMentionText(n.name+' @'+n.username)+' '+esc(labels[n.kind]||'новое событие')} <button class="quiet-button" data-alert-id="${esc(n.id)}">Открыть ↗</button></span></div>`).join('')||'<p>Пока новых уведомлений нет.</p>';
 $('#shared-alert-read').disabled=!list.some(n=>!n.read);
 container.querySelectorAll('[data-alert-id]').forEach(button=>button.onclick=async()=>{const n=list.find(x=>x.id===button.dataset.alertId);if(!n||button.disabled)return;button.disabled=true;try{
 let destination=null;if(n.kind==='audience'){await sharedRpc('kazahstagram_shared_award_read',{p_world_id:world.id,p_id:n.id});if(button.isConnected){button.closest('.notification-row').classList.remove('unread');loadSharedNotificationCount(world);}return;}if(n.kind==='message'||n.kind==='follow'){const people=await sharedRpc('kazahstagram_shared_players',{p_world_id:world.id});const person=people.find(p=>p.username===n.username&&!p.is_mine);if(!person)throw Error('Персонаж недоступен.');destination=()=>n.kind==='message'?openSharedChat(world,person):openSharedPlayerProfile(world,person);}
 else if(n.post_id){const post=await sharedRpc('kazahstagram_shared_post_get',{p_world_id:world.id,p_post_id:n.post_id});destination=()=>openSharedDiscussion(world,post);}
 await sharedRpc('kazahstagram_shared_notification_read',{p_world_id:world.id,p_notification_id:n.id});if(button.isConnected){button.closest('.notification-row').classList.remove('unread');loadSharedNotificationCount(world);if(destination)destination();}
 }catch(e){if(status.isConnected)status.textContent=e.message;}finally{button.disabled=false;}});
 }catch(e){if(container.isConnected)container.innerHTML=`<div class="error-panel">${esc(e.message)} <button class="quiet-button" id="alerts-retry">Повторить ↻</button></div>`;$('#alerts-retry')?.addEventListener('click',()=>openSharedNotifications(world));}
}

function sharedGoalKey(id){return `kazahstagram-shared-goals:${session?.user?.id}:${id}`;}
async function openSharedGoals(world,message=''){
  setSharedView('goals',false);
 const key=sharedGoalKey(world.id),screen=$('#worlds-screen');screen.innerHTML=`<div class="worlds-heading"><div><div class="eyebrow">✦ &nbsp; ЛИЧНАЯ ИСТОРИЯ</div><h1>Мои цели<span class="brand-dot">.</span></h1><p>Твои цели и прогресс видны только тебе.</p></div><button class="quiet-button" id="goals-back">← К ленте</button></div><p id="shared-goal-status" class="form-hint" role="status"></p><div id="shared-goal-list">Загружаем цели…</div>`;
 $('#goals-back').onclick=()=>openSharedWorld(world);const container=$('#shared-goal-list'),status=$('#shared-goal-status');status.textContent=message;
 try{const [data,characters]=await Promise.all([sharedRpc('kazahstagram_shared_goals_list',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_ai_characters_list',{p_world_id:world.id})]);if(!container.isConnected)return;if(!Array.isArray(characters)||!Array.isArray(data?.current))throw new Error('Не удалось загрузить цели.');const current=data.current,done=Number(data.completed)||0,pending=readSessionObject(key),active=current.some(g=>!g.completed),credits=Math.max(0,1+Math.floor(done/5)-characters.length);
  container.innerHTML=`<section class="goals-hero"><i class="blob b1"></i><i class="blob b2"></i><i class="blob b3"></i><div class="gh-count" aria-hidden="true"><span>${done%5}</span><em>/</em><span>5</span></div><div class="gh-target">${targetArt(done)}</div><div class="gh-foot"><span class="gh-label">✦ ТВОЙ СЮЖЕТНЫЙ ПРОГРЕСС</span><span class="gh-scroll"><i></i>листай вниз</span></div></section><section class="story-progress"><div class="sp-top"><div><div class="eyebrow">ЛИЧНЫЙ ПРОГРЕСС</div><h2>${done} <em>выполнено</em></h2></div><div class="progress-number">${done%5}<small> / 5</small></div></div><p>За каждые пять выполненных целей можно создать одного AI-персонажа; первый доступен сразу. Всего до 20.</p></section>${credits&&characters.length<20?`<div class="reward-card"><strong>✦ ${characters.length===0?'Создай первого персонажа':'Доступен новый персонаж'}</strong><p>Наград доступно: ${credits}.</p><button class="primary" id="shared-create-character">Создать персонажа ↗</button></div>`:''}${pending?'<div class="panel"><p>Предыдущий запрос не подтверждён. Повтори его или проверь цели перед отменой.</p><div class="shared-actions"><button class="primary" id="goal-retry">Повторить ↗</button><button class="quiet-button" id="goal-discard">Отменить повтор</button></div></div>':''}<div class="goal-list">${current.map(g=>`<article class="goal-item"><div class="goal-check ${g.completed?'done':''}">${g.completed?'✓':'✧'}</div><div><strong>${esc(g.title)}</strong><p>${esc(g.description)}</p>${g.reason?`<p class="goal-reason">${esc(g.reason)}</p>`:''}${g.completed?'':`<details class="goal-check-details"><summary class="quiet-button">Проверить ↗</summary><form data-shared-goal="${esc(g.id)}"><label>Подсказка (необязательно)<textarea name="evidence" maxlength="2000" placeholder="Можно оставить пустым — проверим сохранённые действия" ${pending?'disabled':''}></textarea></label><button class="quiet-button" type="submit" ${pending?'disabled':''}>Проверить цель ↗</button></form></details>`}</div><span>${g.completed?'ВЫПОЛНЕНО':'В ПРОЦЕССЕ'}</span></article>`).join('')||'<div class="panel">Попроси нейросеть придумать личные сюжетные цели ✨</div>'}</div><button class="primary goal-generate" id="shared-generate-goals" ${pending?'disabled':''}>${active?'Заменить невыполненные цели':'Придумать сюжетные цели'} ↗</button><p class="shared-hint">Проверка использует лимит нейросети и может ошибаться. При замене выполненные цели текущей пятёрки сохраняются.</p>`;
  $('#shared-create-character')?.addEventListener('click',()=>openSharedCharacterDialog(world));
  const perform=async payload=>{if(busy)return;busy=true;let failure='';status.textContent='Нейросеть работает…';try{sessionStorage.setItem(key,JSON.stringify(payload));await api('/functions/v1/shared-generate',{method:'POST',body:JSON.stringify(payload)});sessionStorage.removeItem(key);if(payload.task==='goal_check')saveSharedDraft(key+':draft:'+payload.target_id,'');if(container.isConnected)await openSharedGoals(world);}catch(e){failure=e.message;if(status.isConnected)status.textContent=failure;}finally{busy=false;if(container.isConnected && readSessionObject(key))await openSharedGoals(world,failure);}};
  if(pending){$('#goal-retry').onclick=()=>perform(pending);$('#goal-discard').onclick=()=>{if(confirm('Запрос мог завершиться. Отменить повтор и проверить цели?')){sessionStorage.removeItem(key);openSharedGoals(world);}};}
  $('#shared-generate-goals').onclick=()=>{if(active&&!confirm('Заменить невыполненные цели? Выполненные в текущей пятёрке останутся.'))return;perform({world_id:world.id,client_id:crypto.randomUUID(),task:'goals',replace:active});};
  container.querySelectorAll('[data-shared-goal]').forEach(form=>{const draftKey=key+':draft:'+form.dataset.sharedGoal;form.elements.evidence.value=loadSharedDraft(draftKey);form.elements.evidence.oninput=()=>saveSharedDraft(draftKey,form.elements.evidence.value);form.onsubmit=event=>{event.preventDefault();const evidence=form.elements.evidence.value.trim();perform({world_id:world.id,client_id:crypto.randomUUID(),task:'goal_check',replace:false,target_id:form.dataset.sharedGoal,evidence});};});
 }catch(e){if(container.isConnected)container.innerHTML=`<div class="error-panel">${esc(e.message)} <button class="quiet-button" id="goals-retry">Повторить ↻</button></div>`;$('#goals-retry')?.addEventListener('click',()=>openSharedGoals(world));}
}
async function openSharedAICharacters(world){
  setSharedView('messages',false);
  sharedDiscussion=null;const screen=$('#worlds-screen');screen.innerHTML=`<div class="worlds-heading"><div><div class="eyebrow">✦ &nbsp; ЛИЧНАЯ ИСТОРИЯ</div><h1>AI-персонажи<span class="brand-dot">.</span></h1><p>Твоих персонажей и переписки видишь только ты.</p></div><button class="quiet-button" id="ai-characters-back">← К ленте</button></div><div id="ai-characters-list" class="shared-people-list">Загружаем…</div>`;
  $('#ai-characters-back').onclick=()=>openSharedWorld(world);const container=$('#ai-characters-list');
  try{const [characters,goals]=await Promise.all([sharedRpc('kazahstagram_shared_ai_characters_list',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_goals_list',{p_world_id:world.id})]);if(!container.isConnected)return;if(!Array.isArray(characters)||!Array.isArray(goals?.current))throw new Error('Не удалось загрузить персонажей.');const canAdd=characters.length<20 && characters.length<1+Math.floor((Number(goals.completed)||0)/5);
    container.innerHTML=(characters.length?characters.map(c=>`<article class="panel shared-person"><div class="avatar">${esc((c.name||'?')[0].toUpperCase())}</div><div class="shared-person-body"><strong>${esc(c.name)}</strong><div class="status">@${esc(c.username)} · AI</div><p>${esc(c.description)}</p><p class="status">${esc(c.personality)}</p><small class="status">Отношения: ${Number(c.relationship)||0}</small><div class="shared-actions"><button class="primary" data-private-ai-chat="${esc(c.id)}">Написать ↗</button></div></div></article>`).join(''):'')+(canAdd?`${characters.length?'<button class="quiet-button" id="add-private-ai">＋ Новый AI-персонаж</button>':''}<form id="private-ai-character-form" class="panel shared-form" ${characters.length?'hidden':''}><div class="eyebrow">ЛИЧНЫЙ ПЕРСОНАЖ</div><h2>Кто появится в истории?</h2><div class="form-grid"><label>Имя<input name="name" maxlength="60" required></label><label>Юзернейм<input name="username" maxlength="40" required></label><label class="wide">Кто это?<textarea name="description" maxlength="350" required></textarea></label><label class="wide">Характер и поведение<textarea name="personality" maxlength="250" required></textarea></label><label>Подписчиков<input name="followers" type="number" min="0" max="100000000" value="0" required></label><label>Аватар (необязательно)<input name="avatar" type="file" accept="image/png,image/jpeg,image/webp"></label></div><p class="shared-hint">Первый персонаж бесплатный; следующие открываются за каждые пять личных целей.</p><p class="form-hint" role="status"></p><button class="primary" type="submit">Добавить ↗</button></form>`:'<p class="shared-hint">Следующий персонаж откроется после пяти личных целей. Максимум — 20.</p>');
    container.querySelectorAll('[data-private-ai-chat]').forEach(button=>button.onclick=()=>{const character=characters.find(c=>c.id===button.dataset.privateAiChat);if(character)openPrivateAIChat(world,character);});
    const form=container.querySelector('#private-ai-character-form');container.querySelector('#add-private-ai')?.addEventListener('click',()=>{form.hidden=false;});if(form)form.onsubmit=async event=>{event.preventDefault();if(busy)return;busy=true;const button=form.querySelector('[type=submit]'),status=form.querySelector('[role=status]');button.disabled=true;status.textContent='Сохраняем…';try{await createSharedCharacter(world,form);if(form.isConnected)await openSharedAICharacters(world);}catch(e){if(form.isConnected)status.textContent=e.message+' Если соединение оборвалось, проверь список персонажей перед повтором.';}finally{busy=false;button.disabled=false;}};
  }catch(e){if(container.isConnected)container.innerHTML=`<div class="error-panel">${esc(e.message)} <button class="quiet-button" id="private-ai-list-retry">Повторить ↻</button></div>`;$('#private-ai-list-retry')?.addEventListener('click',()=>openSharedAICharacters(world));}
}
function privateAIChatKey(worldId,charId){return `kazahstagram-private-ai-chat:${session?.user?.id}:${worldId}:${charId}`;}
function openPrivateAIChat(world,character,autoRespond=false){
  setSharedView('messages',true);
  const key=privateAIChatKey(world.id,character.id),draftKey=key+':draft';let pending=readSessionObject(key);const screen=$('#worlds-screen');
  screen.innerHTML=`<div class="chat-full"><div class="chat-profile panel"><button class="quiet-button" id="private-ai-chat-back" aria-label="Назад">←</button><button type="button" class="chat-profile-link" id="private-ai-profile"><span class="avatar">${sharedAvatar({...character,is_ai:true})}</span><span><strong>${esc(character.name)}</strong><small>@${esc(character.username)} · отношения <span id="private-ai-relationship">${Number(character.relationship)||0}</span></small></span></button><button class="quiet-button chat-refresh" id="private-ai-refresh" aria-label="Обновить">↻</button></div><div id="private-ai-messages" class="chat-messages" aria-live="polite">Загружаем…</div><div id="private-ai-typing" class="chat-bubble typing" role="status" aria-label="Персонаж печатает" hidden><span></span><span></span><span></span></div><p id="private-ai-status" class="form-hint" role="status"></p><form class="chat-composer panel" id="private-ai-form"><textarea id="private-ai-text" maxlength="2000" required readonly aria-label="Сообщение" placeholder="Напиши сообщение…">${esc(pending?.text||loadSharedDraft(draftKey))}</textarea><button class="primary" type="submit" disabled>Отправить ↗</button></form></div>`;
  const container=$('#private-ai-messages'),form=$('#private-ai-form'),field=$('#private-ai-text'),status=$('#private-ai-status'),submit=form.querySelector('[type=submit]');
  $('#private-ai-chat-back').onclick=()=>openSharedMessages(world);$('#private-ai-profile').onclick=()=>openSharedCharacterProfile(world,character);field.oninput=()=>saveSharedDraft(draftKey,field.value);
  let request=0,serverPending=null;
  const refresh=async(duringSend=false)=>{
    const seq=++request;
    try{const turns=await sharedRpc('kazahstagram_shared_ai_chat',{p_world_id:world.id,p_character_id:character.id});if(!container.isConnected||seq!==request)return;if(!Array.isArray(turns))throw new Error('Не удалось загрузить переписку.');
      const signature=JSON.stringify(turns),changed=container.dataset.signature!==signature;const wasAtBottom=container.scrollHeight-container.scrollTop-container.clientHeight<80;if(changed){container.dataset.signature=signature;container.innerHTML=turns.map(t=>`<div class="chat-bubble mine">${t.forward?`<div class="forward-preview"><small>${t.forward.kind==='comment'?'Комментарий':'Пост'} · @${esc(t.forward.username)}</small><p>${sharedMentionText(t.forward.text)}</p><button class="quiet-button" data-forward-source="${esc(t.forward.post_id)}">Открыть ↗</button></div>${sharedMentionText(t.note||'')}`:sharedMentionText(t.text)}</div>${t.reply?`<div class="chat-bubble">${sharedMentionText(t.reply)}</div>`:''}${t.follow_up?`<div class="chat-bubble">${sharedMentionText(t.follow_up)}</div>`:''}`).join('')||'<p class="status">Сообщений пока нет. Напиши первым ✨</p>';
      if(wasAtBottom)container.scrollTop=container.scrollHeight;
    container.querySelectorAll('[data-forward-source]').forEach(button=>button.onclick=async()=>{try{const post=await sharedRpc('kazahstagram_shared_post_get',{p_world_id:world.id,p_post_id:button.dataset.forwardSource});if(button.isConnected)openSharedDiscussion(world,post);}catch(e){if(button.isConnected)alert(e.message);}});}
      if(duringSend)return;
      serverPending=turns.find(t=>t.reply===null)||null;pending=readSessionObject(key);
      if(serverPending){if(!pending||pending.id!==serverPending.client_id)pending={id:serverPending.client_id,text:serverPending.text};field.value=serverPending.text;field.readOnly=true;submit.textContent='Продолжить ответ ↗';status.textContent='Ответ ещё не сохранён. Нажми, чтобы продолжить.';}
      else if(pending){field.value=pending.text;field.readOnly=true;submit.textContent='Повторить отправку ↗';status.textContent='Предыдущая отправка не подтверждена. Повтори её без дубликата.';}
      else{field.readOnly=false;submit.textContent='Отправить ↗';status.textContent='';}submit.disabled=false;
    }catch(e){if(container.isConnected&&seq===request){status.textContent=e.message;submit.disabled=true;}}
  };
  $('#private-ai-refresh').onclick=refresh;
  form.onsubmit=async event=>{
    event.preventDefault();if(busy)return;const current=serverPending||pending;const text=current?.text||field.value.trim();if(!text)return;let item=readSessionObject(key);
    if(!item||(current && item.id!==(current.client_id||current.id)))item={id:current?.client_id||current?.id||crypto.randomUUID(),text};
    try{sessionStorage.setItem(key,JSON.stringify(item));}catch{status.textContent='Не удалось сохранить копию для безопасного повтора.';return;}
    busy=true;submit.disabled=true;field.readOnly=true;status.textContent='Сохраняем сообщение…';
    try{
      const begin=await sharedRpc('kazahstagram_shared_ai_chat_begin',{p_world_id:world.id,p_character_id:character.id,p_client_id:item.id,p_text:item.text});
      pending=item;if(form.isConnected){await refresh(true);field.value='';status.textContent='';$('#private-ai-typing').hidden=begin.status==='done';}
      if(begin.status!=='done'){
        let response=item.response;
        if(!response){
          const turns=await sharedRpc('kazahstagram_shared_ai_chat',{p_world_id:world.id,p_character_id:character.id});if(!Array.isArray(turns))throw new Error('Не удалось загрузить переписку.');
          const existing=turns.find(t=>t.client_id===item.id);if(existing?.reply){response={reply:existing.reply,delta:0};}
          else{const context=await sharedRpc('kazahstagram_shared_ai_context',{p_world_id:world.id});const memories=await sharedRpc('kazahstagram_shared_history',{p_world_id:world.id});if(!Array.isArray(memories))throw new Error('Не удалось загрузить историю мира.');context.story_memory=eventMemory(memories,true);const history=turns.filter(t=>t.reply).flatMap(t=>[{role:'player',text:t.text},{role:'character',text:t.reply},...(t.follow_up?[{role:'character',text:t.follow_up}]:[])]).slice(-8);
            const generated=await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({...context,mode:'chat',text:item.text,character,characters:[character],chat_history:history})});
            if(!generated?.reply)throw new Error('Персонаж не ответил.');response={reply:generated.reply,delta:Math.max(-5,Math.min(5,Math.round(Number(generated.relationship_delta)||0))),follow_up:typeof generated.follow_up==='string'?generated.follow_up.slice(0,1000):''};
          }
          item.response=response;sessionStorage.setItem(key,JSON.stringify(item));
        }
        await sharedRpc('kazahstagram_shared_ai_chat_finish_followup',{p_world_id:world.id,p_character_id:character.id,p_client_id:item.id,p_reply:response.reply,p_delta:response.delta,p_follow_up:response.follow_up||''});
      }
      sessionStorage.removeItem(key);saveSharedDraft(draftKey,'');pending=null;serverPending=null;if(form.isConnected){field.value='';try{const updated=await sharedRpc('kazahstagram_shared_ai_characters_list',{p_world_id:world.id});const fresh=Array.isArray(updated)?updated.find(c=>c.id===character.id):null;if(fresh&&form.isConnected){Object.assign(character,fresh);const el=$('#private-ai-relationship');if(el)el.textContent=String(Number(fresh.relationship)||0);}}catch{/* Message is already saved; profile can refresh later. */}await refresh();}
    }catch(e){if(form.isConnected){status.textContent=e.message+' Повтори: сообщение не продублируется.';submit.textContent='Продолжить ответ ↗';submit.disabled=false;}}
    finally{busy=false;if(form.isConnected)$('#private-ai-typing').hidden=true;}
  };
  watchSharedScreen(container,refresh);refresh().then(()=>{if(autoRespond&&serverPending&&form.isConnected)setTimeout(()=>{if(form.isConnected)form.dispatchEvent(new Event('submit',{bubbles:true,cancelable:true}));},0);});
}
function sharedEventReactionKey(id){return `kazahstagram-event-reaction:${session?.user?.id}:${id}`;}
async function runSharedEventReaction(world){
 const key=sharedEventReactionKey(world.id),eventId=loadSharedDraft(key),status=$('#shared-ai-status'),area=$('#shared-event-retry-area');if(!eventId||busy)return;busy=true;if(status)status.textContent='Мир обсуждает событие…';if(area)area.innerHTML='';
 try{const result=await api('/functions/v1/shared-generate',{method:'POST',body:JSON.stringify({world_id:world.id,client_id:eventId,event_id:eventId})});sessionStorage.removeItem(key);maybeCreatePostImage('shared',world.id,result?.post_ids);if(status?.isConnected){status.textContent='Мир ответил на событие.';await refreshSharedFeed(world.id);}}
 catch(e){if(status?.isConnected){status.textContent=e.message+' Событие сохранено. Повтори генерацию без дубликатов.';showSharedEventRetry(world);}}finally{busy=false;}
}
function showSharedEventRetry(world){const area=$('#shared-event-retry-area');if(!area)return;area.innerHTML='<div class="retry-card"><strong>Мир ещё не ответил на событие</strong><p>Само событие сохранено. Повтор не создаст дубликаты.</p><button class="primary" id="retry-event-reaction">Повторить ↗</button></div>';$('#retry-event-reaction').onclick=()=>runSharedEventReaction(world);}
function sharedEventKey(id){return `kazahstagram-shared-event:${session?.user?.id}:${id}`;}
function sharedEventAnswerKey(worldId,eventId){return `kazahstagram-shared-event-answer:${session?.user?.id}:${worldId}:${eventId}`;}
function readSessionObject(key){try{return JSON.parse(sessionStorage.getItem(key)||'null');}catch{return null;}}
async function openSharedEvents(world){
  setSharedView('event',false);
  sharedDiscussion=null;const screen=$('#worlds-screen'), key=sharedEventKey(world.id);const pending=readSessionObject(key);
  screen.innerHTML=`<div class="worlds-heading"><div><div class="eyebrow">✦ &nbsp; ЛИЧНАЯ ИСТОРИЯ</div><h1>Мои события<span class="brand-dot">.</span></h1><p>После твоего решения событие и ответ появятся в общей ленте, где их увидят другие игроки.</p></div><button class="quiet-button" id="events-back">← К ленте</button></div><section class="event-stage"><div class="star-wrap"><i class="star-halo"></i><svg class="star ghost g1" viewBox="0 0 100 100" aria-hidden="true"><path d="${STAR_PATH}" fill="currentColor"/></svg><svg class="star ghost g2" viewBox="0 0 100 100" aria-hidden="true"><path d="${STAR_PATH}" fill="currentColor"/></svg>${starArt()}${[1,2,3,4].map(i=>`<svg class="star spark s${i}" viewBox="0 0 100 100" aria-hidden="true"><path d="${STAR_PATH}" fill="currentColor"/></svg>`).join('')}</div><div class="es-copy"><div class="eyebrow">история ждёт твоего решения</div><h1>События</h1></div><span class="gh-scroll"><i></i>листай вниз</span></section><div class="panel shared-composer"><button class="primary" id="new-shared-event">${pending?'Повторить сохранение события':'✧ Придумать событие'} ↗</button><p class="shared-hint">Генерация использует лимит нейросети и учитывает твоих AI-персонажей, последние сообщения им и личные события. Эти данные передаются нейросети. После ответа нейросеть может оценить влияние на личные отношения. Доступны последние 20 событий.</p><p id="shared-event-status" class="form-hint" role="status">${pending?'Событие создано, но сохранение не подтверждено. Повтори его без нового запроса к AI.':''}</p></div><div id="shared-events-list" class="shared-events-list">Загружаем события…</div>`;
  $('#events-back').onclick=()=>openSharedWorld(world);const container=$('#shared-events-list'), button=$('#new-shared-event'),status=$('#shared-event-status');
  button.onclick=async()=>{
    if(busy)return;busy=true;button.disabled=true;status.textContent='Подготавливаем событие…';
    try{
      let item=readSessionObject(key);
      if(!item){const [context,characters,events,memories]=await Promise.all([sharedRpc('kazahstagram_shared_ai_context',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_ai_characters_list',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_events',{p_world_id:world.id}),sharedRpc('kazahstagram_shared_history',{p_world_id:world.id})]);if(!Array.isArray(memories))throw new Error('Не удалось загрузить историю мира.');context.story_memory=eventMemory(memories,true);if(!Array.isArray(characters)||!Array.isArray(events))throw new Error('Не удалось загрузить личную историю.');const known=await Promise.all(characters.slice(0,20).map(async c=>{const turns=await sharedRpc('kazahstagram_shared_ai_chat',{p_world_id:world.id,p_character_id:c.id});if(!Array.isArray(turns))throw new Error('Не удалось загрузить переписку персонажа.');return {...c,recent_chat:turns.filter(t=>t.reply).slice(-1).flatMap(t=>[{role:'player',text:t.text},{role:'character',text:t.reply}])};}));const personal=events.filter(e=>e.answer).slice(0,3).map(e=>({name:'Личное событие',text:`${e.title}: ${e.answer}`}));const recent=[...personal,...(Array.isArray(context.recent)?context.recent:[])].slice(0,6);const result=await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({...context,recent,characters:known,mode:'event'})});if(!result?.event?.title||!result?.event?.description)throw new Error('Не удалось создать событие.');item={id:crypto.randomUUID(),title:result.event.title,description:result.event.description};try{sessionStorage.setItem(key,JSON.stringify(item));}catch{throw new Error('Не удалось сохранить копию события на устройстве. Генерация не записана.');}}
      await sharedRpc('kazahstagram_shared_event_save',{p_world_id:world.id,p_client_id:item.id,p_title:item.title,p_description:item.description});sessionStorage.removeItem(key);
      if(container.isConnected)await openSharedEvents(world);
    }catch(e){if(button.isConnected){status.textContent=e.message+(readSessionObject(key)?' Повтори сохранение — AI не будет вызван повторно.':'');if(readSessionObject(key))button.textContent='Повторить сохранение события ↗';}}
    finally{busy=false;button.disabled=false;}
  };
  try{const events=await sharedRpc('kazahstagram_shared_events',{p_world_id:world.id});if(!container.isConnected)return;if(!Array.isArray(events))throw new Error('Не удалось загрузить события.');
    container.innerHTML=events.map(e=>`<article class="panel shared-event"><span class="eyebrow">${e.answer?'СОБЫТИЕ ЗАВЕРШЕНО':'ЛИЧНОЕ СОБЫТИЕ'}</span><h2>${sharedMentionText(e.title)}</h2><p>${sharedMentionText(e.description)}</p>${e.answer?`<div class="reply-reference"><strong>Твой ответ${e.published?' · опубликован':''}</strong><p>${sharedMentionText(e.answer)}</p></div>`:`<form data-event-answer="${esc(e.id)}"><label>Что ты сделаешь?<textarea maxlength="1800" required name="answer" placeholder="Твой ответ…"></textarea></label><p class="shared-hint">Событие и твой ответ будут видны всем участникам мира.</p><p class="form-hint" role="status"></p><div class="shared-actions"><button class="primary" type="submit">Сохранить ответ ↗</button><button class="quiet-button" type="button" data-discard-event hidden>Отменить повтор</button></div></form>`}</article>`).join('')||'<div class="panel">Личных событий пока нет ✨</div>';
    container.querySelectorAll('[data-event-answer]').forEach(form=>{
      const eventId=form.dataset.eventAnswer,answerKey=sharedEventAnswerKey(world.id,eventId),draftKey=answerKey+':draft',saved=readSessionObject(answerKey),field=form.elements.answer,status=form.querySelector('[role=status]'),submit=form.querySelector('[type=submit]'),discard=form.querySelector('[data-discard-event]');
      field.value=loadSharedDraft(draftKey);field.oninput=()=>saveSharedDraft(draftKey,field.value);
      if(saved){field.value=saved.text;field.readOnly=true;submit.textContent='Повторить сохранение ↗';discard.hidden=false;status.textContent='Ответ не подтверждён. Повтори сохранение без дубликата.';}
      discard.onclick=async()=>{if(!confirm('Ответ мог уже сохраниться. Проверить событие?'))return;discard.disabled=true;try{const current=await sharedRpc('kazahstagram_shared_events',{p_world_id:world.id});if(!Array.isArray(current))throw Error('Не удалось проверить событие.');const done=current.find(e=>e.id===eventId&&e.answer);sessionStorage.removeItem(answerKey);if(done&&done.published){sharedFeedMode='all';openSharedWorld(world);setTimeout(()=>runSharedEventReaction(world),0);}else{sessionStorage.removeItem(sharedEventReactionKey(world.id));openSharedEvents(world);}}catch(e){if(status.isConnected)status.textContent=e.message;}finally{discard.disabled=false;}};
      form.onsubmit=async event=>{
        event.preventDefault();if(busy)return;const outstanding=loadSharedDraft(sharedEventReactionKey(world.id));if(outstanding&&outstanding!==eventId){status.textContent='Сначала повтори незавершённую реакцию в ленте.';return;}const old=readSessionObject(answerKey),item=old||{text:field.value.trim()};if(!item.text)return;
        try{sessionStorage.setItem(answerKey,JSON.stringify(item));sessionStorage.setItem(sharedEventReactionKey(world.id),eventId);}catch{status.textContent='Не удалось сохранить копию ответа для безопасного повтора.';return;}
        busy=true;submit.disabled=true;field.readOnly=true;status.textContent='Сохраняем…';
        try{await sharedRpc('kazahstagram_shared_event_complete',{p_world_id:world.id,p_event_id:eventId,p_answer:item.text});sessionStorage.removeItem(answerKey);saveSharedDraft(draftKey,'');if(form.isConnected){sharedFeedMode='all';openSharedWorld(world);setTimeout(()=>runSharedEventReaction(world),0);}}
        catch(e){if(form.isConnected){status.textContent=e.message+' Повтори сохранение тем же ответом.';submit.textContent='Повторить сохранение ↗';discard.hidden=false;}}
        finally{busy=false;submit.disabled=false;}
      };
    });
  }catch(e){if(container.isConnected)container.innerHTML=`<div class="error-panel">${esc(e.message)} <button class="quiet-button" id="events-retry">Повторить ↻</button></div>`;$('#events-retry')?.addEventListener('click',()=>openSharedEvents(world));}
}

async function openSharedPeople(world){
  setSharedView('messages',false);
  sharedDiscussion=null;const screen=$('#worlds-screen');
  screen.innerHTML=`<div class="worlds-heading"><div><div class="eyebrow">✦ &nbsp; ОБЩАЯ ИСТОРИЯ</div><h1>Персонажи<span class="brand-dot">.</span></h1><p>Профили игроков и личные сообщения в этом мире.</p></div><button class="quiet-button" id="people-back">← К ленте</button></div><div id="shared-people-list" class="shared-people-list" aria-live="polite">Загружаем…</div>`;
  $('#people-back').onclick=()=>openSharedWorld(world);const container=$('#shared-people-list');
  try{const players=await sharedRpc('kazahstagram_shared_players',{p_world_id:world.id});if(!container.isConnected)return;if(!Array.isArray(players))throw new Error('Не удалось загрузить персонажей.');
    container.innerHTML=players.map(p=>`<article class="panel shared-person"><div class="avatar">${esc((p.name||'?')[0].toUpperCase())}</div><div class="shared-person-body"><strong>${esc(p.name)}</strong><div class="status">@${esc(p.username)}${p.is_mine?' · Ты':p.following&&p.follows_me?' · Друзья':''}</div><p>${esc(p.description||'Описание пока не добавлено.')}</p><small class="status">Подписчиков: ${Number(p.followers)||0}</small>${p.is_mine?'':`<div class="shared-actions"><button class="quiet-button" data-player-follow="${esc(p.username)}" aria-pressed="${p.following?'true':'false'}">${p.following?'Отписаться':'Подписаться'}</button><button class="primary" data-player-message="${esc(p.username)}">Написать ↗</button></div>`}</div></article>`).join('');
    container.querySelectorAll('[data-player-follow]').forEach(button=>button.onclick=async()=>{button.disabled=true;try{await sharedRpc('kazahstagram_shared_follow',{p_world_id:world.id,p_username:button.dataset.playerFollow,p_following:button.getAttribute('aria-pressed')!=='true'});if(container.isConnected)await openSharedPeople(world);}catch(e){if(button.isConnected){button.disabled=false;alert(e.message+' Проверь результат после обновления.');}}});
    container.querySelectorAll('[data-player-message]').forEach(button=>button.onclick=()=>{const person=players.find(p=>p.username===button.dataset.playerMessage);if(person)openSharedChat(world,person);});
  }catch(e){if(container.isConnected)container.innerHTML=`<div class="error-panel">${esc(e.message)} <button class="quiet-button" id="people-retry">Повторить ↻</button></div>`;$('#people-retry')?.addEventListener('click',()=>openSharedPeople(world));}
}
function sharedMessageKey(worldId,username){return `kazahstagram-shared-message:${session?.user?.id}:${worldId}:${username.toLowerCase()}`;}
function openSharedChat(world,person){
  setSharedView('messages',true);
  const key=sharedMessageKey(world.id,person.username),draftKey=key+':draft';let pending=null;try{pending=JSON.parse(sessionStorage.getItem(key)||'null');}catch{}
  const screen=$('#worlds-screen');screen.innerHTML=`<div class="chat-full"><div class="chat-profile panel"><button class="quiet-button" id="chat-players-back" aria-label="Назад">←</button><button type="button" class="chat-profile-link" id="player-chat-profile"><span class="avatar">${sharedAvatar({...person,is_ai:false})}</span><span><strong>${esc(person.name)}</strong><small>@${esc(person.username)} · личный чат</small></span></button><button class="quiet-button chat-refresh" id="player-chat-refresh" aria-label="Обновить">↻</button></div><div id="player-chat-messages" class="chat-messages" aria-live="polite">Загружаем…</div><p id="player-chat-status" class="form-hint" role="status">${pending?'Предыдущая отправка не подтверждена. Повтори её без дубликата.':''}</p><button class="quiet-button" type="button" id="player-chat-discard" ${pending?'':'hidden'}>Отменить повтор</button><form class="chat-composer panel" id="player-chat-form"><textarea id="player-chat-text" maxlength="2000" required aria-label="Сообщение" placeholder="Напиши сообщение…" ${pending?'readonly':''}>${esc(pending?.text||loadSharedDraft(draftKey))}</textarea><button class="primary" type="submit">${pending?'Повторить отправку':'Отправить'} ↗</button></form></div>`;
  const container=$('#player-chat-messages');$('#chat-players-back').onclick=()=>openSharedMessages(world);$('#player-chat-profile').onclick=()=>openSharedPlayerProfile(world,person,()=>openSharedChat(world,person));$('#player-chat-refresh').onclick=()=>refreshSharedChat(world,person,container);
  $('#player-chat-text').oninput=event=>saveSharedDraft(draftKey,event.target.value);
  $('#player-chat-discard').onclick=()=>{if(confirm('Сообщение могло уже сохраниться. Отменить повтор и проверить переписку?')){sessionStorage.removeItem(key);openSharedChat(world,person);}};
  $('#player-chat-form').onsubmit=async event=>{
    event.preventDefault();if(busy)return;const form=event.currentTarget,field=$('#player-chat-text'),status=$('#player-chat-status');let old=null;try{old=JSON.parse(sessionStorage.getItem(key)||'null');}catch{}const text=old?.text||field.value.trim();if(!text)return;
    const item=old||{id:crypto.randomUUID(),text};try{sessionStorage.setItem(key,JSON.stringify(item));}catch{status.textContent='Не удалось сохранить черновик для безопасного повтора. Отправка отменена.';return;}
    busy=true;const submit=form.querySelector('[type=submit]');submit.disabled=true;field.readOnly=true;status.textContent='Отправляем…';
    try{await sharedRpc('kazahstagram_shared_send_message',{p_world_id:world.id,p_username:person.username,p_client_id:item.id,p_text:item.text});sessionStorage.removeItem(key);saveSharedDraft(draftKey,'');if(form.isConnected){field.value='';field.readOnly=false;submit.textContent='Отправить ↗';$('#player-chat-discard').hidden=true;status.textContent='Сообщение отправлено.';await refreshSharedChat(world,person,container);}}
    catch(e){if(form.isConnected){status.textContent=e.message+' Отправка не подтверждена: повтори её тем же текстом.';submit.textContent='Повторить отправку ↗';$('#player-chat-discard').hidden=false;}}
    finally{busy=false;submit.disabled=false;}
  };
  refreshSharedChat(world,person,container);watchSharedScreen(container,()=>refreshSharedChat(world,person,container,true));
}
let sharedChatRequest=0;
async function refreshSharedChat(world,person,container,silent=false){
  const request=++sharedChatRequest;
  try{const messages=await sharedRpc('kazahstagram_shared_conversation',{p_world_id:world.id,p_username:person.username});if(!container.isConnected||request!==sharedChatRequest)return;if(!Array.isArray(messages))throw new Error('Не удалось загрузить переписку.');
    const signature=JSON.stringify(messages);if(silent&&(container.dataset.signature===signature||container.contains(document.activeElement)))return;container.dataset.signature=signature;
    const wasAtBottom=container.scrollHeight-container.scrollTop-container.clientHeight<80;container.innerHTML=messages.map(m=>`<div class="chat-bubble ${m.is_mine?'mine':''}">${m.forward?`<div class="forward-preview"><small>${m.forward.kind==='comment'?'Комментарий':'Пост'} · @${esc(m.forward.username)}</small><p>${sharedMentionText(m.forward.text)}</p><button class="quiet-button" data-forward-source="${esc(m.forward.post_id)}">Открыть ↗</button></div>`:''}${sharedMentionText(m.text)}</div>`).join('')||'<p class="status">Сообщений пока нет. Напиши первым ✨</p>';
    if(wasAtBottom)container.scrollTop=container.scrollHeight;
    container.querySelectorAll('[data-forward-source]').forEach(button=>button.onclick=async()=>{try{const post=await sharedRpc('kazahstagram_shared_post_get',{p_world_id:world.id,p_post_id:button.dataset.forwardSource});if(button.isConnected)openSharedDiscussion(world,post);}catch(e){if(button.isConnected)alert(e.message);}});
  }catch(e){if(silent)return;if(container.isConnected&&request===sharedChatRequest)container.innerHTML=`<div class="error-panel">${esc(e.message)} <button class="quiet-button" id="player-chat-retry">Повторить ↻</button></div>`;$('#player-chat-retry')?.addEventListener('click',()=>refreshSharedChat(world,person,container));}
}
async function assignExistingAvatars() {
  if(generating || !activeWorld)return;
  const worldId=activeWorld.id;
  const eligible=a=>a && a.username && !a.avatar && !a.avatar_id && !a.avatar_selection_checked && !a.isPlaceholder && authorKey(a.username)!==authorKey(state.username) && !(state.characters||[]).some(c=>authorKey(c.username)===authorKey(a.username));
  const keys=Object.keys(state.accounts||{}).filter(k=>eligible(state.accounts[k]));
  if(!keys.length){notice='Нет обычных аккаунтов без аватара.';renderGame();return;}
  generating=true;let count=0;notice='Подбираем аватары…';renderGame();
  try {
    if(!await flushWorld())throw new Error('Не удалось сохранить мир перед подбором.');
    for(let i=0;i<keys.length;i+=20){
      const accounts=keys.slice(i,i+20).map(k=>state.accounts[k]).filter(eligible).map(a=>({name:a.name,username:a.username,bio:a.bio||'',is_news:!!a.is_news}));
      if(!accounts.length)continue;
      const data=await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({...storyContext(),mode:'avatar_selection',accounts})});
      if(!Array.isArray(data.avatars))throw new Error('Функция не поддерживает подбор аватаров. Обнови generate-feed.');
      if(activeWorld?.id!==worldId)return;
      const requested=new Set(accounts.map(a=>authorKey(a.username)));
      for(const choice of data.avatars){const key=authorKey(choice?.username),a=state.accounts?.[key];if(requested.has(key) && eligible(a) && (choice.avatar_id===null || (typeof choice.avatar_id==='string' && /^(?:0[1-9]|[1-5][0-9]|6[0-7])$/.test(choice.avatar_id)))){a.avatar_selection_checked=true;if(choice.avatar_id){a.avatar_id=choice.avatar_id;count++;}}}
      if(!await queueSave())throw new Error('Подбор выполнен, но сохранить мир не удалось.');
    }
    notice=`Подобраны аватары для ${count} аккаунтов. Остальные могут остаться без картинки.`;
  } catch(error){if(activeWorld?.id===worldId)notice=`${error.message} Уже подобрано: ${count}. Можно повторить позже.`;}
  finally{generating=false;if(activeWorld?.id===worldId)renderGame();}
}
async function createWorld(data) {
  const result = await api('/rest/v1/kazahstagram_worlds?select=id,title,data,updated_at', {method:'POST', headers:{Prefer:'return=representation'}, body:JSON.stringify({title:data.world,data})});
  if (!Array.isArray(result) || !result[0]) throw new Error('Не удалось создать мир.');
  activeWorld = result[0]; state = result[0].data; prepareWorld(); startHeroTimer(); feedMode='all'; profileTab='posts'; searchQuery=''; view = 'feed'; notice = ''; saveFailed = false; syncNotice = 'Мир сохранён'; renderGame(); scheduleImageSync('single',result[0].id,0);
}
async function logout() { postImageCaches.clear(); for(const t of imageSyncTimers.values())clearTimeout(t);imageSyncTimers.clear(); sharedCurrent = null; if (activeWorld && !await flushWorld(true)) return; presenceGeneration++;clearTimeout(presenceTimer);presenceTimer=null;customAvatarCache.clear();clearTimeout(deliveryTimer); clearTimeout(heroTimer); rememberSession(null); activeWorld = null; state = {}; forwardDraft = null; renderLanding(); }
function authorKey(username) { return String(username || '').replace(/^@+/, '').toLowerCase(); }
function estimatedFollowers(username) { let h=0; for (const c of authorKey(username)) h=(Math.imul(h,31)+c.charCodeAt(0))>>>0; return 20 + h % 981; }
function catalogAvatar(id, name) { return typeof id==='string' && /^(?:0[1-9]|[1-5][0-9]|6[0-7])$/.test(id) ? `<img src="./assets/avatars/${id}.jpg" alt="" loading="lazy">` : esc((name || '?')[0].toUpperCase()); }
function accountAvatar(username, name) { const a=state.accounts?.[authorKey(username)];const img=a?.avatar;if(typeof img==='string' && /^data:image\/(png|jpeg|webp);base64,/.test(img))return `<img src="${esc(img)}" alt="">`;if(authorKey(username)===authorKey(state.username)||(state.characters||[]).some(c=>authorKey(c.username)===authorKey(username)))return esc((name||'?')[0].toUpperCase());return catalogAvatar(a?.avatar_id,name); }
function registerAccounts(posts) {
  state.accounts ||= {};
  for (const p of posts) {
    const key = authorKey(p.username); if (!key || p.isUser || p.isEvent) continue;
    if (!Object.prototype.hasOwnProperty.call(state.accounts,key)) Object.defineProperty(state.accounts,key,{value:{name:p.name,username:p.username,bio:typeof p.bio === 'string' ? p.bio.slice(0,200) : '',followers:Math.max(1,Number(p.followers)||estimatedFollowers(p.username)),is_news:p.is_news === true,avatar_id:typeof p.avatar_id==='string'&&/^(?:0[1-9]|[1-5][0-9]|6[0-7])$/.test(p.avatar_id)?p.avatar_id:null},writable:true,enumerable:true,configurable:true});
    else if (state.accounts[key].isPlaceholder) { Object.assign(state.accounts[key],{name:p.name,username:p.username,bio:typeof p.bio === 'string' ? p.bio.slice(0,200) : '',followers:Math.max(1,Number(p.followers)||estimatedFollowers(p.username)),followersSet:false,isPlaceholder:false,avatar_id:typeof p.avatar_id==='string'&&/^(?:0[1-9]|[1-5][0-9]|6[0-7])$/.test(p.avatar_id)?p.avatar_id:null}); }
    if (p.is_news === true) state.accounts[key].is_news = true;
    if (!state.accounts[key].followers && !state.accounts[key].followersSet) state.accounts[key].followers = Math.max(1,Number(p.followers)||estimatedFollowers(p.username));
    const followers = state.accounts[key].followers;
    if (!Number.isFinite(p.likes)) p.likes = Math.min(10000000,Math.round(followers * .025));
  }
}
function accountFor(name, username, bio = '') {
  const key = authorKey(username); if (!key) return null;
  state.accounts ||= {}; if (!Object.prototype.hasOwnProperty.call(state.accounts,key)) Object.defineProperty(state.accounts,key,{value:{name,username,bio,followers:estimatedFollowers(username)},writable:true,enumerable:true,configurable:true});
  return state.accounts[key];
}
function rememberAccount(username, text) {
  const account = state.accounts?.[authorKey(username)]; if (!account || !text) return;
  account.memory ||= []; account.memory.push(String(text).slice(0,200)); account.memory = account.memory.slice(-6);
}
function addNotification(type, text, target = null) {
  state.notifications ||= []; state.notifications.unshift({id:crypto.randomUUID(),type,text:String(text).slice(0,220),target,read:false,at:Date.now()}); state.notifications = state.notifications.slice(0,100);
}
function newsBadge(username) { return state.accounts?.[authorKey(username)]?.is_news ? '<span class="news-badge" title="Новостной канал" aria-label="Новостной канал">✓</span>' : ''; }
function friends(username) { const a = state.accounts?.[authorKey(username)]; return !!(a?.playerFollows && a?.botFollows); }
function friendLabel(username) { return friends(username) ? ' · Друзья' : ''; }
function rememberPosts(items) { for (const p of items || []) if (!p.isUser && p.username) rememberAccount(p.username, `Пост: ${p.text}`); }
function mentionNotifications(items, target) {
  const handle = authorKey(state.username); if (!handle) return;
  const pattern=/(^|[^\p{L}\p{N}_])@([\p{L}\p{N}_](?:[\p{L}\p{N}_.]{0,38}[\p{L}\p{N}_])?)/gu;
  for (const item of (items || []).slice(0,15)) if (!item.isUser && [...String(item.text || '').matchAll(pattern)].some(m=>authorKey(m[2]) === handle)) addNotification('mention',`${item.name} упомянул(а) тебя: ${String(item.text).slice(0,120)}`,target);
}
// Escape plain text first and create interactive links only for @handles.
function mentionText(value) {
  const text=String(value ?? ''), pattern=/(^|[^\p{L}\p{N}_])@([\p{L}\p{N}_](?:[\p{L}\p{N}_.]{0,38}[\p{L}\p{N}_])?)/gu;
  let out='', pos=0;
  for (const match of text.matchAll(pattern)) {
    const start=match.index + match[1].length; out+=esc(text.slice(pos,start));
    out+=`<button type="button" class="mention" data-mention="${esc(match[2])}">@${esc(match[2])}</button>`; pos=start+1+match[2].length;
  }
  return out+esc(text.slice(pos));
}
function mentionSuggestions(input) {
  const container=$('#mention-suggestions'); if (!input || !container) return;
  const before=input.value.slice(0,input.selectionStart), match=before.match(/(?:^|[^\p{L}\p{N}_])@([\p{L}\p{N}_.]{0,40})$/u);
  if (!match) { container.hidden=true; container.innerHTML=''; return; }
  const query=authorKey(match[1]), items=Object.values(state.accounts || {}).filter(a=>a.username && (`${a.username} ${a.name || ''}`).toLowerCase().includes(query)).slice(0,8);
  container.innerHTML=items.map(a=>`<button type="button" data-mention-choice="${esc(a.username)}"><strong>${esc(a.name)}</strong> <span>@${esc(a.username)}</span></button>`).join(''); container.hidden=!items.length;
}
function bookmarkIcon(saved) { return `<svg viewBox="0 0 24 24" aria-hidden="true" fill="${saved ? 'currentColor' : 'none'}" stroke="currentColor" stroke-width="1.8"><path d="M6 3h12v18l-6-4-6 4z"/></svg>`; }
function post(p, detailed = false) {
  const own = !!p.isUser;
  const button = detailed || p.isEvent ? '' : `<button type="button" class="post-comments-button comment-icon" data-open-post="${esc(p.id)}" aria-label="Открыть комментарии" title="Открыть комментарии"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 4h16v12H9l-5 4z"/></svg> <span>${Array.isArray(p.comments) && p.comments.length ? p.comments.length : `≈ ${Math.max(1,Math.min(30,Number(p.comment_count) || 5))}`}</span></button>`;
  const author = own || p.isEvent ? `<strong>${esc(p.name)}</strong>` : `<button class="author-link" data-account="${esc(p.username)}">${esc(p.name)}</button>`;
  const likes = Math.max(0, Number(p.likes)||0) + (p.liked ? 1 : 0);
  return `<article class="post ${p.isEvent ? 'event-post' : ''}">${p.isEvent ? '<div class="event-post-label">✦ СОБЫТИЕ</div>' : ''}<div class="post-head"><div class="avatar ${own ? 'own' : ''}">${own ? avatar() : accountAvatar(p.username,p.name)}</div><div>${author}${newsBadge(p.username)}<small>${mentionText('@'+p.username)}${esc(friendLabel(p.username))}${own ? ' · твой пост' : ''}</small></div>${reportMenu('single',p.id)}</div>${p.replyTo ? `<div class="reply-reference">Ответ на ${mentionText('@'+p.replyTo.username)}: ${mentionText(p.replyTo.text)}</div>` : ''}<p class="post-text">${mentionText(p.text)}</p>${p.generated && !p.isUser?postImageSlot('single',activeWorld?.id,p.id):''}<div class="post-actions">${p.isEvent ? '' : `<button class="post-comments-button" data-like="${esc(p.id)}" aria-pressed="${!!p.liked}">${p.liked ? '♥' : '♡'} ${likes}</button>${button}<button class="post-comments-button" data-reply-post="${esc(p.id)}">↗ Ответить постом</button><button class="post-comments-button forward-icon" data-forward-post="${esc(p.id)}" aria-label="Переслать пост" title="Переслать">➤</button>`}<button class="bookmark-button" data-save-post="${esc(p.id)}" aria-pressed="${!!p.saved}" aria-label="${p.saved ? 'Убрать пост из сохранённого' : 'Сохранить пост'}" title="${p.saved ? 'Убрать из сохранённого' : 'Сохранить'}">${bookmarkIcon(p.saved)}</button><div class="post-tag">${own ? 'ТВОЯ ИСТОРИЯ' : 'AI'}</div></div></article>`;
}
// Freeze legacy unlocks so previously available characters stay available, without
// treating old tutorial objectives as new story goals.
function legacyStarterCount() {
  const postCount = (state.feed || []).filter(p=>p.isUser).length;
  const hasReply = Object.values(state.chats || {}).some(messages=>Array.isArray(messages) && messages.some(m=>m.role === 'character'));
  return [!!state.name,postCount >= 1,!!state.eventAnswer,hasReply,postCount >= 3].filter(Boolean).length;
}
function prepareComments(items) {
  for (const c of items || []) { const followers = Math.max(Number((state.accounts || {})[authorKey(c.username)]?.followers) || 0, Number(c.followers) || 0); if (!c.isUser && (!Number.isFinite(c.likes) || (c.likes === 0 && followers >= 100))) c.likes = Math.min(10000000,Math.round(followers * .012)); }
}
function prepareWorld() {
  // Remove only confirmed AI-generated impersonations; never touch player posts.
  if (Array.isArray(state.feed) && authorKey(state.username)) state.feed=state.feed.filter(p=>p.isUser || p.generated!==true || authorKey(p.username)!==authorKey(state.username));
  if (!Array.isArray(state.currentGoalIds)) {
    const all = state.storyGoals || [], done = all.filter(g=>g.completed), active = all.filter(g=>!g.completed);
    const completedInBatch = done.length % 5;
    const kept = active.length ? [...(completedInBatch ? done.slice(-completedInBatch) : []), ...active.slice(-(5 - completedInBatch))] : all.slice(-5);
    state.currentGoalIds = kept.map(g=>g.id);
  }
  if (!Number.isInteger(state.legacyUnlockedCount)) state.legacyUnlockedCount = Math.min((state.characters || []).filter(c=>!c.createdByPlayer).length,legacyStarterCount());
  if (state.pendingChat && !chatContacts().some(c=>c.id === state.pendingChat.characterId)) { state.archivedPendingChat = state.pendingChat; delete state.pendingChat; }
  registerAccounts(state.feed || []);
  for (const c of knownCharacters()) accountFor(c.name,c.username,c.description || '');
  for (const p of state.feed || []) { registerAccounts(p.comments || []); prepareComments(p.comments); }
  for (const a of Object.values(state.accounts || {})) if (!a.followers && !a.followersSet) a.followers = estimatedFollowers(a.username);
  for (const a of Object.values(state.accounts || {})) if (!Array.isArray(a.memory)) a.memory = (state.feed || []).filter(p=>!p.isUser && authorKey(p.username) === authorKey(a.username)).slice(0,4).reverse().map(p=>`Пост: ${String(p.text).slice(0,190)}`);
  for (const p of state.feed || []) { if (!p.id) p.id = crypto.randomUUID(); if (!p.isEvent && !Number.isFinite(p.comment_count)) p.comment_count = (p.comments || []).length || 5; }
}
function isUnlocked(c, index) { return !!c.createdByPlayer || (state.characters || []).slice(0,index + 1).filter(x=>!x.createdByPlayer).length <= (state.legacyUnlockedCount || 0); }
function knownCharacters() { return (state.characters || []).filter(isUnlocked); }
function chatContacts() { return state.characters || []; }
function promotionCredits() { return Math.max(0, Math.floor(completedGoals() / 5) - (state.characters || []).filter(c=>c.createdByPlayer && !c.starter).length); }
function currentGoals() { const ids = new Set(state.currentGoalIds || []); return (state.storyGoals || []).filter(g=>ids.has(g.id)); }
function completedGoals() { return (state.storyGoals || []).filter(g=>g.completed === true).length; }
function availableCharacters() { return Math.max(0,((state.characters || []).length === 0 ? 1 : 0) + Math.floor(completedGoals() / 5) - (state.characters || []).filter(c=>c.createdByPlayer && !c.starter).length); }
function soloGoalActivity(){const entries=[];for(const p of state.feed||[]){if(p.isUser)entries.push('Мой пост: '+String(p.text||'').slice(0,350));for(const c of (Array.isArray(p.comments)?p.comments:[]))if(c.isUser)entries.push('Мой комментарий к посту @'+String(p.username||'')+' ('+String(p.text||'').slice(0,100)+'): '+String(c.text||'').slice(0,300));}for(const c of knownCharacters())for(const m of ((state.chats||{})[c.id]||[]).slice(-4))if(m.role==='player')entries.push('Сообщение @'+c.username+': '+String(m.text||'').slice(0,300));return entries.slice(0,30);}
function storyContext(focusText='') { const mentions=new Set(Array.from(String(focusText).matchAll(/(^|[^\p{L}\p{N}_])@([\p{L}\p{N}_](?:[\p{L}\p{N}_.]{0,38}[\p{L}\p{N}_])?)/gu),m=>authorKey(m[2]))); return {goal_activity:soloGoalActivity(),story_memory:eventMemory(soloHistory()),name:state.name, username:state.username, world:state.world, scenario:state.scenario, bio:state.bio || '', player_followers:Math.max(0,Number(state.followers)||0), recent:(state.feed || []).slice(0,16).map(p=>({name:p.name,username:p.username,text:p.text})), characters:knownCharacters().map(c=>({name:c.name,username:c.username,description:c.description,personality:c.personality,relationship:c.relationship})), accounts:Object.values(state.accounts || {}).sort((a,b)=>(10*Number(mentions.has(authorKey(b.username)))+Number(!!b.playerFollows || !!b.botFollows)+Number(!!b.is_news))-(10*Number(mentions.has(authorKey(a.username)))+Number(!!a.playerFollows || !!a.botFollows)+Number(!!a.is_news))).slice(0,20).map(a=>({name:a.name,username:a.username,bio:a.bio || '',is_news:!!a.is_news,follows_player:!!a.botFollows,followed_by_player:!!a.playerFollows,memory:(a.memory || []).slice(-4)})), goals:[...currentGoals().filter(g=>!g.completed),...(state.storyGoals || []).filter(g=>g.completed).slice(-5)].map(g=>({id:g.id,title:g.title,description:g.description,completed:!!g.completed}))}; }
function header(title, subtitle) { return `<div class="main-header"><div><div class="eyebrow">ТВОЙ МИР, ТВОИ ПРАВИЛА</div><h1>${title}</h1><p>${subtitle}</p></div><span class="date">✳ &nbsp; ИСТОРИЯ НАЧИНАЕТСЯ ЗДЕСЬ</span></div>`; }
function savedItems() {
  const list = [];
  for (const p of state.feed || []) {
    if (p.saved) list.push(post(p));
    for (const [i,c] of (p.comments || []).entries()) if (c.saved) list.push(`<div class="panel saved-comment"><div><small>КОММЕНТАРИЙ · ${mentionText('@'+c.username)}</small><p>${mentionText(c.text)}</p><button class="quiet-button" data-saved-comment="${i}" data-post-id="${esc(p.id)}">Открыть обсуждение ↗</button></div><button class="bookmark-button" data-unsave-comment="${i}" data-post-id="${esc(p.id)}" aria-label="Убрать комментарий из сохранённого">${bookmarkIcon(true)}</button></div>`);
  }
  return list.join('') || '<div class="panel">Сохранённые посты и комментарии появятся здесь.</div>';
}
function searchResults(query) {
  const q=authorKey(query.trim()); if (!q) return '<p class="notice">Введи имя или @username.</p>';
  const items=Object.values(state.accounts || {}).filter(a=>`${a.name || ''} ${a.username || ''}`.toLowerCase().includes(q)).slice(0,30);
  return items.map(a=>`<button class="character-row search-result" data-account="${esc(a.username)}"><div class="avatar">${accountAvatar(a.username,a.name)}</div><div><strong>${esc(a.name)}${newsBadge(a.username)}</strong><p>@${esc(a.username)}${esc(friendLabel(a.username))}</p></div><span>↗</span></button>`).join('') || '<p class="notice">Аккаунты не найдены.</p>';
}
function renderGame() {
  if (!activeWorld) return;
  const renderKey = `${activeWorld.id}:${view}:${view === 'post' ? selectedPostId : view === 'messages' ? selectedCharacter : view === 'account' ? selectedAccount : ''}`; const sameView = lastRenderedView === renderKey; const scrollY = window.scrollY, scrollX = window.scrollX; const oldChat=$('.chat-messages'), chatScroll=oldChat?.scrollTop, chatAtBottom=oldChat && oldChat.scrollHeight-oldChat.scrollTop-oldChat.clientHeight < 35; const focused = sameView && document.activeElement?.matches('#post-input,#comment-input,#chat-input,#event-answer') ? {id:document.activeElement.id,start:document.activeElement.selectionStart,end:document.activeElement.selectionEnd} : null; const drafts = {}; if (sameView) for (const id of ['post-input','comment-input','chat-input','event-answer']) { const el=$('#'+id); if (el) drafts[id]=el.value; } lastRenderedView=renderKey;
  showScreen('game'); $('#world-title').textContent = state.world || 'Новый мир'; $('#world-desc').textContent = state.scenario || '';
  const unreadCount = (state.notifications || []).filter(n=>!n.read).length; $('#notification-count').textContent = unreadCount ? String(unreadCount) : '';
  document.querySelectorAll('.nav').forEach(el => el.classList.toggle('active', el.dataset.view === (['post','account','search'].includes(view) ? 'feed' : view)));
  const openedChat = view === 'messages' && !!chatContacts()[selectedCharacter] && knownCharacters().includes(chatContacts()[selectedCharacter]); $('#game-layout').classList.toggle('chat-layout',openedChat); $('#game-layout').classList.toggle('stage-layout',view === 'goals' || view === 'event');
  let html = '';
  if (view === 'feed') {
    html = `${Date.now() < heroUntil ? `<section class="hero"><div class="hero-badge">✦ &nbsp; ТВОЙ МИР</div><div class="eyebrow">✦ &nbsp; ИСТОРИЯ ПРОДОЛЖАЕТСЯ</div><h2>Привет, ${esc(state.name)}!</h2><p>Твоя история уже началась. Поделись мыслями с миром.</p><button class="primary" id="open-setup">Изменить историю <span>↗</span></button></section>` : ''}<div class="section-heading feed-title"><div><span class="eyebrow">${esc(state.world || 'Твой мир')}</span><h1>Лента</h1></div><button id="open-search" class="search-trigger" aria-label="Поиск аккаунтов" title="Поиск аккаунтов"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="10" cy="10" r="6"/><path d="m15 15 6 6"/></svg></button></div><div class="feed-tabs"><button data-feed-mode="all" class="${feedMode === 'all' ? 'active' : ''}">Для тебя</button><button data-feed-mode="following" class="${feedMode === 'following' ? 'active' : ''}">Подписки</button></div><section class="composer"><div class="compose-row"><div class="avatar">${avatar()}</div><textarea id="post-input" maxlength="2000" aria-label="Текст поста" placeholder="Что у тебя нового?"></textarea></div><div id="mention-suggestions" class="mention-suggestions" hidden></div><div class="composer-bottom"><span>${replyToPost ? `Ответ на @${esc(replyToPost.username)} <button class="quiet-button" id="cancel-reply">×</button>` : '✎ &nbsp; Поделись своей историей'}</span><button class="primary" id="publish" ${generating ? 'disabled' : ''}>${generating ? 'Мир отвечает...' : 'Опубликовать ↗'}</button></div></section>${notice ? `<p class="notice" role="status">${esc(notice)}</p>` : ''}${state.pendingReaction && !generating ? '<div class="retry-card"><strong>Мир ещё не ответил на пост</strong><p>Пост сохранён. Можно повторить запрос, не публикуя его снова.</p><button class="primary" id="retry-reaction">Повторить запрос ↗</button><button class="retry-dismiss" id="dismiss-reaction">Оставить без ответа</button></div>' : ''}${(state.feed || []).filter(p=>feedMode === 'all' || (!p.isUser && state.accounts?.[authorKey(p.username)]?.playerFollows)).map(p=>post(p)).join('')}${feedMode === 'following' && !(state.feed || []).some(p=>!p.isUser && state.accounts?.[authorKey(p.username)]?.playerFollows) ? '<div class="panel">Здесь будут посты аккаунтов, на которые ты подписан.</div>' : ''}${feedMode === 'all' && !(state.feed || []).length ? `<div class="empty-feed"><span>✳</span><strong>Здесь пока тихо</strong><p>Попроси нейросеть создать первые посты или напиши свой пост. Запросы ограничены: до пяти в минуту.</p><button class="primary" id="start-story" ${generating ? 'disabled' : ''}>Оживить мир ✨</button></div>` : ''}`;
  } else if (view === 'history') {
    html=header('История мира','Важные решения, сохранённые в истории.')+`<button class="quiet-button post-back" id="solo-history-back">← К профилю</button>${soloHistory().map(e=>`<article class="panel history-entry"><span class="eyebrow">СОБЫТИЕ</span><h3>${esc(e.title)}</h3><p>${mentionText(e.description)}</p><p><strong>Решение:</strong> ${mentionText(e.answer)}</p></article>`).join('')||'<div class="panel">Завершённые события появятся здесь.</div>'}`;
  } else if (view === 'search') {
    html=header('Поиск','Найди аккаунты своего мира.') + `<button class="quiet-button post-back" id="search-back">← Назад в ленту</button><div class="panel search-panel"><label for="account-search">Имя или @username</label><input id="account-search" type="search" maxlength="60" placeholder="Поиск аккаунтов" value="${esc(searchQuery)}"><div id="search-results"></div></div>`;
  } else if (view === 'post') {
    const p = (state.feed || []).find(item=>item.id === selectedPostId);
    if (!p) html = '<div class="panel">Пост не найден. <button class="quiet-button" id="post-back">← В ленту</button></div>';
    else {
      const list = Array.isArray(p.comments) ? p.comments : [];
      html = header('Публикация','История и обсуждение.') + `<button class="quiet-button post-back" id="post-back">← Назад</button>${post(p,true)}<section class="panel comments-page"><h3>Комментарии <span>${p.commentsLoaded || list.length ? list.length : Math.max(0,Math.min(30,Number(p.comment_count) || 0))}</span></h3>${list.length ? list.map((c,i)=>`<div class="comment-card" data-comment-index="${i}"><div class="comment-avatar">${c.isUser ? avatar() : accountAvatar(c.username,c.name)}</div><div class="comment-content"><div class="comment-header"><strong>${c.isUser ? esc(c.name) : `<button class="author-link" data-account="${esc(c.username)}">${esc(c.name)}</button>`}</strong>${newsBadge(c.username)}<span>${mentionText('@'+c.username)}${esc(friendLabel(c.username))}</span>${reportMenu('single',p.id,i)}</div><p>${mentionText(c.text)}</p><div class="comment-tools"><button data-reply-comment="${i}">Ответить</button><button data-like-comment="${i}" aria-pressed="${!!c.liked}">${c.liked ? '♥' : '♡'} ${Math.max(0,Number(c.likes)||0) + (c.liked ? 1 : 0)}</button><button class="bookmark-button" data-save-comment="${i}" aria-pressed="${!!c.saved}" aria-label="${c.saved ? 'Убрать комментарий из сохранённого' : 'Сохранить комментарий'}" title="Сохранить">${bookmarkIcon(c.saved)}</button><button class="forward-icon" data-forward-comment="${i}" aria-label="Переслать комментарий" title="Переслать">➤</button></div></div></div>`).join('') : `<p>${generating ? 'Создаём обсуждение…' : p.commentsLoaded ? 'Комментариев пока нет.' : 'Комментариев пока нет. Можно попросить нейросеть их написать.'}</p>`}${!p.commentsLoaded && !list.length && !generating ? '<button class="primary" id="load-comments">Создать комментарии ↗</button>' : ''}${p.pendingComment ? `<div class="retry-card"><p>Ответы пока не получены.</p><button class="primary" id="retry-comment">Повторить ↗</button></div>` : ''}<div class="comment-compose"><textarea id="comment-input" maxlength="1000" placeholder="Напиши комментарий..."></textarea><button class="primary" id="send-comment" ${generating ? 'disabled' : ''}>Отправить ↗</button></div></section>`;
    }
  } else if (view === 'account') {
    const account = (state.accounts || {})[selectedAccount]; const entries = (state.feed || []).filter(p=>!p.isUser && authorKey(p.username) === selectedAccount);
    html = header('Профиль','Аккаунт твоего мира.') + `<button class="quiet-button post-back" id="account-back">← Назад</button><div class="panel profile-card"><div class="pc-cover"><i class="blob b1"></i><i class="blob b2"></i><i class="blob b3"></i></div><div class="avatar profile-avatar">${accountAvatar(account?.username,account?.name)}</div><h3>${esc(account?.name || 'Аккаунт')}${newsBadge(selectedAccount)}</h3><div class="status">${mentionText('@'+(account?.username || selectedAccount))}${esc(friendLabel(selectedAccount))}</div><button class="primary" id="follow-account">${account?.playerFollows ? 'Вы подписаны ✓' : 'Подписаться ＋'}</button> ${knownCharacters().some(c=>authorKey(c.username)===selectedAccount) ? '<button class="quiet-button" id="message-account">Написать ✉</button>' : `<button class="quiet-button" id="promote-account" ${generating || !promotionCredits() || (state.characters || []).length >= 20 || (state.characters || []).some(c=>authorKey(c.username)===selectedAccount) ? 'disabled' : ''}>Добавить в свои персонажи ✦</button><p class="notice">${(state.characters || []).some(c=>authorKey(c.username)===selectedAccount) ? 'Этот персонаж пока закрыт.' : (state.characters || []).length >= 20 ? 'Достигнут предел — 20 персонажей.' : promotionCredits() ? 'Описание создаст нейросеть — его можно будет изменить.' : 'За каждые 5 выполненных целей можно добавить персонажа.'}</p>`}<p>${mentionText(account?.bio || 'Описание этого аккаунта пока не было создано.')}</p><button class="quiet-button" id="solo-account-avatar">Изменить аватар</button><div id="solo-avatar-area"></div><div class="follower-count"><strong>${Number(account?.followers)||0}</strong> подписчиков</div></div><div class="section-heading account-posts"><h2>Публикации</h2></div>${entries.map(p=>post(p)).join('')}`;
  } else if (view === 'goals') {
    const tasks = currentGoals(), done = completedGoals(), credits = availableCharacters(), count = (state.characters || []).length;
    const canGenerate = tasks.length === 0 || tasks.every(g=>g.completed);
    html = `<section class="goals-hero"><i class="blob b1"></i><i class="blob b2"></i><i class="blob b3"></i><div class="gh-count" aria-hidden="true"><span>${done % 5}</span><em>/</em><span>5</span></div><div class="gh-target">${targetArt(done)}</div><div class="gh-foot"><span class="gh-label">${credits ? '✦ Новый герой уже ждёт' : 'до нового главного героя'}</span><span class="gh-scroll"><i></i>листай вниз</span></div></section><section class="story-progress"><div class="sp-top"><div><div class="eyebrow">СЮЖЕТНЫЙ ПРОГРЕСС</div><h2>${done} <em>выполнено</em></h2></div><div class="progress-number">${done % 5}<small> / 5</small></div></div><p>За каждые 5 целей можно создать главного персонажа или выбрать его в ленте через профиль.</p><div class="sp-steps">${[0,1,2,3,4].map(i=>`<i class="${i < done % 5 ? 'on' : ''}"></i>`).join('')}</div></section>${credits ? `<div class="reward-card"><strong>✦ ${(state.characters || []).length === 0 ? 'Создай первого персонажа' : 'Доступен новый персонаж'}</strong><p>Наград доступно: ${credits}. ${count >= 20 ? 'Достигнут предел — 20 персонажей.' : 'Опиши его характер и добавь в историю.'}</p><button class="primary" id="create-character" ${count >= 20 ? 'disabled' : ''}>Создать персонажа ↗</button></div>` : ''}${tasks.length ? `<div class="section-heading goals-heading"><h2>Текущие цели</h2><small>${tasks.filter(g=>!g.completed).length} в процессе</small></div><div class="goal-list">${tasks.map(g=>`<div class="goal-item story-goal"><div class="goal-check ${g.completed ? 'done' : ''}">${g.completed ? '✓' : '✧'}</div><div><strong>${esc(g.title)}</strong><p>${mentionText(g.description)}</p>${g.reason ? `<p class="goal-reason">${esc(g.reason)}</p>` : ''}${!g.completed ? `<button class="quiet-button goal-check-button" data-check-goal="${esc(g.id)}" ${generating ? 'disabled' : ''}>Проверить выполнение ↗</button>` : ''}</div><span>${g.completed ? 'ВЫПОЛНЕНО' : 'В ПРОЦЕССЕ'}</span></div>`).join('')}</div>` : '<div class="panel"><h3>Твоя история ждёт целей ✦</h3><p>Нейросеть придумает задания по сценарию и событиям твоего мира.</p></div>'}${canGenerate ? `<button class="primary goal-generate" id="generate-goals" ${generating ? 'disabled' : ''}>${tasks.length ? 'Новые сюжетные цели' : 'Придумать сюжетные цели'} ↗</button>` : `<button class="quiet-button goal-generate" id="replace-goals" ${generating ? 'disabled' : ''}>Заменить невыполненные цели ↻</button>`}<p class="notice">Цели проверяются нейросетью по действиям и недавним событиям. При необходимости опиши, что ты сделал. Нейросеть может ошибаться.</p>`;
  } else if (view === 'event') {
    const event = state.currentEvent;
    html = `<section class="event-stage"><div class="star-wrap"><i class="star-halo"></i><svg class="star ghost g1" viewBox="0 0 100 100" aria-hidden="true"><path d="${STAR_PATH}" fill="currentColor"/></svg><svg class="star ghost g2" viewBox="0 0 100 100" aria-hidden="true"><path d="${STAR_PATH}" fill="currentColor"/></svg>${starArt()}<svg class="star spark s1" viewBox="0 0 100 100" aria-hidden="true"><path d="${STAR_PATH}" fill="currentColor"/></svg><svg class="star spark s2" viewBox="0 0 100 100" aria-hidden="true"><path d="${STAR_PATH}" fill="currentColor"/></svg><svg class="star spark s3" viewBox="0 0 100 100" aria-hidden="true"><path d="${STAR_PATH}" fill="currentColor"/></svg><svg class="star spark s4" viewBox="0 0 100 100" aria-hidden="true"><path d="${STAR_PATH}" fill="currentColor"/></svg></div><div class="es-copy"><div class="eyebrow">история ждёт твоего решения</div><h1>События</h1></div><span class="gh-scroll"><i></i>листай вниз</span></section>` + (event ? `<section class="event-hero"><div class="eyebrow">✦ &nbsp; СОБЫТИЕ</div><h2>${mentionText(event.title)}</h2><p>${mentionText(event.description)}</p><span>ТВОЙ ХОД &nbsp; ↗</span></section><div class="panel event-panel"><h3>Твоё решение</h3><p>Опиши, как поступит твой персонаж. Мир обсудит твой выбор в ленте.</p><textarea id="event-answer" maxlength="2000" placeholder="Я решаю...">${esc(state.eventDraft || '')}</textarea><button class="primary" id="save-event" ${generating ? 'disabled' : ''}>${state.pendingReaction?.fromEvent ? 'Повторить ответ ↻' : 'Ответить на событие ↗'}</button></div>` : `<div class="panel"><h3>Что произойдёт дальше? ✧</h3><p>Нейросеть предложит событие с учётом сценария и последних постов.</p><button class="primary" id="new-event" ${generating ? 'disabled' : ''}>Придумать событие ↗</button></div>`);
  } else if (view === 'forward') {
    const options = knownCharacters();
    html = header('Переслать','Выбери получателя.') + `<button class="quiet-button" id="cancel-forward">← Отмена</button><div class="forward-preview">${esc(forwardDraft?.kind === 'comment' ? 'Комментарий' : 'Пост')} · ${mentionText('@'+forwardDraft?.username)}<p>${mentionText(forwardDraft?.text)}</p></div><div class="character-list">${options.map(a=>`<button class="character-row" data-forward-to="${esc(a.username)}"><div class="avatar">${esc((a.name || '?')[0])}</div><div><strong>${esc(a.name)} ${newsBadge(a.username)}</strong><p>@${esc(a.username)}</p></div><span>↗</span></button>`).join('') || '<p>Пока нет доступных главных персонажей.</p>'}</div>`;
  } else if (view === 'messages') {
    const chars = chatContacts(); const c = chars[selectedCharacter];
    if (c && isUnlocked(c, (state.characters || []).indexOf(c))) {
      const msgs = (state.chats || {})[c.id] || [];
      html = `<div class="chat-full"><div class="chat-profile"><button class="quiet-button" id="chat-back" aria-label="Назад к чатам">←</button><button class="chat-profile-link" id="chat-open-profile"><span class="avatar">${accountAvatar(c.username,c.name)}</span><span><strong>${esc(c.name)}</strong><small>@${esc(c.username)}${esc(friendLabel(c.username))}</small></span></button></div><div class="chat-messages">${msgs.map(m=>`<div class="chat-bubble ${m.role === 'player' ? 'mine' : ''}">${m.forward ? `<div class="forward-preview"><small>Переслано · ${m.forward.kind === 'comment' ? 'комментарий' : 'пост'} ${mentionText('@'+m.forward.username)}</small><p>${mentionText(m.forward.text)}</p></div>` : ''}${mentionText(m.text)}</div>`).join('') || '<p>Начни разговор первым.</p>'}${generating && state.pendingChat?.characterId === c.id && ['send-chat','retry-chat'].includes(actionLoading) ? `<div class="chat-bubble typing" role="status" aria-label="${esc(c.name)} печатает"><span></span><span></span><span></span></div>` : ''}</div>${state.pendingChat?.characterId === c.id && !generating ? `<div class="retry-card"><strong>Ответ ещё не получен</strong><p>Сообщение сохранено. Можно повторить запрос.</p><button class="primary" id="retry-chat" ${generating ? 'disabled' : ''}>Повторить ↗</button><button class="retry-dismiss" id="discard-chat">Оставить без ответа</button></div>` : ''}${forwardDraft ? `<div class="forward-preview"><small>Пересылка · ${mentionText('@'+forwardDraft.username)}</small><p>${mentionText(forwardDraft.text)}</p><button class="quiet-button" id="remove-forward">Убрать ×</button></div>` : ''}<div class="chat-composer"><textarea id="chat-input" maxlength="2000" aria-label="Сообщение" placeholder="Написать сообщение..."></textarea><button class="primary" id="send-chat" ${generating ? 'disabled' : ''}>Отправить ↗</button></div></div>`;
    } else {
      html = header('Сообщения','Знакомься с персонажами своей истории.') + (chars.length ? `<div class="character-list">${chars.map((c,i)=>`<button class="character-row" data-character="${i}" ${!(isUnlocked(c, (state.characters || []).indexOf(c))) ? 'disabled' : ''}><div class="avatar">${accountAvatar(c.username,c.name)}</div><div><strong>${!(isUnlocked(c, (state.characters || []).indexOf(c))) ? 'Закрытый персонаж' : esc(c.name)}</strong><p>${!(isUnlocked(c, (state.characters || []).indexOf(c))) ? 'Персонаж из прежней версии пока закрыт' : esc(c.description)}</p></div><span>${!(isUnlocked(c, (state.characters || []).indexOf(c))) ? '🔒' : `${state.unread?.[c.id] ? '● ' : ''}${Math.max(-100,Math.min(100,Number(c.relationship)||0))} ↗`}</span></button>`).join('')}</div><p class="notice">За каждые пять сюжетных целей можно создать нового главного персонажа. Отношения меняются в переписке.</p>` : '<div class="panel"><h3>Пока здесь тихо ✉</h3><p>Выполни пять сюжетных целей, чтобы создать первого главного персонажа.</p></div>');
    }
  }
  else if (view === 'notifications') {
    const items = state.notifications || [];
    html = header('Уведомления','Важное в твоём мире.') + `<div class="notifications-panel"><div class="notifications-title">✦ &nbsp; ЧТО ПРОИЗОШЛО <button class="quiet-button" id="mark-all-read" ${unreadCount ? '' : 'disabled'}>Прочитать всё ✓</button></div>${items.length ? items.map(n=>`<div class="notification-row ${n.read ? '' : 'unread'}"><span class="notification-symbol">${n.type === 'follow' ? '＋' : n.type === 'like' ? '♥' : n.type === 'message' ? '✉' : '@'}</span><span>${mentionText(n.text)} <button class="quiet-button" data-notification="${esc(n.id)}">Открыть ↗</button></span></div>`).join('') : '<p>Пока новых уведомлений нет.</p>'}</div>`;
  }
  else html = header('Профиль','Персонаж, с которого всё началось.') + `<div class="panel profile-card"><div class="pc-cover"><i class="blob b1"></i><i class="blob b2"></i><i class="blob b3"></i></div><div class="avatar profile-avatar own">${avatar()}</div><h3>${esc(state.name)}</h3><div class="status">${mentionText('@'+state.username)}</div><div class="pc-stats"><div><b>${Number(state.followers)||0}</b><span>подписчиков</span></div><div><b>${Object.values(state.accounts || {}).filter(a=>a.playerFollows).length}</b><span>подписок</span></div><div><b>${knownCharacters().length}</b><span>героев</span></div><div><b>${completedGoals()}</b><span>целей</span></div></div><p class="profile-bio">${mentionText(state.profileBio || 'Здесь будет описание твоего профиля.')}</p><div class="profile-detail"><strong>ПОДПИСКИ · ${Object.values(state.accounts || {}).filter(a=>a.playerFollows).length}</strong>${Object.values(state.accounts || {}).filter(a=>a.playerFollows).map(a=>`<p><button class="author-link" data-account="${esc(a.username)}">${esc(a.name)}</button> · ${mentionText('@'+a.username)}${newsBadge(a.username)}</p>`).join('') || '<p>Ты пока ни на кого не подписан.</p>'}</div><div class="profile-detail"><strong>ОТНОШЕНИЯ</strong>${knownCharacters().length ? knownCharacters().map(c=>`<p>${esc(c.name)} · ${mentionText('@'+c.username)} <b>${Math.max(-100,Math.min(100,Number(c.relationship)||0))}</b></p>`).join('') : '<p>Пока нет знакомых персонажей.</p>'}</div><div class="profile-detail"><strong>О ПЕРСОНАЖЕ</strong><p class="profile-bio">${mentionText(state.bio || 'История персонажа ещё не написана.')}</p></div><button class="quiet-button" id="profile-settings">⚙ Настройки</button> <button class="quiet-button history-link" id="solo-history">История мира ↗</button>${notice ? `<p class="notice" role="status">${esc(notice)}</p>` : ''}<button class="primary" id="open-setup">Изменить профиль и мир ↗</button><button class="reset profile-reset" id="profile-worlds">← &nbsp; Мои миры</button></div><div class="profile-tabs"><button data-profile-tab="posts" class="${profileTab === 'posts' ? 'active' : ''}">Посты</button><button data-profile-tab="saved" class="${profileTab === 'saved' ? 'active' : ''}">Сохранения</button></div>${profileTab === 'posts' ? ((state.feed || []).filter(p=>p.isUser).map(p=>post(p)).join('') || '<div class="panel">Ты ещё не публиковал посты.</div>') : savedItems()}`;
  $('#main').innerHTML = `<div class="sync-line ${saveFailed ? 'sync-error' : ''}" id="sync-status" role="status">${esc(syncNotice)}</div><button class="retry-save" id="retry-save" ${saveFailed ? '' : 'hidden'}>Повторить сохранение ↻</button><button class="retry-save" id="download-backup" ${saveFailed ? '' : 'hidden'}>Скачать копию мира ↓</button>` + (followerNotice ? `<div class="follower-notice" role="status">✦ ${esc(followerNotice)} <button id="dismiss-followers" aria-label="Закрыть">×</button></div>` : '') + (view !== 'feed' && notice ? `<p class="notice" role="status">${esc(notice)}</p>` : '') + html;
  for (const [id,value] of Object.entries(drafts)) { const el=$('#'+id); if (el) el.value=value; }
  if (focused && $('#'+focused.id)) { const el=$('#'+focused.id); el.focus({preventScroll:true}); el.setSelectionRange(focused.start,focused.end); }
  if (sameView) { window.scrollTo(scrollX,scrollY); if (chatScroll != null && $('.chat-messages')) $('.chat-messages').scrollTop=chatAtBottom ? $('.chat-messages').scrollHeight : chatScroll; }
  if (!sameView && $('.chat-messages')) $('.chat-messages').scrollTop=$('.chat-messages').scrollHeight;
  for (const id of ['publish','send-comment','send-chat','new-event','save-event','retry-chat','retry-reaction','retry-comment','start-story']) { const button=$('#'+id); if (!button) continue; button.classList.add('action-round'); if (actionLoading===id) { button.classList.add('action-loading'); button.disabled=true; button.setAttribute('aria-busy','true'); } if (actionError===id) button.classList.add('action-error'); }
  $('#main').onclick = event => { const link=event.target.closest('[data-mention]'); if (!link) return; const handle=link.dataset.mention, key=authorKey(handle); if (!key) return; if (key === authorKey(state.username)) { view='profile'; } else { if (!Object.prototype.hasOwnProperty.call(state.accounts || {},key)) { const a=accountFor(handle,handle); Object.assign(a,{followers:0,followersSet:true,isPlaceholder:true}); queueSave(); } selectedAccount=key; accountReturnView=view === 'profile' || view === 'search' ? view : 'feed'; view='account'; } renderGame(); };
  $('#solo-account-avatar')?.addEventListener('click',()=>{const area=$('#solo-avatar-area');area.innerHTML=`<form id="solo-avatar-form" class="shared-form"><label>Новый аватар<input name="avatar" type="file" accept="image/png,image/jpeg,image/webp"></label><p class="form-hint" role="status"></p><button class="primary" type="submit">Сохранить аватар ↗</button> <button class="quiet-button" type="button" id="solo-avatar-remove">Убрать загруженный аватар</button></form>`;const form=$('#solo-avatar-form'),status=form.querySelector('[role=status]');const save=async remove=>{if(busy)return;busy=true;try{const image=remove?'':await chosenSharedAvatar(form.elements.avatar);if(image===null)throw Error('Сначала выбери файл.');const a=state.accounts?.[selectedAccount];if(!a)throw Error('Аккаунт не найден.');if(image)a.avatar=image;else delete a.avatar;if(!await queueSave())throw Error('Аватар пока не сохранён в облаке.');if(area.isConnected)renderGame();}catch(e){if(status.isConnected)status.textContent=e.message;}finally{busy=false;}};form.onsubmit=e=>{e.preventDefault();save(false);};$('#solo-avatar-remove').onclick=()=>save(true);});
  $('#chat-open-profile')?.addEventListener('click',()=>{ const c=chatContacts()[selectedCharacter]; if (!c) return; selectedAccount=authorKey(c.username); accountReturnView='messages'; view='account'; renderGame(); });
  const compose=$('#post-input'), suggestions=$('#mention-suggestions');
  if (compose && suggestions) {
    compose.addEventListener('input',()=>mentionSuggestions(compose));
    suggestions.addEventListener('mousedown',e=>e.preventDefault());
    suggestions.addEventListener('click',e=>{ const b=e.target.closest('[data-mention-choice]'); if (!b) return; const before=compose.value.slice(0,compose.selectionStart), after=compose.value.slice(compose.selectionStart); const updated=before.replace(/@([\p{L}\p{N}_.]{0,40})$/u, `@${b.dataset.mentionChoice} `); compose.value=updated+after; compose.focus(); compose.setSelectionRange(updated.length,updated.length); suggestions.hidden=true; });
    compose.addEventListener('keydown',e=>{ if (e.key === 'Escape') { suggestions.hidden=true; } else if ((e.key === 'Tab' || e.key === 'Enter') && !suggestions.hidden && suggestions.querySelector('button')) { e.preventDefault(); suggestions.querySelector('button').click(); } });
  }
  $('#open-search')?.addEventListener('click',()=>{ view='search'; notice=''; renderGame(); $('#account-search')?.focus(); });
  $('#search-back')?.addEventListener('click',()=>{ view='feed'; renderGame(); });
  document.querySelectorAll('[data-feed-mode]').forEach(button=>button.onclick=()=>{ feedMode=button.dataset.feedMode; renderGame(); });
  document.querySelectorAll('[data-profile-tab]').forEach(button=>button.onclick=()=>{ profileTab=button.dataset.profileTab; renderGame(); });
  $('#mark-all-read')?.addEventListener('click',()=>{ for (const n of state.notifications || []) n.read=true; queueSave(); renderGame(); });
  document.querySelectorAll('[data-save-post]').forEach(button=>button.onclick=()=>{ const p=(state.feed||[]).find(x=>x.id===button.dataset.savePost); if (!p) return; p.saved=!p.saved; queueSave(); renderGame(); });
  document.querySelectorAll('[data-save-comment]').forEach(button=>button.onclick=()=>{ const p=(state.feed||[]).find(x=>x.id===selectedPostId), c=p?.comments?.[Number(button.dataset.saveComment)]; if (!c) return; c.saved=!c.saved; queueSave(); renderGame(); });
  document.querySelectorAll('[data-unsave-comment]').forEach(button=>button.onclick=()=>{ const p=(state.feed||[]).find(x=>x.id===button.dataset.postId), c=p?.comments?.[Number(button.dataset.unsaveComment)]; if (!c) return; c.saved=false; queueSave(); renderGame(); });
  document.querySelectorAll('[data-saved-comment]').forEach(button=>button.onclick=()=>{ selectedPostId=button.dataset.postId; postReturnView='profile'; view='post'; renderGame(); document.querySelector(`[data-comment-index="${Number(button.dataset.savedComment)}"]`)?.scrollIntoView({block:'center'}); });
  const search=$('#account-search'); if (search) { const update=()=>{ searchQuery=search.value; const results=$('#search-results'); results.innerHTML=searchResults(searchQuery); results.querySelectorAll('[data-account]').forEach(b=>b.onclick=()=>{ selectedAccount=authorKey(b.dataset.account); accountReturnView='search'; view='account'; renderGame(); }); }; search.addEventListener('input',update); update(); }
  $('#dismiss-followers')?.addEventListener('click', () => { followerNotice = ''; renderGame(); });
  document.querySelectorAll('[data-account]').forEach(button => button.onclick = () => { selectedAccount = authorKey(button.dataset.account); accountReturnView = view === 'search' || view === 'profile' ? view : 'feed'; view = 'account'; notice = ''; renderGame(); });
  $('#follow-account')?.addEventListener('click', () => { const a = state.accounts?.[selectedAccount]; if (!a) return; a.playerFollows = !a.playerFollows; rememberAccount(a.username, a.playerFollows ? 'Игрок подписался на меня.' : 'Игрок отписался от меня.'); queueSave(); renderGame(); });
  $('#message-account')?.addEventListener('click', () => { const c=knownCharacters().find(c=>authorKey(c.username)===selectedAccount); if (!c) return; selectedCharacter=chatContacts().findIndex(x=>x.id===c.id); view='messages'; renderGame(); });
  $('#promote-account')?.addEventListener('click', promoteAccount);
  document.querySelectorAll('[data-notification]').forEach(button=>button.onclick=()=>{ const n=(state.notifications||[]).find(x=>x.id===button.dataset.notification); if (!n) return; n.read = true; queueSave(); if (n.target?.postId && (state.feed||[]).some(p=>p.id===n.target.postId)) { selectedPostId=n.target.postId; postReturnView='feed'; view='post'; } else if (n.target?.username && state.accounts?.[authorKey(n.target.username)]) { selectedAccount=authorKey(n.target.username); view='account'; } else if (n.target?.characterId) { selectedCharacter=chatContacts().findIndex(c=>c.id===n.target.characterId); view='messages'; } renderGame(); });
  $('#account-back')?.addEventListener('click', () => { view = accountReturnView; renderGame(); });
  document.querySelectorAll('[data-like]').forEach(button => button.onclick = () => { const p = (state.feed || []).find(x=>x.id === button.dataset.like); if (p) { p.liked = !p.liked; queueSave(); renderGame(); } });
  function beginForward(item, kind) { if (!item) return; forwardDraft = {kind,username:item.username || '',text:String(item.text || '').slice(0,1000),postId:kind === 'post' ? item.id : selectedPostId,fromView:view}; view = 'forward'; renderGame(); }
  document.querySelectorAll('[data-forward-post]').forEach(button=>button.onclick=()=>beginForward((state.feed || []).find(p=>p.id===button.dataset.forwardPost),'post'));
  document.querySelectorAll('[data-forward-comment]').forEach(button=>button.onclick=()=>beginForward((state.feed || []).find(p=>p.id===selectedPostId)?.comments?.[Number(button.dataset.forwardComment)],'comment'));
  $('#cancel-forward')?.addEventListener('click',()=>{ view=forwardDraft?.fromView || 'feed'; forwardDraft=null; renderGame(); });
  document.querySelectorAll('[data-forward-to]').forEach(button=>button.onclick=()=>{ const key=authorKey(button.dataset.forwardTo), c=knownCharacters().find(x=>authorKey(x.username)===key); if (!c) return; selectedCharacter=chatContacts().findIndex(x=>x.id===c.id); view='messages'; notice=''; renderGame(); $('#chat-input')?.focus(); });
  $('#remove-forward')?.addEventListener('click',()=>{ forwardDraft=null; renderGame(); });
  document.querySelectorAll('[data-reply-post]').forEach(button => button.onclick = () => { const p = (state.feed || []).find(x=>x.id === button.dataset.replyPost); if (p) { replyToPost = {id:p.id,username:p.username,text:String(p.text).slice(0,250)}; view = 'feed'; renderGame(); $('#post-input')?.focus(); } });
  $('#cancel-reply')?.addEventListener('click', () => { replyToPost = null; renderGame(); });
  document.querySelectorAll('[data-reply-comment]').forEach(button=>button.onclick=()=>{ const p=(state.feed||[]).find(x=>x.id===selectedPostId), c=p?.comments?.[Number(button.dataset.replyComment)], input=$('#comment-input'); if (!c || !input) return; const handle=String(c.username || '').replace(/^@+/, ''); input.value = `${input.value.trim() ? input.value.trim() + ' ' : ''}@${handle} `; input.scrollIntoView({behavior:'smooth',block:'center'}); input.focus(); });
  document.querySelectorAll('[data-like-comment]').forEach(button=>button.onclick=()=>{ const p=(state.feed||[]).find(x=>x.id===selectedPostId), c=p?.comments?.[Number(button.dataset.likeComment)]; if (c) { c.liked=!c.liked; queueSave(); renderGame(); } });
  $('#send-comment')?.addEventListener('click', sendComment);
  $('#retry-comment')?.addEventListener('click', () => { actionLoading='retry-comment'; actionError=''; continueComments(selectedPostId); });
  $('#retry-save')?.addEventListener('click', () => queueSave());
  $('#download-backup')?.addEventListener('click', downloadBackup);
  $('#profile-settings')?.addEventListener('click',()=>openSettings(assignExistingAvatars));$('#solo-history')?.addEventListener('click',()=>{view='history';renderGame();});$('#solo-history-back')?.addEventListener('click',()=>{view='profile';renderGame();});
  $('#open-setup')?.addEventListener('click', () => openSetup(false));
  $('#profile-worlds')?.addEventListener('click', backToWorlds);
  $('#publish')?.addEventListener('click', async () => { const text = $('#post-input').value.trim(); if (!text) return $('#post-input').focus(); if (state.pendingReaction) { notice = 'Сначала повтори предыдущий запрос или оставь его без ответа.'; renderGame(); return; } const pending = {id:crypto.randomUUID(),mode:'post',...storyContext(),text}; state.feed = [{id:crypto.randomUUID(),name:state.name,username:state.username,text,isUser:true,replyTo:replyToPost,comment_count:5 + Math.floor(Math.random()*8)}, ...(state.feed || [])]; pending.postId = state.feed[0].id; state.pendingReaction = pending; $('#post-input').value=''; actionLoading='publish'; actionError=''; replyToPost = null; notice = 'Публикация сохранена; ждём реакцию мира.'; renderGame(); if (await queueSave()) generateReaction(pending); else { actionLoading=''; actionError='publish'; notice = 'Пост ещё не сохранён. Повтори запрос после восстановления связи.'; renderGame(); } });
  $('#retry-reaction')?.addEventListener('click', async () => { if (await flushWorld()) { actionLoading='retry-reaction'; actionError=''; generateReaction(state.pendingReaction); } });
  $('#dismiss-reaction')?.addEventListener('click', () => { delete state.pendingReaction; notice = ''; queueSave(); renderGame(); });
  document.querySelectorAll('[data-open-post]').forEach(button => button.addEventListener('click', () => { const p = (state.feed || []).find(x=>x.id === button.dataset.openPost); if (!p) return; selectedPostId = p.id; postReturnView = view === 'profile' ? 'profile' : 'feed'; view = 'post'; notice = ''; renderGame(); if (!p.commentsLoaded && !(p.comments || []).length) generateComments(p.id); }));
  $('#post-back')?.addEventListener('click', () => { view = postReturnView; notice = ''; renderGame(); });
  $('#load-comments')?.addEventListener('click', () => generateComments(selectedPostId));
  $('#generate-goals')?.addEventListener('click', () => generateGoals(false));
  $('#replace-goals')?.addEventListener('click', () => { if (confirm('Заменить невыполненные цели? Выполненные цели и награды сохранятся.')) generateGoals(true); });
  document.querySelectorAll('[data-check-goal]').forEach(button=>button.addEventListener('click',()=>checkGoal(button.dataset.checkGoal)));
  $('#create-character')?.addEventListener('click', () => { promotionKey = null; $('#character-form').reset(); $('#character-form').elements.name.readOnly = false; $('#character-form').elements.username.readOnly = false; $('#character-error').textContent = ''; $('#character-dialog').showModal(); });
  $('#start-story')?.addEventListener('click', () => runStory('start'));
  $('#new-event')?.addEventListener('click', () => runStory('event'));
  $('#save-event')?.addEventListener('click', async () => {
    const text = $('#event-answer').value.trim(); if (state.pendingReaction?.fromEvent) { actionLoading='save-event'; actionError=''; if (await flushWorld()) generateReaction(state.pendingReaction); else { actionLoading=''; actionError='save-event'; renderGame(); } return; } if (!text) return $('#event-answer').focus();
    if (state.pendingReaction) { notice = 'Сначала обработай предыдущий пост в ленте.'; renderGame(); return; }
    const event = state.currentEvent; state.eventAnswer = text;state.storyHistory=[{id:crypto.randomUUID(),title:event.title,description:event.description,answer:text},...soloHistory()].slice(0,100);
    const action = `Событие «${event.title}»: ${event.description} Мой выбор: ${text}`.slice(0,2000);
    const pending = {id:crypto.randomUUID(),mode:'post',...storyContext(),text:action,fromEvent:true};
    state.feed = [{id:crypto.randomUUID(),name:state.name,username:state.username,text:action,isUser:true,isEvent:true}, ...(state.feed || [])]; pending.postId = state.feed[0].id; state.pendingReaction = pending; actionLoading='save-event'; actionError=''; notice = 'Решение сохранено; ждём реакцию мира.'; renderGame();
    if (await queueSave()) generateReaction(pending); else { actionLoading=''; actionError='save-event'; notice = 'Ответ ещё не сохранён. Попробуй снова после восстановления связи.'; renderGame(); }
  });
  document.querySelectorAll('[data-character]').forEach(button => button.addEventListener('click', () => { selectedCharacter = Number(button.dataset.character); const c = chatContacts()[selectedCharacter]; if (c && state.unread?.[c.id]) { delete state.unread[c.id]; queueSave(); } notice = ''; renderGame(); }));
  $('#chat-back')?.addEventListener('click', () => { selectedCharacter = null; forwardDraft = null; notice = ''; renderGame(); });
  $('#send-chat')?.addEventListener('click', sendChat);
  $('#retry-chat')?.addEventListener('click', () => { actionLoading='retry-chat'; actionError=''; replyChat(state.pendingChat); });
  $('#discard-chat')?.addEventListener('click', () => { delete state.pendingChat; notice=''; queueSave(); renderGame(); });
}
function scheduleDelivery() {
  clearTimeout(deliveryTimer); if (!activeWorld) return;
  const due = (state.scheduledMessages || []).map(m=>Number(m.dueAt)).filter(Number.isFinite).sort((a,b)=>a-b)[0];
  if (due === undefined) return;
  deliveryTimer = setTimeout(deliverMessages, Math.max(0, Math.min(2147483647, due-Date.now())));
}
function deliverMessages() {
  if (!activeWorld) return;
  if (['#post-input','#comment-input','#chat-input','#event-answer'].some(selector => $(selector)?.value.trim())) { deliveryTimer = setTimeout(deliverMessages, 5000); return; }
  const ready = (state.scheduledMessages || []).filter(m=>Number(m.dueAt)<=Date.now());
  if (!ready.length) return scheduleDelivery();
  for (const m of ready) { const c = chatContacts().find(x=>x.id === m.characterId); if (!c) continue; state.chats ||= {}; state.chats[c.id] ||= []; state.chats[c.id].push({role:'character',text:m.text}); state.unread ||= {}; state.unread[c.id] = true; followerNotice = `Новое сообщение от ${c.name}`; gameToast(followerNotice); addNotification('message',`Сообщение от ${c.name}`,{characterId:c.id}); }
  state.scheduledMessages = (state.scheduledMessages || []).filter(m=>Number(m.dueAt)>Date.now()); queueSave(); renderGame(); scheduleDelivery();
}
async function sendComment() {
  if (generating) return; const p = (state.feed || []).find(x=>x.id === selectedPostId); const input = $('#comment-input'); const text = input?.value.trim();
  if (!p || !text) return; if (p.pendingComment) { notice = 'Сначала повтори предыдущий запрос.'; renderGame(); return; }
  p.comments ||= []; p.comments.push({name:state.name,username:state.username,text,isUser:true}); p.pendingComment = {id:crypto.randomUUID(),text}; input.value=''; actionLoading='send-comment'; actionError=''; renderGame();
  if (await queueSave()) continueComments(p.id); else { actionLoading=''; actionError='send-comment'; notice = 'Комментарий ещё не сохранён в облаке.'; renderGame(); }
}
async function continueComments(postId) {
  if (generating || !activeWorld) return; const p = (state.feed || []).find(x=>x.id === postId), worldId = activeWorld.id; if (!p?.pendingComment) return;
  generating = true; notice = 'Участники отвечают…'; renderGame();
  try {
    if (!await flushWorld()) throw new Error('Сначала сохрани комментарий.');
    const data = await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({mode:'comment_reply',...storyContext(p.pendingComment.text),post_author:{name:p.name,username:p.username,is_player:!!p.isUser},text:`Пост @${p.username}: ${p.text}. Комментарий @${state.username}: ${p.pendingComment.text}`.slice(0,2000),comment_history:p.comments.slice(-12)})});
    if (!Array.isArray(data.comments) || !data.comments.length) throw new Error('Ответы не получены. Проверь обновление функции Supabase.');
    if (activeWorld?.id === worldId && p.pendingComment) { registerAccounts(data.comments); prepareComments(data.comments); p.comments.push(...data.comments); for (const c of data.comments) rememberAccount(c.username, `Комментарий: ${c.text}`); mentionNotifications(data.comments,{postId:p.id}); applyGoalUpdates(data.goal_updates); delete p.pendingComment; p.commentsLoaded = true; notice = 'Обсуждение обновлено.'; if (!await queueSave()) notice = 'Ответы пока не сохранены в облаке.'; }
  } catch(error) { actionError=actionLoading || 'retry-comment'; notice = error.message || 'Не удалось обновить комментарии.'; }
  finally { actionLoading=''; generating = false; renderGame(); }
}
function applyGoalUpdates(updates) {
  if (!Array.isArray(updates)) return;
  for (const update of updates) {
    const goal = (state.storyGoals || []).find(g=>g.id === update.id && !g.completed);
    if (goal && update.completed === true) { goal.completed = true; goal.reason = typeof update.reason === 'string' ? update.reason.slice(0,500) : ''; }
  }
}
async function generateComments(postId) {
  if (generating || !activeWorld) return;
  const worldId = activeWorld.id, item = (state.feed || []).find(p=>p.id === postId);
  if (!item || item.isEvent || item.commentsLoaded || (Array.isArray(item.comments) && item.comments.length)) return;
  generating = true; notice = 'Нейросеть придумывает комментарии…'; renderGame();
  try {
    // Persist the stable ID before generating, including IDs assigned to older posts.
    if (!await queueSave()) throw new Error('Не удалось сохранить пост. Повтори сохранение и попробуй ещё раз.');
    const data = await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({mode:'comments',...storyContext(),post_author:{name:item.name,username:item.username,is_player:!!item.isUser},text:`Пост @${item.username} (${item.name}): ${item.text}`.slice(0,2000),comment_count:Math.max(1,Math.min(30,Number(item.comment_count) || 5))})});
    if (!Array.isArray(data.comments) || !data.comments.length) throw new Error('Не удалось создать комментарии. Убедись, что функция Supabase обновлена.');
    if (activeWorld?.id === worldId) { registerAccounts(data.comments); prepareComments(data.comments); item.comments = data.comments; for (const c of data.comments) rememberAccount(c.username, `Комментарий: ${c.text}`); mentionNotifications(data.comments,{postId:item.id}); item.commentsLoaded = true; notice = ''; if (!await queueSave()) notice = 'Комментарии получены, но пока не сохранены в облаке.'; }
  } catch(error) { notice = error.message || 'Не удалось создать комментарии.'; }
  finally { generating = false; renderGame(); }
}
async function generateGoals(replace = false) {
  if (generating || !activeWorld || (!replace && currentGoals().some(g=>!g.completed))) return;
  const worldId = activeWorld.id; const batch = currentGoals(); const toReplace = replace ? batch.filter(g=>!g.completed) : []; const countNeeded = replace ? toReplace.length : 5; if (!countNeeded) return; generating = true; notice = 'Придумываем сюжетные цели…'; renderGame();
  try {
    if (!await flushWorld()) throw new Error('Сначала сохрани изменения мира.');
    const data = await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({mode:'goals',...storyContext(),goal_count:countNeeded})});
    if (!Array.isArray(data.goals) || data.goals.length < countNeeded || data.goals.slice(0,countNeeded).some(g=>!g || typeof g.title !== 'string' || !g.title.trim() || typeof g.description !== 'string' || !g.description.trim())) throw new Error('Нейросеть вернула недостаточно целей. Старые цели сохранены — попробуй ещё раз.');
    if (activeWorld?.id === worldId) {
      state.storyGoals ||= [];
      const newGoals = data.goals.slice(0,countNeeded).map(g=>({id:crypto.randomUUID(),title:g.title,description:g.description,completed:false}));
      if (replace) { const replaced = new Set(toReplace.map(g=>g.id)); state.storyGoals = state.storyGoals.filter(g=>!replaced.has(g.id)); }
      state.storyGoals.push(...newGoals);
      state.currentGoalIds = [...(replace ? batch.filter(g=>g.completed).map(g=>g.id) : []), ...newGoals.map(g=>g.id)];
      notice = 'Новые сюжетные цели готовы.'; if (!await queueSave()) notice = 'Цели созданы, но ещё не сохранены в облаке.';
    }
  } catch(error) { notice = error.message || 'Не удалось создать цели.'; }
  finally { generating = false; renderGame(); }
}
async function checkGoal(id) {
  if (generating || !activeWorld) return;
  const goal = (state.storyGoals || []).find(g=>g.id === id && !g.completed); if (!goal) return;
  const evidence = prompt('Необязательная подсказка. Можно оставить пустым: проверим сохранённые действия.');
  if (evidence === null) return;
  if (evidence.trim().length > 2000) { notice = 'Описание действия слишком длинное — максимум 2000 символов.'; renderGame(); return; }
  const worldId = activeWorld.id; generating = true; notice = 'Нейросеть проверяет цель…'; renderGame();
  try {
    if (!await flushWorld()) throw new Error('Сначала сохрани изменения мира.');
    const data = await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({mode:'goal_check',...storyContext(),target_goal:goal,text:evidence.trim()||'Проверь сохранённые действия.'})});
    if (typeof data.completed !== 'boolean') throw new Error('Не удалось проверить цель. Убедись, что функция Supabase обновлена.');
    if (activeWorld?.id === worldId && !goal.completed) { goal.reason = typeof data.reason === 'string' ? data.reason.slice(0,500) : ''; if (data.completed) goal.completed = true; notice = data.completed ? 'Цель выполнена!' : 'Цель пока не выполнена. Проверь подсказку под ней.'; if (!await queueSave()) notice = 'Результат проверки ещё не сохранён в облаке.'; }
  } catch(error) { notice = error.message || 'Не удалось проверить цель.'; }
  finally { generating = false; renderGame(); }
}
async function promoteAccount() {
  const key=selectedAccount, a=state.accounts?.[key], worldId=activeWorld?.id;
  if (!a || !promotionCredits() || generating || (state.characters || []).length >= 20 || (state.characters || []).some(c=>authorKey(c.username)===key)) return;
  generating=true; notice='Нейросеть изучает публикации персонажа…'; renderGame();
  try {
    const posts=(state.feed || []).filter(p=>!p.isUser && authorKey(p.username)===key).slice(0,8).map(p=>String(p.text).slice(0,350));
    const data=await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({mode:'character_profile',name:state.name,username:state.username,world:state.world,scenario:state.scenario,account:{name:a.name,username:a.username,bio:a.bio || '',posts,memory:(a.memory || []).slice(-4)}})});
    if (!data.description || !data.personality) throw new Error('Не удалось создать описание персонажа.');
    if (activeWorld?.id !== worldId || selectedAccount !== key || view !== 'account' || !promotionCredits()) return;
    promotionKey=key; const form=$('#character-form'); form.reset(); form.elements.name.value=a.name; form.elements.username.value=a.username; form.elements.followers.value=Number(a.followers)||0; form.elements.name.readOnly=true; form.elements.username.readOnly=true; form.elements.description.value=data.description; form.elements.personality.value=data.personality; $('#character-error').textContent='Описание можно изменить перед добавлением.'; $('#character-dialog').showModal(); notice='';
  } catch(error) { if (activeWorld?.id === worldId) notice=error.message || 'Не удалось создать описание. Попробуй ещё раз.'; }
  finally { generating=false; renderGame(); }
}
$('#close-character').onclick = () => { promotionKey = null; $('#character-dialog').close(); };
$('#character-form').onsubmit = async e => {
  e.preventDefault(); if (busy || !activeWorld) return;
  const form = e.currentTarget, message = $('#character-error');
  if (promotionKey ? !promotionCredits() : !availableCharacters()) { message.textContent = 'Сначала выполни пять сюжетных целей.'; return; }
  if ((state.characters || []).length >= 20) { message.textContent = 'В мире может быть не больше 20 главных персонажей.'; return; }
  const name = form.elements.name.value.trim(), username = form.elements.username.value.trim().replace(/^@+/, ''), description = form.elements.description.value.trim(), personality = form.elements.personality.value.trim();
  if (!name || !username || !description || !personality) { message.textContent = 'Заполни все поля.'; return; }
  if (promotionKey && (authorKey(username) !== promotionKey || !state.accounts?.[promotionKey])) { message.textContent = 'Этот аккаунт больше недоступен.'; return; }
  if ((state.characters || []).some(c=>String(c.username).toLowerCase() === username.toLowerCase())) { message.textContent = 'Этот юзернейм уже занят персонажем в мире.'; return; }
  const file = form.elements.avatar.files[0]; const followers=Number(form.elements.followers.value); if (!Number.isInteger(followers) || followers < 0 || followers > 100000000) { message.textContent='Укажи число подписчиков от 0 до 100 000 000.'; return; } if (file && (!['image/jpeg','image/png','image/webp'].includes(file.type) || file.size > 200000)) { message.textContent='Выбери PNG, JPEG или WebP размером до 200 КБ.'; return; }
  busy = true; const button = form.querySelector('[type=submit]'); button.disabled = true;
  try { const image = file ? await new Promise((resolve,reject)=>{ const r=new FileReader(); r.onload=()=>resolve(r.result); r.onerror=()=>reject(new Error('Не удалось прочитать аватарку.')); r.readAsDataURL(file); }) : null; state.characters ||= []; const oldContact = promotionKey && state.chatContacts?.[promotionKey]; const id = oldContact?.id || crypto.randomUUID(); state.characters.push({id,name,username,description,personality,relationship:oldContact?.relationship || 0,createdByPlayer:true,starter:promotionKey ? false : (state.characters || []).length === 0}); if (oldContact) delete state.chatContacts[promotionKey]; if (state.archivedPendingChat?.characterId === id && !state.pendingChat) { state.pendingChat = state.archivedPendingChat; delete state.archivedPendingChat; } promotionKey = null; const account=accountFor(name,username,description); account.followers=followers; account.followersSet=true; if (image) account.avatar=image; notice = 'Персонаж добавлен! Найди его в сообщениях.'; $('#character-dialog').close(); if (!await queueSave()) notice = 'Персонаж создан, но ещё не сохранён в облаке.'; renderGame(); }
  catch(error) { message.textContent=error.message || 'Не удалось добавить персонажа.'; }
  finally { busy = false; button.disabled = false; }
};
async function generateReaction(pending) {
  if (!pending || generating) return; const worldId = activeWorld.id;
  generating = true; notice = 'Нейросеть придумывает реакцию мира…'; renderGame();
  try {
    const data = await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({...pending,...storyContext(pending.text),text:pending.text,mode:pending.mode || 'post'})});
    if (!Array.isArray(data.posts)) throw new Error('Нейросеть вернула некорректный ответ.');
    data.posts=data.posts.filter(p=>authorKey(p.username)!==authorKey(state.username));if(!data.posts.length)throw new Error('Нейросеть не создала подходящих постов.');
    if (activeWorld?.id === worldId && state.pendingReaction?.id === pending.id) { registerAccounts(data.posts); rememberPosts(data.posts); state.feed = [...data.posts.map(p=>({...p,id:crypto.randomUUID()})), ...(state.feed || [])];
      const known = knownCharacters();
      if (Array.isArray(data.relationship_changes)) data.relationship_changes.slice(0,20).forEach(change => { const c = known.find(x => x.username.toLowerCase() === String(change.username || '').toLowerCase()); if (c) { const n = Number(change.delta); c.relationship = Math.max(-100,Math.min(100,(Number(c.relationship)||0)+(Number.isFinite(n) ? Math.max(-5,Math.min(5,Math.round(n))) : 0))); } });
      const dm = data.direct_message, character = dm && known.find(x=>x.username.toLowerCase() === String(dm.username || '').toLowerCase());
      if (character && typeof dm.text === 'string' && dm.text.trim()) { state.scheduledMessages ||= []; state.scheduledMessages.push({id:crypto.randomUUID(),characterId:character.id,text:dm.text.slice(0,1000),dueAt:Date.now()+30000}); scheduleDelivery(); }
      const followed = [];
      for (const username of (Array.isArray(data.new_followers) ? data.new_followers : [])) { const a = state.accounts?.[authorKey(username)]; if (a && !a.botFollows) { a.botFollows = true; followed.push(a); rememberAccount(a.username, 'Я подписался на игрока.'); } }

      const likedBy = (Array.isArray(data.liked_by) ? data.liked_by : []).map(u=>state.accounts?.[authorKey(u)]).filter(Boolean);
      const playerPost = (state.feed || []).find(p=>p.id === pending.postId);
      if (likedBy.length && playerPost) { playerPost.likes = (Number(playerPost.likes)||0)+likedBy.length; addNotification('like',`${likedBy[0].name}${likedBy.length > 1 ? ` и ещё ${likedBy.length-1}` : ''} оценили твою публикацию`,{postId:playerPost.id}); }
      for (const p of (state.feed || []).slice(0,data.posts.length)) mentionNotifications([p],{postId:p.id});
      applyGoalUpdates(data.goal_updates);
      const factor = Number(data.virality); const virality = Number.isFinite(factor) ? Math.max(.5,Math.min(1.5,factor)) : 1;
      const gained = Math.max(1, Math.round((4 + Math.max(0,Number(state.followers)||0)*.20) * virality));
      state.followers = Math.min(100000000,(Number(state.followers)||0) + gained); if (followed.length) { const others = Math.max(0,gained - 1); addNotification('follow', `${followed[0].name}${others ? ` и ещё ${others}` : ''} ${others ? 'подписались' : 'подписался(ась)'} на тебя`, {username:followed[0].username}); } else if (gained >= 10) addNotification('follow',`+${gained} новых подписчиков`,null); followerNotice = `+${gained} подписчиков`; gameToast(`${followed.length?followed[0].name+' и другие · ':''}+${gained} подписчиков за публикацию`);
      delete state.pendingReaction; if (pending.fromEvent) { delete state.currentEvent; if (view === 'event') view='feed'; } notice = 'Мир ответил на твой пост.'; if(await queueSave())maybeCreatePostImage('single',worldId,state.feed.slice(0,data.posts.length).map(p=>p.id)); }
  } catch(error) { actionError=actionLoading || 'retry-reaction'; if (activeWorld?.id === worldId && state.pendingReaction?.id === pending.id) notice = `${error.message} Твой пост сохранён — запрос можно повторить.`; }
  finally { actionLoading=''; generating = false; renderGame(); }
}
async function runStory(mode) {
  if (generating || !activeWorld) return; const id = activeWorld.id;
  generating = true; actionLoading=mode === 'event' ? 'new-event' : 'start-story'; actionError=''; if (!await flushWorld()) { actionError=actionLoading; actionLoading=''; generating = false; renderGame(); return; } notice = mode === 'start' ? 'Создаём первые посты…' : 'Придумываем событие…'; renderGame();
  try {
    const context=storyContext(); if (mode === 'event') { context.characters=knownCharacters().map(c=>({name:c.name,username:c.username,description:String(c.description || '').slice(0,140),personality:String(c.personality || '').slice(0,120),relationship:c.relationship,recent_chat:((state.chats || {})[c.id] || []).slice(-2).map(m=>({role:m.role,text:String(m.text || '').slice(0,120)}))})); context.accounts=[]; context.goals=context.goals.slice(0,5).map(g=>({...g,description:String(g.description || '').slice(0,120)})); context.recent=context.recent.map(p=>({...p,text:String(p.text || '').slice(0,180)})); context.bio=String(context.bio || '').slice(0,300); }
    const data = await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({mode,...context})});
    if (activeWorld?.id !== id) return;
    if (mode === 'start') {
      if (!Array.isArray(data.posts)) throw new Error('Ответ нейросети не подходит для создания мира. Проверь, что функция обновлена.');
      data.posts=data.posts.filter(p=>authorKey(p.username)!==authorKey(state.username));if(!data.posts.length)throw new Error('Нейросеть не создала подходящих постов.');
      registerAccounts(data.posts); rememberPosts(data.posts); state.feed = [...data.posts.map(p=>({...p,id:crypto.randomUUID()})), ...(state.feed || [])]; if (!(state.characters || []).length && Array.isArray(data.characters) && data.characters[0]) { state.characters = [{...data.characters[0],id:crypto.randomUUID(),relationship:0,createdByPlayer:true,starter:true}]; accountFor(data.characters[0].name,data.characters[0].username,data.characters[0].description); } notice = 'Мир ожил! Сюжетные цели можно создать в разделе «Цели».';
    } else { if (!data.event?.title || !data.event?.description) throw new Error('Не удалось составить событие. Проверь, что функция обновлена.'); state.currentEvent = data.event; notice = 'Новое событие готово.'; }
    if (!await queueSave()) notice = 'Ответ получен, но изменения ещё не сохранены в облаке. Проверь состояние сохранения.'; else if(mode==='start')maybeCreatePostImage('single',id,state.feed.slice(0,data.posts.length).map(p=>p.id));
  } catch (error) { actionError=actionLoading; notice = error.message || 'Не удалось связаться с нейросетью.'; }
  finally { actionLoading=''; generating = false; renderGame(); }
}
async function sendChat() {
  if (generating) return; const c = chatContacts()[selectedCharacter]; const text = $('#chat-input').value.trim();
  if (!c || !knownCharacters().includes(c) || (!text && !forwardDraft)) return; if (state.pendingChat) { notice = 'Сначала повтори предыдущий запрос или оставь его без ответа.'; renderGame(); return; }
  state.chats ||= {}; state.chats[c.id] ||= []; const forwarded = forwardDraft ? {kind:forwardDraft.kind,username:forwardDraft.username,text:forwardDraft.text,postId:forwardDraft.postId} : null; const contextText = forwarded ? `Переслан ${forwarded.kind === 'comment' ? 'комментарий' : 'пост'} @${forwarded.username}: ${forwarded.text}${text ? '\nСообщение: ' + text.slice(0,800) : ''}` : text; state.chats[c.id].push({role:'player',text,...(forwarded ? {forward:forwarded} : {})}); forwardDraft = null; rememberAccount(c.username, `Игрок написал: ${contextText}`); state.pendingChat = {id:crypto.randomUUID(),characterId:c.id,text:contextText}; $('#chat-input').value=''; actionLoading='send-chat'; actionError=''; notice = ''; renderGame();
  if (await queueSave()) replyChat(state.pendingChat); else { actionLoading=''; actionError='send-chat'; notice = 'Сообщение ещё не сохранено в облаке.'; renderGame(); }
}
async function replyChat(pending) {
  if (!pending || generating || !activeWorld) return; const c = chatContacts().find(x=>x.id === pending.characterId); if (!c || !knownCharacters().includes(c)) return;
  if (!await flushWorld()) { actionError=actionLoading || 'send-chat'; actionLoading=''; renderGame(); return; }
  const worldId = activeWorld.id; generating = true; notice = `${c.name} пишет ответ…`; renderGame();
  try {
    const chat = (state.chats || {})[c.id] || [];
    const data = await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({mode:'chat',...storyContext(),text:pending.text,character:c,chat_history:chat.slice(-8).map(m=>({...m,text:m.forward ? `Переслан ${m.forward.kind === 'comment' ? 'комментарий' : 'пост'} @${m.forward.username}: ${m.forward.text} ${m.text}` : m.text}))})});
    if (typeof data.reply !== 'string' || !data.reply.trim()) throw new Error('Персонаж не ответил. Проверь, что функция обновлена.');
    if (activeWorld?.id === worldId && state.pendingChat?.id === pending.id) { chat.push({role:'character',text:data.reply}); rememberAccount(c.username, `Я ответил игроку: ${data.reply}`); c.relationship = Math.max(-100,Math.min(100,(Number(c.relationship)||0) + Math.max(-5,Math.min(5,Number(data.relationship_delta)||0)))); delete state.pendingChat; if (typeof data.follow_up === 'string' && data.follow_up.trim()) { state.scheduledMessages ||= []; state.scheduledMessages.push({id:crypto.randomUUID(),characterId:c.id,text:data.follow_up.slice(0,1000),dueAt:Date.now()+30000}); scheduleDelivery(); } notice = 'Ответ получен.'; if (!await queueSave()) notice = 'Ответ получен, но ещё не сохранён в облаке.'; }
  } catch(error) { actionError=actionLoading || 'retry-chat'; notice = `${error.message || 'Ошибка ответа.'} Сообщение можно отправить повторно.`; }
  finally { actionLoading=''; generating = false; renderGame(); }
}
async function backToWorlds() { if(sharedCurrent){await loadWorlds();return;} if (generating) { notice = 'Подожди, пока мир ответит.'; renderGame(); return; } if (!await flushWorld(true)) return; clearTimeout(deliveryTimer); clearTimeout(heroTimer); activeWorld = null; state = {}; forwardDraft = null; await loadWorlds(); }
$('#open-notifications').onclick = () => { if(sharedCurrent && sharedWorldDetails){openSharedNotifications(sharedWorldDetails);return;} if (activeWorld) { view = 'notifications'; notice = ''; renderGame(); } };
$('#back-worlds').onclick = backToWorlds;
$('#navigation').onclick = e => { const btn = e.target.closest('[data-view]'); if(btn && sharedCurrent && sharedWorldDetails){window.scrollTo(0,0);const w=sharedWorldDetails;({feed:()=>openSharedWorld(w),goals:()=>openSharedGoals(w),event:()=>openSharedEvents(w),messages:()=>openSharedMessages(w),profile:()=>openSharedProfile(w)})[btn.dataset.view]?.();return;} if (btn && activeWorld) { forwardDraft = null; view = btn.dataset.view; renderGame(); } };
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
$('#generate-scenario').addEventListener('click', async () => {
  if (generating) return;
  const form = $('#setup-form'), status = $('#scenario-status'), button = $('#generate-scenario');
  if ((form.elements.world.value || form.elements.scenario.value) && !confirm('Заменить название и сценарий вариантом нейросети?')) return;
  const originalWorld = form.elements.world.value, originalScenario = form.elements.scenario.value;
  const name = form.elements.name.value.trim() || 'Новый персонаж';
  generating = true; button.disabled = true; status.textContent = 'Нейросеть придумывает мир…';
  try {
    const result = await api('/functions/v1/generate-feed',{method:'POST',body:JSON.stringify({mode:'scenario',name,username:form.elements.username.value.trim().replace(/^@+/, ''),world:originalWorld.trim() || 'Новый мир',scenario:originalScenario.trim() || 'Новый вымышленный мир',bio:form.elements.bio.value.trim()})});
    if (!result.title || !result.scenario) throw new Error('Не удалось придумать сценарий. Убедись, что серверная функция обновлена.');
    if (form.elements.world.value !== originalWorld || form.elements.scenario.value !== originalScenario) { status.textContent = 'Поля изменились во время генерации, поэтому мы не стали их заменять.'; return; }
    form.elements.world.value = result.title; form.elements.scenario.value = result.scenario; status.textContent = 'Готово! Можешь изменить сценарий перед началом.';
  } catch (error) { status.textContent = error.message || 'Не удалось получить сценарий.'; }
  finally { generating = false; button.disabled = false; }
});
$('#reset').onclick = () => { if (confirm('Очистить посты в этом мире? Другие данные сохранятся.')) { state.feed = []; delete state.pendingReaction; notice = ''; queueSave(); renderGame(); } };
if (session?.access_token) loadWorlds(); else renderLanding();
