-- 자리있나: 길 · 날짜 채팅방 (상세 화면 「이 날 채팅」)
-- Supabase 대시보드 → SQL Editor 에 통째로 붙여 넣고 한 번 실행한다. 여러 번 실행해도 된다.
-- 방 = 산id/길 이름 + 등반 날짜. 글은 누구나 읽고, 로그인한 사람만 쓴다. 30일 지난 글은 새 글이 올라올 때 지운다.
-- 신고가 3번 쌓이면 글이 숨겨진다. 관리자(admins 표)는 앱에서 아무 글이나 지울 수 있다.

begin;

-- 1) 채팅 글
create table if not exists public.chat_messages (
  id          bigint generated always as identity primary key,
  created_at  timestamptz not null default now(),
  user_id     uuid not null default auth.uid() references auth.users on delete cascade,
  mountain    text not null check (char_length(mountain) between 1 and 30),
  route       text not null check (char_length(route) between 1 and 40),
  climb_date  date not null,
  nick        text not null default '' check (char_length(nick) <= 20),   -- 카카오 닉네임. 서버가 채운다(본인이 적은 값은 무시)
  body        text not null check (char_length(btrim(body)) between 1 and 300),
  hidden      boolean not null default false
);
create index if not exists chat_messages_room_idx on public.chat_messages (mountain, route, climb_date, created_at);
create index if not exists chat_messages_user_idx on public.chat_messages (user_id, created_at);

-- 2) 신고 (한 사람이 한 글에 한 번)
create table if not exists public.chat_reports (
  message_id  bigint not null references public.chat_messages on delete cascade,
  reporter    uuid not null default auth.uid() references auth.users on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (message_id, reporter)
);

-- 3) 차단 (내가 가린 사람. 앱이 그 사람 글을 내 화면에서 뺀다)
create table if not exists public.chat_blocks (
  user_id     uuid not null default auth.uid() references auth.users on delete cascade,
  blocked     uuid not null references auth.users on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (user_id, blocked),
  check (user_id <> blocked)
);

-- 4) 서버가 하는 일: 닉네임 채우기 · 오래된 글 지우기 · 신고 3번이면 숨기기
--    API 로 부를 수 없는 별도 스키마에 둔다.
create schema if not exists jari_private;
revoke all on schema jari_private from public, anon, authenticated;

create or replace function jari_private.chat_fill_nick() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.nick := left(coalesce((select coalesce(u.raw_user_meta_data->>'name', u.raw_user_meta_data->>'nickname')
                             from auth.users u where u.id = new.user_id), '회원'), 20);
  new.hidden := false;
  new.created_at := now();
  return new;
end $$;

create or replace function jari_private.chat_cleanup() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.chat_messages where created_at < now() - interval '30 days';
  return null;
end $$;

create or replace function jari_private.chat_hide_reported() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.chat_reports r where r.message_id = new.message_id) >= 3 then
    update public.chat_messages set hidden = true where id = new.message_id;
  end if;
  return null;
end $$;

revoke all on function jari_private.chat_fill_nick(), jari_private.chat_cleanup(), jari_private.chat_hide_reported() from public, anon, authenticated;

drop trigger if exists chat_fill_nick on public.chat_messages;
create trigger chat_fill_nick before insert on public.chat_messages for each row execute function jari_private.chat_fill_nick();
drop trigger if exists chat_cleanup on public.chat_messages;
create trigger chat_cleanup after insert on public.chat_messages for each statement execute function jari_private.chat_cleanup();
drop trigger if exists chat_hide_reported on public.chat_reports;
create trigger chat_hide_reported after insert on public.chat_reports for each row execute function jari_private.chat_hide_reported();

-- 5) 권한
alter table public.chat_messages enable row level security;
alter table public.chat_reports enable row level security;
alter table public.chat_blocks enable row level security;

grant select on public.chat_messages to anon, authenticated;
grant insert (mountain, route, climb_date, body), delete on public.chat_messages to authenticated;
grant select, insert on public.chat_reports to authenticated;
grant select, insert, delete on public.chat_blocks to authenticated;

drop policy if exists "채팅 읽기" on public.chat_messages;
drop policy if exists "채팅 쓰기" on public.chat_messages;
drop policy if exists "내 글 지우기" on public.chat_messages;
drop policy if exists "관리자 글 지우기" on public.chat_messages;
drop policy if exists "신고하기" on public.chat_reports;
drop policy if exists "내 신고 보기" on public.chat_reports;
drop policy if exists "내 차단 목록" on public.chat_blocks;
drop policy if exists "차단하기" on public.chat_blocks;
drop policy if exists "차단 풀기" on public.chat_blocks;

-- 숨겨지지 않은 30일 안의 글만 보인다.
create policy "채팅 읽기" on public.chat_messages for select to anon, authenticated
  using (not hidden and created_at > now() - interval '30 days');

-- 본인 이름으로, 어제~30일 뒤 날짜 방에만, 1분에 5개까지.
create policy "채팅 쓰기" on public.chat_messages for insert to authenticated
  with check (
    (select auth.uid()) = user_id
    and climb_date between current_date - 1 and current_date + 30
    and (select count(*) from public.chat_messages m
         where m.user_id = (select auth.uid()) and m.created_at > now() - interval '1 minute') < 5
  );

create policy "내 글 지우기" on public.chat_messages for delete to authenticated
  using ((select auth.uid()) = user_id);
create policy "관리자 글 지우기" on public.chat_messages for delete to authenticated
  using (exists (select 1 from public.admins a where a.user_id = (select auth.uid())));

create policy "신고하기" on public.chat_reports for insert to authenticated
  with check ((select auth.uid()) = reporter);
create policy "내 신고 보기" on public.chat_reports for select to authenticated
  using ((select auth.uid()) = reporter);

create policy "내 차단 목록" on public.chat_blocks for select to authenticated using ((select auth.uid()) = user_id);
create policy "차단하기" on public.chat_blocks for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "차단 풀기" on public.chat_blocks for delete to authenticated using ((select auth.uid()) = user_id);

-- 6) 실시간: 새 글이 오면 열린 화면에 바로 뜬다
do $$ begin
  alter publication supabase_realtime add table public.chat_messages;
exception when duplicate_object then null; end $$;

commit;

-- 확인: 표 세 개가 나오면 성공
select table_name from information_schema.tables where table_schema = 'public' and table_name like 'chat_%' order by 1;
