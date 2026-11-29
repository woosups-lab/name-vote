-- 관리자 법인명 선정 (+50표). 이미 schema.sql을 실행한 프로젝트에서 이 파일만 실행하면 된다. 여러 번 실행해도 안전하다.
-- 관리자가 고른 후보에 decided_weight(기본 50)표를 더해 보드에 '관리자 선정'으로 따로 표시한다.
-- 직원 스티커와 섞지 않고 별도 칸에 두므로, 선정을 취소하면 스티커 현황이 그대로 돌아온다.
alter table public.vote_polls add column if not exists decided_option text;
alter table public.vote_polls add column if not exists decided_weight int not null default 50;
alter table public.vote_polls add column if not exists decided_at timestamptz;

-- p_option에 후보 id를 주면 선정, null이면 선정 취소
create or replace function public.vote_decide(p_poll text, p_option text)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not public.vote_is_admin() then raise exception '관리자만 선정할 수 있습니다'; end if;
  if p_option is not null and not exists (
    select 1 from public.vote_polls, jsonb_array_elements(options) o where id = p_poll and o ->> 'id' = p_option) then
    raise exception '후보를 찾을 수 없습니다';
  end if;
  update public.vote_polls set decided_option = p_option, decided_at = case when p_option is null then null else now() end
   where id = p_poll;
  if not found then raise exception '투표를 찾을 수 없습니다'; end if;
end $$;
revoke all on function public.vote_decide(text, text) from public, anon;
grant execute on function public.vote_decide(text, text) to authenticated;
