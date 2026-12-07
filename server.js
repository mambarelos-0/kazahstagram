const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
try { process.loadEnvFile(path.join(__dirname, '.env')); } catch (error) { if (error.code !== 'ENOENT') throw error; }
const root = __dirname;
const types = { '.html': 'text/html; charset=utf-8', '.css': 'text/css; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.jpg': 'image/jpeg' };
const lastRequests = new Map();
function json(res, status, data) { res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' }); res.end(JSON.stringify(data)); }
async function generate(req, res) {
  if (!process.env.GEMINI_API_KEY) return json(res, 503, { error: 'Ключ Gemini не настроен на сервере.' });
  const ip = req.socket.remoteAddress;
  const now = Date.now();
  for (const [address, time] of lastRequests) if (now - time > 60_000) lastRequests.delete(address);
  if (lastRequests.has(ip)) return json(res, 429, { error: 'Подожди немного перед следующим запросом.' });
  lastRequests.set(ip, now);
  let body = '';
  try {
    for await (const chunk of req) { body += chunk; if (Buffer.byteLength(body) > 20_000) return json(res, 413, { error: 'Слишком большой запрос.' }); }
    const data = JSON.parse(body);
    if (!data || typeof data !== 'object' || !['name', 'world', 'scenario', 'text'].every(k => typeof data[k] === 'string' && data[k].trim() && data[k].length <= 2000)) return json(res, 400, { error: 'Не хватает данных для генерации.' });
    const model = process.env.GEMINI_MODEL || 'gemini-2.5-flash';
    if (!/^[a-zA-Z0-9._-]+$/.test(model)) return json(res, 500, { error: 'Неверная настройка модели.' });
    const prompt = `Ты создаёшь ленту вымышленной социальной сети в интерактивной истории. Напиши 5 коротких разных постов на русском от разных вымышленных аккаунтов, реагирующих на пост игрока и сценарий. У каждого свой взгляд и манера речи. Не управляй действиями игрока и не выдавай примеры за реальные новости. Верни только JSON-массив объектов с полями name, username, text.\nИмя игрока: ${data.name}\nМир: ${data.world}\nСценарий: ${data.scenario}\nПост игрока: ${data.text}`;
    const response = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, { method: 'POST', headers: { 'Content-Type': 'application/json', 'x-goog-api-key': process.env.GEMINI_API_KEY }, body: JSON.stringify({ contents: [{ parts: [{ text: prompt }] }], generationConfig: { responseMimeType: 'application/json' } }), signal: AbortSignal.timeout(45_000) });
    if (!response.ok) return json(res, response.status === 429 ? 429 : 502, { error: response.status === 429 ? 'Лимит Gemini исчерпан. Попробуй позже.' : 'Gemini не смог ответить. Проверь ключ и доступность модели на сервере.' });
    const result = await response.json();
    const text = result.candidates?.[0]?.content?.parts?.map(part => part.text || '').join('');
    const posts = JSON.parse(text);
    if (!Array.isArray(posts)) throw new Error('Invalid response');
    const clean = posts.slice(0, 15).filter(p => p && ['name', 'username', 'text'].every(k => typeof p[k] === 'string' && p[k].trim())).map(p => ({ name: p.name.slice(0, 60), username: p.username.replace(/^@+/, '').slice(0, 40), text: p.text.slice(0, 2000), color: '#dce8d7', generated: true }));
    if (!clean.length) throw new Error('Empty response');
    return json(res, 200, { posts: clean });
  } catch { return json(res, 502, { error: 'Не удалось получить ответ Gemini. Попробуй позже.' }); }
}
http.createServer((req, res) => {
  const url = new URL(req.url, 'http://localhost');
  if (url.pathname === '/api/generate' && req.method === 'POST') return generate(req, res);
  const files = { '/': 'index.html', '/style.css': 'style.css', '/app.js': 'app.js', '/assets/world.jpg': 'assets/world.jpg' };
  const file = files[url.pathname];
  if (!file || req.method !== 'GET') { res.writeHead(404); return res.end('Not found'); }
  fs.readFile(path.join(root, file), (err, data) => {
    if (err) { res.writeHead(500); return res.end('Server error'); }
    res.writeHead(200, { 'Content-Type': types[path.extname(file)], 'X-Content-Type-Options': 'nosniff' }); res.end(data);
  });
}).listen(process.env.PORT || 3000, '0.0.0.0', () => console.log('Kazahstagram is running'));
