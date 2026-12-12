-- 자리있나: 앱 안에서 탈퇴하기
-- 부른 사람 '본인'의 계정만 지운다 (받는 값이 없어서 남의 계정을 가리킬 수 없다).
-- 일정 · 기록 · 채팅 · 쪽지 · 신고 · 차단 · 프로필 · 알림 번호 · 위치 제보는 auth.users 를 on delete cascade 로 물고 있어 함께 지워진다.
-- 사진 파일은 SQL 로 지우면 파일이 남는다 → 앱이 Storage 로 먼저 지우고, 남아 있으면 여기서 멈춘다.
-- 이 파일을 실행하는 것만으로는 아무 자료도 지워지지 않는다 (기능만 만든다). Supabase 대시보드 → SQL Editor 에서 한 번 실행한다.

begin;

create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'login required' using errcode = '42501'; end if;
  if exists (select 1 from storage.objects o where o.bucket_id = 'avatars' and o.name = me::text || '.jpg') then
    raise exception 'photo remains' using errcode = 'P0001';
  end if;
  -- 공지 제보는 auth.users 와 이어져 있지 않다: 확인 전 제보는 지우고, 이미 뜬 공지는 글만 남기고 누가 썼는지를 지운다
  delete from public.notices where created_by = me and not approved;
  update public.notices set created_by = null where created_by = me;
  delete from auth.users where id = me;
end $$;

revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

commit;
