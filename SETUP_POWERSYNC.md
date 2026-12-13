# Cloud setup for Bhav: Supabase + PowerSync (one time)

The app works on the phone without any of this. Do this when you want the cloud copy and several phones.

## 1. Supabase project and login
1. Create a project at https://supabase.com. Remember the database password.
2. **Project settings > API**: copy the **Project URL** and the **publishable key** (under API Keys; starts with `sb_publishable_`).
3. **Authentication > Users > Add user > Create new user**: enter an email and password and tick **Auto confirm user**.
   Use this login on every phone that should share the stock.

## 2. Tables, row security and photo bucket
Open **SQL Editor > New query**, paste all of this and press **Run**.

```sql
create table if not exists categories (
  id uuid primary key, owner uuid not null default auth.uid(),
  name text, parent_id uuid,
  p_cp double precision, p_mr double precision, p_mw double precision, p_ur double precision, p_uw double precision,
  ts bigint);
create table if not exists products (
  id uuid primary key, owner uuid not null default auth.uid(),
  category_id uuid, name text, code text,
  p_cp double precision, p_mr double precision, p_mw double precision, p_ur double precision, p_uw double precision,
  ts bigint);
create table if not exists product_images (
  id uuid primary key, owner uuid not null default auth.uid(),
  product_id uuid, file text, ts bigint);
create table if not exists colors (
  id uuid primary key, owner uuid not null default auth.uid(),
  product_id uuid, name text, code text, photo text, ts bigint);
create table if not exists stock_moves (
  id uuid primary key, owner uuid not null default auth.uid(),
  color_id uuid, place text, delta integer, ref text, ts bigint);
create table if not exists sales (
  id uuid primary key, owner uuid not null default auth.uid(),
  color_id uuid, place text, qty integer, rate double precision, mode text, cost double precision, ts bigint);
alter table sales add column if not exists cost double precision;

grant select, insert, update, delete on categories, products, product_images, colors, stock_moves, sales to authenticated;

do $$
declare t text;
begin
  foreach t in array array['categories','products','product_images','colors','stock_moves','sales'] loop
    execute format('alter table %I enable row level security', t);
    execute format('drop policy if exists "own rows only" on %I', t);
    execute format('create policy "own rows only" on %I for all to authenticated using (owner = auth.uid()) with check (owner = auth.uid())', t);
  end loop;
end $$;

-- PowerSync reads changes through this publication
drop publication if exists powersync;
create publication powersync for table categories, products, product_images, colors, stock_moves, sales;

-- private bucket for photos
insert into storage.buckets (id, name, public) values ('bhav-images', 'bhav-images', false) on conflict (id) do nothing;
drop policy if exists "own photos only" on storage.objects;
create policy "own photos only" on storage.objects for all to authenticated
  using (bucket_id = 'bhav-images' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'bhav-images' and (storage.foldername(name))[1] = auth.uid()::text);
```

## 3. A read-only database user for PowerSync
Run this too (change the password and keep it):

```sql
create role powersync_role with replication bypassrls login password 'CHANGE-THIS-PASSWORD';
grant select on all tables in schema public to powersync_role;
alter default privileges in schema public grant select on tables to powersync_role;
```

## 4. PowerSync instance
1. Sign in at https://www.powersync.com and create a new instance (the free plan is enough).
2. **Connections / Database**: add your Supabase Postgres. Use the **direct connection** host from Supabase's **Connect** button (not a pooler), database `postgres`, user `powersync_role`
   and the password from step 3.
3. **Client authentication**: turn on **Use Supabase Auth**, then **Save and Deploy**.
4. **Sync Streams**: paste this and deploy:

```yaml
config:
  edition: 3
streams:
  user_data:
    auto_subscribe: true
    queries:
      - SELECT * FROM categories WHERE owner = auth.user_id()
      - SELECT * FROM products WHERE owner = auth.user_id()
      - SELECT * FROM product_images WHERE owner = auth.user_id()
      - SELECT * FROM colors WHERE owner = auth.user_id()
      - SELECT * FROM stock_moves WHERE owner = auth.user_id()
      - SELECT * FROM sales WHERE owner = auth.user_id()
```
5. Copy the **instance URL**.

## 5. The app
Paste the Supabase URL, publishable key and PowerSync URL into `lib/config.dart`, build, install, tap the cloud icon and sign in.

The dashboard screens change from time to time. If a label differs, follow the PowerSync "Supabase + PowerSync" guide
for the same step.
