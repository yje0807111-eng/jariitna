// 자리있나: 앱 알림 보내기 (Supabase Edge Function 「notify」)
// 배포: Supabase 대시보드 → Edge Functions → 새 함수 「notify」 → 이 파일을 통째로 붙여 넣기 → 「Verify JWT」 끄기.
// 비밀 값: Edge Functions → Secrets 에 FCM_SA = Firebase 서비스 계정 키(JSON 파일 내용 통째로). 이 값은 어디에도 적지 않는다.
// 부르는 곳: migrate-push.sql 의 예약(매일 저녁 7시 · kind=remind)과 공지 승인 트리거(kind=notice), migrate-favorites.sql 의 새 등록 트리거(kind=fav).
//
// 누가 불러도 괜찮게 만든다: 받을 사람 · 글은 요청이 아니라 표를 보고 정하고, '보낸 때'를 먼저 찍은 줄만 보낸다.
// 그래서 여러 번 불러도 같은 알림은 한 번만 간다.
// ponytail: 주소를 아는 사람이 마구 부르면 조회만 헛돈다. 문제가 되면 Vault 비밀 값을 헤더로 확인한다.
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';

const sb = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
const SA = JSON.parse(Deno.env.get('FCM_SA') || '{}');

// 한국 날짜 (오늘에서 n일 뒤) · 한국 시각의 시
const kst = () => new Date(Date.now() + 9 * 36e5);
const day = (n = 0) => new Date(kst().getTime() + n * 864e5).toISOString().slice(0, 10);
const md = (d: string) => `${+d.slice(5, 7)}월 ${+d.slice(8, 10)}일`;

