-- 자리있나: 팀에게 쪽지 (내 일정 → 일정마다 「같은 날 가는 팀에게 쪽지」)
-- migrate-chat.sql 을 먼저 실행한 뒤, Supabase 대시보드 → SQL Editor 에 통째로 붙여 넣고 한 번 실행한다. 여러 번 실행해도 된다.
-- 같은 날 같은 길에 둘 다 등록한 사람끼리만 주고받는다. 보낸 사람과 받는 사람만 읽는다.
-- 받는 사람이 나를 차단했으면 보낼 수 없다(채팅 차단과 같은 목록). 링크는 못 보낸다.
-- 등반 날짜가 30일 지난 쪽지는 새 쪽지가 올라올 때 지운다. 신고된 쪽지는 관리자만 Table Editor 에서 볼 수 있다.

begin;

create table if not exists public.direct_messages (
  id           bigint generated always as identity primary key,
  created_at   timestamptz not null default now(),
  sender       uuid not null default auth.uid() references auth.users on delete cascade,
  recipient    uuid not null references auth.users on delete cascade,
  mountain     text not null check (char_length(mountain) between 1 and 30),
  route        text not null check (char_length(route) between 1 and 40),
  climb_date   date not null,
  sender_nick  text not null default '' check (char_length(sender_nick) <= 20),
  body         text not null check (char_length(btrim(body)) between 1 and 300 and body !~* '(https?://|www\.)'),
  read_at      timestamptz,
  check (sender <> recipient)
);
create index if not exists direct_messages_recipient_idx on public.direct_messages (recipient, climb_date);
create index if not exists direct_messages_sender_idx on public.direct_messages (sender, created_at);

create table if not exists public.dm_reports (
  message_id  bigint not null references public.direct_messages on delete cascade,
  reporter    uuid not null default auth.uid() references auth.users on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (message_id, reporter)
);

-- 서버가 하는 일: 닉네임 채우기 · 차단 확인 · 오래된 쪽지 지우기 (API 로 부를 수 없는 스키마)
create schema if not exists jari_private;
revoke all on schema jari_private from public, anon, authenticated;

create or replace function jari_private.dm_before_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.chat_blocks b where b.user_id = new.recipient and b.blocked = new.sender) then
    raise exception 'blocked' using errcode = 'P0001';
  end if;
  new.sender_nick := left(coalesce((select coalesce(u.raw_user_meta_data->>'name', u.raw_user_meta_data->>'nickname')
                                    from auth.users u where u.id = new.sender), '회원'), 20);
  new.created_at := now();
  new.read_at := null;
  return new;
end $$;

create or replace function jari_private.dm_cleanup() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.direct_messages where climb_date < current_date - 30;
  return null;
end $$;

revoke all on function jari_private.dm_before_insert(), jari_private.dm_cleanup() from public, anon, authenticated;

drop trigger if exists dm_before_insert on public.direct_messages;
create trigger dm_before_insert before insert on public.direct_messages for each row execute function jari_private.dm_before_insert();
drop trigger if exists dm_cleanup on public.direct_messages;
create trigger dm_cleanup after insert on public.direct_messages for each statement execute function jari_private.dm_cleanup();

alter table public.direct_messages enable row level security;
alter table public.dm_reports enable row level security;

grant select, insert (recipient, mountain, route, climb_date, body), update (read_at) on public.direct_messages to authenticated;
grant select, insert on public.dm_reports to authenticated;

drop policy if exists "내 쪽지 보기" on public.direct_messages;
drop policy if exists "관리자 신고 쪽지 보기" on public.direct_messages;
drop policy if exists "쪽지 보내기" on public.direct_messages;
drop policy if exists "받은 쪽지 읽음 표시" on public.direct_messages;
drop policy if exists "쪽지 신고" on public.dm_reports;
drop policy if exists "내 쪽지 신고 보기" on public.dm_reports;

create policy "내 쪽지 보기" on public.direct_messages for select to authenticated
  using ((select auth.uid()) in (sender, recipient));

-- 본인 이름으로, 같은 날 같은 길에 둘 다 등록했을 때만, 1분에 10개까지.
create policy "쪽지 보내기" on public.direct_messages for insert to authenticated
  with check (
    (select auth.uid()) = sender
    and climb_date between current_date - 1 and current_date + 30
    and exists (select 1 from public.registrations g where g.user_id = (select auth.uid())
                and g.climb_date = direct_messages.climb_date and g.mountain = direct_messages.mountain and g.route = direct_messages.route)
    and exists (select 1 from public.registrations g where g.user_id = direct_messages.recipient
                and g.climb_date = direct_messages.climb_date and g.mountain = direct_messages.mountain and g.route = direct_messages.route)
    and (select count(*) from public.direct_messages m
         where m.sender = (select auth.uid()) and m.created_at > now() - interval '1 minute') < 10
  );

-- 받은 사람만 읽음 시각을 남긴다.
create policy "받은 쪽지 읽음 표시" on public.direct_messages for update to authenticated
  using ((select auth.uid()) = recipient) with check ((select auth.uid()) = recipient);

-- 주고받은 쪽지만 신고할 수 있다.
create policy "쪽지 신고" on public.dm_reports for insert to authenticated
  with check ((select auth.uid()) = reporter
              and exists (select 1 from public.direct_messages m where m.id = message_id and (select auth.uid()) in (m.sender, m.recipient)));
create policy "내 쪽지 신고 보기" on public.dm_reports for select to authenticated
  using ((select auth.uid()) = reporter);

do $$ begin
  alter publication supabase_realtime add table public.direct_messages;
exception when duplicate_object then null; end $$;

commit;

-- 확인: 두 줄이 나오면 성공
select table_name from information_schema.tables where table_schema = 'public' and table_name in ('direct_messages', 'dm_reports') order by 1;
