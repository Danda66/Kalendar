-- =====================================================================
-- upgrade-04-vse.sql  (v4)
--   • tasks: poznámka, podúkoly, kdo splnil (done_by), střídání (rotate)
--   • events: každoroční události (narozeniny, výročí) s připomínkou N dní předem
--   • shopping_items.category + tabulka shopping_templates (šablony nákupu)
--   • trash: koš na 30 dní (smazané úkoly a události)
--   • notify_queue + send_change_notices(): upozornění na změny od druhého
--   • send_hourly_extras(): opakované připomínky 🔴 úkolů, připomínky narozenin
--   • send_daily_digest(): + vícedenní a každoroční události, nákupní seznam
--   • ics(token): odběr kalendáře ve formátu iCal (Google / Apple kalendář)
-- Idempotentní. Spusť CELÉ v SQL Editoru PŘED nasazením index.html v4.
-- =====================================================================

-- ---------- members: nastavení
alter table public.members add column if not exists notify_changes boolean not null default true;
alter table public.members add column if not exists nag_red boolean not null default true;
alter table public.members add column if not exists ical_token text;
update public.members
   set ical_token = replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')
 where ical_token is null;
alter table public.members alter column ical_token
  set default replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
create unique index if not exists members_ical_token_key on public.members (ical_token);
alter table public.members drop constraint if exists members_ical_token_check;
alter table public.members add constraint members_ical_token_check
  check (ical_token is null or ical_token ~ '^[a-f0-9]{32,64}$');

-- ---------- tasks
alter table public.tasks add column if not exists note text;
alter table public.tasks add column if not exists checklist jsonb;
alter table public.tasks add column if not exists done_by uuid references public.members (user_id) on delete set null;
alter table public.tasks add column if not exists rotate boolean not null default false;
alter table public.tasks drop constraint if exists tasks_note_check;
alter table public.tasks add constraint tasks_note_check check (note is null or char_length(note) <= 2000);
alter table public.tasks drop constraint if exists tasks_checklist_check;
alter table public.tasks add constraint tasks_checklist_check
  check (checklist is null or (jsonb_typeof(checklist) = 'array' and jsonb_array_length(checklist) <= 50));

-- kdo úkol splnil (nastaví server, ne appka)
create or replace function public.set_done_by()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.done and not coalesce(old.done, false) then
    new.done_by := coalesce(auth.uid(), new.done_by);
  elsif not new.done then
    new.done_by := null;
  end if;
  return new;
end $$;
drop trigger if exists tasks_set_done_by on public.tasks;
create trigger tasks_set_done_by before update of done on public.tasks
  for each row execute function public.set_done_by();

-- ---------- events: každoroční
alter table public.events add column if not exists yearly boolean not null default false;
alter table public.events add column if not exists remind_days smallint;
alter table public.events drop constraint if exists events_remind_days_check;
alter table public.events add constraint events_remind_days_check
  check (remind_days is null or remind_days between 0 and 60);

-- ---------- nákup
alter table public.shopping_items add column if not exists category text;
alter table public.shopping_items drop constraint if exists shopping_items_category_check;
alter table public.shopping_items add constraint shopping_items_category_check
  check (category is null or char_length(category) <= 40);

create table if not exists public.shopping_templates (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(name) between 1 and 60),
  items       jsonb not null default '[]'::jsonb
              check (jsonb_typeof(items) = 'array' and jsonb_array_length(items) <= 100),
  created_by  uuid default auth.uid() references auth.users (id) on delete set null,
  created_at  timestamptz not null default now()
);
alter table public.shopping_templates enable row level security;
drop policy if exists "shopping_templates_members" on public.shopping_templates;
create policy "shopping_templates_members" on public.shopping_templates
  for all to authenticated using (public.is_member()) with check (public.is_member());
revoke all on public.shopping_templates from anon;
grant select, insert, update, delete on public.shopping_templates to authenticated;

