-- 자리있나: 공지 표 권한 · 관리자 등록 (migrate-notices.sql, migrate-notice-reports.sql 다음에 한 번 실행. 여러 번 실행해도 된다)
-- 증상: 로그인하면 공지를 불러올 때 "permission denied for table notices".
-- 원인: 이 프로젝트는 새 표를 API 에 저절로 열지 않는데, 공지 SQL 에 grant 가 없었다. (누가 무엇을 할 수 있는지는 기존 정책이 그대로 정한다)

grant select on public.notices to anon, authenticated;
grant insert, update, delete on public.notices to authenticated;

-- 관리자 등록: 관리자로 쓸 계정의 user_id(Authentication → Users 에서 확인)를 넣고 앞의 -- 를 지운다. 이미 있으면 그냥 넘어간다.
-- insert into public.admins (user_id) values ('여기에-user_id') on conflict do nothing;

-- 확인: 관리자 수가 1 이상이면 성공
select count(*) as admins from public.admins;
