import http from 'node:http';
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.dirname(fileURLToPath(import.meta.url));
const envPath = path.join(ROOT, '.env');
if (existsSync(envPath)) {
  for (const line of readFileSync(envPath, 'utf8').split(/\r?\n/)) {
    const match = /^\s*([A-Z_][A-Z0-9_]*)\s*=\s*(.*?)\s*$/.exec(line);
    if (match && process.env[match[1]] === undefined) {
      process.env[match[1]] = match[2].replace(/^(["'])(.*)\1$/, '$2');
    }
  }
}

const env = process.env;
const PORT = Number(env.PORT) || 3000;
const MUSIC_API_KEY = env.MUSIC_API_KEY || '';
const MUSIC_API_URL = env.MUSIC_API_URL || 'https://api.elevenlabs.io/v1/music';
const MUSIC_API_KEY_HEADER = env.MUSIC_API_KEY_HEADER || 'xi-api-key';
const SONG_LENGTH_MS = Math.min(180000, Math.max(15000, Number(env.SONG_LENGTH_MS) || 90000));
const RATE_LIMIT_PER_HOUR = Number(env.RATE_LIMIT_PER_HOUR) || 3;
const TRUST_PROXY = env.TRUST_PROXY === '1';

const HOUR = 60 * 60 * 1000;
const MAX_BODY = 16 * 1024;
const MAX_LYRICS = 3000;
const MAX_AUDIO = 25 * 1024 * 1024;

const STYLES = {
  pop: 'modern Arabic pop, catchy chorus, bright synths, energetic drums',
  khaleeji: 'Gulf Arabic style, traditional rhythm, oud and percussion, warm vocals',
  ballad: 'emotional Arabic ballad, piano and strings, soft expressive vocals',
  hiphop: 'Arabic hip hop, rhythmic delivery, heavy bass and drums',
};

class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}
const fail = (status, message) => new HttpError(status, message);

function sendJson(res, status, obj) {
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
  res.end(JSON.stringify(obj));
}

function readJson(req, limit) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    let tooBig = false;
    req.on('data', (chunk) => {
      if (tooBig) return;
      size += chunk.length;
      if (size > limit) {
        tooBig = true;
        reject(fail(413, 'حجم الطلب أكبر من المسموح.'));
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (tooBig) return;
      try {
        const value = JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');
        resolve(value && typeof value === 'object' ? value : {});
      } catch {
        reject(fail(400, 'تعذّر قراءة البيانات المرسلة.'));
      }
    });
    req.on('error', reject);
  });
}

// حد بسيط في الذاكرة لكل عنوان IP، لأن توليد الأغنية مكلف
const hits = new Map();
function checkRate(req) {
  const forwarded = TRUST_PROXY ? String(req.headers['x-forwarded-for'] || '').split(',')[0].trim() : '';
  const key = forwarded || req.socket.remoteAddress || 'unknown';
  const now = Date.now();
  const recent = (hits.get(key) || []).filter((t) => now - t < HOUR);
  if (recent.length >= RATE_LIMIT_PER_HOUR) {
    hits.set(key, recent);
    throw fail(429, `وصلت إلى الحد المسموح (${RATE_LIMIT_PER_HOUR} أغانٍ في الساعة). حاول لاحقًا.`);
  }
  recent.push(now);
  hits.set(key, recent);
}
setInterval(() => {
  const now = Date.now();
  for (const [key, times] of hits) {
    if (!times.some((t) => now - t < HOUR)) hits.delete(key);
  }
}, 10 * 60 * 1000).unref();

function cleanLyrics(value) {
  // إزالة محارف التحكم غير المرئية، وفحص الطول
  const text = String(value ?? '').replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g, '').trim();
  if (text.length < 5) throw fail(400, 'اكتب كلمات الأغنية (5 أحرف على الأقل).');
  if (text.length > MAX_LYRICS) throw fail(400, `الكلمات يجب ألا تتجاوز ${MAX_LYRICS} حرف.`);
  return text;
}

function styleOf(key) {
  return typeof key === 'string' && Object.hasOwn(STYLES, key) ? key : 'pop';
}

function buildPrompt(lyrics, styleKey) {
  return (
    `Arabic song with sung vocals in Arabic. Style: ${STYLES[styleKey]}. ` +
    `Sing these lyrics clearly with a memorable melody and a full arrangement:\n${lyrics}`
  );
}

function providerError(status) {
  console.error(`[music] HTTP ${status}`);
  if (status === 401 || status === 403) return fail(502, 'مفتاح خدمة الموسيقى غير صالح أو غير مفعّل.');
  if (status === 429) return fail(429, 'خدمة الموسيقى مشغولة أو تجاوزت الحد. حاول لاحقًا.');
  if (status === 400 || status === 422) return fail(422, 'رفضت الخدمة الكلمات أو الطلب. عدّل النص وأعد المحاولة.');
  return fail(502, 'حدث خطأ في خدمة الموسيقى. حاول مرة أخرى.');
}

async function generateSong(lyrics, styleKey) {
  let res;
  try {
    res = await fetch(MUSIC_API_URL, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Accept: 'audio/mpeg',
        [MUSIC_API_KEY_HEADER]: MUSIC_API_KEY,
      },
      body: JSON.stringify({
        prompt: buildPrompt(lyrics, styleKey),
        music_length_ms: SONG_LENGTH_MS,
      }),
      signal: AbortSignal.timeout(330_000),
    });
  } catch {
    throw fail(502, 'تعذّر الوصول إلى خدمة الموسيقى. حاول لاحقًا.');
  }
  if (!res.ok) throw providerError(res.status);

  const buffer = Buffer.from(await res.arrayBuffer());
  if (!buffer.length || buffer.length > MAX_AUDIO) {
    throw fail(502, 'الملف الصوتي الذي أعادته الخدمة غير صالح.');
  }
  return `data:audio/mpeg;base64,${buffer.toString('base64')}`;
}

async function handleApi(req, res, url) {
  if (req.method === 'GET' && url.pathname === '/api/status') {
    return sendJson(res, 200, {
      configured: Boolean(MUSIC_API_KEY),
      styles: Object.keys(STYLES),
      lengthMs: SONG_LENGTH_MS,
    });
  }

  if (req.method === 'POST' && url.pathname === '/api/songs') {
    if (!MUSIC_API_KEY) {
      throw fail(503, 'الخدمة غير مفعّلة بعد: اضبط MUSIC_API_KEY في متغيرات البيئة.');
    }
    checkRate(req);
    const body = await readJson(req, MAX_BODY);
    const lyrics = cleanLyrics(body.lyrics);
    const audio = await generateSong(lyrics, styleOf(body.style));
    return sendJson(res, 200, { audio });
  }

  throw fail(404, 'المسار غير موجود.');
}

const server = http.createServer(async (req, res) => {
  res.setHeader('X-Content-Type-Options', 'nosniff');
  try {
    const url = new URL(req.url, 'http://localhost');
    if (url.pathname.startsWith('/api/')) return await handleApi(req, res, url);
    throw fail(404, 'المسار غير موجود.');
  } catch (err) {
    if (err instanceof HttpError) return sendJson(res, err.status, { error: err.message });
    console.error('[server]', err?.message || err);
    return sendJson(res, 500, { error: 'حدث خطأ غير متوقع في الخادم.' });
  }
});

server.listen(PORT, () => {
  console.log(`خادم الأغاني يعمل على المنفذ ${PORT}`);
  if (!MUSIC_API_KEY) console.warn('تنبيه: MUSIC_API_KEY غير مضبوط، توليد الأغاني معطّل.');
});
