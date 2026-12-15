-- 자리있나: 즐겨찾는 구역 (인수봉 · 선인봉 같은 봉우리). 날짜와 상관없는 장소 모음이다. 알림은 보내지 않는다
-- Supabase 대시보드 → SQL Editor 에 통째로 붙여 넣고 한 번 실행한다. 여러 번 실행해도 괜찮다.

-- ① 즐겨찾기 표: 한 사람이 구역마다 한 줄. 본인 것만 보고 · 넣고 · 지운다
create table if not exists public.favorites (
  user_id    uuid not null default auth.uid() references auth.users (id) on delete cascade,
  mountain   text not null check (char_length(mountain) <= 30),
  zone       text not null check (char_length(zone) between 1 and 30),
  created_at timestamptz not null default now(),
  primary key (user_id, mountain, zone)
);
alter table public.favorites enable row level security;
revoke all on public.favorites from anon;
grant select, insert, delete on public.favorites to authenticated;
drop policy if exists "fav own select" on public.favorites;
create policy "fav own select" on public.favorites for select to authenticated using ((select auth.uid()) = user_id);
drop policy if exists "fav own insert" on public.favorites;
create policy "fav own insert" on public.favorites for insert to authenticated with check ((select auth.uid()) = user_id);
drop policy if exists "fav own delete" on public.favorites;
create policy "fav own delete" on public.favorites for delete to authenticated using ((select auth.uid()) = user_id);

-- 너무 많이 넣지 못하게 한 사람 20곳까지
create or replace function jari_private.fav_cap() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.favorites where user_id = new.user_id) >= 20 then
    raise exception 'favorites limit';
  end if;
  return new;
end $$;
revoke all on function jari_private.fav_cap() from public, anon, authenticated;
drop trigger if exists fav_cap on public.favorites;
create trigger fav_cap before insert on public.favorites for each row execute function jari_private.fav_cap();

-- ② 처음 판에 있던 '새 팀 알림'은 뺐다 (2026-12-16). 이미 실행했으면 아래 줄이 트리거를 지운다. 남은 zone · fav_pushed_at · fav 칸은 쓰지 않는다
drop trigger if exists push_fav on public.registrations;
drop function if exists jari_private.push_fav();

-- 확인: select tgname from pg_trigger where tgname = 'push_fav';   → 아무 줄도 없으면 된다
