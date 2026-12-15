-- 자리있나: 즐겨찾는 구역 (인수봉 · 선인봉 같은 봉우리) + 그 구역에 새 팀이 등록되면 알림
-- Supabase 대시보드 → SQL Editor 에 통째로 붙여 넣고 한 번 실행한다. 여러 번 실행해도 괜찮다.
-- 먼저 있어야 하는 것: migrate-push.sql (push_tokens · jari_private.push_call), migrate-edit.sql (등록 고치기)
-- 알림 함수(notify)도 이 파일과 함께 바뀐 supabase/functions/notify/index.ts 로 다시 배포한다.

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

-- ② 등록에 구역 칸: 길 → 구역은 화면 쪽 자료라, 등록할 때 화면이 같이 적는다. 예전 등록은 비어 있다(알림만 안 간다)
alter table public.registrations add column if not exists zone text check (char_length(zone) <= 30);
grant update (zone) on public.registrations to authenticated;          -- 일정 고칠 때 길이 바뀌면 구역도 바뀐다
alter table public.registrations add column if not exists fav_pushed_at timestamptz;   -- 즐겨찾기 알림을 보낸 때 (사용자는 못 고친다)

-- ③ 알림 끄기 칸: 내 정보 → 알림 → 「즐겨찾는 구역」
alter table public.push_tokens add column if not exists fav boolean not null default true;

-- ④ 새 등록이 들어오면 notify 를 부른다. 누구에게 보낼지는 notify 가 표를 보고 정한다
create or replace function jari_private.push_fav() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.zone is not null then perform jari_private.push_call('fav'); end if;
  return new;
end $$;
revoke all on function jari_private.push_fav() from public, anon, authenticated;
drop trigger if exists push_fav on public.registrations;
create trigger push_fav after insert on public.registrations for each row execute function jari_private.push_fav();

-- notify 함수(서버 전용 역할)가 읽을 수 있게
grant select on public.favorites to service_role;

-- 확인: select column_name from information_schema.columns where table_name = 'registrations' and column_name in ('zone', 'fav_pushed_at');   → 두 줄
