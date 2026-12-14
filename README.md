# 🏡 Naše věci

Sdílený **to-do list a kalendář pro dva** (Daniel + Dendulka). Mobilní webová appka (PWA) s přihlášením, prioritami, realtime synchronizací a notifikacemi na mobil, i když je appka zavřená.

> **Pro AI asistenta, který na projektu pokračuje:** nejdřív si přečti sekce [Architektura](#-architektura), [Datový model](#-datový-model) a [Pravidla pro vývoj](#-pravidla-pro-vývoj-důležité). Projekt je záměrně **jednoduchý, bez buildu, bez frameworku a zdarma**. Tak to má zůstat.

---

## ✨ Funkce

| Oblast | Co umí |
|---|---|
| **Přihlášení** | E-mail + heslo (Supabase Auth). Účty existují jen pro dva lidi, registrace z appky není. |
| **Úkoly** | Přidání, odškrtnutí, úprava kliknutím (název, termín, kdo, priorita, připomínka), smazání, hromadné smazání hotových. |
| **Priority** | 🔴 1 = **Důležité!** · 🟠 2 = **Co nejdříve** · 🟢 3 = **Klidně počká** (výchozí). |
| **Přiřazení** | Daniel / Dendulka / 👫 Oba (`assignee = null`). |
| **Filtry** | Vše · podle osoby · Společné · podle priority. |
| **Kalendář** | Měsíční mřížka, výběr dne, události s časem nebo celodenní, mazání. |
| **Realtime** | Změny od druhého se okamžitě propíšou (Supabase Realtime). |
| **Připomínky** | Úkol: konkrétní datum a čas. Událost: 15 min / 1 h / 1 den předem (u celodenních se počítá od 8:00). |
| **Ranní přehled** | Jednou denně ve zvolenou hodinu (5–10): dnešní události, úkoly po termínu, na dnes a další nehotové. |
| **Notifikace** | Přes [ntfy.sh](https://ntfy.sh). Každý má vlastní tajný topic. |
| **PWA** | Dá se přidat na plochu (Android i iOS), tmavý vzhled. |

---

## 🏗 Architektura

```
┌──────────────────────┐      HTTPS       ┌─────────────────────────────┐
│  GitHub Pages        │ ───────────────▶ │  Supabase (Free)            │
│  index.html (vše)    │  supabase-js v2  │  • Postgres + RLS           │
│  manifest + ikony    │ ◀─────────────── │  • Auth (e-mail/heslo)      │
└──────────────────────┘    Realtime      │  • Realtime (tasks, events) │
          │                               │  • pg_cron  (každých 5 min) │
          │ test notifikace               │  • pg_net   (HTTP POST)     │
          ▼                               └──────────────┬──────────────┘
   ┌─────────────┐   push   ┌──────────────┐             │ připomínky,
   │ ntfy app    │ ◀─────── │   ntfy.sh    │ ◀───────────┘ ranní přehled
   │ (mobil)     │          └──────────────┘
   └─────────────┘
```

- **Frontend:** jediný soubor `index.html` (HTML + CSS + vanilla JS). Žádný build ani npm. Supabase klient se načítá z jsDelivr CDN.
- **Backend:** žádný vlastní server. Veškerá logika na serveru běží v Postgresu (RLS, triggery, plpgsql funkce, cron).
- **Notifikace:** cron v Supabase volá `send_due_reminders()` každých 5 minut a `send_daily_digest()` každou celou hodinu. Funkce posílají POST na `https://ntfy.sh` přes `pg_net`.
- **Cena:** 0 Kč (GitHub Pages + Supabase Free + ntfy.sh).

---

## 📁 Soubory

| Soubor | Kde žije | Popis |
|---|---|---|
| `index.html` | GitHub repo | Celá aplikace. Nahoře jsou konstanty `SUPABASE_URL` a `SUPABASE_KEY`. |
| `manifest.json`, `icon-192.png`, `icon-512.png` | GitHub repo | PWA manifest a ikony. |
| `schema.sql` | spuštěno v Supabase | Prvotní tabulky `members`, `tasks`, `events` a RLS. *(Není součástí tohoto balíčku, byl spuštěn při prvním nasazení.)* |
| `members.sql` | spuštěno v Supabase | Přiřazení dvou účtů z Auth do tabulky `members` (jméno). |
| `upgrade-01-pripominky.sql` | spuštěno v Supabase | Priority 1–3, připomínky, ntfy, triggery, cron joby. |
| `upgrade-02-denni-prehled.sql` | spuštěno v Supabase | Ranní přehled se všemi nehotovými úkoly. |
| `NAVOD-v2.md` | — | Postup nasazení v2 pro uživatele. |
| `README.md` | GitHub repo | Tento soubor. |

**Migrace se spouští ručně** v Supabase: SQL Editor → New query → Run. Číslují se `upgrade-NN-popis.sql` a musí být **idempotentní** (`if not exists`, `create or replace`, `drop ... if exists`).

---

## 🗄 Datový model

> Sloupce jsou odvozené z kódu appky a z migrací. Při pochybnostech ověř skutečný stav v Supabase (Table Editor), protože původní `schema.sql` tu není přiložený.

### `public.members`: kdo appku používá (2 řádky)
| Sloupec | Typ | Poznámka |
|---|---|---|
| `user_id` | uuid | = `auth.users.id` |
| `name` | text | zobrazované jméno |
| `ntfy_topic` | text, null | tajný ntfy topic, `^[A-Za-z0-9_-]{8,64}$` |
| `digest_hour` | smallint, null | hodina ranního přehledu (0–23, v UI 5–10), `null` = neposílat |

### `public.tasks`
| Sloupec | Typ | Poznámka |
|---|---|---|
| `id` | uuid/bigint | PK |
| `title` | text | |
| `done` | boolean | |
| `done_at` | timestamptz, null | |
| `due_date` | date, null | termín (bez času) |
| `assignee` | uuid, null | `members.user_id`; **`null` = oba** |
| `priority` | int | 1 🔴 / 2 🟠 / 3 🟢, default 3 |
| `remind_at` | timestamptz, null | kdy poslat připomínku |
| `reminded` | boolean | už odesláno; trigger ho vynuluje při změně `remind_at` |
| `created_at` | timestamptz | |

### `public.events`
| Sloupec | Typ | Poznámka |
|---|---|---|
| `id` | | PK |
| `title` | text | |
| `start_at` | timestamptz | celodenní = půlnoc lokálního času |
| `all_day` | boolean | |
| `owner` | uuid, null | **`null` = oba** |
| `remind_at`, `reminded` | | jako u úkolů |

### Serverové funkce (Postgres)
| Funkce | Co dělá |
|---|---|
| `app_url()` | Vrací URL appky na GitHub Pages (otevře se po kliknutí na notifikaci). |
| `ntfy(topic, title, msg, prio, tags)` | Odešle notifikaci přes `pg_net`. `security definer`, revoke pro `anon`/`authenticated`. |
| `send_due_reminders()` | Pošle splatné připomínky úkolů a událostí. Starší než 1 den přeskočí. Nastaví `reminded = true`. |
| `send_daily_digest()` | Ranní přehled pro členy, jejichž `digest_hour` = aktuální hodina (Europe/Prague). Max. 10 položek na sekci. |
| `reset_reminded()` | Trigger: změna `remind_at` vede na `reminded = false`. |

**Cron joby:** `nase-veci-reminders` (`*/5 * * * *`) a `nase-veci-digest` (`0 * * * *`). Kontrola: `select * from cron.job;`

**Časové pásmo:** server počítá v `Europe/Prague`. Frontend posílá `timestamptz` přes `toISOString()`.

---

## 🧭 Struktura `index.html`

```
<head>      meta, PWA, supabase-js z CDN, <style> (CSS proměnné --p1/--p2/--p3 = barvy priorit)
<body>      #login · #main (záložky Úkoly / Kalendář) · dialogy #editDlg (úprava úkolu), #setDlg (notifikace)
<script>
  SUPABASE_URL / SUPABASE_KEY
  state = { user, members, tasks, events, filter, month, selected, editId, channel, ... }
  helpery:   $, ymd, parseYmd, esc (XSS!), toLocalInput/fromLocalInput, toast, run(promise, okMsg)
  auth:      showLogin, start(user) → loadMembers → loadAll → realtime kanál "zmeny"
  úkoly:     renderFilters, matchesFilter, taskHtml, renderTasks, handleTaskClick, openEdit
  nastavení: randomTopic, test notifikace (POST z prohlížeče na ntfy.sh), uložení do members
  kalendář:  renderCalendar, renderDay, eventForm
```

Vzor práce s daty: **zapiš do Supabase přes `run()` → `loadAll()` → přerenderuj.** Realtime navíc zavolá `loadAll()` při změně od druhého uživatele. Žádný lokální cache ani optimistické updaty.

---

## 🚀 Nasazení od nuly

1. **Supabase:** založ projekt (region EU). V SQL Editoru spusť postupně `schema.sql`, pak v Authentication → Users vytvoř 2 uživatele, spusť `members.sql`, `upgrade-01-pripominky.sql` (předtím uprav `app_url()`) a `upgrade-02-denni-prehled.sql`.
2. **Klíče:** Project Settings → API. Zkopíruj **Project URL** a **publishable/anon key** do `index.html`.
3. **GitHub:** veřejné repo, nahraj `index.html`, `manifest.json`, ikony a README. Pak Settings → Pages → Deploy from branch `main` / root.
4. **ntfy:** v appce ⚙️ → Vygenerovat → Uložit. V mobilní appce ntfy se přihlas k odběru stejného topicu (server ntfy.sh). Ověř tlačítkem *Poslat test*.

### Nasazení změny
- Frontend: přepiš `index.html` na GitHubu (commit). Za ~1 min je změna live, v mobilu pomůže znovuotevření appky.
- Databáze: nový soubor `upgrade-NN-*.sql` a ruční spuštění v SQL Editoru.

---

## 🔐 Bezpečnost

- Do `index.html` patří **jen publishable/anon klíč**. **Nikdy** `service_role` / `sb_secret`, protože repo je veřejné.
- Ochranu dat zajišťuje **RLS**. Každá nová tabulka musí mít `enable row level security` a policy pro `authenticated`, které ověří členství v `members`.
- `ntfy_topic` funguje jako heslo: kdo ho zná, může notifikace číst i posílat.
- Veškerý uživatelský text se do HTML vkládá přes `esc()`.
- Funkce posílající notifikace mají `revoke all ... from public, anon, authenticated`.

---

## ⚠️ Známá omezení

- **Supabase Free se po ~7 dnech nečinnosti může uspat.** Není ověřené, jestli tomu zabrání cron. Při uspání nechodí notifikace a projekt je potřeba v dashboardu probudit.
- **Žádné automatické zálohy** na Free plánu. Ruční export: Table Editor → Export CSV.
- Připomínky mají zpoždění **až 5 minut** (interval cronu).
- Události **nejdou upravit**, jen smazat a vytvořit znovu.
- Kalendář načítá události jen **120 dní zpět**.
- Test notifikace jde z prohlížeče, ostatní notifikace ze Supabase. Když funguje test a nefunguje připomínka, hledej problém v cronu nebo `pg_net`.

### Debug
```sql
select * from cron.job;                                          -- jsou joby?
select * from cron.job_run_details order by start_time desc limit 20; -- běží? chyby?
select * from net._http_response order by created desc limit 20;  -- odpovědi z ntfy.sh
select public.send_due_reminders();                              -- ruční spuštění
```

---

## 🛠 Pravidla pro vývoj (důležité)

1. **Žádný build, framework ani npm.** Vše zůstává v jednom `index.html` s vanilla JS. Nové knihovny jen z CDN a jen když je to opravdu nutné.
2. **Zdarma.** Žádná placená služba ani nic, co vyžaduje kartu.
3. **UI je česky**, kód a identifikátory anglicky, komentáře mohou být česky.
4. **Mobile-first**, tmavý vzhled, max. šířka 640 px. Barvy přes CSS proměnné v `:root`.
5. **Priority:** 1 = červená, 2 = oranžová, 3 = zelená. Nové úkoly mají 3. Neměnit význam čísel.
6. **`null` v `assignee`/`owner` = společné pro oba.** Respektovat to ve filtrech, notifikacích i přehledu.
7. **Změny DB jen jako nová idempotentní migrace** `upgrade-NN-*.sql`. Staré migrace neupravovat.
8. Každá nová tabulka: RLS + přidat ji do realtime publikace (`alter publication supabase_realtime add table ...`) + odběr v `start()`.
9. Před odevzdáním zkontroluj JS syntaxi (`node --check` na vytaženém skriptu) a vyzkoušej SQL v Supabase.
10. Uživatel chce **hotové soubory ke stažení a krátký návod krok za krokem**, ne teorii.

---

## 🗺 Roadmapa / nápady

- [ ] 🔁 **Opakované úkoly** (denně / týdně / měsíčně): sloupec `repeat`, po odškrtnutí vytvořit další výskyt.
- [ ] 🛒 **Nákupní seznam**: samostatná záložka, rychlé odškrtávání, sdílený.
- [ ] ✏️ **Úprava událostí** (dialog jako u úkolů) a vícedenní události.
- [ ] 🔢 Řazení úkolů podle priority nebo termínu (teď jen filtr).
- [ ] 📝 Poznámka/popis u úkolu, podúkoly (checklist).
- [ ] 🔔 Opakovaná připomínka u 🔴 úkolů, dokud nejsou hotové.
- [ ] 🗓 Export kalendáře do iCal (`.ics`) pro Google/Outlook kalendář.
- [ ] 💾 Ruční záloha a obnova (export/import JSON z appky).
- [ ] 🎉 Drobnosti: konfety po odškrtnutí, statistika „hotovo tento týden“.

---

## 📜 Historie verzí

| Verze | Co přinesla |
|---|---|
| **v1** | Přihlášení, sdílené úkoly, priority, přiřazení, měsíční kalendář, realtime, PWA. |
| **v2** (`upgrade-01`) | Úprava úkolů, 3 barevné priority, připomínky úkolů a událostí přes ntfy, ranní přehled, nastavení notifikací. |
| **v2.1** (`upgrade-02`) | Ranní přehled obsahuje všechny nehotové úkoly (po termínu, dnes, ostatní). |
