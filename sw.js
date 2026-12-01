// 자리있나: 앱으로 설치했을 때 쓰는 최소한의 서비스 워커.
// 늘 인터넷에서 새 것을 먼저 받고, 인터넷이 안 될 때만 지난번에 받아 둔 것을 보여 준다. (등록 현황 같은 서버 자료는 건드리지 않는다)
const CACHE = 'jari-v1';
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  e.respondWith(fetch(e.request).then(r => { if (r.ok) { const c = r.clone(); caches.open(CACHE).then(x => x.put(e.request, c)); } return r; })
    .catch(() => caches.match(e.request, {ignoreSearch: true})));
});
