-- 자리있나: 내 프로필(채팅 이름 · 그림)
-- Supabase 대시보드 → SQL Editor 에 통째로 붙여 넣고 한 번 실행한다. 여러 번 실행해도 된다.
-- migrate-chat.sql · migrate-dm.sql · fix-dm-insert.sql 다음에 실행한다.
--
-- 하는 일
-- 1) profiles 표: 한 사람에 한 줄. 이름(2~12자)과 그림 번호(0 = 그림 없음, 1~12 = 앱이 가진 그림).
--    본인만 읽고 쓸 수 있다. 남의 프로필은 표에서 직접 읽을 수 없다.
-- 2) 채팅 글 · 쪽지에 그림 번호 칸(avatar · sender_avatar)을 더한다.
-- 3) 글을 쓸 때 서버가 프로필 이름 · 그림을 글에 찍는다. 프로필이 없으면 지금처럼 카카오 닉네임을 쓴다.
--    (기존 트리거 뒤에 이름 순서로 도는 zz_ 트리거라 기존 함수는 건드리지 않는다)

begin;

-- 1) 프로필
create table if not exists public.profiles (
  user_id     uuid primary key default auth.uid() references auth.users on delete cascade,
  nick        text not null check (char_length(btrim(nick)) between 2 and 12 and nick !~* '(https?://|www\.|\.com|\.kr)'),
  avatar      smallint not null default 0 check (avatar between 0 and 12),
  updated_at  timestamptz not null default now()
);
alter table public.profiles enable row level security;

revoke all on public.profiles from anon, authenticated;
-- 앱은 upsert(있으면 고치고 없으면 만들기)로 저장한다. user_id 는 정책이 본인 것만 허용한다.
grant select, insert (user_id, nick, avatar, updated_at), update (user_id, nick, avatar, updated_at) on public.profiles to authenticated;

drop policy if exists "내 프로필 보기" on public.profiles;
drop policy if exists "내 프로필 만들기" on public.profiles;
drop policy if exists "내 프로필 고치기" on public.profiles;
create policy "내 프로필 보기" on public.profiles for select to authenticated
  using ((select auth.uid()) = user_id);
create policy "내 프로필 만들기" on public.profiles for insert to authenticated
  with check ((select auth.uid()) = user_id);
create policy "내 프로필 고치기" on public.profiles for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

-- 2) 글에 그림 번호 칸
alter table public.chat_messages   add column if not exists avatar        smallint not null default 0 check (avatar between 0 and 12);
alter table public.direct_messages add column if not exists sender_avatar smallint not null default 0 check (sender_avatar between 0 and 12);

-- 3) 글을 쓸 때 프로필을 찍는다 (본인이 보낸 avatar 값은 무시하고 서버가 채운다)
create or replace function jari_private.chat_fill_profile() returns trigger
language plpgsql security definer set search_path = '' as $$
declare p record;
begin
  select btrim(x.nick) as nick, x.avatar into p from public.profiles x where x.user_id = new.user_id;
  new.avatar := coalesce(p.avatar, 0);
  if p.nick is not null then new.nick := left(p.nick, 20); end if;
  return new;
end $$;

create or replace function jari_private.dm_fill_profile() returns trigger
language plpgsql security definer set search_path = '' as $$
declare p record;
begin
  select btrim(x.nick) as nick, x.avatar into p from public.profiles x where x.user_id = new.sender;
  new.sender_avatar := coalesce(p.avatar, 0);
  if p.nick is not null then new.sender_nick := left(p.nick, 20); end if;
  return new;
end $$;

revoke all on function jari_private.chat_fill_profile(), jari_private.dm_fill_profile() from public, anon, authenticated;

drop trigger if exists zz_chat_fill_profile on public.chat_messages;
create trigger zz_chat_fill_profile before insert on public.chat_messages for each row execute function jari_private.chat_fill_profile();
drop trigger if exists zz_dm_fill_profile on public.direct_messages;
create trigger zz_dm_fill_profile before insert on public.direct_messages for each row execute function jari_private.dm_fill_profile();

commit;

-- 확인: select * from public.profiles;  (본인 줄만 보인다)