-- ---------- koš (30 dní)
create table if not exists public.trash (
  id          uuid primary key default gen_random_uuid(),
  table_name  text not null check (table_name in ('tasks','events')),
  row_id      uuid not null,
  data        jsonb not null,
  deleted_by  uuid default auth.uid(),
  deleted_at  timestamptz not null default now(),
  unique (table_name, row_id)
);
alter table public.trash enable row level security;
drop policy if exists "trash_members_read" on public.trash;
create policy "trash_members_read" on public.trash for select to authenticated using (public.is_member());
drop policy if exists "trash_members_delete" on public.trash;
create policy "trash_members_delete" on public.trash for delete to authenticated using (public.is_member());
revoke all on public.trash from anon;
grant select, delete on public.trash to authenticated;

create or replace function public.to_trash()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.trash (table_name, row_id, data, deleted_by)
  values (tg_table_name, old.id, to_jsonb(old), auth.uid())
  on conflict (table_name, row_id)
  do update set data = excluded.data, deleted_by = excluded.deleted_by, deleted_at = now();
  return old;
end $$;
-- obnovení (znovuvložení se stejným id) položku z koše odstraní
create or replace function public.from_trash()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  delete from public.trash where table_name = tg_table_name and row_id = new.id;
  return new;
end $$;
revoke all on function public.to_trash() from public, anon, authenticated;
revoke all on function public.from_trash() from public, anon, authenticated;

drop trigger if exists tasks_to_trash on public.tasks;
create trigger tasks_to_trash before delete on public.tasks for each row execute function public.to_trash();
drop trigger if exists events_to_trash on public.events;
create trigger events_to_trash before delete on public.events for each row execute function public.to_trash();
-- název „z_…“: AFTER triggery běží abecedně, upozornění (queue_change) musí koš vidět dřív, než ho tohle vyčistí
drop trigger if exists tasks_z_from_trash on public.tasks;
create trigger tasks_z_from_trash after insert on public.tasks for each row execute function public.from_trash();
drop trigger if exists events_z_from_trash on public.events;
create trigger events_z_from_trash after insert on public.events for each row execute function public.from_trash();

