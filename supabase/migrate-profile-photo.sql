-- 자리있나: 프로필에 내 사진 올리기
-- 사진은 Storage 'avatars' 칸에 <내 user_id>.jpg 한 장만 (256px, 200KB 까지). 다른 사람 이름의 파일은 못 올리고 못 지운다.
-- 프로필 · 채팅 글 · 쪽지에는 사진 '판 번호'(photo_v, 올린 시각)만 적는다. 주소는 앱이 user_id 로 만든다 → 남의 사진이나 바깥 주소를 끼워 넣을 수 없다.
-- Supabase 대시보드 → SQL Editor 에 붙여 넣고 한 번 실행한다. 지우는 자료 없음.

begin;

-- 1) 사진 칸
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', true, 204800, array['image/jpeg'])
on conflict (id) do update set public = true, file_size_limit = 204800, allowed_mime_types = array['image/jpeg'];

drop policy if exists "내 사진 보기"   on storage.objects;
drop policy if exists "내 사진 올리기" on storage.objects;
drop policy if exists "내 사진 바꾸기" on storage.objects;
drop policy if exists "내 사진 지우기" on storage.objects;
-- 공개 칸이라 사진 주소로 보는 것은 누구나 된다. 아래 '보기'는 덮어쓰기(upsert)에 필요한 내 파일 조회만 연다.
create policy "내 사진 보기"   on storage.objects for select to authenticated
  using (bucket_id = 'avatars' and name = (select auth.uid())::text || '.jpg');
create policy "내 사진 올리기" on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and name = (select auth.uid())::text || '.jpg');
create policy "내 사진 바꾸기" on storage.objects for update to authenticated
  using (bucket_id = 'avatars' and name = (select auth.uid())::text || '.jpg')
  with check (bucket_id = 'avatars' and name = (select auth.uid())::text || '.jpg');
create policy "내 사진 지우기" on storage.objects for delete to authenticated
  using (bucket_id = 'avatars' and name = (select auth.uid())::text || '.jpg');

-- 2) 사진 판 번호
alter table public.profiles        add column if not exists photo_v        bigint check (photo_v is null or photo_v > 0);
alter table public.chat_messages   add column if not exists photo_v        bigint;
alter table public.direct_messages add column if not exists sender_photo_v bigint;
grant insert (photo_v), update (photo_v) on public.profiles to authenticated;

-- 3) 글을 쓸 때 프로필 사진 번호도 찍는다 (본인이 보낸 값은 무시하고 서버가 채운다)
create or replace function jari_private.chat_fill_profile() returns trigger
language plpgsql security definer set search_path = '' as $$
declare p record;
begin
  select btrim(x.nick) as nick, x.avatar, x.photo_v into p from public.profiles x where x.user_id = new.user_id;
  new.avatar := coalesce(p.avatar, 0);
  new.photo_v := p.photo_v;
  if p.nick is not null then new.nick := left(p.nick, 20); end if;
  return new;
end $$;

create or replace function jari_private.dm_fill_profile() returns trigger
language plpgsql security definer set search_path = '' as $$
declare p record;
begin
  select btrim(x.nick) as nick, x.avatar, x.photo_v into p from public.profiles x where x.user_id = new.sender;
  new.sender_avatar := coalesce(p.avatar, 0);
  new.sender_photo_v := p.photo_v;
  if p.nick is not null then new.sender_nick := left(p.nick, 20); end if;
  return new;
end $$;

revoke all on function jari_private.chat_fill_profile(), jari_private.dm_fill_profile() from public, anon, authenticated;

commit;
