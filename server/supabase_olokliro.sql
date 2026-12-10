-- =====================================================
--  Κόστος Κουζίνας — ΟΛΟΚΛΗΡΗ εγκατάσταση βάσης (έκδοση 1.7)
--  Για καινούριο project Supabase. Μπορεί να ξανατρέξει με ασφάλεια μετά από ενημέρωση: δεν σβήνει δεδομένα.
--  Επικόλλησέ το ΟΛΟ στο Supabase → SQL Editor → Run.
-- =====================================================

-- ===================== supabase_vima4.sql =====================
-- =====================================================
--  Κόστος Κουζίνας — Βήμα 4: πίνακες και ασφάλεια
--  Επικόλλησέ το ΟΛΟ στο Supabase → SQL Editor → Run
-- =====================================================

-- ---------- Ομάδα (εσύ + όποιον προσκαλέσεις) ----------
create table if not exists public.workspaces (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  created_by  uuid not null default auth.uid() references auth.users(id) on delete cascade,
  created_at  timestamptz not null default now()
);

create table if not exists public.members (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id      uuid not null references auth.users(id) on delete cascade,
  role         text not null default 'member' check (role in ('owner','member')),
  created_at   timestamptz not null default now(),
  primary key (workspace_id, user_id)
);

create table if not exists public.invites (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  email        text not null,
  role         text not null default 'member' check (role in ('owner','member')),
  created_at   timestamptz not null default now(),
  primary key (workspace_id, email)
);

-- ---------- Δεδομένα ----------
create table if not exists public.shops (
  id           text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  name         text not null,
  config       jsonb not null default '{}'::jsonb,   -- τύπος, στόχος, ημιδιατροφή, κατηγορίες κόστους...
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);

create table if not exists public.categories (
  id           text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  name         text not null,
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);

create table if not exists public.suppliers (
  id           text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  name         text not null,
  phone        text not null default '',
  note         text not null default '',
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);

create table if not exists public.expenses (
  id           text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  date         date not null,
  code         text not null default '',
  descr        text not null,
  qty          numeric not null default 0,
  price        numeric not null default 0,
  unit         text not null default '',
  category_id  text,
  shop_id      text,
  supplier_id  text,
  photo_path   text,                                   -- φωτογραφία τιμολογίου (Βήμα 7)
  created_by   uuid default auth.uid(),
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);

create table if not exists public.revenue (
  id           text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  date         date not null,
  shop_id      text not null,
  amount       numeric not null default 0,
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);

create index if not exists shops_sync      on public.shops      (workspace_id, updated_at);
create index if not exists categories_sync on public.categories (workspace_id, updated_at);
create index if not exists suppliers_sync  on public.suppliers  (workspace_id, updated_at);
create index if not exists expenses_sync   on public.expenses   (workspace_id, updated_at);
create index if not exists expenses_date   on public.expenses   (workspace_id, date);
create index if not exists revenue_sync    on public.revenue    (workspace_id, updated_at);

-- ---------- Βοηθητικές συναρτήσεις ----------
create or replace function public.is_member(ws uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members where workspace_id = ws and user_id = auth.uid());
$$;

create or replace function public.is_owner(ws uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members where workspace_id = ws and user_id = auth.uid() and role = 'owner');
$$;

-- Όποιος φτιάχνει ομάδα γίνεται αυτόματα ιδιοκτήτης της
create or replace function public.add_owner() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.members (workspace_id, user_id, role) values (new.id, new.created_by, 'owner')
  on conflict do nothing;
  return new;
end $$;

drop trigger if exists workspaces_add_owner on public.workspaces;
create trigger workspaces_add_owner after insert on public.workspaces
  for each row execute function public.add_owner();

