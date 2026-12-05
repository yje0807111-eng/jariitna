-- 자리있나: 보안 점검(2026-12-06) 고침
-- Supabase 대시보드 → SQL Editor 에 통째로 붙여 넣고 한 번 실행한다. 여러 번 실행해도 된다.
-- 지금까지의 migrate-*.sql · fix-*.sql 을 모두 실행한 다음에 실행한다.
--
-- 하는 일
-- 1) 주의 제보: 산 · 구역 글자 길이 제한, 사람이 올리는 제보는 30일 안 · 자동 공지 표시(source) 못 씀, 승인 대기 5개까지
-- 2) 개수 제한을 정책(한 번에 여러 줄 넣으면 못 막음) 대신 서버 트리거로:
--    채팅 1분 5개 · 위치 제보 승인 대기 10개 · 일정 등록 하루 3개, 앞으로 잡힌 일정 20개
-- 3) 프로필 없는 사람의 채팅 · 쪽지 이름(카카오 이름, 본인이 바꿀 수 있음)도 사칭 · 욕설 · 전화번호면 '회원'으로
-- 4) 쪽지: 같은 사람에게 하루 20개까지
-- 5) 채팅 신고: 보이는 글만 신고, 5명이 신고해야 숨김

begin;

-- 이름 검사 (migrate-nick-rule.sql 과 같은 낱말 목록. 그 파일을 안 돌렸어도 되게 여기서도 만든다)
create or replace function jari_private.nick_bad(n text) returns boolean
language sql immutable set search_path = '' as $$
  select regexp_replace(coalesce(n, ''), '[ ._-]', '', 'g') ~ '[0-9]{7,}'
      or regexp_replace(lower(coalesce(n, '')), '[^가-힣a-z0-9]', '', 'g') ~
       '관리자|운영자|운영진|운영팀|자리있나|공식|admin|staff|시발|씨발|씨바|씹|좆|존나|병신|븅신|빙신|개새|새끼|섹스|보지|자지|니미|느금|애미|애비|엠창|미친놈|미친년|썅|지랄|창녀|fuck|shit|bitch|sex|porn'
$$;
revoke all on function jari_private.nick_bad(text) from public, anon, authenticated;

-- 1) 주의 제보
alter table public.notices drop constraint if exists notices_place_len;
alter table public.notices add constraint notices_place_len check (char_length(mountain) <= 30 and char_length(zone) <= 40) not valid;

drop policy if exists "notices user report" on public.notices;
create policy "notices user report" on public.notices for insert
  with check (auth.uid() is not null and approved = false and created_by = auth.uid() and level = 'warn'
              and source is null and ends <= current_date + 30);

create or replace function jari_private.notice_report_limit() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if not new.approved and not exists (select 1 from public.admins a where a.user_id = auth.uid())
     and (select count(*) from public.notices n where n.created_by = auth.uid() and not n.approved) >= 5 then
    raise exception 'too_many' using errcode = 'JR429';
  end if;
  return new;
end $$;

-- 2) 개수 제한 (한 줄씩 검사하므로 여러 줄을 한 번에 넣어도 앞 줄이 세어진다)
create or replace function jari_private.chat_rate() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.chat_messages m
      where m.user_id = new.user_id and m.created_at > now() - interval '1 minute') >= 5 then
    raise exception 'too_fast' using errcode = 'JR429';
  end if;
  return new;
end $$;

create or replace function jari_private.spot_limit() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.spot_reports s where s.user_id = new.user_id and not s.approved) >= 10 then
    raise exception 'too_many' using errcode = 'JR429';
  end if;
  return new;
end $$;

create or replace function jari_private.reg_limit() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.registrations g where g.user_id = new.user_id and g.climb_date = new.climb_date) >= 3
     or (select count(*) from public.registrations g where g.user_id = new.user_id and g.climb_date >= current_date) >= 20 then
    raise exception 'too_many' using errcode = 'JR429';
  end if;
  return new;
end $$;

-- 3) 이름: zz_ 프로필 트리거보다 뒤(이름 순서)에 돈다. 프로필 이름은 이미 규칙을 거쳤고, 카카오 이름만 걸린다.
create or replace function jari_private.chat_safe_nick() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if jari_private.nick_bad(new.nick) then new.nick := '회원'; end if;
  return new;
end $$;

create or replace function jari_private.dm_safe_nick() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if jari_private.nick_bad(new.sender_nick) then new.sender_nick := '회원'; end if;
  -- 4) 같은 사람에게 하루 20개까지
  if (select count(*) from public.direct_messages m where m.sender = new.sender and m.recipient = new.recipient
      and m.created_at > now() - interval '1 day') >= 20 then
    raise exception 'too_many' using errcode = 'JR429';
  end if;
  return new;
end $$;

-- 5) 신고 5명이면 숨김
create or replace function jari_private.chat_hide_reported() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.chat_reports r where r.message_id = new.message_id) >= 5 then
    update public.chat_messages set hidden = true where id = new.message_id;
  end if;
  return null;
end $$;

revoke all on function jari_private.notice_report_limit(), jari_private.chat_rate(), jari_private.spot_limit(), jari_private.reg_limit(),
  jari_private.chat_safe_nick(), jari_private.dm_safe_nick(), jari_private.chat_hide_reported() from public, anon, authenticated;

drop trigger if exists a_notice_report_limit on public.notices;
create trigger a_notice_report_limit before insert on public.notices for each row execute function jari_private.notice_report_limit();
drop trigger if exists a_chat_rate on public.chat_messages;
create trigger a_chat_rate before insert on public.chat_messages for each row execute function jari_private.chat_rate();
drop trigger if exists a_spot_limit on public.spot_reports;
create trigger a_spot_limit before insert on public.spot_reports for each row execute function jari_private.spot_limit();
drop trigger if exists a_reg_limit on public.registrations;
create trigger a_reg_limit before insert on public.registrations for each row execute function jari_private.reg_limit();
drop trigger if exists zzz_chat_safe_nick on public.chat_messages;
create trigger zzz_chat_safe_nick before insert on public.chat_messages for each row execute function jari_private.chat_safe_nick();
drop trigger if exists zzz_dm_safe_nick on public.direct_messages;
create trigger zzz_dm_safe_nick before insert on public.direct_messages for each row execute function jari_private.dm_safe_nick();

-- 채팅 쓰기 정책: 개수 검사는 위 트리거가 하니 정책에서는 뺀다
drop policy if exists "채팅 쓰기" on public.chat_messages;
create policy "채팅 쓰기" on public.chat_messages for insert to authenticated
  with check ((select auth.uid()) = user_id and climb_date between current_date - 1 and current_date + 30);

-- 신고: 지금 보이는 글만
drop policy if exists "신고하기" on public.chat_reports;
create policy "신고하기" on public.chat_reports for insert to authenticated
  with check ((select auth.uid()) = reporter
              and exists (select 1 from public.chat_messages m where m.id = message_id and not m.hidden));

commit;

-- 확인
-- select tgname from pg_trigger where tgname in ('a_chat_rate','a_reg_limit','a_spot_limit','a_notice_report_limit','zzz_chat_safe_nick','zzz_dm_safe_nick');  → 6줄
-- select jari_private.nick_bad('운영자'), jari_private.nick_bad('새벽등반대');  → true, false
