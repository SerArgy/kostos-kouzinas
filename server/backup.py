# Κόστος Κουζίνας — αυτόματο αντίγραφο ασφαλείας
# Διαβάζει όλα τα δεδομένα από το Supabase και τα σώζει στον φάκελο backups/
# σε μορφή που η εφαρμογή μπορεί να φορτώσει (Άλλα → Δεδομένα → Φόρτωσε αντίγραφο).
import json, os, sys, urllib.request, datetime, glob

URL = os.environ.get('SUPABASE_URL', 'https://ompjpwgijhstfoafojzq.supabase.co').rstrip('/')
KEY = os.environ.get('SUPABASE_SECRET_KEY', '').strip()
KEEP = 40  # πόσα αντίγραφα κρατάμε ανά ομάδα (~4 μήνες)
if not KEY:
    sys.exit('Λείπει το SUPABASE_SECRET_KEY (GitHub → Settings → Secrets → Actions)')

def fetch(table):
    rows, start, step = [], 0, 1000
    while True:
        req = urllib.request.Request(f'{URL}/rest/v1/{table}?select=*&order=id',
            headers={'apikey': KEY, 'Range-Unit': 'items', 'Range': f'{start}-{start+step-1}', 'Accept': 'application/json'})
        with urllib.request.urlopen(req, timeout=60) as r:
            part = json.loads(r.read().decode('utf-8'))
        rows += part
        if len(part) < step:
            return rows
        start += step

ws = fetch('workspaces')
def fetch_opt(t):
    try:
        return [r for r in fetch(t) if not r.get('deleted')]
    except Exception as e:  # ο πίνακας μπορεί να μην υπάρχει ακόμα
        print(f'(παράλειψη {t}: {e})')
        return []
data = {t: [r for r in fetch(t) if not r.get('deleted')] for t in ['shops', 'categories', 'suppliers', 'expenses', 'revenue']}
data.update({t: fetch_opt(t) for t in ['recipes', 'menu_items', 'transfers', 'breakfast', 'stock_counts']})
today = datetime.date.today().isoformat()
os.makedirs('backups', exist_ok=True)
for w in ws:
    mine = lambda t: [r for r in data[t] if r['workspace_id'] == w['id']]
    out = {
        'app': 'kitchen-cost', 'v': 3, 'workspace': w['name'], 'date': today,
        'shops': [{'id': r['id'], 'name': r['name'], **(r.get('config') or {})} for r in mine('shops')],
        'cats': [{'id': r['id'], 'name': r['name']} for r in mine('categories')],
        'sups': [{'id': r['id'], 'name': r['name'], 'phone': r.get('phone') or '', 'email': r.get('email') or '', 'note': r.get('note') or ''} for r in mine('suppliers')],
        'expenses': [{'id': r['id'], 'date': r['date'], 'code': r.get('code') or '', 'desc': r['descr'], 'qty': float(r['qty']),
                      'price': float(r['price']), 'unit': r.get('unit') or '', 'catId': r.get('category_id'), 'shopId': r.get('shop_id'),
                      'supId': r.get('supplier_id'), 'photo': r.get('photo_path')} for r in mine('expenses')],
        'revenue': [{'id': r['id'], 'date': r['date'], 'shopId': r['shop_id'], 'amount': float(r['amount'])} for r in mine('revenue')],
        'recipes': [{'id': r['id'], 'name': r['name'], **{'shopId': None, 'cat': '', 'portions': 1, 'ings': [], 'targetFc': 30, 'vat': 13, 'menuPrice': None, 'notes': ''}, **(r.get('data') or {})} for r in mine('recipes')],
        'menu': [{'id': r['id'], 'shopId': r['shop_id'], 'code': r.get('code') or '', 'name': r['name'], 'price': float(r['price'])} for r in mine('menu_items')],
        'transfers': [{'id': r['id'], 'shopId': r['shop_id'], 'date': r['date'], 'itemId': r.get('item_id'), 'name': r.get('name') or '', 'qty': float(r['qty']), 'price': float(r['price'])} for r in mine('transfers')],
        'bfast': [{'id': r['id'], 'shopId': r['shop_id'], 'date': r['date'], 'guests': int(r['guests'])} for r in mine('breakfast')],
        'stock': [{'id': r['id'], 'shopId': r['shop_id'], 'date': r['date'], 'lines': (r.get('data') or {}).get('lines') or [], 'note': (r.get('data') or {}).get('note') or ''} for r in mine('stock_counts')],
    }
    tag = w['id'][:8]
    path = f'backups/{today}_{tag}.json'
    with open(path, 'w', encoding='utf-8') as f:
        json.dump(out, f, ensure_ascii=False, indent=1)
    print(f"✓ {w['name']}: {len(out['shops'])} μαγαζιά, {len(out['expenses'])} αγορές, {len(out['revenue'])} τζίροι → {path}")
    for old in sorted(glob.glob(f'backups/*_{tag}.json'))[:-KEEP]:
        os.remove(old)
if not ws:
    print('Δεν υπάρχουν ακόμα ομάδες — η βάση πάντως «ξύπνησε».')
