-- 자리있나: 로그인하지 않은 사람도 공지를 보게 고침 (fix-notices-grant.sql 다음에 한 번 실행. 여러 번 실행해도 된다)
-- 증상: 로그인 안 한 사람이 공지를 불러오면 "permission denied for table admins" → 홈 · 길 정보에 공지가 하나도 안 뜬다.
-- 원인: 읽기 정책 하나에 「관리자인지」 검사가 섞여 있어서, admins 표를 볼 권한이 없는 비로그인(anon)도 그 검사를 하다 막혔다.
-- 고침: 읽기 정책을 둘로 나눈다. 승인된 공지는 누구나, 승인 전 제보는 로그인한 본인 · 관리자만.

drop policy if exists "notices read" on public.notices;
create policy "notices read" on public.notices for select to anon, authenticated
  using (approved);

drop policy if exists "notices read own or admin" on public.notices;
create policy "notices read own or admin" on public.notices for select to authenticated
  using (created_by = (select auth.uid()) or exists (select 1 from public.admins a where a.user_id = (select auth.uid())));
