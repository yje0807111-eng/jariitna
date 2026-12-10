-- 자리있나: 등반 기록 (내 정보 → 등반 캘린더 · 업적)
-- 지난 일정마다 '다녀왔어요'를 누르면 한 줄이 생기고, 한 줄 메모를 남길 수 있다.
-- 메모는 일기라서 본인만 본다 (등록 표는 누구나 보니까 따로 둔다).
-- Supabase 대시보드 → SQL Editor 에 붙여 넣고 한 번 실행한다.

create table if not exists public.climb_logs (
  reg_id      uuid primary key references public.registrations (id) on delete cascade,
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  memo        text not null default '' check (char_length(memo) <= 200),
  created_at  timestamptz not null default now()
);

create index if not exists climb_logs_user_idx on public.climb_logs (user_id);

alter table public.climb_logs enable row level security;

grant select, insert, update, delete on public.climb_logs to authenticated;

-- 본인 것만 본다
create policy "본인 기록만 본다" on public.climb_logs
  for select to authenticated
  using ((select auth.uid()) = user_id);

-- 본인이 미리 올린 일정 중, 날짜가 지난(오늘 포함) 것만 인증할 수 있다
create policy "지난 내 일정만 인증한다" on public.climb_logs
  for insert to authenticated
  with check (
    (select auth.uid()) = user_id
    and exists (select 1 from public.registrations r
                where r.id = reg_id and r.user_id = (select auth.uid()) and r.climb_date <= current_date)
  );

create policy "본인 메모만 고친다" on public.climb_logs
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check (
    (select auth.uid()) = user_id
    and exists (select 1 from public.registrations r
                where r.id = reg_id and r.user_id = (select auth.uid()) and r.climb_date <= current_date)
  );

create policy "본인 기록만 지운다" on public.climb_logs
  for delete to authenticated
  using ((select auth.uid()) = user_id);
