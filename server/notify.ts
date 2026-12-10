// Κόστος Κουζίνας — αποστολή ειδοποιήσεων push
// Supabase → Edge Functions → notify   (Verify JWT: ΚΛΕΙΣΤΟ — ο έλεγχος γίνεται εδώ μέσα)
// Secrets που χρειάζεται: VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, NOTIFY_TOKEN, SB_SECRET_KEY
import webpush from 'npm:web-push@3.6.7';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-supabase-api-version',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });

const BASE = Deno.env.get('SUPABASE_URL')!;
const SECRET = Deno.env.get('SB_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
const db = (path: string, init: RequestInit = {}) =>
  fetch(`${BASE}/rest/v1/${path}`, { ...init, headers: { apikey: SECRET, 'Content-Type': 'application/json', ...(init.headers ?? {}) } });

type Sub = { id: string; workspace_id: string; user_id: string; endpoint: string; p256dh: string; auth: string; prefs: Record<string, unknown> };

// Επιστρέφει true αν το κλειδί είναι καινούριο (δεν έχει σταλεί ξανά)
async function firstTime(key: string, ws: string | null) {
  const r = await db('notif_log', { method: 'POST', headers: { Prefer: 'resolution=ignore-duplicates,return=representation' }, body: JSON.stringify({ key, workspace_id: ws }) });
  if (!r.ok) return true;
  const rows = await r.json().catch(() => []);
  return Array.isArray(rows) && rows.length > 0;
}

function wants(s: Sub, type: string, pct: number) {
  const p = s.prefs ?? {};
  if (type === 'test') return true;
  if (p[type] === false) return false;
  if (type === 'price') return pct >= Number(p.priceMin ?? 10);
  return true;
}

async function sendAll(subs: Sub[], payload: Record<string, unknown>) {
  let sent = 0;
  const msg = JSON.stringify(payload);
  await Promise.all(subs.map(async (s) => {
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, msg, { TTL: 60 * 60 * 24 });
      sent++;
    } catch (e) {
      const code = (e as { statusCode?: number }).statusCode;
      if (code === 404 || code === 410) await db(`push_subs?id=eq.${encodeURIComponent(s.id)}`, { method: 'DELETE' });
    }
  }));
  return sent;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return json({ error: 'Μόνο POST' }, 405);
  try {
    const pub = Deno.env.get('VAPID_PUBLIC_KEY'), priv = Deno.env.get('VAPID_PRIVATE_KEY');
    if (!pub || !priv || !SECRET) return json({ error: 'Λείπουν secrets (VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, SB_SECRET_KEY)' }, 500);
    webpush.setVapidDetails('https://serargy.github.io/kostos-kouzinas/', pub, priv);
    const b = await req.json();

    // 1) Νέα έκδοση — από το GitHub, με το μυστικό NOTIFY_TOKEN
    if (b.action === 'version') {
      if (!b.token || b.token !== Deno.env.get('NOTIFY_TOKEN')) return json({ error: 'Λάθος token' }, 401);
      const v = String(b.version ?? '').slice(0, 20);
      if (!(await firstTime(`version:${v}`, null))) return json({ ok: true, skipped: 'already sent' });
      const subs: Sub[] = await (await db('push_subs?select=*')).json();
      const sent = await sendAll(subs.filter((s) => wants(s, 'version', 0)), {
        title: `🎉 Νέα έκδοση ${v}`, body: 'Άνοιξε την εφαρμογή και πάτα «Ενημέρωση».', url: './', tag: 'version',
      });
      return json({ ok: true, sent });
    }

    // 2) Από την εφαρμογή — μόνο συνδεδεμένα μέλη της ομάδας
    const who = await fetch(`${BASE}/auth/v1/user`, { headers: { authorization: req.headers.get('authorization') ?? '', apikey: req.headers.get('apikey') ?? '' } });
    if (!who.ok) return json({ error: 'Χρειάζεται σύνδεση' }, 401);
    const user = await who.json();
    const ws = String(b.ws ?? '');
    const mem = await (await db(`members?select=user_id&workspace_id=eq.${encodeURIComponent(ws)}&user_id=eq.${user.id}`)).json();
    if (!Array.isArray(mem) || !mem.length) return json({ error: 'Δεν είσαι μέλος της ομάδας' }, 403);

    const type = String(b.type ?? 'test'), pct = Number(b.pct ?? 0);
    let subs: Sub[] = await (await db(`push_subs?select=*&workspace_id=eq.${encodeURIComponent(ws)}`)).json();
    if (type === 'test') subs = subs.filter((s) => s.user_id === user.id);
    else {
      if (b.key && !(await firstTime(String(b.key).slice(0, 200), ws))) return json({ ok: true, skipped: 'already sent' });
      if (b.exclude) subs = subs.filter((s) => s.endpoint !== b.exclude);
    }
    const sent = await sendAll(subs.filter((s) => wants(s, type, pct)), {
      title: String(b.title ?? 'Κόστος Κουζίνας').slice(0, 120), body: String(b.body ?? '').slice(0, 400), url: String(b.url ?? './'), tag: type,
    });
    return json({ ok: true, sent });
  } catch (e) {
    return json({ error: String((e as Error)?.message ?? e) }, 500);
  }
});
