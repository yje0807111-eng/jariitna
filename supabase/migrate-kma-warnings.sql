-- 자리있나: 기상청 기상특보를 30분마다 공지로 자동으로 넣는다 (한 번 실행. 여러 번 실행해도 된다)
-- 먼저 할 일: data.go.kr 「기상청_기상특보 조회서비스」 활용 신청 → 마이페이지의 「일반 인증키 (Encoding)」 를 아래처럼 Vault 에 한 번 넣는다.
--   select vault.create_secret('여기에_Encoding_키', 'kma_key');
--   (키를 바꿀 때: select vault.update_secret((select id from vault.secrets where name = 'kma_key'), '새_키');)
-- 동작: 30분마다 ① 지난번 받은 특보를 공지로 바꾸고 ② 새로 요청을 보낸다. 그래서 공지는 최대 30분쯤 늦다.
-- 공지는 source = 'kma', 오늘 날짜까지만 보인다. 특보가 해제되면 다음 실행 때 사라진다.

create extension if not exists pg_cron;
create extension if not exists pg_net;

alter table public.notices add column if not exists source text;   -- 'kma' = 기상청 특보 자동 공지. 비면 사람이 쓴 공지

create schema if not exists jari_private;
revoke all on schema jari_private from public, anon, authenticated;
create table if not exists jari_private.kma_req (id bigint primary key, at timestamptz not null default now());

create or replace function jari_private.kma_sync() returns void
language plpgsql security definer set search_path = '' as $$
declare
  res record; j jsonb; items jsonb; t6 text; tm text; k text; today date := (now() at time zone 'Asia/Seoul')::date;
begin
  -- ① 지난번 요청의 답 → 공지
  select h.status_code, h.content into res from net._http_response h where h.id = (select max(id) from jari_private.kma_req);
  if res.status_code = 200 then
    begin j := res.content::jsonb; exception when others then j := null; end;   -- 키가 틀리면 XML 오류가 온다 → 그대로 둔다
    if j #>> '{response,header,resultCode}' in ('00', '03') then             -- 00 = 정상, 03 = 특보 없음
      items := j #> '{response,body,items,item}';
      items := case jsonb_typeof(items) when 'array' then items when 'object' then jsonb_build_array(items) else '[]' end;
      select string_agg(i->>'t6', E'\n'), max(i->>'tmFc') into t6, tm from jsonb_array_elements(items) i;
      delete from public.notices where source = 'kma';
      -- t6 예) "o 강풍주의보 : 서울(서울동북권, 서울서북권), 경기도(고양, 양주)\n o 대설경보 : 강원도(강원북부산지)"
      -- 산마다 걸리는 특보 구역. 앞 글자가 띄어쓰기 · 쉼표 · 괄호일 때만 맞춘다(양주 ≠ 남양주). 괄호 없이 도 이름만 오면 그 도 전체.
      -- ponytail: 산 6곳을 손으로 적은 표. 산이 늘면 여기에 한 줄 더 적는다.
      insert into public.notices (level, title, body, mountain, ends, source, approved)
      select distinct on (m.id, w.kind)
             case when w.kind like '%경보' then 'urgent' else 'warn' end, w.kind,
             '기상청 ' || coalesce(substr(tm, 5, 2)::int || '/' || substr(tm, 7, 2)::int || ' ' || substr(tm, 9, 2)::int || '시 ', '') || '발표 · 해제되면 사라져요',
             m.id, today, 'kma', true
      from (select substring(p from '^([^:]*[^:\s])\s*:') kind, substring(p from ':(.*)$') rest
            from regexp_split_to_table(replace(coalesce(t6, ''), E'\r', ''), '(^|\n)\s*o\s+') s(x),
                 lateral (select replace(x, E'\n', ' ')) q(p)) w
      join (values
        ('bukhan', '(^|[\s,(])(서울동북권|서울서북권|고양)|(^|[\s,])(서울(특별시)?|경기도?)\s*($|,)'),
        ('dobong', '(^|[\s,(])(서울동북권|의정부|양주)|(^|[\s,])(서울(특별시)?|경기도?)\s*($|,)'),
        ('gwanak', '(^|[\s,(])(서울서남권|서울동남권|과천|안양)|(^|[\s,])(서울(특별시)?|경기도?)\s*($|,)'),
        ('bulgok', '(^|[\s,(])양주|(^|[\s,])경기도?\s*($|,)'),
        ('seorak', '(^|[\s,(])(강원북부산지|속초|인제|양양)|(^|[\s,])강원(도|특별자치도)?\s*($|,)'),
        ('daedun', '(^|[\s,(])(완주|논산|금산)|(^|[\s,])(전라북도|전북(특별자치도)?|충청남도|충남)\s*($|,)')
      ) m(id, re) on w.rest ~ m.re
      where w.kind ~ '(주의보|경보)$';
    end if;
  end if;
  -- ② 새 요청 (답은 다음 실행 때 쓴다)
  select decrypted_secret into k from vault.decrypted_secrets where name = 'kma_key';
  if k is null then return; end if;
  insert into jari_private.kma_req (id) values (net.http_get(
    'https://apis.data.go.kr/1360000/WthrWrnInfoService/getPwnStatus?serviceKey=' || k || '&pageNo=1&numOfRows=10&dataType=JSON',
    timeout_milliseconds => 10000));
  delete from jari_private.kma_req where at < now() - interval '1 day';
end $$;

revoke all on function jari_private.kma_sync() from public, anon, authenticated;

select cron.schedule('jari-kma-warnings', '*/30 * * * *', 'select jari_private.kma_sync()');

-- 바로 한 번 돌려 둔다(요청만 보냄). 1분쯤 뒤 아래 두 줄을 실행하면 지금 걸린 특보가 공지로 들어간다.
select jari_private.kma_sync();
-- select jari_private.kma_sync();
-- select level, title, mountain, body from public.notices where source = 'kma';
