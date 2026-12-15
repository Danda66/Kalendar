-- =====================================================================
-- upgrade-05-nakup.sql  (v5: nákupní seznam)
--   • shopping_lists: víc seznamů (obchodů) s vlastním pořadím kategorií
--   • shopping_items: list_id, urgent, price, note, photo
--   • shopping_log: historie nákupů (trigger) → „Často kupujete“, „Asi dochází“
--   • shopping_trips: nákupy s útratou
--   • recipes: recepty s ingrediencemi a porcemi
--   • shopping_ping(): „Jdu nakupovat“ / „Nakoupeno“ druhému přes ntfy
--   • ranní přehled: + „Asi dochází“
--   • Storage bucket shop-photos (soukromý) pro fotky položek
-- Idempotentní. Spusť CELÉ PŘED nasazením index.html v5.
-- =====================================================================

-- ---------- seznamy
create table if not exists public.shopping_lists (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(name) between 1 and 40),
  emoji       text not null default '🛒' check (char_length(emoji) between 1 and 8),
  cat_order   jsonb not null default '[]'::jsonb check (jsonb_typeof(cat_order) = 'array'),
  position    int not null default 0,
  created_by  uuid default auth.uid() references auth.users (id) on delete set null,
  created_at  timestamptz not null default now()
);
-- výchozí seznam s pevným id (appka ho zná a nedovolí ho smazat)
insert into public.shopping_lists (id, name, emoji, position)
values ('00000000-0000-4000-8000-000000000001', 'Nákup', '🛒', 0)
on conflict (id) do nothing;

alter table public.shopping_lists enable row level security;
drop policy if exists "shopping_lists_members" on public.shopping_lists;
create policy "shopping_lists_members" on public.shopping_lists
  for all to authenticated using (public.is_member()) with check (public.is_member());
revoke all on public.shopping_lists from anon;
grant select, insert, update, delete on public.shopping_lists to authenticated;

-- ---------- položky: seznam, nutné, cena, poznámka, fotka
alter table public.shopping_items add column if not exists list_id uuid;
update public.shopping_items set list_id = '00000000-0000-4000-8000-000000000001' where list_id is null;
alter table public.shopping_items alter column list_id set default '00000000-0000-4000-8000-000000000001';
alter table public.shopping_items alter column list_id set not null;
alter table public.shopping_items drop constraint if exists shopping_items_list_id_fkey;
alter table public.shopping_items add constraint shopping_items_list_id_fkey
  foreign key (list_id) references public.shopping_lists (id) on delete cascade;
create index if not exists shopping_items_list_id_idx on public.shopping_items (list_id);