-- Όταν συνδέεται κάποιος, μπαίνει στις ομάδες όπου έχει πρόσκληση
create or replace function public.accept_invites() returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
declare my_email text := lower(coalesce(auth.jwt() ->> 'email', ''));
begin
  if auth.uid() is null or my_email = '' then return 0; end if;
  insert into public.members (workspace_id, user_id, role)
    select workspace_id, auth.uid(), role from public.invites where lower(email) = my_email
  on conflict do nothing;
  get diagnostics n = row_count;
  delete from public.invites where lower(email) = my_email;
  return n;
end $$;

-- Η ώρα αλλαγής μπαίνει πάντα από τον server (για σωστό συγχρονισμό)
create or replace function public.touch() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

-- ---------- Ασφάλεια (Row Level Security) ----------
alter table public.workspaces enable row level security;
alter table public.members    enable row level security;
alter table public.invites    enable row level security;

drop policy if exists ws_select on public.workspaces;
drop policy if exists ws_insert on public.workspaces;
drop policy if exists ws_update on public.workspaces;
drop policy if exists ws_delete on public.workspaces;
create policy ws_select on public.workspaces for select to authenticated using (public.is_member(id) or created_by = auth.uid());
create policy ws_insert on public.workspaces for insert to authenticated with check (created_by = auth.uid());
create policy ws_update on public.workspaces for update to authenticated using (public.is_owner(id)) with check (public.is_owner(id));
create policy ws_delete on public.workspaces for delete to authenticated using (public.is_owner(id));

drop policy if exists mem_select on public.members;
drop policy if exists mem_update on public.members;
drop policy if exists mem_delete on public.members;
create policy mem_select on public.members for select to authenticated using (public.is_member(workspace_id));
create policy mem_update on public.members for update to authenticated using (public.is_owner(workspace_id)) with check (public.is_owner(workspace_id));
create policy mem_delete on public.members for delete to authenticated using (public.is_owner(workspace_id) or user_id = auth.uid());

drop policy if exists inv_all on public.invites;
create policy inv_all on public.invites for all to authenticated using (public.is_owner(workspace_id)) with check (public.is_owner(workspace_id));

do $$
declare t text;
begin
  foreach t in array array['shops','categories','suppliers','expenses','revenue'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I on public.%I', t || '_team', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.is_member(workspace_id)) with check (public.is_member(workspace_id))', t || '_team', t);
    execute format('drop trigger if exists %I on public.%I', t || '_touch', t);
    execute format('create trigger %I before insert or update on public.%I for each row execute function public.touch()', t || '_touch', t);
  end loop;
end $$;

-- ---------- Δικαιώματα ----------
revoke all on public.workspaces, public.members, public.invites,
              public.shops, public.categories, public.suppliers, public.expenses, public.revenue from anon;
grant select, insert, update, delete on public.workspaces, public.members, public.invites,
              public.shops, public.categories, public.suppliers, public.expenses, public.revenue to authenticated;
revoke execute on function public.is_member(uuid), public.is_owner(uuid), public.accept_invites() from public, anon;
grant execute on function public.is_member(uuid), public.is_owner(uuid), public.accept_invites() to authenticated;


-- ===================== supabase_vima5.sql =====================
-- =====================================================
--  Κόστος Κουζίνας — Βήμα 5: email μελών ομάδας
--  Επικόλλησέ το ΟΛΟ στο Supabase → SQL Editor → Run
-- =====================================================

alter table public.members add column if not exists email text;

create or replace function public.add_owner() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.members (workspace_id, user_id, role, email)
  values (new.id, new.created_by, 'owner', lower(coalesce(auth.jwt() ->> 'email', '')))
  on conflict do nothing;
  return new;
end $$;

create or replace function public.accept_invites() returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
declare my_email text := lower(coalesce(auth.jwt() ->> 'email', ''));
begin
  if auth.uid() is null or my_email = '' then return 0; end if;
  insert into public.members (workspace_id, user_id, role, email)
    select workspace_id, auth.uid(), role, my_email from public.invites where lower(email) = my_email
  on conflict do nothing;
  get diagnostics n = row_count;
  delete from public.invites where lower(email) = my_email;
  update public.members set email = my_email where user_id = auth.uid() and (email is null or email = '');
  return n;
