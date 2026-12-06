-- 자리있나: 앱 알림 (전날 확인 · 주의 공지)
-- Supabase 대시보드 → SQL Editor 에 통째로 붙여 넣고 한 번 실행한다. 여러 번 실행해도 괜찮다.
-- 먼저 할 일: Edge Function 「notify」 를 배포한다 (supabase/functions/notify/index.ts · 「Verify JWT」 끄기).
-- 동작: ① 매일 저녁 7시(한국 시각) → 내일 등록한 사람에게 '그대로 가시나요?'
--       ② 사람이 쓴 공지가 승인되는 순간 → 그 산에 오늘 이후 일정을 등록한 사람에게
-- 실제로 누구에게 무엇을 보낼지는 notify 함수가 표를 보고 정한다. 여기서는 '지금 한 번 봐라' 하고 부르기만 한다.

create extension if not exists pg_cron;
create extension if not exists pg_net;
create schema if not exists jari_private;
revoke all on schema jari_private from public, anon, authenticated;

-- 기기 토큰. 한 사람이 휴대폰 여러 대를 쓸 수 있다. remind = 전날 확인, notice = 주의 공지 (내 정보에서 끈다)
create table if not exists public.push_tokens (
  user_id    uuid not null default auth.uid() references auth.users (id) on delete cascade,
  token      text not null check (char_length(token) between 20 and 4096),
  remind     boolean not null default true,
  notice     boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key (user_id, token)
);
alter table public.push_tokens enable row level security;
revoke all on public.push_tokens from anon;
grant select, insert, update, delete on public.push_tokens to authenticated;
drop policy if exists "push own select" on public.push_tokens;
create policy "push own select" on public.push_tokens for select to authenticated using ((select auth.uid()) = user_id);
drop policy if exists "push own insert" on public.push_tokens;
create policy "push own insert" on public.push_tokens for insert to authenticated with check ((select auth.uid()) = user_id);
drop policy if exists "push own update" on public.push_tokens;
create policy "push own update" on public.push_tokens for update to authenticated
  using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
drop policy if exists "push own delete" on public.push_tokens;
create policy "push own delete" on public.push_tokens for delete to authenticated using ((select auth.uid()) = user_id);

-- 같은 알림을 두 번 보내지 않게 '보낸 때'를 남긴다. (사용자는 이 칸을 못 고친다: registrations 에는 update 권한이 없다)
alter table public.registrations add column if not exists reminded_at timestamptz;
alter table public.notices add column if not exists pushed_at timestamptz;
update public.notices set pushed_at = now() where pushed_at is null and approved;   -- 이미 떠 있는 공지는 보낸 것으로 친다 (처음 켤 때 한꺼번에 쏟아지지 않게). 승인을 기다리는 제보는 그대로 둔다

-- notify 함수를 부른다. 답은 기다리지 않는다.
create or replace function jari_private.push_call(kind text) returns void
language sql security definer set search_path = '' as $$
  select net.http_post(
    url := 'https://naghtqstnkzldmdmfhet.supabase.co/functions/v1/notify',
    body := jsonb_build_object('kind', kind),
    headers := '{"Content-Type":"application/json"}'::jsonb,
    timeout_milliseconds := 10000);
$$;
revoke all on function jari_private.push_call(text) from public, anon, authenticated;

-- ② 사람이 쓴 공지(source 가 빈 것)가 승인되면 부른다. 기상청 자동 공지는 30분마다 새로 들어와서 뺀다.
create or replace function jari_private.push_notice() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.approved and new.source is null and new.mountain is not null and new.pushed_at is null and new.level in ('urgent', 'warn') then
    perform jari_private.push_call('notice');
  end if;
  return new;
end $$;
revoke all on function jari_private.push_notice() from public, anon, authenticated;
drop trigger if exists push_notice on public.notices;
create trigger push_notice after insert or update of approved on public.notices
  for each row execute function jari_private.push_notice();

-- ① 매일 10:00 UTC = 한국 저녁 7시
select cron.schedule('jari-push-remind', '0 10 * * *', $$select jari_private.push_call('remind')$$);

-- 확인: select jobname, schedule from cron.job;   → jari-push-remind 가 보이면 된다

-- 알림 함수(notify)는 서버 전용 역할(service_role)로 표를 읽고 쓴다. admins 처럼 권한을 좁혀 둔 표가 있어서 따로 준다.
grant select on public.admins to service_role;
grant select, insert, update, delete on public.push_tokens to service_role;
grant select, update on public.registrations to service_role;
grant select, update on public.notices to service_role;
