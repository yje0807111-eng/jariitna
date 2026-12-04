-- 자리있나: 홈 공지 칸 (긴급 · 주의 · 알림)
-- Supabase 대시보드 → SQL Editor 에 붙여 넣고 한 번 실행한다. 여러 번 실행해도 괜찮다.
-- 누구나 읽을 수 있고, 쓰기 · 고치기 · 지우기는 admins 표에 있는 사람(관리자)만 할 수 있다.

create table if not exists public.notices (
  id bigint generated always as identity primary key,
  level text not null check (level in ('urgent', 'warn', 'info')),   -- urgent = 긴급(빨강), warn = 주의(주황), info = 알림(회색)
  title text not null check (char_length(title) between 1 and 60),
  body text check (char_length(body) <= 500),
  mountain text,                                                     -- 산 id (예: bukhan). 비우면 홈에만 뜬다
  zone text,                                                         -- 구역 이름 (예: 인수봉). 비우면 그 산 전체
  ends date not null,                                                -- 이 날이 지나면 저절로 안 보인다
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid()
);

alter table public.notices enable row level security;

drop policy if exists "notices read" on public.notices;
create policy "notices read" on public.notices for select using (true);

drop policy if exists "notices admin insert" on public.notices;
create policy "notices admin insert" on public.notices for insert
  with check (exists (select 1 from public.admins a where a.user_id = auth.uid()));

drop policy if exists "notices admin update" on public.notices;
create policy "notices admin update" on public.notices for update
  using (exists (select 1 from public.admins a where a.user_id = auth.uid()))
  with check (exists (select 1 from public.admins a where a.user_id = auth.uid()));

drop policy if exists "notices admin delete" on public.notices;
create policy "notices admin delete" on public.notices for delete
  using (exists (select 1 from public.admins a where a.user_id = auth.uid()));
