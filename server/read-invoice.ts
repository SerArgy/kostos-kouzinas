// Κόστος Κουζίνας — διαβάζει φωτογραφία τιμολογίου με AI (Gemini, Claude ή OpenAI)
// Supabase → Edge Functions → read-invoice   (Verify JWT: ΚΛΕΙΣΤΟ — ο έλεγχος γίνεται εδώ μέσα)
// Secrets: SB_SECRET_KEY (για να βρει το κλειδί της ομάδας)
// Προαιρετικά: GEMINI_API_KEY + GEMINI_SHARED_WS (κοινό κλειδί για συγκεκριμένες ομάδες ή «all»)

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-supabase-api-version',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });

const PROMPT = (suppliers: string[]) => `Είσαι λογιστής κουζίνας. Διάβασε αυτό το ελληνικό τιμολόγιο / δελτίο αποστολής αγορών και επέστρεψε ΜΟΝΟ JSON (χωρίς άλλο κείμενο):
{
  "supplier": "επωνυμία προμηθευτή ή null",
  "date": "YYYY-MM-DD ή null",
  "invoice_no": "αριθμός παραστατικού ή null",
  "net_total": αριθμός (καθαρή αξία χωρίς ΦΠΑ) ή null,
  "lines": [ { "code": "κωδικός είδους ή κενό", "desc": "περιγραφή όπως γράφεται", "qty": αριθμός, "unit": "κιλ|γρ|λτ|τεμ|κιβ", "price": αριθμός, "total": αριθμός } ]
}
Κανόνες:
- "price" = καθαρή τιμή μονάδας ΧΩΡΙΣ ΦΠΑ, μετά από τυχόν έκπτωση. Αν φαίνεται μόνο η αξία γραμμής, price = total / qty.
- "total" = καθαρή αξία γραμμής χωρίς ΦΠΑ.
- Αριθμοί με τελεία για δεκαδικά (π.χ. 12.5), χωρίς σύμβολο €.
- Μονάδες: ΚΙΛ/KG/κιλά → "κιλ", ΓΡ → "γρ", ΤΕΜ/ΤΜΧ/τεμάχια → "τεμ", ΛΙΤ/LT → "λτ", ΚΙΒ/κβ → "κιβ".
- ΜΗΝ βάζεις γραμμές για ΦΠΑ, μεταφορικά, σύνολα, εκπτώσεις συνόλου ή προηγούμενο υπόλοιπο.
- Αν κάτι δεν διαβάζεται, άφησέ το κενό αντί να το μαντέψεις.
${suppliers.length ? `- Γνωστοί προμηθευτές (αν ταιριάζει, γράψε το όνομα ακριβώς έτσι): ${suppliers.join(', ')}` : ''}`;

type Provider = 'gemini' | 'anthropic' | 'openai';
const MODELS: Record<Provider, string[]> = {
  gemini: ['gemini-3.8-flash', 'gemini-3.6-flash', 'gemini-3.5-flash-lite', 'gemini-3.1-flash-lite', 'gemini-2.5-flash-lite'],
  anthropic: ['claude-haiku-5-5', 'claude-sonnet-5-5'],
  openai: ['gpt-6-luna', 'gpt-6.1-terra', 'gpt-5.4-mini', 'gpt-4o-mini'],
};
const NAMES: Record<Provider, string> = { gemini: 'Gemini', anthropic: 'Claude', openai: 'OpenAI' };

