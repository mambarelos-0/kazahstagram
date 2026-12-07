// Deploy with gateway JWT verification disabled: this function verifies the user with Supabase Auth itself.
const allowedOrigin = 'https://mambarelos-0.github.io';
const cors = {
  'Access-Control-Allow-Origin': allowedOrigin,
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Vary': 'Origin',
};
function reply(status: number, value: unknown) {
  return new Response(JSON.stringify(value), { status, headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } });
}
Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return reply(405, { error: 'Метод не поддерживается.' });
  const url = Deno.env.get('SUPABASE_URL');
  const anon = Deno.env.get('SUPABASE_ANON_KEY');
  const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const gemini = Deno.env.get('GEMINI_API_KEY');
  if (!url || !anon || !service || !gemini) return reply(503, { error: 'Сервер не настроен. Проверь секреты функции в Supabase.' });
  const authorization = req.headers.get('Authorization') || '';
  if (!/^Bearer [\w.-]+$/.test(authorization)) return reply(401, { error: 'Войди в аккаунт, чтобы использовать нейросеть.' });
  try {
    const userResponse = await fetch(`${url}/auth/v1/user`, { headers: { apikey: anon, Authorization: authorization } });
    if (!userResponse.ok) return reply(401, { error: 'Сессия истекла. Войди снова.' });
    const user = await userResponse.json();
    if (!user.id || user.is_anonymous) return reply(403, { error: 'Нужен аккаунт игрока.' });
    const contentLength = Number(req.headers.get('content-length') || 0);
    if (contentLength > 20_000) return reply(413, { error: 'Слишком большой запрос.' });
    const text = await req.text();
    if (new TextEncoder().encode(text).length > 20_000) return reply(413, { error: 'Слишком большой запрос.' });
    let data;
    try { data = JSON.parse(text); } catch { return reply(400, { error: 'Неверный запрос.' }); }
    if (!data || typeof data !== 'object' || !['name', 'world', 'scenario', 'text'].every(k => typeof data[k] === 'string' && data[k].trim() && data[k].length <= 2000)) return reply(400, { error: 'Не хватает данных для генерации.' });
    const limit = await fetch(`${url}/rest/v1/rpc/kazahstagram_claim_generation`, { method: 'POST', headers: { apikey: service, Authorization: `Bearer ${service}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ player_id: user.id }) });
    if (!limit.ok) return reply(503, { error: 'Ограничитель запросов не настроен. Выполни SQL из инструкции.' });
    if (await limit.json() !== true) return reply(429, { error: 'Подожди минуту или попробуй завтра: достигнут лимит генераций.' });
    const model = Deno.env.get('GEMINI_MODEL') || 'gemini-2.5-flash';
    if (!/^[a-zA-Z0-9._-]+$/.test(model)) return reply(503, { error: 'Неверная настройка модели Gemini.' });
    const prompt = `Ты создаёшь ленту вымышленной социальной сети в интерактивной истории. Напиши 5 коротких разных постов на русском от разных вымышленных аккаунтов, реагирующих на пост игрока и сценарий. У каждого свой взгляд и манера речи. Не управляй действиями игрока и не выдавай примеры за реальные новости. Верни только JSON-массив объектов с полями name, username, text.\nИмя игрока: ${data.name}\nМир: ${data.world}\nСценарий: ${data.scenario}\nПост игрока: ${data.text}`;
    const response = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, { method: 'POST', headers: { 'Content-Type': 'application/json', 'x-goog-api-key': gemini }, body: JSON.stringify({ contents: [{ parts: [{ text: prompt }] }], generationConfig: { responseMimeType: 'application/json' } }), signal: AbortSignal.timeout(45_000) });
    if (!response.ok) return reply(response.status === 429 ? 429 : 502, { error: response.status === 429 ? 'Лимит Gemini исчерпан. Попробуй позже.' : 'Gemini не ответил. Проверь ключ и доступность модели.' });
    const result = await response.json();
    const answer = result.candidates?.[0]?.content?.parts?.map((part: { text?: string }) => part.text || '').join('');
    const posts = JSON.parse(answer);
    if (!Array.isArray(posts)) throw new Error('Invalid response');
    const clean = posts.slice(0, 15).filter(p => p && ['name', 'username', 'text'].every(k => typeof p[k] === 'string' && p[k].trim())).map(p => ({ name: p.name.slice(0, 60), username: p.username.replace(/^@+/, '').slice(0, 40), text: p.text.slice(0, 2000), color: '#dce8d7', generated: true }));
    if (!clean.length) throw new Error('Empty response');
    return reply(200, { posts: clean });
  } catch { return reply(502, { error: 'Не удалось связаться с сервером нейросети. Попробуй позже.' }); }
});