end $$;

revoke execute on function public.accept_invites() from public, anon;
grant execute on function public.accept_invites() to authenticated;


-- ===================== supabase_vima8.sql =====================
-- =====================================================
--  Κόστος Κουζίνας — Έκδοση 1.2
--  Συνταγές, κατάλογος αυτοπαραδόσεων, αυτοπαραδόσεις, πρωινό μπουφέ
--  Επικόλλησέ το ΟΛΟ στο Supabase → SQL Editor → Run
-- =====================================================

-- Συνταγές (food cost) — αλλάζει μόνο ο διαχειριστής
create table if not exists public.recipes (
  id           text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  name         text not null,
  data         jsonb not null default '{}'::jsonb,
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);

-- Κατάλογος πιάτων για αυτοπαραδόσεις — αλλάζει μόνο ο διαχειριστής
create table if not exists public.menu_items (
  id           text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  shop_id      text not null,
  code         text not null default '',
  name         text not null,
  price        numeric not null default 0,      -- τιμή με ΦΠΑ
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);

-- Αυτοπαραδόσεις — τις περνάνε όλα τα μέλη
create table if not exists public.transfers (
  id           text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  shop_id      text not null,
  date         date not null,
  item_id      text,
  name         text not null default '',
  qty          numeric not null default 0,
  price        numeric not null default 0,      -- τιμή με ΦΠΑ τη στιγμή της καταχώρησης
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);

-- Πρωινό μπουφέ: άτομα ανά ημέρα — τα περνάνε όλα τα μέλη
create table if not exists public.breakfast (
  id           text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  shop_id      text not null,
  date         date not null,
  guests       integer not null default 0,
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);

create index if not exists recipes_sync    on public.recipes    (workspace_id, updated_at);
create index if not exists menu_items_sync on public.menu_items (workspace_id, updated_at);
create index if not exists transfers_sync  on public.transfers  (workspace_id, updated_at);
create index if not exists breakfast_sync  on public.breakfast  (workspace_id, updated_at);

