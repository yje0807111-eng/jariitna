-- 자리있나: 업적으로 여는 프로필 그림 (13~22번)
-- 업적 10개(첫 등반 · 5번 · 10번 · 30번 · 50번 · 100번 · 5곳 · 10곳 · 3달 연속 · 자연·인공 둘 다)마다 그림 하나씩.
-- 그림 번호 = 13 + 업적 순서. 받은 업적의 그림만 고를 수 있게 서버가 확인한다 (등반 기록 climb_logs 기준).
-- Supabase 대시보드 → SQL Editor 에 붙여 넣고 한 번 실행한다. (migrate-profile.sql · migrate-climb-log.sql 다음)

-- 1) 그림 번호 범위를 0~22 로 넓힌다 (지우는 자료 없음: 범위 검사만 바꿈)
alter table public.profiles        drop constraint if exists profiles_avatar_check;
alter table public.profiles        add  constraint profiles_avatar_check check (avatar between 0 and 22);
alter table public.chat_messages   drop constraint if exists chat_messages_avatar_check;
alter table public.chat_messages   add  constraint chat_messages_avatar_check check (avatar between 0 and 22);
alter table public.direct_messages drop constraint if exists direct_messages_sender_avatar_check;
alter table public.direct_messages add  constraint direct_messages_sender_avatar_check check (sender_avatar between 0 and 22);

-- 2) 받은 업적인지 센다. 앱(index.html 의 logStat)과 같은 셈:
--    n = 다녀온 날 수(하루 여러 곳이어도 1) · p = 다녀온 곳 수 · s = 가장 긴 연속 달 수 · k = 자연/인공 가짓수(암장 id 는 'g-' 로 시작)
create or replace function jari_private.avatar_unlocked(uid uuid, av smallint) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare n int; p int; s int; k int;
begin
  if av < 13 then return true; end if;
  select count(distinct r.climb_date), count(distinct r.mountain), count(distinct (r.mountain like 'g-%'))
    into n, p, k
    from public.climb_logs l join public.registrations r on r.id = l.reg_id
   where l.user_id = uid and r.user_id = uid;
  select coalesce(max(cnt), 0) into s from (
    select count(*) cnt from (
      select mo, (extract(year from mo) * 12 + extract(month from mo))::int - row_number() over (order by mo)::int as grp
        from (select distinct date_trunc('month', r.climb_date) mo
                from public.climb_logs l join public.registrations r on r.id = l.reg_id
               where l.user_id = uid and r.user_id = uid) m
    ) g group by grp
  ) c;
  return case av
    when 13 then n >= 1   when 14 then n >= 5   when 15 then n >= 10
    when 16 then n >= 30  when 17 then n >= 50  when 18 then n >= 100
    when 19 then p >= 5   when 20 then p >= 10  when 21 then s >= 3
    when 22 then k >= 2   else false end;
end $$;

create or replace function jari_private.profile_avatar_check() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.avatar >= 13 and (tg_op = 'INSERT' or new.avatar is distinct from old.avatar)
     and not jari_private.avatar_unlocked(new.user_id, new.avatar) then
    raise exception '아직 받지 않은 업적의 그림이에요' using errcode = 'P0001';
  end if;
  return new;
end $$;

revoke all on function jari_private.avatar_unlocked(uuid, smallint), jari_private.profile_avatar_check() from public, anon, authenticated;

drop trigger if exists profiles_avatar_check on public.profiles;
create trigger profiles_avatar_check before insert or update of avatar on public.profiles
  for each row execute function jari_private.profile_avatar_check();
