-- 자리있나: 쪽지 보내기 고침 (migrate-dm.sql 다음에 한 번 실행. 여러 번 실행해도 된다)
-- 증상: 쪽지를 보내면 "infinite recursion detected in policy for relation direct_messages" 오류.
-- 원인: 보내기 정책 안에서 같은 표(direct_messages)를 다시 읽어 1분 개수를 셌다.
-- 고침: 날짜 · 같은 날 등록 · 1분 10개 검사를 서버 트리거(정책을 거치지 않음)로 옮기고, 정책은 「본인 이름으로」만 남긴다.

begin;

create or replace function jari_private.dm_before_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.sender is distinct from auth.uid() then
    raise exception 'not_me' using errcode = 'JR403';
  end if;
  if new.climb_date not between current_date - 1 and current_date + 30 then
    raise exception 'bad_date' using errcode = 'JR400';
  end if;
  if not exists (select 1 from public.registrations g where g.user_id = new.sender
                 and g.climb_date = new.climb_date and g.mountain = new.mountain and g.route = new.route)
     or not exists (select 1 from public.registrations g where g.user_id = new.recipient
                 and g.climb_date = new.climb_date and g.mountain = new.mountain and g.route = new.route) then
    raise exception 'not_same_day' using errcode = 'JR403';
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

revoke all on function jari_private.dm_before_insert() from public, anon, authenticated;

drop policy if exists "쪽지 보내기" on public.direct_messages;
create policy "쪽지 보내기" on public.direct_messages for insert to authenticated
  with check ((select auth.uid()) = sender);

commit;
