# Αρχεία για δική σου εγκατάσταση

Αυτός ο φάκελος χρειάζεται μόνο αν στήνεις **δική σου, ανεξάρτητη** εγκατάσταση της εφαρμογής (Fork + δικό σου Supabase).
Για απλή χρήση, άνοιξε την εφαρμογή και φτιάξε λογαριασμό — δεν χρειάζεσαι τίποτα από εδώ.

| Αρχείο | Πού πάει |
| --- | --- |
| `supabase_olokliro.sql` | Supabase → SQL Editor → Run (ξανατρέχει με ασφάλεια μετά από ενημερώσεις) |
| `read-invoice.ts` | Supabase → Edge Functions → `read-invoice` (Verify JWT: off, secret `SB_SECRET_KEY`) |
| `notify.ts` | Supabase → Edge Functions → `notify` (προαιρετικό, για ειδοποιήσεις) |
| `config.example.js` | Αντέγραψέ το ως `config.js` στη ρίζα του fork, με τα δικά σου στοιχεία |
| `notify.yml` | `.github/workflows/notify.yml` (προαιρετικό) |
| `backup.py`, `backup.yml` | Ιδιωτικό αποθετήριο για αντίγραφα ασφαλείας (προαιρετικό) |

**Ποτέ** μη βάλεις το Secret key (`sb_secret_…`) ή κλειδιά AI σε αρχείο του αποθετηρίου — μόνο στα Secrets του Supabase / GitHub.
