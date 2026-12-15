# 🏡 Naše věci

Sdílený **to-do list, kalendář a nákupní seznam pro dva** (Daniel + Dendulka). Instalovatelná mobilní webová appka (PWA) s přihlášením, prioritami, realtime synchronizací, prací offline a notifikacemi na mobil, i když je appka zavřená.

> **Pro AI asistenta, který na projektu pokračuje:** nejdřív si přečti sekce [Architektura](#-architektura), [Datový model](#-datový-model) a [Pravidla pro vývoj](#-pravidla-pro-vývoj-důležité). Projekt je záměrně **jednoduchý, bez buildu, bez frameworku a zdarma**. Tak to má zůstat.

---

## ✨ Funkce

| Oblast | Co umí |
|---|---|
| **Přihlášení** | E-mail + heslo (Supabase Auth). Účty existují jen pro dva lidi, registrace z appky není. |
| **Úkoly** | Přidání přes ＋ (spodní panel, rychlé termíny Dnes/Zítra/Víkend), odškrtnutí, úprava klepnutím, smazání s „Zpět“, hromadné smazání hotových. |
| **Rychlé zadání** | Jedna věta: „zítra v 18 vyzvednout balík !! @Dendulka týdně“ → termín, připomínka, priorita, osoba, opakování. Před uložením ukáže, co rozpoznalo (✕ = nepoužít). Funguje i u událostí. |
| **Poznámka a podúkoly** | Poznámka (max 2000 znaků) a checklist až 50 podúkolů; v seznamu „📝“ a „☑ 2/5“. |
| **Opakování** | Denně / týdně / měsíčně, volitelně **střídání** (další výskyt dostane druhý). Další výskyt vytvoří trigger v DB, podúkoly začnou od znova. |
| **Priority** | 🔴 1 = **Důležité!** · 🟠 2 = **Co nejdříve** · 🟢 3 = **Klidně počká** (výchozí). 🔴 se připomíná ve 12 a 17 h, dokud není hotové. |
| **Přiřazení** | Daniel / Dendulka / 👫 Oba (`assignee = null`). U hotových je vidět, kdo je splnil. |
| **Filtry a řazení** | Filtry: vše · osoba · společné · priorita. Řazení (čip ↕): termín / priorita / osoba. |
| **Kalendář** | Měsíc (přejetím jiný měsíc) a **týden**. Události s časem / celodenní / **vícedenní** / **každoroční** (narozeniny, výročí s počtem let a připomínkou N dní předem). |
| **iCal** | Odběr kalendáře do Google / Apple kalendáře (tajný odkaz, sám se aktualizuje) a stažení `.ics`. |
| **Nákup** | **Víc seznamů** (Nákup, Drogerie, Ikea…) s vlastním pořadím kategorií. Kategorie podle uliček (odhad z názvu, dá se změnit). **Chytré zadání**: „2x máslo“, „sýr 200 g“, víc věcí čárkou nebo vložením řádků, „!“ = 🔴 nutné (nahoře). **Duplicity se slučují** (sečte množství, koupené oživí). Cena, poznámka a **fotka** u položky, odhad ceny nákupu. **Šablony** (přidají jen chybějící), **recepty** s přepočtem porcí. **Často kupujete** a **Asi dochází** (z historie nákupů). **Sdílení** seznamu do zprávy. |
| **Jdu nakupovat** | Zapne režim obchodu (velké položky, displej nezhasne) a pošle druhému „🏪 Daniel jde nakupovat, chceš něco?“. Na konci zadáš útratu a druhému přijde „✅ Nakoupeno“. Útrata po měsících v ☰ Více. |
| **Mobil** | Spodní lišta, plovoucí ＋, gesta (doprava = hotovo, doleva = smazat), potažení dolů = obnovit, vibrace, konfety (🔴 hotovo, nákup vyprázdněn), odznaky, zkratky na ikoně. |
| **Offline** | Appka naběhne bez signálu z mezipaměti, změny se řadí do fronty a odešlou se po připojení. |
| **Realtime** | Změny od druhého se okamžitě propíšou (Supabase Realtime). |
| **Notifikace** | Přes [ntfy.sh](https://ntfy.sh), každý má vlastní tajný topic: připomínky, ranní přehled, **novinky od druhého** (souhrn po 90 s klidu), 🔴 připomínky, narozeniny. Vše jde vypnout v ☰ Více. |
| **Ranní přehled** | Ve zvolenou hodinu (5–10): dnešní události (i vícedenní a výročí), po termínu, na dnes, další nehotové, nákup. |
| **Statistika** | „Hotovo tento týden“ po osobách. |
| **Záloha a koš** | Stažení zálohy (JSON) a obnova (jen doplní chybějící). Smazané úkoly a události jsou 30 dní v koši. |
| **Keepalive** | GitHub Actions denně „ťukne“ Supabase, aby se Free projekt neuspal. |
| **PWA** | Instalace na plochu (Android tlačítkem, iOS návodem), service worker, lišta „Nová verze → Obnovit“. |

---

## 🏗 Architektura

```
┌──────────────────────┐      HTTPS       ┌──────────────────────────────────┐
│  GitHub Pages        │ ───────────────▶ │  Supabase (Free)                 │
│  index.html (vše)    │  supabase-js v2  │  • Postgres + RLS + triggery     │
│  sw.js, manifest     │ ◀─────────────── │  • Auth (e-mail/heslo)           │
└──────────────────────┘    Realtime      │  • Realtime                      │
          │                               │  • pg_cron, pg_net               │
          │ test notifikace               │  • PostgREST rpc/ics (iCal)      │
          ▼                               └───────────┬──────────────────────┘
   ┌─────────────┐   push   ┌──────────────┐          │ připomínky, přehled,
   │ ntfy app    │ ◀─────── │   ntfy.sh    │ ◀────────┘ novinky, 🔴, 🎂
   └─────────────┘          └──────────────┘
   GitHub Actions (keepalive.yml) ──denně──▶ Supabase REST
   Google / Apple kalendář ──GET──▶ /rest/v1/rpc/ics?token=…&apikey=…
```

- **Frontend:** jediný soubor `index.html` (HTML + CSS + vanilla JS). Žádný build ani npm. supabase-js z jsDelivr v **připnuté verzi s SRI**. Při změně verze uprav URL i hash v `index.html` a URL v `sw.js`.
- **Service worker (`sw.js`):** stránka nejdřív ze sítě (max 3 s), pak z mezipaměti; statické soubory a supabase-js z mezipaměti. Supabase API a ntfy nikdy neukládá.
- **Backend:** žádný vlastní server. Logika běží v Postgresu (RLS, triggery, plpgsql, cron).
- **Cena:** 0 Kč (GitHub Pages + Actions, Supabase Free, ntfy.sh).

---

## 📁 Soubory

| Soubor | Popis |
|---|---|
| `index.html` | Celá aplikace. Nahoře `SUPABASE_URL`, `SUPABASE_KEY`, `APP_VERSION`. |
| `manifest.json` | PWA manifest (název, barvy, ikony, zkratky). |
| `sw.js` | Service worker. **Při každém vydání zvyš `VERSION`.** |
| `icon-*.png`, `apple-touch-icon.png` | Ikony (maskable pro Android, 180 px pro iOS). |
| `.github/workflows/keepalive.yml` | Denní ping Supabase + udržení workflow zapnutého. |
| `upgrade-03-mobil.sql` | v3: `events.end_date`, `tasks.repeat` + trigger, `shopping_items`. |
| `upgrade-05-nakup.sql` | v5: seznamy, nutné/cena/poznámka/fotka u položek, historie nákupů, útrata, recepty, „Jdu nakupovat“, „Asi dochází“, bucket `shop-photos`. |
| `upgrade-04-vse.sql` | v4: poznámky, podúkoly, `done_by`, střídání, výročí, kategorie, šablony, koš, novinky, 🔴 připomínky, nový přehled, iCal. |
| `README.md` | Tento soubor. |

Starší skripty (`schema.sql`, `members.sql`, `upgrade-01`, `upgrade-02`) byly spuštěné při dřívějších nasazeních a v repu nejsou. **Migrace se spouští ručně** (SQL Editor → New query → Run), číslují se `upgrade-NN-popis.sql` a musí být **idempotentní**.

---

## 🗄 Datový model

Ověřeno proti skutečné databázi (prosinec 2026).

### `members` (2 řádky)
`user_id` uuid PK (= `auth.users.id`) · `name` · `color` · `ntfy_topic` (tajný, `^[A-Za-z0-9_-]{8,64}$`) · `digest_hour` (0–23, `null` = neposílat) · `notify_changes` bool · `nag_red` bool · `ical_token` (64 hex, unikátní, tajný). RLS: čtení pro členy, úprava jen vlastního řádku.

### `tasks`
`id` uuid (posílá appka, kvůli offline frontě) · `title` · `done` · `done_at` · `done_by` (nastaví trigger z `auth.uid()`) · `due_date` · `assignee` (**`null` = oba**) · `priority` 1–3 · `remind_at` · `reminded` · `repeat` (`daily`/`weekly`/`monthly`) · `rotate` · `note` · `checklist` jsonb `[{t, d}]` · `created_by` · `created_at`.

### `events`
`id` · `title` · `start_at` (celodenní = půlnoc místního času) · `all_day` · `end_date` (poslední den vícedenní) · `owner` (**`null` = oba**) · `remind_at`, `reminded` · `yearly` · `remind_days` (u každoročních: kolik dní předem, v 8 h) · `created_by` · `created_at`.

### Nákup
- `shopping_lists`: `id` · `name` · `emoji` · `cat_order` jsonb (pořadí klíčů kategorií) · `position`. Výchozí seznam má pevné id `00000000-0000-4000-8000-000000000001` (nejde smazat). Smazání seznamu smaže i jeho položky.
- `shopping_items`: `id` · `list_id` (default výchozí seznam) · `title` · `qty` · `category` (klíč z `CATS` v `index.html`) · `urgent` · `price` (za položku celkem) · `note` · `photo` (cesta `item_id/uuid.jpg` v bucketu `shop-photos`) · `done` · `created_by` · `created_at`.
- `shopping_templates`: `id` · `name` · `items` jsonb `[{title, qty, category}]`.
- `recipes`: `id` · `name` · `servings` · `items` jsonb `[{title, qty}]` · `note` (postup).
- `shopping_log`: historie nákupů, plní ji trigger při „koupeno“ (při vrácení do 12 h se záznam smaže). Klienti jen čtou. Mazání po 400 dnech cronem.
- `shopping_trips`: `list_id` · `total` · `items` · `started_at` · `finished_at` (útrata).
- `shopping_pings`: ochrana proti spamu „Jdu nakupovat“ (5 min), klienti bez přístupu.
- Storage bucket `shop-photos`: soukromý, max 2 MB, jen JPEG, přístup jen pro členy. Appka fotky zmenšuje na 1280 px. Soubory maže appka přes Storage API (přímé mazání v SQL Supabase blokuje).

### `trash`, `notify_queue` (serverové)
`trash`: smazané úkoly/události jako `jsonb` (trigger `to_trash` před smazáním); znovuvložení se stejným `id` položku z koše odstraní. Mazání po 30 dnech cronem. Členové čtou a mažou, vkládá jen trigger.
`notify_queue`: fronta novinek pro druhého; klienti k ní nemají přístup.

RLS u všech tabulek: jen přihlášení členové (`is_member()`), `anon` nic.

### Serverové funkce a triggery
| Funkce | Co dělá |
|---|---|
| `ntfy(topic, title, msg, prio, tags)` | Odešle notifikaci přes `pg_net`. |
| `send_due_reminders()` | Splatné připomínky úkolů a událostí (cron */5). |
| `send_daily_digest()` | Ranní přehled (cron každou hodinu, posílá podle `digest_hour`). |
| `send_hourly_extras(p_hour)` | 🔴 připomínky ve 12 a 17 h, narozeniny/výročí v 8 h (cron každou hodinu). |
| `send_change_notices()` | Souhrn novinek z `notify_queue`, když druhý 90 s nic nepřidá, nejpozději po 10 min (cron každou minutu). |
| `queue_change()` | Trigger na `tasks` (nový, splněný), `events` (nová), `shopping_items` (nová). Nehlásí vlastní změny, automatické výskyty ani obnovení. |
| `spawn_next_occurrence()` | Trigger: po odškrtnutí opakovaného úkolu vloží další výskyt (≥ dnes, střídání, podúkoly od znova). |
| `set_done_by()`, `reset_reminded()` | Kdo splnil · změna `remind_at` vynuluje `reminded`. |
| `to_trash()`, `from_trash()` | Koš. Trigger `*_z_from_trash` se jmenuje se „z_“, aby běžel po `queue_change` (AFTER triggery běží abecedně). |
| `ics(token)` | iCal pro odběr. Vrací doménu `"*/*"` (bytea) a Content-Type nastaví přes `response.headers`, aby fungovala pro jakýkoli `Accept`. Volatelná i pro `anon`, bez platného tokenu vrátí 403. |
| `anniversary_in(start, year)` | Datum výročí v roce (29. 2. → 28. 2.). |
| `shopping_ping(kind, list, count)` | RPC pro „Jdu nakupovat“ (`going`) a „Nakoupeno“ (`done`) → ntfy druhému (jen s `notify_changes`). Max 1× za 5 min od druhu. |
| `shopping_frequent(n)`, `shopping_running_low(n)` | „Často kupujete“ (120 dní) a „Asi dochází“ (≥ 3 nákupy za 180 dní, od posledního uběhl průměrný odstup, není v seznamu). Používá i ranní přehled. |
| `log_purchase()` | Trigger na `shopping_items.done` → `shopping_log`. |

**Cron:** `nase-veci-reminders` (*/5), `nase-veci-digest` (0 * * * *), `nase-veci-extras` (0 * * * *), `nase-veci-changes` (* * * * *), `nase-veci-trash` (30 2 * * *), `nase-veci-shoplog` (45 2 * * *). Server počítá v `Europe/Prague`, cron běží v UTC.

---

## 🧭 Struktura `index.html`

```
<body>  #login · #app (záložky tasks / cal / shop / more, #fab, .bottom-nav)
        spodní panely: #taskSheet, #eventSheet, #shopSheet, #tplSheet, #trashSheet
<script>
  KEY_OF        tabulka → klíč ve state (z něj se odvodí realtime odběr)
  CATS          kategorie nákupu: [klíč, popisek, regex pro odhad]
  parseQuick    rychlé zadání (datum, čas, priorita, @osoba, opakování)
  data:         saveCache, applyOp, mutate → outbox → flush, loadAll, onRealtime, subscribe
  úkoly:        taskGroups (řazení), taskHtml, toggleTask, deleteWithUndo, openTaskSheet (+ podúkoly)
  kalendář:     eventCovers (vícedenní, každoroční), renderCalendar / renderWeek, openEventSheet
  nákup:        parseShopLine/splitShopInput (množství, „!“), addShopItems (slučování), renderShop (seznamy, nutné, kategorie
                v pořadí seznamu), fotky (compressImage, Storage), seznamy, startTrip/finishTrip + shopping_ping,
                loadSuggestions (RPC), šablony, recepty (scaleQty)
  více:         statistika, ntfy, iCal (odkaz + .ics), záloha/obnova, koš
  gesta, SW, konfety
```

Vzor práce s daty: **`mutate({table, type, ids/values})` → změna se hned projeví → fronta v `localStorage` → `flush()`.** Insert = `upsert` s `ignoreDuplicates` podle `id`, update/delete podle `id`, takže opakované odeslání nic nerozbije. Trvalá chyba se zahodí, ukáže hlášku a stáhne se stav ze serveru.

---

## 🚀 Nasazení

- **Frontend:** PR do `main`. Za ~1 min je změna live. Zvyš `VERSION` v `sw.js` a `APP_VERSION` v `index.html`.
- **Databáze:** nová migrace a ruční spuštění. **Migraci spusť dřív, než nasadíš frontend, který ji potřebuje** (migrace jen přidávají, stará appka s nimi funguje).
- **Od nuly:** Supabase projekt (EU) → původní `schema.sql`, 2 uživatelé, `members.sql`, `upgrade-01` až `upgrade-04` → klíče do `index.html` → GitHub Pages z `main` → v appce ☰ Více nastavit ntfy.

---

## 🔐 Bezpečnost

- Do `index.html` patří **jen publishable/anon klíč**, nikdy `service_role` / `sb_secret` (repo je veřejné). Stejný veřejný klíč je v `keepalive.yml` a v iCal odkazu.
- Ochranu dat zajišťuje **RLS**. Nová tabulka = `enable row level security` + policy přes `is_member()`.
- `ntfy_topic` a `ical_token` fungují jako hesla. Odkaz na kalendář jde v appce vyměnit („Nový odkaz“).
- Uživatelský text se do HTML vkládá přes `esc()`, do iCal přes `ics_escape()`.
- Serverové funkce posílající notifikace mají `revoke all ... from public, anon, authenticated`.

---

## ⚠️ Známá omezení

- Keepalive: není ověřené, že REST dotaz s publishable klíčem Supabase počítá jako aktivitu. Kdyby se projekt přesto uspal, probuď ho v dashboardu.
- Připomínky mají zpoždění až 5 minut, novinky od druhého 1,5–10 minut.
- Kalendář v appce načítá události 120 dní zpět (vícedenní a každoroční vždy).
- Google kalendář obnovuje odběr po svém (klidně i jednou za 12–24 h), Apple častěji.
- Statistika počítá jen hotové úkoly, které ještě nikdo nesmazal.
- Odškrtnutí opakovaného úkolu a vrácení zpět nový výskyt nesmaže.
- Při souběžné úpravě stejného záznamu vyhrává poslední uložená změna.
- Šablony, recepty a nákup se do koše neukládají (jen „Zpět“ v toastu). Smazání seznamu nejde vrátit.
- „Asi dochází“ potřebuje historii: začne se objevovat po zhruba 3 nákupech stejné věci.
- Fotky jdou přidat jen online. Když se položka smaže během výpadku spojení, fotka zůstane v úložišti (malá, neškodná).
- „Jdu nakupovat“ přijde jen tomu, kdo má nastavený ntfy a zapnuté „Dát vědět, když druhý…“.
- iOS: instalace jen přes Safari, bez vibrací; Wake Lock od iOS 16.4.

### Debug
```sql
select * from cron.job;
select * from cron.job_run_details order by start_time desc limit 20;
select * from net._http_response order by created desc limit 20;
select * from notify_queue;               -- čekající novinky
select public.send_hourly_extras(12);     -- ruční test 🔴 připomínek
```

---

## 🛠 Pravidla pro vývoj (důležité)

1. **Žádný build, framework ani npm.** Vše v jednom `index.html` s vanilla JS.
2. **Zdarma.** Žádná placená služba.
3. **UI česky**, kód anglicky, komentáře mohou být česky.
4. **Mobile-first**, tmavý vzhled, max. šířka 640 px, barvy přes CSS proměnné.
5. **Priority:** 1 = červená, 2 = oranžová, 3 = zelená. Nové úkoly mají 3.
6. **`null` v `assignee`/`owner` = oba.** Respektovat ve filtrech, notifikacích, přehledu i iCal.
7. **Změny DB jen jako nová idempotentní migrace.** Staré migrace neupravovat.
8. Nová tabulka: RLS + realtime publikace + `KEY_OF` + dotaz v `loadAll` + `saveCache`/načtení z mezipaměti (+ `BACKUP_TABLES`, má-li jít do zálohy; pořadí: rodič před potomkem).
9. Před odevzdáním: `node --check` na skriptu, SQL vyzkoušet. Zvýšit `VERSION` v `sw.js`.
10. Uživatel chce **hotové věci a krátký návod**, ne teorii.
11. Dotykové prvky ≥ 44 px, písmo v polích ≥ 16 px, každé gesto má klepací alternativu.
12. Zápisy dat jen přes `mutate()`. Výjimky: nastavení v `members` a koš (jen online).

---

## 🗺 Roadmapa / nápady

- [x] Opakované úkoly, nákupní seznam, úprava a vícedenní události – v3.
- [x] Řazení, poznámky a podúkoly, 🔴 připomínky, přehled v3, novinky od druhého, rychlé zadání, kategorie, šablony, režim obchodu, týdenní pohled, iCal, výročí, kdo splnil + statistika, střídání, konfety, záloha, keepalive, koš – v4.
- [ ] Fotka účtenky / přílohy k úkolům (Supabase Storage).
- [x] Nákup v5: seznamy, chytré zadání, slučování, nutné, ceny, útrata, fotky, recepty, často kupujete, dochází, sdílení, „Jdu nakupovat“.
- [ ] Spíž (co máme doma), skenování čárového kódu, hlasové zadání.
- [ ] Hlasové zadání úkolu (Web Speech API, kde je dostupné).

---

## 📜 Historie verzí

| Verze | Co přinesla |
|---|---|
| **v1** | Přihlášení, sdílené úkoly, priority, přiřazení, měsíční kalendář, realtime, PWA. |
| **v2** (`upgrade-01`) | Úprava úkolů, 3 priority, připomínky přes ntfy, ranní přehled. |
| **v2.1** (`upgrade-02`) | Ranní přehled se všemi nehotovými úkoly. |
| **v3** (`upgrade-03`) | Mobilní appka: PWA, offline, gesta, panely, nákup, úprava a vícedenní události, opakování. |
| **v5** (`upgrade-05`) | Nákup: víc seznamů s pořadím kategorií, chytré zadání, slučování duplicit, nutné položky, cena, poznámka, fotka, odhad a útrata, recepty, často kupujete, asi dochází, sdílení, „Jdu nakupovat“ / „Nakoupeno“. |
| **v4** (`upgrade-04`) | Rychlé zadání, poznámky a podúkoly, řazení, kdo splnil + statistika, střídání, týdenní pohled, výročí, iCal, kategorie a šablony nákupu, režim obchodu, novinky od druhého, 🔴 připomínky, nový ranní přehled, záloha, koš, konfety, keepalive. |