-- ---------- realtime pro nové tabulky
do $$
declare t text;
begin
  foreach t in array array['shopping_templates'] loop
    if not exists (select 1 from pg_publication_tables
                   where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- ---------- opakované úkoly: + poznámka, podúkoly (od znova), střídání
create or replace function public.spawn_next_occurrence()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  step      interval;
  today     date := (now() at time zone 'Europe/Prague')::date;
  due       date;
  n         int;
  v_assign  uuid := new.assignee;
begin
  if new.repeat is null or not new.done or coalesce(old.done, false) then
    return new;
  end if;

  step := case new.repeat
            when 'daily'  then interval '1 day'
            when 'weekly' then interval '7 days'
            else               interval '1 month'
          end;

  -- další termín: nejbližší ≥ dnes, počítaný vždy od původního termínu (měsíční na 31. nesklouzne)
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

  -- střídání: další výskyt dostane druhý člen
  if new.rotate and new.assignee is not null then
    select user_id into v_assign from public.members
     where user_id <> new.assignee order by name limit 1;
    v_assign := coalesce(v_assign, new.assignee);
  end if;

  perform set_config('nv.spawning', '1', true);   -- ať o tom nechodí upozornění „nový úkol“
  insert into public.tasks (title, due_date, assignee, priority, remind_at, repeat, note, checklist, rotate)
  values (
    new.title, due, v_assign, new.priority,
    case when new.remind_at is null then null
         else ((new.remind_at at time zone 'Europe/Prague') + step * n) at time zone 'Europe/Prague' end,
    new.repeat, new.note,
    case when new.checklist is null then null
         else (select coalesce(jsonb_agg(jsonb_set(x, '{d}', 'false'::jsonb)), '[]'::jsonb)
                 from jsonb_array_elements(new.checklist) x) end,
    new.rotate
  );
  perform set_config('nv.spawning', '', true);
  return new;
end $$;

-- ---------- upozornění na změny od druhého
create table if not exists public.notify_queue (
  id         bigserial primary key,
  recipient  uuid not null references public.members (user_id) on delete cascade,
  actor      uuid,
  line       text not null,
  created_at timestamptz not null default now()
);
alter table public.notify_queue enable row level security;   -- žádné policy = klienti nemají přístup
revoke all on public.notify_queue from anon, authenticated;

create or replace function public.prio_icon(p int) returns text
language sql immutable as $$ select case p when 1 then '🔴 ' when 2 then '🟠 ' else '🟢 ' end $$;

create or replace function public.queue_change()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_actor  uuid := auth.uid();
  v_target uuid;      -- komu položka patří (null = oba)
  v_line   text;
begin
  if v_actor is null or coalesce(current_setting('nv.spawning', true), '') = '1' then
    return new;       -- cron, servis nebo automaticky vytvořený výskyt
  end if;

  if tg_op = 'INSERT' then
    -- obnovení z koše / „Zpět“ znovu vkládá staré řádky – o těch neposílat
    if new.created_at < now() - interval '10 minutes' then return new; end if;
    if tg_table_name in ('tasks','events') and exists (select 1 from public.trash t where t.table_name = tg_table_name and t.row_id = new.id) then
      return new;   -- obnovení z koše
    end if;
    if tg_table_name = 'tasks' then
      v_target := new.assignee;
      v_line := '➕ ' || public.prio_icon(new.priority) || new.title
                || coalesce('  (' || to_char(new.due_date, 'DD.MM.') || ')', '');
    elsif tg_table_name = 'events' then
      v_target := new.owner;
      v_line := '📅 ' || new.title || '  ('
                || case when new.all_day then to_char(new.start_at at time zone 'Europe/Prague', 'DD.MM.')
                        else to_char(new.start_at at time zone 'Europe/Prague', 'DD.MM. HH24:MI') end || ')';
    else
      v_target := null;
      v_line := '🛒 ' || new.title || coalesce(' (' || new.qty || ')', '');
    end if;
  elsif tg_op = 'UPDATE' and tg_table_name = 'tasks' then
    if not (new.done and not old.done) then return new; end if;
    v_target := new.assignee;
    v_line := '✅ ' || new.title;
  else
    return new;
  end if;

  insert into public.notify_queue (recipient, actor, line)
  select m.user_id, v_actor, v_line
    from public.members m
   where m.user_id <> v_actor and m.notify_changes and m.ntfy_topic is not null
     and (v_target is null or v_target = m.user_id);
  return new;
end $$;
revoke all on function public.queue_change() from public, anon, authenticated;

drop trigger if exists tasks_queue_change on public.tasks;
create trigger tasks_queue_change after insert or update of done on public.tasks
  for each row execute function public.queue_change();
drop trigger if exists events_queue_change on public.events;
create trigger events_queue_change after insert on public.events
  for each row execute function public.queue_change();
drop trigger if exists shopping_queue_change on public.shopping_items;
create trigger shopping_queue_change after insert on public.shopping_items
  for each row execute function public.queue_change();

-- Odesílá souhrn: čeká, až druhý 90 s nic nepřidá (aby 10 položek nákupu = 1 zpráva), max. 10 min.
create or replace function public.send_change_notices()
returns void language plpgsql security definer set search_path = public as $$
declare
  r      record;
  v_cnt  int;
  v_body text;
begin
  for r in
    select q.recipient, m.ntfy_topic, a.name as actor_name, max(q.id) as last_id
      from public.notify_queue q
      join public.members m on m.user_id = q.recipient
      left join public.members a on a.user_id = q.actor
     group by q.recipient, m.ntfy_topic, a.name
    having max(q.created_at) <= now() - interval '90 seconds'
        or min(q.created_at) <= now() - interval '10 minutes'
  loop
    select count(*) into v_cnt from public.notify_queue where recipient = r.recipient and id <= r.last_id;
    select string_agg(line, E'\n' order by id) into v_body from (
      select line, id from public.notify_queue
       where recipient = r.recipient and id <= r.last_id order by id limit 15) s;
    if v_cnt > 15 then v_body := v_body || E'\n… a další ' || (v_cnt - 15); end if;
    if r.ntfy_topic is not null then
      perform public.ntfy(r.ntfy_topic, '👫 ' || coalesce(r.actor_name, 'Změna') || ' · '
                          || v_cnt || case when v_cnt = 1 then ' novinka' when v_cnt < 5 then ' novinky' else ' novinek' end,
                          v_body, 3, array['bell']);
    end if;
    delete from public.notify_queue where recipient = r.recipient and id <= r.last_id;
  end loop;
end $$;
revoke all on function public.send_change_notices() from public, anon, authenticated;

-- ---------- každoroční výročí: datum v daném roce (29. 2. → 28. 2. v nepřestupném)
create or replace function public.anniversary_in(p_start timestamptz, p_year int) returns date
language plpgsql immutable as $$
declare d date := (p_start at time zone 'Europe/Prague')::date;
begin
  begin
    return make_date(p_year, extract(month from d)::int, extract(day from d)::int);
  exception when others then
    return make_date(p_year, 2, 28);
  end;
end $$;

-- ---------- hodinové doplňky: 🔴 připomínky (12 a 17 h), narozeniny (8 h)
create or replace function public.send_hourly_extras(p_hour int default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  m       record;
  r       record;
  v_today date := (now() at time zone 'Europe/Prague')::date;
  v_hour  int  := coalesce(p_hour, extract(hour from now() at time zone 'Europe/Prague')::int);   -- p_hour jen pro testy
  v_list  text;
  v_cnt   int;
  v_ann   date;
begin
  if v_hour in (12, 17) then
    for m in select user_id, ntfy_topic from members where ntfy_topic is not null and nag_red loop
      select count(*) into v_cnt from tasks
       where not done and priority = 1 and (due_date is null or due_date <= v_today)
         and (assignee is null or assignee = m.user_id);
      select string_agg('• ' || title || coalesce('  (' || to_char(due_date, 'DD.MM.') || ')', ''), E'\n' order by due_date nulls last)
        into v_list
        from (select title, due_date from tasks
               where not done and priority = 1 and (due_date is null or due_date <= v_today)
                 and (assignee is null or assignee = m.user_id)
               order by due_date nulls last limit 10) s;
      if v_cnt > 10 then v_list := v_list || E'\n… a další ' || (v_cnt - 10); end if;
      if v_cnt > 0 then
        perform public.ntfy(m.ntfy_topic, '🔴 Pořád čeká: ' || v_cnt, v_list, 4, array['red_circle']);
      end if;
    end loop;
  end if;

  if v_hour = 8 then
    for r in select id, title, owner, start_at, remind_days from events where yearly and remind_days is not null loop
      v_ann := public.anniversary_in(r.start_at, extract(year from v_today)::int);
      if v_ann < v_today then v_ann := public.anniversary_in(r.start_at, extract(year from v_today)::int + 1); end if;
      if v_ann - v_today = r.remind_days then
        for m in select ntfy_topic from members
                  where ntfy_topic is not null and (r.owner is null or user_id = r.owner) loop
          perform public.ntfy(m.ntfy_topic,
            '🎂 ' || r.title,
            case when r.remind_days = 0 then 'Dnes' when r.remind_days = 1 then 'Zítra' else 'Za ' || r.remind_days || ' dní' end
              || ' (' || to_char(v_ann, 'DD.MM.') || ')'
              || case when extract(year from v_ann) > extract(year from r.start_at at time zone 'Europe/Prague')
                      then ' · ' || (extract(year from v_ann) - extract(year from r.start_at at time zone 'Europe/Prague'))::int || '. výročí'
                      else '' end,
            4, array['birthday']);
        end loop;
      end if;
    end loop;
  end if;
end $$;
revoke all on function public.send_hourly_extras(int) from public, anon, authenticated;

-- ---------- ranní přehled: + vícedenní a každoroční události, nákup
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
  c_max    constant int := 10;      -- max. položek v jedné sekci (ntfy má limit délky zprávy)
  v_events text;
  v_late   text;  n_late  int;
  v_today_t text; n_today int;
  v_rest   text;  n_rest  int;
  v_shop   text;  n_shop  int;
  n_red    int;
  v_msg    text;
begin
  for m in
    select user_id, name, ntfy_topic from members
    where ntfy_topic is not null and digest_hour = v_hour
  loop
    -- Dnešní události (včetně vícedenních, které dnes probíhají, a dnešních výročí)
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

    -- Po termínu
    select count(*) into n_late from tasks
     where not done and due_date < v_today and (assignee is null or assignee = m.user_id);
    select string_agg(line, E'\n' order by priority, due_date) into v_late from (
      select '• ' || public.prio_icon(priority) || title || '  (' || to_char(due_date, 'DD.MM.') || ')' as line, priority, due_date
        from tasks
       where not done and due_date < v_today and (assignee is null or assignee = m.user_id)
       order by priority, due_date limit c_max) s;

    -- Na dnes
    select count(*) into n_today from tasks
     where not done and due_date = v_today and (assignee is null or assignee = m.user_id);
    select string_agg(line, E'\n' order by priority, created_at) into v_today_t from (
      select '• ' || public.prio_icon(priority) || title as line, priority, created_at
        from tasks
       where not done and due_date = v_today and (assignee is null or assignee = m.user_id)
       order by priority, created_at limit c_max) s;

    -- Ostatní nehotové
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

    -- Nákup
    select count(*) into n_shop from shopping_items where not done;
    select string_agg(title || coalesce(' (' || qty || ')', ''), ', ' order by created_at) into v_shop
      from (select title, qty, created_at from shopping_items where not done order by created_at limit 12) s;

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
           || case when n_shop > 12 then ' …' else '' end end
    );

    if coalesce(v_msg, '') <> '' then
      perform public.ntfy(m.ntfy_topic, 'Dobré ráno, ' || m.name || ' ☀', v_msg,
                          case when n_late > 0 or n_red > 0 then 4 else 3 end,
                          array['sunrise']);
    end if;
  end loop;
end $function$;

-- ---------- iCal odběr: GET /rest/v1/rpc/ics?token=…&apikey=…
-- Kalendáře posílají „Accept: */*“, proto funkce vrací doménu "*/*" (PostgREST ji použije pro jakýkoli
-- Accept) a Content-Type nastaví sama přes response.headers.
do $$
begin
  if not exists (select 1 from pg_type where typname = '*/*') then
    create domain "*/*" as bytea;
  end if;
