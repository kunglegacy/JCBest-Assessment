const CACHE_NAME = 'jc-appraisal-pwa-v12';
const CORE_SHELL = [
  './',
  './index.html',
  './manifest.json',
  './flutter_bootstrap.js',
  './flutter.js',
  './main.dart.js',
  './assets/AssetManifest.json',
  './assets/FontManifest.json',
  './assets/fonts/MaterialIcons-Regular.otf',
  './icons/favicon.ico',
  './icons/logo.webp',
  './assets/web/icons/logo.webp'
];

self.addEventListener('message', (event) => {
  if (event.data && event.data.type === 'SKIP_WAITING') {
    self.skipWaiting();
  }
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const route = (event.notification.data && event.notification.data.route)
    ? String(event.notification.data.route)
    : '';
  const targetUrl = route
    ? './?jc_route=' + encodeURIComponent(route)
    : './';
  event.waitUntil((async () => {
    const allClients = await self.clients.matchAll({
      type: 'window',
      includeUncontrolled: true,
    });
    for (const client of allClients) {
      if ('focus' in client) {
        try { await client.focus(); } catch (_) {}
      }
      if (route) {
        client.postMessage({ type: 'JC_NOTIF_ROUTE', route: route });
      }
      return;
    }
    if (self.clients.openWindow) {
      await self.clients.openWindow(targetUrl);
    }
  })());
});

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME).then(async (cache) => {
      await Promise.allSettled(
        CORE_SHELL.map((url) =>
          fetch(url)
            .then((res) => {
              if (res && (res.ok || res.type === 'opaque')) {
                return cache.put(url, res);
              }
            })
            .catch(() => {})
        )
      );
    })
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) =>
        Promise.all(
          keys
            .filter((k) => k !== CACHE_NAME)
            .map((k) => caches.delete(k))
        )
      )
  );
});

function isCacheableRequest(url) {
  // Never cache live Supabase API/Auth/Functions/Realtime traffic
  if (url.hostname.endsWith('supabase.co')) return false;
  if (url.origin === self.location.origin) return true;
  // Cache Flutter CanvasKit & Google Fonts (including Safari opaque responses)
  return (
    url.hostname === 'www.gstatic.com' ||
    url.hostname === 'fonts.gstatic.com' ||
    url.hostname === 'fonts.googleapis.com' ||
    url.hostname === 'unpkg.com'
  );
}

function cachePutSafe(cache, request, response) {
  if (!response) return;
  if (response.ok || response.type === 'opaque') {
    cache.put(request, response.clone()).catch(() => {});
  }
}

async function matchFromAnyCache(request) {
  const exact = await caches.match(request);
  if (exact) return exact;
  return caches.match(request, { ignoreSearch: true });
}

function fetchWithTimeout(request, ms) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('network_timeout')), ms);
    fetch(request)
      .then((res) => {
        clearTimeout(timer);
        resolve(res);
      })
      .catch((err) => {
        clearTimeout(timer);
        reject(err);
      });
  });
}

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;

  const url = new URL(req.url);
  if (!isCacheableRequest(url)) return;

  // Version manifest must NEVER be cached so installed apps detect new deploys immediately.
  if (url.pathname.endsWith('/version.json')) {
    event.respondWith(
      fetch(new Request(req, { cache: 'no-store' })).catch(() =>
        new Response('{"offline":true}', {
          status: 503,
          headers: {
            'Content-Type': 'application/json',
            'Cache-Control': 'no-store',
          },
        })
      )
    );
    return;
  }

  // Navigation requests (Safari, Chrome, Edge installed PWA & browser):
  // Cache-first with background revalidation so both offline and online launch in <0.5s.
  if (req.mode === 'navigate') {
    event.respondWith(
      (async () => {
        const cache = await caches.open(CACHE_NAME);
        const cachedIndex =
          (await caches.match('./index.html', { ignoreSearch: true })) ||
          (await caches.match('./', { ignoreSearch: true }));

        if (cachedIndex) {
          event.waitUntil(
            fetchWithTimeout(req, 3000)
              .then((res) => {
                if (res && res.ok) {
                  cachePutSafe(cache, './index.html', res);
                }
              })
              .catch(() => {})
          );
          return cachedIndex;
        }

        try {
          const netRes = await fetch(req);
          if (netRes && netRes.ok) {
            cachePutSafe(cache, './index.html', netRes);
          }
          return netRes;
        } catch (_) {
          return new Response('Offline — open while online once to cache app.', {
            status: 503,
            headers: { 'Content-Type': 'text/plain; charset=utf-8' },
          });
        }
      })()
    );
    return;
  }

  // Bootstrap & main bundle: Cache-first with background update so repeat/offline loads are instant.
  if (
    url.pathname.endsWith('/main.dart.js') ||
    url.pathname.endsWith('/flutter_bootstrap.js')
  ) {
    event.respondWith(
      (async () => {
        const cache = await caches.open(CACHE_NAME);
        const cached = await matchFromAnyCache(req);
        if (cached) {
          event.waitUntil(
            fetch(req, { cache: 'no-cache' })
              .then((res) => {
                if (res && res.ok) {
                  cachePutSafe(cache, req, res);
                }
              })
              .catch(() => {})
          );
          return cached;
        }
        try {
          const networkRes = await fetch(req);
          if (networkRes && networkRes.ok) {
            cachePutSafe(cache, req, networkRes);
          }
          return networkRes;
        } catch (_) {
          return Response.error();
        }
      })()
    );
    return;
  }

  // Static assets (CanvasKit WASM, fonts, JSON manifests, icons):
  // Cache-first with background refresh, supporting Safari opaque cross-origin responses.
  event.respondWith(
    (async () => {
      const cached = await matchFromAnyCache(req);
      if (cached) {
        event.waitUntil(
          fetch(req)
            .then(async (res) => {
              const cache = await caches.open(CACHE_NAME);
              cachePutSafe(cache, req, res);
            })
            .catch(() => {})
        );
        return cached;
      }

      try {
        const networkRes = await fetch(req);
        const cache = await caches.open(CACHE_NAME);
        cachePutSafe(cache, req, networkRes);
        return networkRes;
      } catch (_) {
        const fallback = await matchFromAnyCache(req);
        if (fallback) return fallback;
        return Response.error();
      }
    })()
  );
});