do $$
declare t text;
begin
  foreach t in array array['recipes','menu_items','transfers','breakfast'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop trigger if exists %I on public.%I', t || '_touch', t);
    execute format('create trigger %I before insert or update on public.%I for each row execute function public.touch()', t || '_touch', t);
    execute format('drop policy if exists %I on public.%I', t || '_read', t);
    execute format('drop policy if exists %I on public.%I', t || '_write', t);
    execute format('drop policy if exists %I on public.%I', t || '_insert', t);
    execute format('drop policy if exists %I on public.%I', t || '_update', t);
    execute format('drop policy if exists %I on public.%I', t || '_delete', t);
    execute format('drop policy if exists %I on public.%I', t || '_team', t);
  end loop;
end $$;

-- Συνταγές & κατάλογος: διαβάζουν όλοι, γράφει μόνο ο διαχειριστής (ιδιοκτήτης ομάδας)
create policy recipes_read    on public.recipes    for select to authenticated using (public.is_member(workspace_id));
create policy recipes_insert  on public.recipes    for insert to authenticated with check (public.is_owner(workspace_id));
create policy recipes_update  on public.recipes    for update to authenticated using (public.is_owner(workspace_id)) with check (public.is_owner(workspace_id));
create policy recipes_delete  on public.recipes    for delete to authenticated using (public.is_owner(workspace_id));
create policy menu_items_read   on public.menu_items for select to authenticated using (public.is_member(workspace_id));
create policy menu_items_insert on public.menu_items for insert to authenticated with check (public.is_owner(workspace_id));
create policy menu_items_update on public.menu_items for update to authenticated using (public.is_owner(workspace_id)) with check (public.is_owner(workspace_id));
create policy menu_items_delete on public.menu_items for delete to authenticated using (public.is_owner(workspace_id));

-- Αυτοπαραδόσεις & πρωινό: όλα τα μέλη
create policy transfers_team on public.transfers for all to authenticated using (public.is_member(workspace_id)) with check (public.is_member(workspace_id));
create policy breakfast_team on public.breakfast for all to authenticated using (public.is_member(workspace_id)) with check (public.is_member(workspace_id));

revoke all on public.recipes, public.menu_items, public.transfers, public.breakfast from anon;
grant select, insert, update, delete on public.recipes, public.menu_items, public.transfers, public.breakfast to authenticated;
grant select on public.recipes, public.menu_items, public.transfers, public.breakfast to service_role;


-- ===================== supabase_vima9.sql =====================
-- =====================================================
--  Κόστος Κουζίνας — Έκδοση 1.4: Ειδοποιήσεις push
--  Επικόλλησέ το ΟΛΟ στο Supabase → SQL Editor → Run
-- =====================================================

-- Οι συσκευές που δέχονται ειδοποιήσεις (κάθε χρήστης βλέπει/αλλάζει μόνο τις δικές του)
create table if not exists public.push_subs (
  id           text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id      uuid not null default auth.uid() references auth.users(id) on delete cascade,
  endpoint     text not null,
  p256dh       text not null,
  auth         text not null,
  prefs        jsonb not null default '{}'::jsonb,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

-- Ημερολόγιο αποστολών (για να μη στέλνεται η ίδια ειδοποίηση δύο φορές)
create table if not exists public.notif_log (
  key          text primary key,
  workspace_id uuid,
  created_at   timestamptz not null default now()
);

alter table public.push_subs enable row level security;
alter table public.notif_log enable row level security;   -- χωρίς πολιτικές: μόνο η συνάρτηση το βλέπει

drop policy if exists push_subs_own on public.push_subs;
create policy push_subs_own on public.push_subs for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid() and public.is_member(workspace_id));

revoke all on public.push_subs, public.notif_log from anon;
revoke all on public.notif_log from authenticated;
grant select, insert, update, delete on public.push_subs to authenticated;
grant select, insert, update, delete on public.push_subs, public.notif_log to service_role;


-- ===================== supabase_vima10.sql =====================
-- =====================================================
--  Κόστος Κουζίνας — Έκδοση 1.5: κάθε ομάδα με δικό της κλειδί Gemini
--  Επικόλλησέ το ΟΛΟ στο Supabase → SQL Editor → Run
-- =====================================================

create table if not exists public.workspace_keys (
  workspace_id uuid primary key references public.workspaces(id) on delete cascade,
  gemini_key   text,
  hint         text,
  updated_at   timestamptz not null default now()
);
-- Κανένας χρήστης δεν διαβάζει τα κλειδιά απευθείας (χωρίς πολιτικές RLS)
alter table public.workspace_keys enable row level security;
revoke all on public.workspace_keys from anon, authenticated;
grant select, insert, update, delete on public.workspace_keys to service_role;

-- Μόνο ο διαχειριστής της ομάδας βάζει/σβήνει κλειδί
create or replace function public.set_gemini_key(ws uuid, k text) returns text
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner(ws) then raise exception 'Μόνο ο διαχειριστής της ομάδας'; end if;
  if k is null or length(trim(k)) = 0 then
    delete from public.workspace_keys where workspace_id = ws;
    return null;
  end if;
  insert into public.workspace_keys (workspace_id, gemini_key, hint, updated_at)
  values (ws, trim(k), right(trim(k), 4), now())
  on conflict (workspace_id) do update set gemini_key = excluded.gemini_key, hint = excluded.hint, updated_at = now();
  return right(trim(k), 4);
end $$;

-- Τα μέλη βλέπουν μόνο αν υπάρχει κλειδί (τα 4 τελευταία ψηφία), ποτέ το ίδιο το κλειδί
create or replace function public.gemini_key_hint(ws uuid) returns text
language sql stable security definer set search_path = public as $$
  select hint from public.workspace_keys where workspace_id = ws and public.is_member(ws);
$$;

revoke execute on function public.set_gemini_key(uuid, text), public.gemini_key_hint(uuid) from public, anon;
grant execute on function public.set_gemini_key(uuid, text), public.gemini_key_hint(uuid) to authenticated;


-- ===================== supabase_vima11.sql =====================
-- =====================================================
--  Κόστος Κουζίνας — Έκδοση 1.6: κλειδί AI ανά ομάδα (Gemini, Claude ή OpenAI)
--  Επικόλλησέ το ΟΛΟ στο Supabase → SQL Editor → Run
--  (Χρειάζεται να έχει τρέξει πρώτα το supabase_vima10.sql)
-- =====================================================

alter table public.workspace_keys add column if not exists provider text not null default 'gemini';
alter table public.workspace_keys drop constraint if exists workspace_keys_provider_chk;
alter table public.workspace_keys add constraint workspace_keys_provider_chk check (provider in ('gemini','anthropic','openai'));

-- Μόνο ο διαχειριστής βάζει/σβήνει το κλειδί της ομάδας
create or replace function public.set_ai_key(ws uuid, provider text, k text) returns text
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner(ws) then raise exception 'Μόνο ο διαχειριστής της ομάδας'; end if;
  if provider not in ('gemini','anthropic','openai') then raise exception 'Άγνωστος πάροχος'; end if;
  if k is null or length(trim(k)) = 0 then
    delete from public.workspace_keys where workspace_id = ws;
    return null;
  end if;
  insert into public.workspace_keys (workspace_id, provider, gemini_key, hint, updated_at)
  values (ws, provider, trim(k), right(trim(k), 4), now())
  on conflict (workspace_id) do update set provider = excluded.provider, gemini_key = excluded.gemini_key,
    hint = excluded.hint, updated_at = now();
  return right(trim(k), 4);
end $$;

-- Τα μέλη βλέπουν μόνο τον πάροχο και τα 4 τελευταία ψηφία
create or replace function public.ai_key_info(ws uuid) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('provider', provider, 'hint', hint)
  from public.workspace_keys where workspace_id = ws and public.is_member(ws);
$$;

revoke execute on function public.set_ai_key(uuid, text, text), public.ai_key_info(uuid) from public, anon;
grant execute on function public.set_ai_key(uuid, text, text), public.ai_key_info(uuid) to authenticated;


-- ===================== supabase_vima12.sql =====================
-- =====================================================
--  Κόστος Κουζίνας — Έκδοση 1.7
--  Απογραφή (stock) τέλους μήνα + email προμηθευτή για παραγγελίες
--  Επικόλλησέ το ΟΛΟ στο Supabase → SQL Editor → Run
-- =====================================================

-- Απογραφές: τι έμεινε στην αποθήκη σε μια ημερομηνία — τις περνάνε όλα τα μέλη
create table if not exists public.stock_counts (
  id           text primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  shop_id      text not null,
  date         date not null,
  data         jsonb not null default '{}'::jsonb,   -- { lines:[{code,desc,unit,qty,price,catId}], note }
  updated_at   timestamptz not null default now(),
  deleted      boolean not null default false
);
create index if not exists stock_counts_sync on public.stock_counts (workspace_id, updated_at);

alter table public.stock_counts enable row level security;
drop trigger if exists stock_counts_touch on public.stock_counts;
create trigger stock_counts_touch before insert or update on public.stock_counts for each row execute function public.touch();
drop policy if exists stock_counts_team on public.stock_counts;
create policy stock_counts_team on public.stock_counts for all to authenticated
  using (public.is_member(workspace_id)) with check (public.is_member(workspace_id));

revoke all on public.stock_counts from anon;
grant select, insert, update, delete on public.stock_counts to authenticated;
grant select on public.stock_counts to service_role;

-- Email προμηθευτή (για να στέλνεις την παραγγελία)
alter table public.suppliers add column if not exists email text not null default '';

notify pgrst, 'reload schema';


select 'Έτοιμο! Η βάση στήθηκε (έκδοση 1.7) ✓' as "Αποτέλεσμα";
