-- 자리있나: 채팅 탭 — 친구끼리는 일정과 상관없이 1:1 대화
-- migrate-friends.sql 다음에 Supabase 대시보드 → SQL Editor 에 통째로 붙여 넣고 한 번 실행한다. 여러 번 실행해도 된다. 지우는 자료 없음.
-- 지금까지 쪽지는 「같은 날 같은 길에 둘 다 등록한 사람」끼리만 오갔고, 길 · 날짜가 꼭 붙었다.
-- 이제 친구끼리는 길 · 날짜 없이(세 칸 모두 비움) 보낼 수 있다. 친구가 아니면 지금처럼 같은 날 같은 길이어야 한다.
-- 길 · 날짜 없는 대화는 보낸 지 90일이 지나면 지운다 (길 · 날짜 있는 쪽지는 지금처럼 등반 날짜 30일 뒤).

begin;

alter table public.direct_messages alter column mountain drop not null;
alter table public.direct_messages alter column route drop not null;
alter table public.direct_messages alter column climb_date drop not null;
alter table public.direct_messages drop constraint if exists direct_messages_ctx_check;
alter table public.direct_messages add constraint direct_messages_ctx_check
  check ((mountain is null) = (route is null) and (route is null) = (climb_date is null));
create index if not exists direct_messages_pair_idx on public.direct_messages (sender, recipient, created_at);

create or replace function jari_private.dm_before_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.sender is distinct from auth.uid() then
    raise exception 'not_me' using errcode = 'JR403';
  end if;
  if new.climb_date is null then
    -- 친구 대화: 서로 친구일 때만
    if not exists (select 1 from public.friends f where f.user_id = new.sender and f.friend_id = new.recipient) then
      raise exception 'not_friend' using errcode = 'JR403';
    end if;
  else
    if new.climb_date not between current_date - 1 and current_date + 30 then
      raise exception 'bad_date' using errcode = 'JR400';
    end if;
    if not exists (select 1 from public.registrations g where g.user_id = new.sender
                   and g.climb_date = new.climb_date and g.mountain = new.mountain and g.route = new.route)
       or not exists (select 1 from public.registrations g where g.user_id = new.recipient
                   and g.climb_date = new.climb_date and g.mountain = new.mountain and g.route = new.route) then
      raise exception 'not_same_day' using errcode = 'JR403';
    end if;
  end if;
  if (select count(*) from public.direct_messages m
      where m.sender = new.sender and m.created_at > now() - interval '1 minute') >= 10 then
    raise exception 'too_fast' using errcode = 'JR429';
  end if;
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
  delete from public.direct_messages where climb_date is null and created_at < now() - interval '90 days';
  return null;
end $$;

revoke all on function jari_private.dm_before_insert(), jari_private.dm_cleanup() from public, anon, authenticated;

commit;

-- 확인: YES 가 나오면 성공
select case when is_nullable = 'YES' then 'YES' else 'NO' end from information_schema.columns
 where table_schema = 'public' and table_name = 'direct_messages' and column_name = 'climb_date';
