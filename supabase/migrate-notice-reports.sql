-- 자리있나: 사용자 주의 제보 (낙석 · 사고 · 통제 · 시설)
-- migrate-notices.sql 을 먼저 실행한 뒤, Supabase 대시보드 → SQL Editor 에 붙여 넣고 한 번 실행한다. 여러 번 실행해도 괜찮다.
-- 로그인한 사람은 누구나 제보를 올릴 수 있고(approved = false), 관리자가 승인하면 모두에게 공지로 보인다.
-- 승인 전 제보는 올린 사람과 관리자만 볼 수 있다. 괄호가 줄을 넘지 않게 한 줄씩 적었다 (휴대폰 편집기에서 괄호가 저절로 채워지는 문제).
alter table public.notices add column if not exists approved boolean not null default true;
drop policy if exists "notices read" on public.notices;
create policy "notices read" on public.notices for select using (approved or created_by = auth.uid() or exists (select 1 from public.admins a where a.user_id = auth.uid()));
drop policy if exists "notices user report" on public.notices;
create policy "notices user report" on public.notices for insert with check (auth.uid() is not null and approved = false and created_by = auth.uid() and level = 'warn');
