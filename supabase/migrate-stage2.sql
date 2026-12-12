-- 자리있나: 정식 공개 전 정리 (2026-12-13)
-- ★ 사이트를 새 화면으로 올리고 15분쯤 지난 뒤에 실행한다 (먼저 실행하면 옛 화면이 팀 수를 못 받는다).
-- Supabase 대시보드 → SQL Editor 에 통째로 붙여 넣고 한 번 실행한다. 여러 번 실행해도 된다. 있던 일정 · 글은 지워지지 않는다.
--
-- 하는 일
-- 1) 남의 지난 일정은 안 보이게, 로그인 안 한 사람에게는 사용자 번호가 안 보이게
-- 2) 신고 · 제보가 오면 운영자 휴대폰에 알리기 (notify 함수도 새로 배포해야 한다)
-- 3) 운영자가 신고된 글을 보고 처리하는 기능, 5명이 신고하면 숨기기
-- 4) 차단 목록에 이름 남기기
-- 5) 이용 규칙에 동의한 때

begin;

-- 1) ---------------------------------------------------------------
drop policy if exists "누구나 등록 현황을 본다" on public.registrations;
drop policy if exists "오늘부터는 누구나, 지난 것은 본인만" on public.registrations;
create policy "오늘부터는 누구나, 지난 것은 본인만" on public.registrations
  for select to anon, authenticated
  using (climb_date >= (now() at time zone 'Asia/Seoul')::date or (select auth.uid()) = user_id);

revoke select on public.registrations from anon, authenticated;
grant select (id, climb_date, mountain, route, people, teams, level, start_hour, newbie, edu, confirmed, team_name) on public.registrations to anon;
grant select (id, climb_date, mountain, route, people, teams, level, start_hour, newbie, edu, confirmed, team_name, user_id) on public.registrations to authenticated;

revoke select on public.chat_messages from anon;
grant select (id, created_at, mountain, route, climb_date, nick, avatar, body) on public.chat_messages to anon;

revoke select on public.spot_reports from anon, authenticated;
grant select (id, created_at, key, lat, lng, approved) on public.spot_reports to anon, authenticated;

revoke select on public.notices from anon, authenticated;
grant select (id, level, title, body, mountain, zone, ends, created_at, updated_at, approved, source) on public.notices to anon, authenticated;

-- 2) ---------------------------------------------------------------
create table if not exists public.admin_alerts (
  id         bigint generated always as identity primary key,
  kind       text not null check (kind in ('chat', 'dm', 'notice', 'spot')),
  created_at timestamptz not null default now(),
  sent_at    timestamptz
);
alter table public.admin_alerts enable row level security;   -- 정책이 없으니 앱에서는 아무도 못 본다
revoke all on public.admin_alerts from anon, authenticated;
grant select, update on public.admin_alerts to service_role;

create or replace function jari_private.admin_alert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    insert into public.admin_alerts (kind) values (tg_argv[0]);
    perform jari_private.push_call('admin');
  exception when others then null;   -- 알림이 안 되어도 신고는 받는다
  end;
  return null;
end $$;
revoke all on function jari_private.admin_alert() from public, anon, authenticated;

drop trigger if exists z_admin_alert on public.chat_reports;
create trigger z_admin_alert after insert on public.chat_reports for each row execute function jari_private.admin_alert('chat');
drop trigger if exists z_admin_alert on public.dm_reports;
create trigger z_admin_alert after insert on public.dm_reports for each row execute function jari_private.admin_alert('dm');
drop trigger if exists z_admin_alert on public.spot_reports;
create trigger z_admin_alert after insert on public.spot_reports for each row execute function jari_private.admin_alert('spot');
drop trigger if exists z_admin_alert on public.notices;
create trigger z_admin_alert after insert on public.notices for each row when (not new.approved) execute function jari_private.admin_alert('notice');

-- 3) ---------------------------------------------------------------
create or replace function jari_private.chat_hide_reported() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.chat_reports r where r.message_id = new.message_id) >= 5 then
    update public.chat_messages set hidden = true where id = new.message_id;
  end if;
  return null;
end $$;

