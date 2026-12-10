// 자리있나: 앱으로 설치했을 때 쓰는 최소한의 서비스 워커.
// 늘 인터넷에서 새 것을 먼저 받고, 인터넷이 안 될 때만 지난번에 받아 둔 것을 보여 준다. (등록 현황 같은 서버 자료는 건드리지 않는다)
const CACHE = 'jari-v1';
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  // 화면 파일(html · js)은 브라우저 저장본(10분)을 건너뛰고 늘 서버에 새 것인지 묻는다. 그림은 그대로. (이동 요청은 옵션을 못 붙여서 주소로 다시 받는다)
  const fresh = e.request.mode === 'navigate' || /\.(html|js)$/.test(u.pathname);
  e.respondWith((fresh ? fetch(u.href, {cache: 'no-cache'}) : fetch(e.request)).then(r => { if (r.ok) { const c = r.clone(); caches.open(CACHE).then(x => x.put(e.request, c)); } return r; })
    .catch(() => caches.match(e.request, {ignoreSearch: true})));
});
