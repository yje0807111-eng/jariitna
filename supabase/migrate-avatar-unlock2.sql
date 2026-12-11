-- 자리있나: 업적 5개 더 (3곳 · 20곳 · 한 달 4번 · 6달 연속 · 12달 연속) → 프로필 그림 23~27번
-- migrate-avatar-unlock.sql 다음에 한 번 실행한다. 지우는 자료 없음 (범위 검사를 0~27 로 넓히고, 확인 함수를 새로 씀)

alter table public.profiles        drop constraint if exists profiles_avatar_check;
alter table public.profiles        add  constraint profiles_avatar_check check (avatar between 0 and 27);
alter table public.chat_messages   drop constraint if exists chat_messages_avatar_check;
alter table public.chat_messages   add  constraint chat_messages_avatar_check check (avatar between 0 and 27);
alter table public.direct_messages drop constraint if exists direct_messages_sender_avatar_check;
alter table public.direct_messages add  constraint direct_messages_sender_avatar_check check (sender_avatar between 0 and 27);

-- 앱(index.html 의 logStat)과 같은 셈. m = 한 달에 가장 많이 다녀온 날 수
create or replace function jari_private.avatar_unlocked(uid uuid, av smallint) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare n int; p int; s int; k int; m int;
begin
  if av < 13 then return true; end if;
  select count(distinct r.climb_date), count(distinct r.mountain), count(distinct (r.mountain like 'g-%'))
    into n, p, k
    from public.climb_logs l join public.registrations r on r.id = l.reg_id
   where l.user_id = uid and r.user_id = uid;
  select coalesce(max(cnt), 0) into m from (
    select count(distinct r.climb_date) cnt
      from public.climb_logs l join public.registrations r on r.id = l.reg_id
     where l.user_id = uid and r.user_id = uid
     group by date_trunc('month', r.climb_date)
  ) x;
  select coalesce(max(cnt), 0) into s from (
    select count(*) cnt from (
      select mo, (extract(year from mo) * 12 + extract(month from mo))::int - row_number() over (order by mo)::int as grp
        from (select distinct date_trunc('month', r.climb_date) mo
                from public.climb_logs l join public.registrations r on r.id = l.reg_id
               where l.user_id = uid and r.user_id = uid) mm
    ) g group by grp
  ) c;
  return case av
    when 13 then n >= 1   when 14 then n >= 5   when 15 then n >= 10
    when 16 then n >= 30  when 17 then n >= 50  when 18 then n >= 100
    when 19 then p >= 5   when 20 then p >= 10  when 21 then s >= 3
    when 22 then k >= 2
    when 23 then p >= 3   when 24 then p >= 20  when 25 then m >= 4
    when 26 then s >= 6   when 27 then s >= 12
    else false end;
end $$;

revoke all on function jari_private.avatar_unlocked(uuid, smallint) from public, anon, authenticated;