alter table public.shopping_items add column if not exists urgent boolean not null default false;
alter table public.shopping_items add column if not exists price numeric(10,2);
alter table public.shopping_items add column if not exists note text;
alter table public.shopping_items add column if not exists photo text;
alter table public.shopping_items drop constraint if exists shopping_items_price_check;
alter table public.shopping_items add constraint shopping_items_price_check check (price is null or (price >= 0 and price < 1000000));
alter table public.shopping_items drop constraint if exists shopping_items_note_check;
alter table public.shopping_items add constraint shopping_items_note_check check (note is null or char_length(note) <= 500);
alter table public.shopping_items drop constraint if exists shopping_items_photo_check;
alter table public.shopping_items add constraint shopping_items_photo_check check (photo is null or photo ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.jpg$');

-- ---------- historie nákupů
create table if not exists public.shopping_log (
  id         bigserial primary key,
  item_id    uuid,
  title      text not null,
  title_key  text not null,
  category   text,
  list_id    uuid,
  qty        text,
  price      numeric(10,2),
  bought_by  uuid,
  bought_at  timestamptz not null default now()
);
create index if not exists shopping_log_key_idx on public.shopping_log (title_key, bought_at desc);
alter table public.shopping_log enable row level security;
drop policy if exists "shopping_log_members_read" on public.shopping_log;
create policy "shopping_log_members_read" on public.shopping_log for select to authenticated using (public.is_member());
revoke all on public.shopping_log from anon;
grant select on public.shopping_log to authenticated;

create or replace function public.log_purchase()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.done and not coalesce(old.done, false) then
    insert into public.shopping_log (item_id, title, title_key, category, list_id, qty, price, bought_by)
    values (new.id, new.title, lower(trim(new.title)), new.category, new.list_id, new.qty, new.price, auth.uid());
  elsif not new.done and coalesce(old.done, false) then
    -- „koupeno omylem“ → zrušit čerstvý záznam
    delete from public.shopping_log
     where id = (select id from public.shopping_log
                  where item_id = new.id and bought_at > now() - interval '12 hours'
                  order by bought_at desc limit 1);
  end if;
  return new;
end $$;
revoke all on function public.log_purchase() from public, anon, authenticated;
drop trigger if exists shopping_log_done on public.shopping_items;
create trigger shopping_log_done after update of done on public.shopping_items
  for each row execute function public.log_purchase();

-- ---------- nákupy (útrata)
create table if not exists public.shopping_trips (
  id          uuid primary key default gen_random_uuid(),
  list_id     uuid references public.shopping_lists (id) on delete set null,
  total       numeric(10,2) check (total is null or (total >= 0 and total < 1000000)),
  items       int not null default 0 check (items between 0 and 1000),
  started_at  timestamptz,
  finished_at timestamptz not null default now(),
  created_by  uuid default auth.uid() references auth.users (id) on delete set null,
  created_at  timestamptz not null default now()
);
alter table public.shopping_trips enable row level security;
drop policy if exists "shopping_trips_members" on public.shopping_trips;
create policy "shopping_trips_members" on public.shopping_trips
  for all to authenticated using (public.is_member()) with check (public.is_member());
revoke all on public.shopping_trips from anon;
grant select, insert, update, delete on public.shopping_trips to authenticated;

-- ---------- recepty
create table if not exists public.recipes (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(name) between 1 and 80),
  servings    int not null default 4 check (servings between 1 and 50),
  items       jsonb not null default '[]'::jsonb
              check (jsonb_typeof(items) = 'array' and jsonb_array_length(items) <= 100),
  note        text check (note is null or char_length(note) <= 4000),
  created_by  uuid default auth.uid() references auth.users (id) on delete set null,
  created_at  timestamptz not null default now()
);
alter table public.recipes enable row level security;
drop policy if exists "recipes_members" on public.recipes;
create policy "recipes_members" on public.recipes
  for all to authenticated using (public.is_member()) with check (public.is_member());
revoke all on public.recipes from anon;
grant select, insert, update, delete on public.recipes to authenticated;