end $$;
drop function if exists public.ics(text);

create or replace function public.ics_escape(t text) returns text
language sql immutable as $$
  select replace(replace(replace(replace(coalesce(t, ''), '\', '\\'), ';', '\;'), ',', '\,'), E'\n', '\n')
$$;

create or replace function public.ics(token text)
returns "*/*"
language plpgsql stable security definer set search_path = public as $$
declare
  v_uid  uuid;
  v_out  text;
  v_now  text := to_char(now() at time zone 'UTC', 'YYYYMMDD"T"HH24MISS"Z"');
begin
  if token is null or token !~ '^[a-f0-9]{32,64}$' then
    raise exception 'invalid token' using errcode = '28000';
  end if;
  select user_id into v_uid from members where ical_token = token;
  if v_uid is null then
    raise exception 'invalid token' using errcode = '28000';
  end if;

  select string_agg(ev, E'\r\n') into v_out from (
    -- události
    select concat_ws(E'\r\n',
      'BEGIN:VEVENT',
      'UID:' || e.id || '@nase-veci',
      'DTSTAMP:' || v_now,
      case when e.all_day or e.yearly
           then 'DTSTART;VALUE=DATE:' || to_char((e.start_at at time zone 'Europe/Prague')::date, 'YYYYMMDD')
           else 'DTSTART:' || to_char(e.start_at at time zone 'UTC', 'YYYYMMDD"T"HH24MISS"Z"') end,
      case when e.all_day or e.yearly
           then 'DTEND;VALUE=DATE:' || to_char(coalesce(e.end_date, (e.start_at at time zone 'Europe/Prague')::date) + 1, 'YYYYMMDD')
           when e.end_date is not null
           then 'DTEND:' || to_char(((e.end_date + ((e.start_at at time zone 'Europe/Prague')::time + interval '1 hour')) at time zone 'Europe/Prague') at time zone 'UTC', 'YYYYMMDD"T"HH24MISS"Z"')
           else 'DTEND:' || to_char((e.start_at + interval '1 hour') at time zone 'UTC', 'YYYYMMDD"T"HH24MISS"Z"') end,
      case when e.yearly then 'RRULE:FREQ=YEARLY' end,
      'SUMMARY:' || public.ics_escape(case when e.yearly then '🎂 ' else '' end || e.title),
      'END:VEVENT') as ev
      from events e
     where e.owner is null or e.owner = v_uid
    union all
    -- nehotové úkoly s termínem jako celodenní položky
    select concat_ws(E'\r\n',
      'BEGIN:VEVENT',
      'UID:' || t.id || '@nase-veci-ukol',
      'DTSTAMP:' || v_now,
      'DTSTART;VALUE=DATE:' || to_char(t.due_date, 'YYYYMMDD'),
      'DTEND;VALUE=DATE:' || to_char(t.due_date + 1, 'YYYYMMDD'),
      'SUMMARY:' || public.ics_escape('✓ ' || public.prio_icon(t.priority) || t.title),
      case when t.note is not null then 'DESCRIPTION:' || public.ics_escape(t.note) end,
      'END:VEVENT')
      from tasks t
     where not t.done and t.due_date is not null and (t.assignee is null or t.assignee = v_uid)
  ) s;

  perform set_config('response.headers',
    '[{"Content-Type":"text/calendar; charset=utf-8"},{"Content-Disposition":"inline; filename=\"nase-veci.ics\""},{"Cache-Control":"no-cache"}]', true);
  return convert_to(concat_ws(E'\r\n',
    'BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//Nase veci//CS', 'CALSCALE:GREGORIAN',
    'X-WR-CALNAME:Naše věci', 'X-WR-TIMEZONE:Europe/Prague', 'REFRESH-INTERVAL;VALUE=DURATION:PT1H',
    v_out, 'END:VCALENDAR') || E'\r\n', 'UTF8');
end $$;
revoke all on function public.ics(text) from public;
grant execute on function public.ics(text) to anon, authenticated;

-- ---------- cron
select cron.schedule('nase-veci-changes', '* * * * *',  'select public.send_change_notices()');
select cron.schedule('nase-veci-extras',  '0 * * * *',  'select public.send_hourly_extras()');
select cron.schedule('nase-veci-trash',   '30 2 * * *', $$delete from public.trash where deleted_at < now() - interval '30 days'$$);

-- ---------- kontrola
select 'tasks: note/checklist/done_by/rotate' as co,
       (select count(*) = 4 from information_schema.columns where table_schema='public' and table_name='tasks'
         and column_name in ('note','checklist','done_by','rotate')) as ok
union all select 'events: yearly/remind_days',
       (select count(*) = 2 from information_schema.columns where table_schema='public' and table_name='events'
         and column_name in ('yearly','remind_days'))
union all select 'members: notify_changes/nag_red/ical_token',
       (select count(*) = 3 from information_schema.columns where table_schema='public' and table_name='members'
         and column_name in ('notify_changes','nag_red','ical_token')) and not exists (select 1 from members where ical_token is null)
union all select 'shopping: category + templates (RLS, realtime)',
       exists (select 1 from information_schema.columns where table_name='shopping_items' and column_name='category')
       and (select relrowsecurity from pg_class where oid = 'public.shopping_templates'::regclass)
       and exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and tablename='shopping_templates')
union all select 'koš + triggery',
       (select relrowsecurity from pg_class where oid = 'public.trash'::regclass)
       and (select count(*) = 4 from pg_trigger where tgname in ('tasks_to_trash','events_to_trash','tasks_z_from_trash','events_z_from_trash'))
union all select 'upozornění na změny',
       (select count(*) = 3 from pg_trigger where tgname in ('tasks_queue_change','events_queue_change','shopping_queue_change'))
union all select 'cron joby',
       (select count(*) = 3 from cron.job where jobname in ('nase-veci-changes','nase-veci-extras','nase-veci-trash'))
union all select 'ics()', exists (select 1 from pg_proc where proname = 'ics');
