-- 자리있나: 교육 · 강습 팀 표시 칸
-- Supabase 대시보드 → SQL Editor 에 붙여 넣고 한 번 실행한다.
alter table public.registrations add column if not exists edu boolean not null default false;