// Μία κλήση σε ένα μοντέλο. Επιστρέφει { ok, text } ή { status, msg }
async function callModel(p: Provider, key: string, model: string, prompt: string, image: string, mime: string) {
  let r: Response, j: any;
  if (p === 'gemini') {
    r = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'x-goog-api-key': key },
      body: JSON.stringify({
        contents: [{ parts: [{ text: prompt }, { inlineData: { mimeType: mime, data: image } }] }],
        generationConfig: { temperature: 0, responseMimeType: 'application/json' },
      }),
    });
    j = await r.json().catch(() => ({}));
    if (r.ok) return { ok: true, text: (j.candidates?.[0]?.content?.parts ?? []).map((x: any) => x.text ?? '').join('') };
  } else if (p === 'anthropic') {
    r = await fetch('https://api.anthropic.com/v1/messages', {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'x-api-key': key, 'anthropic-version': '2023-06-01' },
      body: JSON.stringify({
        model, max_tokens: 8000, temperature: 0,
        messages: [{ role: 'user', content: [
          { type: 'image', source: { type: 'base64', media_type: mime, data: image } },
          { type: 'text', text: prompt },
        ] }],
      }),
    });
    j = await r.json().catch(() => ({}));
    if (r.ok) return { ok: true, text: (j.content ?? []).filter((c: any) => c.type === 'text').map((c: any) => c.text).join('') };
  } else {
    r = await fetch('https://api.openai.com/v1/responses', {
      method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${key}` },
      body: JSON.stringify({
        model,
        input: [{ role: 'user', content: [
          { type: 'input_text', text: prompt },
          { type: 'input_image', image_url: `data:${mime};base64,${image}` },
        ] }],
        text: { format: { type: 'json_object' } },
      }),
    });
    j = await r.json().catch(() => ({}));
    if (r.ok) return { ok: true, text: j.output_text ?? (j.output ?? []).flatMap((o: any) => o.content ?? []).filter((c: any) => c.type === 'output_text').map((c: any) => c.text).join('') };
  }
  const msg = j?.error?.message ?? `HTTP ${r.status}`;
  const code = `${j?.error?.code ?? ''} ${j?.error?.type ?? ''} ${msg}`;
  // Τέλος υπολοίπου: Claude → 400 «credit balance is too low», OpenAI → 429 «insufficient_quota»
  const credit = p !== 'gemini' && /credit balance|insufficient_quota|exceeded your current quota|billing/i.test(code);
  return { ok: false, status: r.status, msg, credit };
}

// Έλεγχος ότι ένα κλειδί δουλεύει
async function checkKey(p: Provider, key: string) {
  const r = p === 'gemini'
    ? await fetch('https://generativelanguage.googleapis.com/v1beta/models?pageSize=1', { headers: { 'x-goog-api-key': key } })
    : p === 'anthropic'
      ? await fetch('https://api.anthropic.com/v1/models?limit=1', { headers: { 'x-api-key': key, 'anthropic-version': '2023-06-01' } })
      : await fetch('https://api.openai.com/v1/models', { headers: { Authorization: `Bearer ${key}` } });
  if (r.ok) return null;
  const j = await r.json().catch(() => ({}));
  return j.error?.message ?? `HTTP ${r.status}`;
}

const parseJSON = (txt: string) => {
  const s = txt.replace(/^\s*```(?:json)?/i, '').replace(/```\s*$/, '').trim();
  const a = s.indexOf('{'), b = s.lastIndexOf('}');
  return JSON.parse(a >= 0 && b > a ? s.slice(a, b + 1) : s);
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return json({ error: 'Μόνο POST' }, 405);
  try {
    // 1) Μόνο συνδεδεμένοι χρήστες της εφαρμογής
    const base = Deno.env.get('SUPABASE_URL');
    const who = await fetch(`${base}/auth/v1/user`, { headers: { authorization: req.headers.get('authorization') ?? '', apikey: req.headers.get('apikey') ?? '' } });
    if (!who.ok) return json({ error: 'Χρειάζεται σύνδεση στην εφαρμογή' }, 401);
    const user = await who.json();
    const body = await req.json();

    // 1β) Έλεγχος νέου κλειδιού από τις ρυθμίσεις
    if (body.action === 'check') {
      const p = (['gemini', 'anthropic', 'openai'].includes(body.provider) ? body.provider : 'gemini') as Provider;
      const k = String(body.key ?? '').trim();
      if (!k) return json({ error: 'Κενό κλειδί' }, 400);
      const err = await checkKey(p, k);
      return err ? json({ error: `Το κλειδί ${NAMES[p]} δεν δουλεύει: ${err}` }, 400) : json({ ok: true });
    }

    // 2) Το κλειδί AI της ομάδας
    const SECRET = Deno.env.get('SB_SECRET_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
    const ws = String(body.ws ?? '');
    let key = '', provider: Provider = 'gemini';
    if (SECRET && ws) {
      const h = { apikey: SECRET };
      const mem = await (await fetch(`${base}/rest/v1/members?select=user_id&workspace_id=eq.${encodeURIComponent(ws)}&user_id=eq.${user.id}`, { headers: h })).json().catch(() => []);
      if (!Array.isArray(mem) || !mem.length) return json({ error: 'Δεν είσαι μέλος αυτής της ομάδας' }, 403);
      const rows = await (await fetch(`${base}/rest/v1/workspace_keys?select=*&workspace_id=eq.${encodeURIComponent(ws)}`, { headers: h })).json().catch(() => []);
      if (Array.isArray(rows) && rows[0]?.gemini_key) {
        key = String(rows[0].gemini_key);
        provider = (['gemini', 'anthropic', 'openai'].includes(rows[0].provider) ? rows[0].provider : 'gemini') as Provider;
      }
    }
    const shared = (Deno.env.get('GEMINI_SHARED_WS') ?? '').split(',').map((s) => s.trim()).filter(Boolean);
    if (!key && (shared.includes('all') || shared.includes(ws))) { key = Deno.env.get('GEMINI_API_KEY') ?? ''; provider = 'gemini'; }
    if (!key) return json({ error: 'Η ομάδα σου δεν έχει ακόμα κλειδί AI. Ο διαχειριστής το βάζει στο Άλλα → Λογαριασμός & ομάδα.', code: 'nokey' }, 412);

    // 3) Η φωτογραφία
    const { image, mime, suppliers } = body;
    if (!image) return json({ error: 'Δεν στάλθηκε φωτογραφία' }, 400);
    if (image.length > 10_000_000) return json({ error: 'Η φωτογραφία είναι πολύ μεγάλη' }, 413);
    const prompt = PROMPT(Array.isArray(suppliers) ? suppliers.slice(0, 200) : []);

    // 4) Δοκιμάζει τα μοντέλα του παρόχου: ξαναδοκιμάζει όταν έχει φόρτο, αλλάζει μοντέλο όταν δεν υπάρχει / έφτασε όριο
    const started = Date.now();
    const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));
    let last = '', busy = 0, quota = 0, auth = false, credit = false;
    outer: for (const m of MODELS[provider]) {
      for (let attempt = 0; attempt < 2; attempt++) {
        if (Date.now() - started > 55_000) break outer;
        const res = await callModel(provider, key, m, prompt, image, mime || 'image/jpeg');
        if (res.ok) {
          try { return json({ ok: true, provider, model: m, ...parseJSON(res.text ?? '') }); }
          catch (_) { last = 'μη έγκυρη απάντηση'; continue; }
        }
        last = res.msg ?? '';
        const st = res.status ?? 0;
        if (res.credit) { credit = true; break outer; }
        if (st === 401 || st === 403) { auth = true; break outer; }
        if (st >= 500 || st === 529) { busy++; await wait(1200); continue; }
        if (st === 429) quota++;
        continue outer; // 404 / 400 / 429 → επόμενο μοντέλο
      }
    }
    const N = NAMES[provider];
    if (credit) return json({ error: `Τελείωσαν τα credits του λογαριασμού ${N}. Βάλε credits στη σελίδα χρέωσης του ${N}, ή άλλαξε σε δωρεάν Gemini.`, code: 'nocredit', provider }, 402);
    if (auth) return json({ error: `Το κλειδί ${N} της ομάδας δεν γίνεται δεκτό (${last}). Ο διαχειριστής να το ελέγξει.` }, 401);
    if (busy && !quota) return json({ error: `Το ${N} έχει πολύ φόρτο αυτή τη στιγμή. Δοκίμασε ξανά σε 1–2 λεπτά.` }, 503);
    if (quota) return json({ error: `Εξαντλήθηκε προσωρινά το όριο (ή το υπόλοιπο) του λογαριασμού ${N}. Δοκίμασε σε λίγο ή έλεγξε τη χρέωση.` }, 429);
    return json({ error: `${N}: ${last}` }, 502);
  } catch (e) {
    return json({ error: String((e as Error)?.message ?? e) }, 500);
  }
});
