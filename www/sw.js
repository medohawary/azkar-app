// The cache name changes with every release (scripts/release.js bumps it), which makes the browser install this
// worker again and drop the old cache.
const V = "azkar-v13";
const FILES = ["./", "index.html", "style.css", "app.js", "data.js", "icon.svg", "icon-192.png", "icon-512.png", "manifest.webmanifest", "quran.json", "tafsir.json", "tafsir2.json", "quran-font.woff2", "adhan.js", "i18n.js"];
// Big files that only change with the Quran data: served from the cache, fetched once.
const HEAVY = /\/(quran\.json|tafsir2?\.json|quran-font\.woff2)$/;

// Fresh copies on install (not the browser's HTTP cache), so a new release never mixes in old files.
self.addEventListener("install", (e) => { e.waitUntil(caches.open(V).then((c) => c.addAll(FILES.map((f) => new Request(f, { cache: "reload" }))))); self.skipWaiting(); });
self.addEventListener("activate", (e) => { e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => k !== V).map((k) => caches.delete(k)))).then(() => self.clients.claim())); });

const put = (req, res) => { if (res && res.ok && res.type === "basic") { const copy = res.clone(); caches.open(V).then((c) => c.put(req, copy)); } return res; };

// Pages and app code: the network first so a new release shows on the very next open; the cache when
// offline, or when the network takes more than 4 seconds.
function networkFirst(req) {
  return new Promise((resolve) => {
    let done = false;
    const fromCache = () => caches.match(req, { ignoreSearch: req.mode === "navigate" })
      .then((r) => r || (req.mode === "navigate" ? caches.match("index.html") : undefined));
    const timer = setTimeout(() => fromCache().then((r) => { if (r && !done) { done = true; resolve(r); } }), 4000);
    fetch(req, { cache: "no-cache" }).then((res) => {
      clearTimeout(timer); put(req, res);
      if (!done) { done = true; resolve(res); }
    }).catch(() => {
      clearTimeout(timer);
      fromCache().then((r) => { if (!done) { done = true; resolve(r || Response.error()); } });
    });
  });
}

function cacheFirst(req) {
  return caches.match(req).then((r) => r || fetch(req).then((res) => put(req, res)));
}

self.addEventListener("fetch", (e) => {
  const req = e.request;
  if (req.method !== "GET") return;
  const url = new URL(req.url);
  if (url.origin !== location.origin) return; // GitHub and other sites go straight to the network
  e.respondWith(HEAVY.test(url.pathname) ? cacheFirst(req) : networkFirst(req));
});
