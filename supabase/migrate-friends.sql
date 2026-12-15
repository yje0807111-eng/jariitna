-- 자리있나: 친구 (서로 수락한 사람끼리 일정 보기)
-- Supabase 대시보드 → SQL Editor 에 통째로 붙여 넣고 한 번 실행한다. 여러 번 실행해도 된다. 지우는 자료 없음.
-- 친구 맺기: 내 초대 링크(?f=코드)를 받은 사람이 「친구 되기」를 누르면 양쪽에 한 줄씩 생긴다.
-- via: 어떻게 친구가 됐나. 지금은 'link' 만 쓴다. 'kakao'(카카오 친구) · 'contacts'(연락처)는 나중에 같은 표에 붙인다.
-- 친구의 앞으로 일정은 원래 로그인한 사람이 볼 수 있는 등록(user_id 포함)을 앱이 친구 번호로 골라 보여 준다. 표를 새로 열지 않는다.
-- 차단하면 친구도 끊긴다. 탈퇴하면 친구 줄과 초대 코드가 함께 지워진다.

begin;

create table if not exists public.friends (
  user_id     uuid not null references auth.users on delete cascade,
  friend_id   uuid not null references auth.users on delete cascade,
  via         text not null default 'link' check (via in ('link', 'kakao', 'contacts')),
  created_at  timestamptz not null default now(),
  primary key (user_id, friend_id),
  check (user_id <> friend_id)
);
create index if not exists friends_friend_idx on public.friends (friend_id);

-- 초대 코드: 사람마다 하나. 새로 만들면 예전 링크는 더 안 된다.
create table if not exists public.friend_codes (
  user_id     uuid primary key references auth.users on delete cascade,
  code        text not null unique check (code ~ '^[0-9a-f]{10}$'),
  created_at  timestamptz not null default now()
);

alter table public.friends enable row level security;
alter table public.friend_codes enable row level security;
revoke all on public.friends, public.friend_codes from anon, authenticated;
grant select on public.friends to authenticated;   -- 맺기 · 끊기는 아래 함수로만

drop policy if exists "내 친구 보기" on public.friends;
create policy "내 친구 보기" on public.friends for select to authenticated using ((select auth.uid()) = user_id);

-- 내 초대 코드 (없으면 만든다. renew 면 새로 만든다)
create or replace function public.friend_code(renew boolean default false) returns text
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); c text;
begin
  if me is null then raise exception 'login' using errcode = '42501'; end if;
  if renew then delete from public.friend_codes where user_id = me; end if;
  select code into c from public.friend_codes where user_id = me;
  while c is null loop
    insert into public.friend_codes (user_id, code) values (me, substr(md5(gen_random_uuid()::text), 1, 10))
    on conflict do nothing returning code into c;
  end loop;
  return c;
end $$;

-- 링크를 연 사람에게 보여 줄 이름과 그림 (친구가 되기 전)
create or replace function public.friend_peek(c text) returns table (id uuid, nick text, avatar int, photo_v bigint, already boolean)
language sql stable security definer set search_path = '' as $$
  select k.user_id,
         left(coalesce(nullif(btrim(p.nick), ''), u.raw_user_meta_data->>'name', u.raw_user_meta_data->>'nickname', '회원'), 20),
         coalesce(p.avatar, 0)::int, p.photo_v,
         exists (select 1 from public.friends f where f.user_id = auth.uid() and f.friend_id = k.user_id)
  from public.friend_codes k
  join auth.users u on u.id = k.user_id
  left join public.profiles p on p.user_id = k.user_id
  where auth.uid() is not null and k.code = lower(btrim(c));
$$;

-- 친구 되기: 코드 주인과 나를 양쪽으로 잇는다. 차단한 사이 · 300명 넘게는 안 된다.
create or replace function public.friend_add(c text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); o uuid;
begin
  if me is null then raise exception 'login' using errcode = '42501'; end if;
  select user_id into o from public.friend_codes where code = lower(btrim(c));
  if o is null then raise exception 'nocode' using errcode = 'P0001'; end if;
  if o = me then raise exception 'self' using errcode = 'P0001'; end if;
  if exists (select 1 from public.chat_blocks b where (b.user_id = me and b.blocked = o) or (b.user_id = o and b.blocked = me)) then
    raise exception 'blocked' using errcode = 'P0001'; end if;
  if (select count(*) from public.friends where user_id in (me, o) group by user_id order by 1 desc limit 1) >= 300 then
    raise exception 'full' using errcode = 'P0001'; end if;
  insert into public.friends (user_id, friend_id, via) values (me, o, 'link'), (o, me, 'link') on conflict do nothing;
  return o;
end $$;

-- 친구 끊기: 양쪽 줄을 함께 지운다
create or replace function public.friend_remove(f uuid) returns void
language sql security definer set search_path = '' as $$
  delete from public.friends where auth.uid() is not null
    and ((user_id = auth.uid() and friend_id = f) or (user_id = f and friend_id = auth.uid()));
$$;

-- 내 친구 목록 (이름 · 그림 · 사진 판 번호)
create or replace function public.my_friends() returns table (id uuid, nick text, avatar int, photo_v bigint, via text, since timestamptz)
language sql stable security definer set search_path = '' as $$
  select f.friend_id,
         left(coalesce(nullif(btrim(p.nick), ''), u.raw_user_meta_data->>'name', u.raw_user_meta_data->>'nickname', '회원'), 20),
         coalesce(p.avatar, 0)::int, p.photo_v, f.via, f.created_at
  from public.friends f
  join auth.users u on u.id = f.friend_id
  left join public.profiles p on p.user_id = f.friend_id
  where f.user_id = auth.uid()
  order by f.created_at desc;
$$;

revoke all on function public.friend_code(boolean), public.friend_peek(text), public.friend_add(text), public.friend_remove(uuid), public.my_friends() from public, anon;
grant execute on function public.friend_code(boolean), public.friend_peek(text), public.friend_add(text), public.friend_remove(uuid), public.my_friends() to authenticated;

-- 차단하면 친구도 끊는다
create or replace function jari_private.block_unfriend() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.friends where (user_id = new.user_id and friend_id = new.blocked) or (user_id = new.blocked and friend_id = new.user_id);
  return null;
end $$;
revoke all on function jari_private.block_unfriend() from public, anon, authenticated;
drop trigger if exists block_unfriend on public.chat_blocks;
create trigger block_unfriend after insert on public.chat_blocks for each row execute function jari_private.block_unfriend();

commit;

-- 확인: 두 줄이 나오면 성공
select table_name from information_schema.tables where table_schema = 'public' and table_name in ('friends', 'friend_codes') order by 1;