-- ---------- realtime
do $$
declare t text;
begin
  foreach t in array array['shopping_lists','shopping_trips','recipes'] loop
    if not exists (select 1 from pg_publication_tables
                   where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- ---------- Často kupujete / Asi dochází
create or replace function public.shopping_frequent(p_limit int default 12)
returns table (title text, category text, cnt int)
language sql stable set search_path = public as $$
  select (array_agg(l.title order by l.bought_at desc))[1],
         (array_agg(l.category order by l.bought_at desc))[1],
         count(*)::int
    from public.shopping_log l
   where l.bought_at > now() - interval '120 days'
   group by l.title_key
   order by count(*) desc, max(l.bought_at) desc
   limit least(greatest(p_limit, 1), 50)
$$;

-- Položka „dochází“, když se kupovala aspoň 3 různé dny za 180 dní, průměrný odstup je 1–60 dní
-- a od posledního nákupu uběhl aspoň ten odstup. Co už v seznamu je, se nenabízí.
create or replace function public.shopping_running_low(p_limit int default 10)
returns table (title text, category text, list_id uuid, days_since int, avg_days numeric)
language sql stable set search_path = public as $$
  with g as (
    select l.title_key,
           (array_agg(l.title    order by l.bought_at desc))[1] as title,
           (array_agg(l.category order by l.bought_at desc))[1] as category,
           (array_agg(l.list_id  order by l.bought_at desc))[1] as list_id,
           count(distinct (l.bought_at at time zone 'Europe/Prague')::date) as n,
           min((l.bought_at at time zone 'Europe/Prague')::date) as first_day,
           max((l.bought_at at time zone 'Europe/Prague')::date) as last_day
      from public.shopping_log l
     where l.bought_at > now() - interval '180 days'
     group by l.title_key
  ), s as (
    select g.*, (g.last_day - g.first_day)::numeric / nullif(g.n - 1, 0) as avg_d,
           ((now() at time zone 'Europe/Prague')::date - g.last_day) as since
      from g where g.n >= 3
  )
  select s.title, s.category, s.list_id, s.since::int, round(s.avg_d, 1)
    from s
   where s.avg_d between 1 and 60
     and s.since >= s.avg_d
     and not exists (select 1 from public.shopping_items i where not i.done and lower(trim(i.title)) = s.title_key)
   order by s.since / s.avg_d desc
   limit least(greatest(p_limit, 1), 50)
$$;
revoke all on function public.shopping_frequent(int) from public, anon;
revoke all on function public.shopping_running_low(int) from public, anon;
grant execute on function public.shopping_frequent(int) to authenticated;
grant execute on function public.shopping_running_low(int) to authenticated;

-- ---------- „Jdu nakupovat“ / „Nakoupeno“
create table if not exists public.shopping_pings (
  actor  uuid not null,
  kind   text not null,
  at     timestamptz not null default now(),
  primary key (actor, kind)
);
alter table public.shopping_pings enable row level security;   -- bez policy = klienti nemají přístup
revoke all on public.shopping_pings from anon, authenticated;

create or replace function public.cz_items(n int) returns text
language sql immutable as $$ select n || case when n = 1 then ' položka' when n between 2 and 4 then ' položky' else ' položek' end $$;

create or replace function public.shopping_ping(p_kind text, p_list uuid default null, p_count int default 0)
returns text language plpgsql security definer set search_path = public as $$
declare
  v_actor  uuid := auth.uid();
  v_name   text;
  v_list   text;
  v_open   int;
  v_urgent text;
  v_sent   int := 0;
  m        record;
begin
  if v_actor is null or not public.is_member() then
    raise exception 'not a member' using errcode = '42501';
  end if;
  if p_kind not in ('going', 'done') then
    raise exception 'invalid kind' using errcode = '22023';
  end if;
  -- ochrana proti spamu: stejný druh zprávy max. jednou za 5 minut
  if exists (select 1 from public.shopping_pings where actor = v_actor and kind = p_kind and at > now() - interval '5 minutes') then
    return 'ratelimited';
  end if;
  insert into public.shopping_pings (actor, kind, at) values (v_actor, p_kind, now())
  on conflict (actor, kind) do update set at = excluded.at;

  select name into v_name from public.members where user_id = v_actor;
  select coalesce(emoji || ' ', '') || name into v_list from public.shopping_lists where id = p_list;
  select count(*) into v_open from public.shopping_items where not done and (p_list is null or list_id = p_list);
  select string_agg(title, ', ' order by created_at) into v_urgent
    from public.shopping_items where not done and urgent and (p_list is null or list_id = p_list);

  for m in select ntfy_topic from public.members
            where user_id <> v_actor and ntfy_topic is not null and notify_changes loop
    if p_kind = 'going' then
      perform public.ntfy(m.ntfy_topic, '🏪 ' || v_name || ' jde nakupovat',
        coalesce(v_list || ': ', '') || public.cz_items(v_open) || ' v seznamu.'
          || coalesce(E'\n🔴 Nutně: ' || v_urgent, '')
          || E'\nChceš ještě něco? Přidej to do appky.',
        4, array['shopping_cart']);
    else
      perform public.ntfy(m.ntfy_topic, '✅ Nakoupeno',
        v_name || ': ' || public.cz_items(greatest(p_count, 0)) || coalesce(' (' || v_list || ')', '')
          || case when v_open > 0 then E'\nZbývá: ' || v_open else '' end,
        3, array['white_check_mark']);
    end if;
    v_sent := v_sent + 1;
  end loop;
  return 'sent:' || v_sent;
end $$;
revoke all on function public.shopping_ping(text, uuid, int) from public, anon;
grant execute on function public.shopping_ping(text, uuid, int) to authenticated;

-- ---------- ranní přehled: + „Asi dochází“
create or replace function public.send_daily_digest()
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  m        record;
  v_today  date := (now() at time zone 'Europe/Prague')::date;
  v_hour   int  := extract(hour from now() at time zone 'Europe/Prague');
  c_max    constant int := 10;
  v_events text;
  v_late   text;  n_late  int;
  v_today_t text; n_today int;
  v_rest   text;  n_rest  int;
  v_shop   text;  n_shop  int;
  v_low    text;
  n_red    int;
  v_msg    text;
begin
  select string_agg(title, ', ') into v_low from public.shopping_running_low(8);

  for m in
    select user_id, name, ntfy_topic from members
    where ntfy_topic is not null and digest_hour = v_hour
  loop
    select string_agg(line, E'\n' order by ord, ts) into v_events from (
      select '• ' || case when (start_at at time zone 'Europe/Prague')::date < v_today then 'pokrač.'
                          when all_day then 'celý den'
                          else to_char(start_at at time zone 'Europe/Prague', 'HH24:MI') end
             || '  ' || title
             || case when end_date is not null and end_date > (start_at at time zone 'Europe/Prague')::date
                     then '  (do ' || to_char(end_date, 'DD.MM.') || ')' else '' end as line,
             case when all_day then 0 else 1 end as ord, start_at as ts
        from events
       where not yearly
         and (start_at at time zone 'Europe/Prague')::date <= v_today
         and coalesce(end_date, (start_at at time zone 'Europe/Prague')::date) >= v_today
         and (owner is null or owner = m.user_id)
      union all
      select '• 🎂 ' || title
             || case when extract(year from v_today) > extract(year from start_at at time zone 'Europe/Prague')
                     then '  (' || (extract(year from v_today) - extract(year from start_at at time zone 'Europe/Prague'))::int || '.)'
                     else '' end,
             -1, start_at
        from events
       where yearly and public.anniversary_in(start_at, extract(year from v_today)::int) = v_today
         and (owner is null or owner = m.user_id)
    ) s;

    select count(*) into n_late from tasks
     where not done and due_date < v_today and (assignee is null or assignee = m.user_id);
    select string_agg(line, E'\n' order by priority, due_date) into v_late from (
      select '• ' || public.prio_icon(priority) || title || '  (' || to_char(due_date, 'DD.MM.') || ')' as line, priority, due_date
        from tasks
       where not done and due_date < v_today and (assignee is null or assignee = m.user_id)
       order by priority, due_date limit c_max) s;

    select count(*) into n_today from tasks
     where not done and due_date = v_today and (assignee is null or assignee = m.user_id);
    select string_agg(line, E'\n' order by priority, created_at) into v_today_t from (
      select '• ' || public.prio_icon(priority) || title as line, priority, created_at
        from tasks
       where not done and due_date = v_today and (assignee is null or assignee = m.user_id)
       order by priority, created_at limit c_max) s;

    select count(*) into n_rest from tasks
     where not done and (due_date is null or due_date > v_today)
       and (assignee is null or assignee = m.user_id);
    select string_agg(line, E'\n' order by priority, due_date nulls last, created_at) into v_rest from (
      select '• ' || public.prio_icon(priority) || title
             || coalesce('  (' || to_char(due_date, 'DD.MM.') || ')', '') as line,
             priority, due_date, created_at
        from tasks
       where not done and (due_date is null or due_date > v_today)
         and (assignee is null or assignee = m.user_id)
       order by priority, due_date nulls last, created_at limit c_max) s;

    select count(*) into n_shop from shopping_items where not done;
    select string_agg(case when urgent then '🔴 ' else '' end || title || coalesce(' (' || qty || ')', ''), ', ' order by urgent desc, created_at) into v_shop
      from (select title, qty, urgent, created_at from shopping_items where not done order by urgent desc, created_at limit 12) s;

    select count(*) into n_red from tasks
     where not done and priority = 1 and (assignee is null or assignee = m.user_id);

    v_msg := concat_ws(E'\n\n',
      case when v_events is not null then '📅 Dnes v kalendáři:' || E'\n' || v_events end,
      case when n_late  > 0 then '⚠ Po termínu (' || n_late || '):' || E'\n' || v_late
           || case when n_late > c_max then E'\n… a další ' || (n_late - c_max) else '' end end,
      case when n_today > 0 then '✅ Na dnes (' || n_today || '):' || E'\n' || v_today_t
           || case when n_today > c_max then E'\n… a další ' || (n_today - c_max) else '' end end,
      case when n_rest  > 0 then '📋 Další nehotové (' || n_rest || '):' || E'\n' || v_rest
           || case when n_rest > c_max then E'\n… a další ' || (n_rest - c_max) else '' end end,
      case when n_shop  > 0 then '🛒 Nákup (' || n_shop || '): ' || v_shop
           || case when n_shop > 12 then ' …' else '' end end,
      case when v_low is not null then '🔄 Asi dochází: ' || v_low end
    );

    if coalesce(v_msg, '') <> '' then
      perform public.ntfy(m.ntfy_topic, 'Dobré ráno, ' || m.name || ' ☀', v_msg,
                          case when n_late > 0 or n_red > 0 then 4 else 3 end,
                          array['sunrise']);
    end if;
  end loop;
end $function$;

-- ---------- fotky položek (soukromý bucket, jen pro členy)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('shop-photos', 'shop-photos', false, 2097152, array['image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = 2097152, allowed_mime_types = array['image/jpeg'];

drop policy if exists "shop_photos_select" on storage.objects;
create policy "shop_photos_select" on storage.objects for select to authenticated
  using (bucket_id = 'shop-photos' and public.is_member());
drop policy if exists "shop_photos_insert" on storage.objects;
create policy "shop_photos_insert" on storage.objects for insert to authenticated
  with check (bucket_id = 'shop-photos' and public.is_member());
drop policy if exists "shop_photos_delete" on storage.objects;
create policy "shop_photos_delete" on storage.objects for delete to authenticated
  using (bucket_id = 'shop-photos' and public.is_member());

-- ---------- úklid historie (13 měsíců stačí)
select cron.schedule('nase-veci-shoplog', '45 2 * * *',
  $$delete from public.shopping_log where bought_at < now() - interval '400 days'$$);

-- ---------- kontrola
select 'shopping_lists + výchozí seznam' as co,
       exists (select 1 from public.shopping_lists where id = '00000000-0000-4000-8000-000000000001')
       and (select relrowsecurity from pg_class where oid = 'public.shopping_lists'::regclass) as ok
union all select 'shopping_items: list_id/urgent/price/note/photo',
       (select count(*) = 5 from information_schema.columns where table_schema = 'public' and table_name = 'shopping_items'
         and column_name in ('list_id','urgent','price','note','photo'))
       and not exists (select 1 from public.shopping_items where list_id is null)
union all select 'historie + trigger', exists (select 1 from pg_trigger where tgname = 'shopping_log_done')
union all select 'trips + recipes (RLS)',
       (select relrowsecurity from pg_class where oid = 'public.shopping_trips'::regclass)
       and (select relrowsecurity from pg_class where oid = 'public.recipes'::regclass)
union all select 'realtime', (select count(*) = 3 from pg_publication_tables where pubname = 'supabase_realtime'
         and tablename in ('shopping_lists','shopping_trips','recipes'))
union all select 'funkce', (select count(*) = 3 from pg_proc where proname in ('shopping_frequent','shopping_running_low','shopping_ping'))
union all select 'bucket shop-photos', exists (select 1 from storage.buckets where id = 'shop-photos' and not public)
union all select 'storage policy', (select count(*) = 3 from pg_policies where schemaname = 'storage' and policyname like 'shop_photos_%')
union all select 'cron historie', exists (select 1 from cron.job where jobname = 'nase-veci-shoplog');