-- 신고된 글 목록. 관리자가 아니면 빈 목록이 온다. 쪽지는 신고된 그 한 통만 보인다.
create or replace function public.admin_reports()
returns table (kind text, id bigint, body text, nick text, mountain text, route text, climb_date date, reports bigint, hidden boolean, last_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select * from (
    select 'chat', m.id, m.body, m.nick, m.mountain, m.route, m.climb_date, count(*), m.hidden, max(r.created_at)
      from public.chat_reports r join public.chat_messages m on m.id = r.message_id group by m.id
    union all
    select 'dm', m.id, m.body, m.sender_nick, m.mountain, m.route, m.climb_date, count(*), false, max(r.created_at)
      from public.dm_reports r join public.direct_messages m on m.id = r.message_id group by m.id
  ) x(kind, id, body, nick, mountain, route, climb_date, reports, hidden, last_at)
  where exists (select 1 from public.admins a where a.user_id = auth.uid())
  order by last_at desc limit 100
$$;

-- 처리: del = true 면 글을 지우고, 아니면 신고를 비우고 다시 보이게 한다.
create or replace function public.admin_report_done(k text, i bigint, del boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.admins a where a.user_id = auth.uid()) then
    raise exception 'admin only' using errcode = '42501';
  end if;
  if k = 'chat' then
    if del then delete from public.chat_messages where id = i;
    else delete from public.chat_reports where message_id = i; update public.chat_messages set hidden = false where id = i; end if;
  elsif k = 'dm' then
    if del then delete from public.direct_messages where id = i;
    else delete from public.dm_reports where message_id = i; end if;
  end if;
end $$;
revoke all on function public.admin_reports(), public.admin_report_done(text, bigint, boolean) from public, anon;
grant execute on function public.admin_reports(), public.admin_report_done(text, bigint, boolean) to authenticated;

-- 4) ---------------------------------------------------------------
-- 이름은 이미 나에게 보였던 것(채팅 이름 · 나에게 온 쪽지 이름 · 그 사람 팀 이름)만 쓴다.
alter table public.chat_blocks add column if not exists nick text;
create or replace function jari_private.block_nick(me uuid, who uuid) returns text
language sql stable security definer set search_path = '' as $$
  select left(coalesce(
    (select m.sender_nick from public.direct_messages m where m.sender = who and m.recipient = me order by m.id desc limit 1),
    (select c.nick from public.chat_messages c where c.user_id = who order by c.id desc limit 1),
    (select nullif(g.team_name, '') from public.registrations g where g.user_id = who and g.climb_date >= (now() at time zone 'Asia/Seoul')::date order by g.climb_date limit 1),
    '이름 없는 팀'), 20)
$$;
create or replace function jari_private.block_fill() returns trigger
language plpgsql security definer set search_path = '' as $$
begin new.nick := jari_private.block_nick(new.user_id, new.blocked); return new; end $$;
revoke all on function jari_private.block_nick(uuid, uuid), jari_private.block_fill() from public, anon, authenticated;
drop trigger if exists a_block_fill on public.chat_blocks;
create trigger a_block_fill before insert on public.chat_blocks for each row execute function jari_private.block_fill();
update public.chat_blocks set nick = jari_private.block_nick(user_id, blocked) where nick is null;

-- 5) ---------------------------------------------------------------
create table if not exists public.agreements (
  user_id   uuid not null default auth.uid() references auth.users on delete cascade,
  version   smallint not null check (version between 1 and 1000),
  agreed_at timestamptz not null default now(),
  primary key (user_id, version)
);
alter table public.agreements enable row level security;
revoke all on public.agreements from anon, authenticated;
grant select, insert (version) on public.agreements to authenticated;
drop policy if exists "내 동의 보기" on public.agreements;
create policy "내 동의 보기" on public.agreements for select to authenticated using ((select auth.uid()) = user_id);
drop policy if exists "내 동의 남기기" on public.agreements;
create policy "내 동의 남기기" on public.agreements for insert to authenticated with check ((select auth.uid()) = user_id);

commit;

notify pgrst, 'reload schema';

-- 확인: 두 칸 모두 true 면 성공
select not has_column_privilege('anon', 'public.registrations', 'user_id', 'select') as "번호 닫힘",
       has_column_privilege('anon', 'public.registrations', 'teams', 'select') as "팀 수 열림";
