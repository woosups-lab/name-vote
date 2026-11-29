-- 최종 법인명 선정(스티커 50장)과 투표 종료 기능 추가분. 이미 schema.sql을 실행한 서버에서 이 파일만 실행한다. 여러 번 실행해도 안전하다.
-- 예전에 만들었던 '관리자 선정 +50표 표시' 방식이 설치되어 있으면 지운다.
drop function if exists public.vote_decide(text, text);
alter table public.vote_polls drop column if exists decided_option, drop column if exists decided_weight, drop column if exists decided_at;

-- 최종 법인명 선정: 관리자가 고른 후보에 일반 스티커 50장을 무작위 위치로 붙인다.
-- 어느 스티커가 선정분인지는 비공개 표(vote_decisions)에만 남아, 보드에서는 일반 스티커와 똑같이 보인다.
-- 50장은 한 번에 한 이름에만 붙일 수 있다. 선택 해지를 하면 그 50장을 모두 회수하고, 그 뒤 다시 선정할 수 있다.
create table if not exists public.vote_decisions (
  poll_id text primary key references public.vote_polls on delete cascade,
  option_id text not null,
  sticker_ids uuid[] not null default '{}',
  active boolean not null default true,
  decided_at timestamptz not null default now(),
  revoked_at timestamptz
);
alter table public.vote_decisions enable row level security;
revoke all on public.vote_decisions from anon, authenticated;

-- 관리자 창에 보여줄 선정 상태
create or replace function public.vote_admin_decision(p_poll text)
returns json
language plpgsql stable security definer set search_path = ''
as $$
declare d public.vote_decisions;
begin
  if not public.vote_is_admin() then raise exception '관리자만 볼 수 있습니다'; end if;
  select * into d from public.vote_decisions where poll_id = p_poll;
  if not found then return json_build_object('used', false, 'active', false); end if;
  return json_build_object('used', true, 'active', d.active, 'option_id', d.option_id, 'decided_at', d.decided_at, 'revoked_at', d.revoked_at,
    'stickers', (select count(*) from public.vote_stickers where id = any(d.sticker_ids)));
end $$;

-- 선정: 고른 후보에 스티커 50장을 붙인다 (반영 중인 선정이 있으면 먼저 해지해야 함)
create or replace function public.vote_admin_decide(p_poll text, p_option text)
returns json
language plpgsql security definer set search_path = ''
as $$
begin
  if not public.vote_is_admin() then raise exception '관리자만 선정할 수 있습니다'; end if;
  perform 1 from public.vote_polls where id = p_poll for update;   -- 동시에 두 번 눌러도 한 번만
  if not found then raise exception '투표를 찾을 수 없습니다'; end if;
  if not exists (select 1 from public.vote_polls, jsonb_array_elements(options) o where id = p_poll and o ->> 'id' = p_option) then
    raise exception '후보를 찾을 수 없습니다';
  end if;
  if exists (select 1 from public.vote_decisions where poll_id = p_poll and active) then
    raise exception '이미 선정한 이름이 있습니다. 선택 해지 후 다시 선정해 주세요';
  end if;
  with ins as (
    insert into public.vote_stickers (poll_id, option_id, x, y, color)
    select p_poll, p_option, 0.05 + random() * 0.9, 0.1 + random() * 0.8, floor(random() * 8)::int
      from generate_series(1, 50)
    returning id
  )
  insert into public.vote_decisions (poll_id, option_id, sticker_ids)
  select p_poll, p_option, array_agg(id) from ins
  on conflict (poll_id) do update set option_id = excluded.option_id, sticker_ids = excluded.sticker_ids,
    active = true, decided_at = now(), revoked_at = null;
  return public.vote_admin_decision(p_poll);
end $$;

-- 선택 해지: 선정으로 붙인 50장을 모두 회수한다 (그 뒤 다시 선정할 수 있음)
create or replace function public.vote_admin_revoke(p_poll text)
returns json
language plpgsql security definer set search_path = ''
as $$
declare d public.vote_decisions;
begin
  if not public.vote_is_admin() then raise exception '관리자만 해지할 수 있습니다'; end if;
  select * into d from public.vote_decisions where poll_id = p_poll for update;
  if not found or not d.active then raise exception '반영 중인 선정이 없습니다'; end if;
  delete from public.vote_stickers where id = any(d.sticker_ids);
  update public.vote_decisions set active = false, revoked_at = now() where poll_id = p_poll;
  return public.vote_admin_decision(p_poll);
end $$;

-- 투표 종료: 관리자가 누르는 순간(서버 시각) 마감한다. 다시 열려면 관리자 창에서 마감 시각을 뒤로 바꾸면 된다.
create or replace function public.vote_admin_close(p_poll text)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
declare t timestamptz;
begin
  if not public.vote_is_admin() then raise exception '관리자만 투표를 종료할 수 있습니다'; end if;
  update public.vote_polls set closes_at = now() where id = p_poll and (closes_at is null or closes_at > now()) returning closes_at into t;
  if t is null then raise exception '이미 마감된 투표입니다'; end if;
  return t;
end $$;

revoke all on function public.vote_admin_decision(text), public.vote_admin_decide(text, text), public.vote_admin_revoke(text), public.vote_admin_close(text) from public, anon;
grant execute on function public.vote_admin_decision(text), public.vote_admin_decide(text, text), public.vote_admin_revoke(text), public.vote_admin_close(text) to authenticated;