// 서비스 계정 키로 구글 접근 토큰 받기 (1시간짜리 · 부를 때마다 한 번)
const b64 = (b: ArrayBuffer | string) =>
  btoa(typeof b === 'string' ? b : String.fromCharCode(...new Uint8Array(b))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
async function googleToken() {
  const now = Math.floor(Date.now() / 1000);
  const head = b64(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claim = b64(JSON.stringify({ iss: SA.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token', iat: now, exp: now + 3600 }));
  const der = Uint8Array.from(atob(SA.private_key.replace(/-----[^-]+-----|\s/g, '')), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign']);
  const sig = b64(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(`${head}.${claim}`)));
  const r = await fetch('https://oauth2.googleapis.com/token', { method: 'POST',
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: `${head}.${claim}.${sig}` }) });
  if (!r.ok) throw new Error('google token ' + r.status);
  return (await r.json()).access_token as string;
}

// 한 기기에 보내기. 지워진 앱의 토큰(404 · UNREGISTERED)은 표에서 지운다.
async function send(at: string, token: string, title: string, body: string, data: Record<string, string>, tag?: string) {   // tag 가 같으면 앞 알림을 바꿔 끼운다
  const r = await fetch(`https://fcm.googleapis.com/v1/projects/${SA.project_id}/messages:send`, { method: 'POST',
    headers: { Authorization: `Bearer ${at}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ message: { token, notification: { title, body }, data, android: { priority: 'high', ...(tag && { notification: { tag } }) } } }) });
  if (r.ok) return true;
  const t = await r.text(); lastErr = `${r.status} ${t.slice(0, 300)}`; console.error('fcm', lastErr);
  if (r.status === 404 || (r.status === 400 && /UNREGISTERED|not a valid FCM/.test(t))) await sb.from('push_tokens').delete().eq('token', token);
  return false;
}
let lastErr = '';   // 마지막으로 실패한 까닭 (응답에 같이 돌려준다)
// 잠금: 비공개 테스트 동안은 관리자(admins 표)에게만 보낸다. 정식 출시 때 Secrets 에 PUSH_OPEN = 1 을 넣으면 모두에게 간다.
const OPEN = Deno.env.get('PUSH_OPEN') === '1';
const admins = async () => { const { data, error } = await sb.from('admins').select('user_id'); if (error) lastErr = 'admins ' + error.message;
  return new Set((data || []).map((a) => a.user_id as string)); };
// 사람 → 켜 둔 기기 토큰들
async function tokensOf(users: string[], col: 'remind' | 'notice' | 'fav') {
  if (!OPEN) { const ad = await admins(); users = users.filter((u) => ad.has(u)); }
  const m = new Map<string, string[]>();
  if (!users.length) return m;
  const { data, error } = await sb.from('push_tokens').select('user_id,token').in('user_id', users).eq(col, true);
  if (error) lastErr = 'push_tokens ' + error.message;
  for (const t of data || []) m.set(t.user_id, [...(m.get(t.user_id) || []), t.token]);
  return m;
}

// ① 전날 확인: 내일 등록한 사람에게. 저녁 7~8시에만 (그 밖의 시각에 불리면 아무것도 안 한다)
async function remind() {
  const h = kst().getUTCHours();
  if (h < 19 || h > 20) return 0;
  const d = day(1);
  const { data: mine } = await sb.from('registrations').update({ reminded_at: new Date().toISOString() })
    .eq('climb_date', d).is('reminded_at', null).select('user_id,mountain,route');
  if (!mine?.length) return 0;
  const { data: all } = await sb.from('registrations').select('mountain,route,teams').eq('climb_date', d);
  const cnt = new Map<string, number>();
  for (const r of all || []) cnt.set(r.mountain + '/' + r.route, (cnt.get(r.mountain + '/' + r.route) || 0) + r.teams);
  const by = new Map<string, typeof mine>();
  for (const r of mine) by.set(r.user_id, [...(by.get(r.user_id) || []), r]);
  const toks = await tokensOf([...by.keys()], 'remind'), at = await googleToken();
  let n = 0;
  for (const [u, rs] of by) {
    const r = rs[0], k = r.mountain + '/' + r.route;
    const body = `${r.route}${rs.length > 1 ? ` 외 ${rs.length - 1}곳` : ''} · 지금 앱 등록 ${cnt.get(k) || 0}팀`;
    for (const t of toks.get(u) || []) n += +(await send(at, t, '내일 등반, 그대로 가시나요?', body, { kind: 'remind', r: k, d }));
  }
  return n;
}

// ② 주의 공지: 사람이 쓴 긴급 · 주의 공지가 승인되면, 그 산에 오늘부터 공지가 끝나는 날까지 등록한 사람에게
// ponytail: 구역(인수봉 등)은 화면 쪽 자료라 서버가 모른다 → 그 산에 등록한 사람 모두에게 보낸다. 산마다 사람이 많아지면 길 → 구역 표를 서버에 둔다.
async function notice() {
  const t = day();
  const { data: ns } = await sb.from('notices').update({ pushed_at: new Date().toISOString() })
    .eq('approved', true).is('pushed_at', null).is('source', null).not('mountain', 'is', null).in('level', ['urgent', 'warn']).gte('ends', t).select('*');
  if (!ns?.length) return 0;
  const at = await googleToken();
  let n = 0;
  for (const x of ns) {
    const { data: rs } = await sb.from('registrations').select('user_id,route,climb_date').eq('mountain', x.mountain).gte('climb_date', t).lte('climb_date', x.ends).order('climb_date');
    const first = new Map<string, { route: string; climb_date: string }>();
    for (const r of rs || []) if (!first.has(r.user_id)) first.set(r.user_id, r);          // 가장 가까운 등록 하나
    const toks = await tokensOf([...first.keys()], 'notice');
    const title = `${x.zone ? x.zone + ' ' : ''}${x.level === 'urgent' ? '긴급' : '주의'}: ${x.title}`;
    for (const [u, r] of first)
      for (const tk of toks.get(u) || [])
        n += +(await send(at, tk, title, `${md(r.climb_date)} 등록하신 ${r.route} 쪽 공지예요. 눌러서 확인하세요`, { kind: 'notice', r: x.mountain + '/' + r.route, d: r.climb_date }));
  }
  return n;
}

// ④ 즐겨찾는 구역: 새 등록이 들어오면 그 구역(인수봉 등)을 즐겨찾는 사람에게. 등록한 본인 · 지난 날은 빼고,
//    같은 구역 · 같은 날 알림은 앞 것을 바꿔 끼워서 여러 팀이 올라와도 알림이 쌓이지 않는다. (구역은 등록할 때 화면이 적어 준다: migrate-favorites.sql)
async function fav() {
  const { data: rs, error } = await sb.from('registrations').update({ fav_pushed_at: new Date().toISOString() })
    .is('fav_pushed_at', null).not('zone', 'is', null).gte('climb_date', day()).select('user_id,mountain,route,zone,climb_date');
  if (error) lastErr = 'registrations ' + error.message;
  if (!rs?.length) return 0;
  let n = 0, at = '';
  for (const k of new Set(rs.map((r) => `${r.mountain}|${r.zone}|${r.climb_date}`))) {
    const [m, z, d] = k.split('|'), mine = rs.filter((r) => `${r.mountain}|${r.zone}|${r.climb_date}` === k);
    const { data: fs } = await sb.from('favorites').select('user_id').eq('mountain', m).eq('zone', z);
    const toks = await tokensOf((fs || []).map((f) => f.user_id).filter((u) => !mine.some((r) => r.user_id === u)), 'fav');
    if (!toks.size) continue;
    const { data: all } = await sb.from('registrations').select('teams').eq('mountain', m).eq('zone', z).eq('climb_date', d);
    const cnt = (all || []).reduce((a, r) => a + r.teams, 0), r = mine[mine.length - 1];
    at ||= await googleToken();
    for (const ts of toks.values()) for (const t of ts)
      n += +(await send(at, t, `${z} ${md(d)}, 새 팀이 등록했어요`, `${r.route} · 그날 ${z}에 앱 등록 ${cnt}팀`, { kind: 'fav', r: m + '/' + r.route, d }, `fav-${m}-${z}-${d}`));
  }
  return n;
}

// ③ 운영자에게: 신고 · 제보가 들어왔다. 내용은 알림에 적지 않고, 앱의 내 정보에서 본다.
async function admin() {
  const { data, error } = await sb.from('admin_alerts').update({ sent_at: new Date().toISOString() }).is('sent_at', null).select('kind');
  if (error) lastErr = 'admin_alerts ' + error.message;
  if (!data?.length) return 0;
  const rep = data.filter((x) => x.kind === 'chat' || x.kind === 'dm').length, tip = data.length - rep;
  const title = [rep && `신고 ${rep}건`, tip && `제보 ${tip}건`].filter(Boolean).join(' · ') + '이 들어왔어요';
  const toks = await tokensOf([...await admins()], 'notice'), at = await googleToken();
  let n = 0;
  for (const ts of toks.values()) for (const t of ts) n += +(await send(at, t, title, '내 정보에서 확인해 주세요', { kind: 'admin' }, 'admin'));
  return n;
}

// 시험: 관리자 기기에만 한 통. 받는 사람을 요청에서 받지 않으니 누가 불러도 다른 사람에게는 가지 않는다.
async function test() {
  const toks = await tokensOf([...await admins()], 'remind'), at = await googleToken();
  let n = 0;
  for (const ts of toks.values()) for (const t of ts) n += +(await send(at, t, '자리있나 알림 시험', '이 알림이 보이면 알림 설정이 잘 된 거예요', { kind: 'test' }));
  return n;
}

Deno.serve(async (req) => {
  try {
    const { kind } = await req.json().catch(() => ({}));
    const sent = kind === 'remind' ? await remind() : kind === 'notice' ? await notice() : kind === 'admin' ? await admin() : kind === 'fav' ? await fav() : kind === 'test' ? await test() : 0;
    const r = Response.json({ sent, ...(lastErr && { error: lastErr }) }); lastErr = ''; return r;
  } catch (e) {
    console.error(e);
    return Response.json({ error: String(e) }, { status: 500 });
  }
});
