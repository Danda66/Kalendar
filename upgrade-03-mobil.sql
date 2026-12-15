-- =====================================================================
-- upgrade-03-mobil.sql  (v3: mobilní appka)
--   • events.end_date      – vícedenní události
--   • tasks.repeat         – opakované úkoly + trigger, který vytvoří další výskyt
--   • shopping_items       – sdílený nákupní seznam (RLS + realtime)
--   • výchozí id u tasks/events, aby fungovalo i vkládání z triggeru
-- Idempotentní: dá se spustit opakovaně. Spusť CELÉ v SQL Editoru PŘED
-- nasazením nového index.html (nová appka tyto sloupce a tabulku potřebuje).
-- =====================================================================

-- ---------- výchozí id (appka posílá vlastní UUID, trigger spoléhá na default)
do $$
declare r record;
begin
  for r in
    select table_name, data_type from information_schema.columns
    where table_schema = 'public' and table_name in ('tasks','events')
      and column_name = 'id' and column_default is null
  loop
    if r.data_type = 'uuid' then
      execute format('alter table public.%I alter column id set default gen_random_uuid()', r.table_name);
    elsif r.data_type = 'text' then
      execute format('alter table public.%I alter column id set default gen_random_uuid()::text', r.table_name);
    end if;
  end loop;
end $$;

-- ---------- vícedenní události
alter table public.events add column if not exists end_date date;
alter table public.events drop constraint if exists events_end_date_check;
alter table public.events add constraint events_end_date_check
  check (end_date is null or end_date >= (start_at at time zone 'Europe/Prague')::date);

-- ---------- opakované úkoly
alter table public.tasks add column if not exists repeat text;
alter table public.tasks drop constraint if exists tasks_repeat_check;
alter table public.tasks add constraint tasks_repeat_check
  check (repeat is null or repeat in ('daily','weekly','monthly'));

-- Po odškrtnutí opakovaného úkolu vytvoří další výskyt.
-- Běží v databázi (ne v appce), aby nevznikaly duplicity, když odškrtnou oba
-- nebo když se offline fronta odešle dvakrát: spouští se jen při změně done false → true.
create or replace function public.spawn_next_occurrence()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  step   interval;
  today  date := (now() at time zone 'Europe/Prague')::date;
  due    date;
  n      int := 0;
begin
  if new.repeat is null or not new.done or coalesce(old.done, false) then
    return new;
  end if;

  step := case new.repeat
            when 'daily'  then interval '1 day'
            when 'weekly' then interval '7 days'
            else               interval '1 month'
          end;

  -- další termín: o krok dál, ale nejdřív dnes (u zpožděných úkolů přeskočí propadlé termíny).
  -- Počítá se vždy od původního termínu (n kroků), takže měsíční úkol na 31. nesklouzne na 28.
  due := coalesce(new.due_date, today);
  n := case new.repeat
         when 'daily'  then greatest(1, today - due)
         when 'weekly' then greatest(1, ceil((today - due) / 7.0)::int)
         else greatest(1, ((extract(year from age(today, due)) * 12 + extract(month from age(today, due)))::int))
       end;
  while (due + step * n)::date < today loop
    n := n + 1;
  end loop;
  due := (due + step * n)::date;

  insert into public.tasks (title, due_date, assignee, priority, remind_at, repeat)
  values (
    new.title, due, new.assignee, new.priority,
    -- připomínka se posune o stejný počet kroků a zachová místní čas (i přes změnu letního času)
    case when new.remind_at is null then null
         else ((new.remind_at at time zone 'Europe/Prague') + step * n) at time zone 'Europe/Prague' end,
    new.repeat
  );
  return new;
end $$;

drop trigger if exists tasks_spawn_next on public.tasks;
create trigger tasks_spawn_next
  after update of done on public.tasks
  for each row execute function public.spawn_next_occurrence();

-- ---------- nákupní seznam
create table if not exists public.shopping_items (
  id          uuid primary key default gen_random_uuid(),
  title       text not null check (char_length(title) between 1 and 200),
  qty         text check (qty is null or char_length(qty) <= 30),
  done        boolean not null default false,
  created_by  uuid default auth.uid() references auth.users (id) on delete set null,
  created_at  timestamptz not null default now()
);

alter table public.shopping_items enable row level security;

drop policy if exists "shopping_items_members" on public.shopping_items;
create policy "shopping_items_members" on public.shopping_items
  for all to authenticated
  using      (exists (select 1 from public.members m where m.user_id = (select auth.uid())))
  with check (exists (select 1 from public.members m where m.user_id = (select auth.uid())));

revoke all on public.shopping_items from anon;
grant select, insert, update, delete on public.shopping_items to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'shopping_items'
  ) then
    alter publication supabase_realtime add table public.shopping_items;
  end if;
end $$;

-- ---------- kontrola
select 'events.end_date' as co, exists (select 1 from information_schema.columns where table_schema='public' and table_name='events' and column_name='end_date') as ok
union all
select 'tasks.repeat', exists (select 1 from information_schema.columns where table_schema='public' and table_name='tasks' and column_name='repeat')
union all
select 'shopping_items + RLS', (select relrowsecurity from pg_class where oid = 'public.shopping_items'::regclass)
union all
select 'realtime shopping_items', exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and tablename='shopping_items')
union all
select 'trigger opakování', exists (select 1 from pg_trigger where tgname = 'tasks_spawn_next');
