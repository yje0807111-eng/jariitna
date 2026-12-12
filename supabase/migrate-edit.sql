-- 자리있나: 일정을 '지우고 다시 올리기' 대신 '한 번에 고치기'
-- Supabase 대시보드 → SQL Editor 에 통째로 붙여 넣고 한 번 실행한다. 여러 번 실행해도 된다. 있던 일정은 하나도 바뀌지 않는다.
-- 먼저 실행돼 있어야 하는 것: migrate-confirmed · migrate-edu · migrate-newbie · migrate-push · fix-security-2026-12-06

begin;

-- 고칠 수 있는 칸만 연다. 주인(user_id) · 알림 보낸 때(reminded_at) · 만든 때는 못 고친다.
revoke update on public.registrations from anon, authenticated;
grant update (climb_date, mountain, route, people, teams, level, start_hour, newbie, edu, confirmed, team_name)
  on public.registrations to authenticated;

-- 본인 것만, 지난 일정은 못 고친다. 날짜 범위는 올릴 때와 같다(서버 시계가 한국보다 9시간 늦어 하루 여유).
drop policy if exists "본인 등록만 고친다" on public.registrations;
create policy "본인 등록만 고친다" on public.registrations
  for update to authenticated
  using ((select auth.uid()) = user_id and climb_date >= current_date - 1)
  with check ((select auth.uid()) = user_id and climb_date between current_date - 1 and current_date + 30);

-- 날짜를 옮길 때: 올릴 때와 같은 개수 제한(하루 3개 · 앞으로 20개)을 자기 것을 빼고 검사하고,
-- 전날 알림을 새 날짜에 다시 보내도록 '보낸 때'를 비운다.
create or replace function jari_private.reg_move() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.climb_date is distinct from old.climb_date then
    if (select count(*) from public.registrations g where g.user_id = new.user_id and g.id <> new.id and g.climb_date = new.climb_date) >= 3
       or (select count(*) from public.registrations g where g.user_id = new.user_id and g.id <> new.id and g.climb_date >= current_date) >= 20 then
      raise exception 'too_many' using errcode = 'JR429';
    end if;
    new.reminded_at := null;
  end if;
  return new;
end $$;
revoke all on function jari_private.reg_move() from public, anon, authenticated;
drop trigger if exists a_reg_move on public.registrations;
create trigger a_reg_move before update of climb_date on public.registrations
  for each row execute function jari_private.reg_move();

commit;

-- 확인: 아래 결과가 1줄 나오면 된다.
select policyname from pg_policies where tablename = 'registrations' and cmd = 'UPDATE';
