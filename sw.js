/* Service worker appky Naše věci.
   - Stránka (index.html): nejdřív síť (max 3 s), pak mezipaměť → nové verze přijdou hned, offline appka naběhne.
   - Statické soubory a supabase-js z CDN: z mezipaměti, na pozadí se obnoví.
   - Supabase API (data, přihlášení, realtime) se NIKDY neukládá – jde vždy přímo na server.
   Při každé změně souborů zvyš VERSION, aby se stará mezipaměť smazala. */
const VERSION = "v3.0.0";
const CACHE = `nase-veci-${VERSION}`;
const SUPABASE_JS = "https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.120.0/dist/umd/supabase.js";
const PRECACHE = [
  "./",
  "./manifest.json",
  "./icon-192.png",
  "./icon-512.png",
  "./icon-maskable-512.png",
  "./apple-touch-icon.png",
  SUPABASE_JS,
];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE).then((c) => c.addAll(PRECACHE.map((u) => new Request(u, { cache: "reload" }))))
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys.filter((k) => k.startsWith("nase-veci-") && k !== CACHE).map((k) => caches.delete(k)));
    await self.clients.claim();
  })());
});

// Stránka si řekne o okamžitou aktivaci nové verze (tlačítko „Obnovit“).
self.addEventListener("message", (event) => {
  if (event.data === "SKIP_WAITING") self.skipWaiting();
});

function timeout(ms) {
  return new Promise((_, reject) => setTimeout(() => reject(new Error("timeout")), ms));
}

async function pageRequest(request) {
  const cache = await caches.open(CACHE);
  try {
    const res = await Promise.race([fetch(request), timeout(3000)]);
    if (res.ok) cache.put("./", res.clone());
    return res;
  } catch {
    return (await cache.match("./")) || (await cache.match(request, { ignoreSearch: true })) || Response.error();
  }
}

async function staleWhileRevalidate(event) {
  const cache = await caches.open(CACHE);
  const cached = await cache.match(event.request, { ignoreSearch: true });
  const network = fetch(event.request)
    .then((res) => { if (res.ok) cache.put(event.request, res.clone()); return res; })
    .catch(() => null);
  if (cached) { event.waitUntil(network); return cached; }
  return (await network) || Response.error();
}

self.addEventListener("fetch", (event) => {
  const req = event.request;
  if (req.method !== "GET") return;
  const url = new URL(req.url);

  if (req.mode === "navigate" && url.origin === self.location.origin) {
    event.respondWith(pageRequest(req));
    return;
  }
  const sameOriginStatic = url.origin === self.location.origin;
  const isLib = req.url === SUPABASE_JS;
  if (sameOriginStatic || isLib) event.respondWith(staleWhileRevalidate(event));
  // Vše ostatní (Supabase API, ntfy.sh) jde mimo service worker.
});
