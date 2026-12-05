-- 자리있나: 프로필 이름 규칙 (앱 index.html 의 nickBad 와 같은 규칙)
-- Supabase 대시보드 → SQL Editor 에 통째로 붙여 넣고 한 번 실행한다. 여러 번 실행해도 된다.
-- migrate-profile.sql 다음에 실행한다.
--
-- 막는 것: 한글 · 영문 · 숫자 · 띄어쓰기 · . _ - 밖의 글자, 7자리 넘는 숫자(전화번호),
--          운영자 사칭 낱말, 욕설. 띄어쓰기 · 기호를 빼고 비교해서 "시 발" 같은 것도 막는다.
-- 이미 저장된 이름은 그대로 두고(not valid), 새로 저장하거나 고칠 때부터 검사한다.

begin;

create or replace function public.nick_ok(n text) returns boolean
language sql immutable set search_path = '' as $$
  select n !~ '[^가-힣a-zA-Z0-9 ._-]'
     and regexp_replace(n, '[ ._-]', '', 'g') !~ '[0-9]{7,}'
     and regexp_replace(lower(n), '[^가-힣a-z0-9]', '', 'g') !~
       '관리자|운영자|운영진|운영팀|자리있나|공식|admin|staff|시발|씨발|씨바|씹|좆|존나|병신|븅신|빙신|개새|새끼|섹스|보지|자지|니미|느금|애미|애비|엠창|미친놈|미친년|썅|지랄|창녀|fuck|shit|bitch|sex|porn'
$$;
-- 글자만 보는 함수라 누가 불러도 아무것도 바뀌지 않는다(남의 데이터를 읽지 않음). 검사가 돌려면 저장하는 사람이 부를 수 있어야 한다.
revoke all on function public.nick_ok(text) from public, anon;
grant execute on function public.nick_ok(text) to authenticated;

alter table public.profiles drop constraint if exists profiles_nick_rule;
alter table public.profiles add constraint profiles_nick_rule check (public.nick_ok(btrim(nick))) not valid;

commit;

-- 확인: select public.nick_ok('새벽등반대'), public.nick_ok('관리 자');  → true, false
