-- =====================================================================
--  팀 득점 기록 · Supabase 스키마
--  사용법: Supabase 대시보드 > SQL Editor > New query 에 이 파일 전체를
--          붙여넣고 [Run]. 맨 아래 "최초 설정" 두 줄만 내 정보로 바꿔 실행.
--
--  보안 원칙
--   1) 브라우저(공개 키)는 선수 테이블을 아예 못 읽고, 득점은 직접 못 씀
--   2) 선수 득점 기록 = submit_goals() 함수 하나뿐. 서버가 등번호+PIN 확인
--   3) PIN은 bcrypt 해시로만 저장 (관리자도 원래 번호를 볼 수 없음)
--   4) 같은 등번호로 5번 틀리면 10분 잠금
--   5) 관리자 = Supabase 로그인 계정 중 admins 테이블에 등록된 사람만
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------
-- 1. 테이블
-- ---------------------------------------------------------------------
create table if not exists public.players (
  number     int primary key check (number between 0 and 99),
  name       text not null check (length(name) between 1 and 20),
  pin_hash   text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.matches (
  id         bigint generated always as identity primary key,
  match_date date not null,
  opponent   text not null check (length(opponent) between 1 and 40),
  place      text not null default '장소 미정' check (length(place) <= 60),
  locked     boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.goals (
  match_id   bigint not null references public.matches(id) on delete cascade,
  player_no  int    not null references public.players(number) on delete cascade,
  goals      int    not null check (goals between 1 and 20),
  updated_at timestamptz not null default now(),
  primary key (match_id, player_no)
);

create table if not exists public.login_attempts (
  player_no int,
  ok        boolean not null,
  at        timestamptz not null default now()
);

create table if not exists public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);

-- ---------------------------------------------------------------------
-- 2. 공개용 뷰 (이름·번호만, PIN 해시는 절대 안 나감)
-- ---------------------------------------------------------------------
create or replace view public.players_public as
  select number, name from public.players;

-- ---------------------------------------------------------------------
-- 3. 권한: 일단 전부 회수한 뒤 필요한 것만 다시 허용
-- ---------------------------------------------------------------------
alter table public.players        enable row level security;
alter table public.matches        enable row level security;
alter table public.goals          enable row level security;
alter table public.login_attempts enable row level security;
alter table public.admins         enable row level security;

revoke all on public.players, public.matches, public.goals,
              public.login_attempts, public.admins, public.players_public
  from anon, authenticated;

grant select on public.players_public to anon, authenticated;
grant select on public.matches, public.goals to anon, authenticated;
grant insert, update, delete on public.matches to authenticated;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from admins where user_id = auth.uid());
$$;

drop policy if exists "read matches"   on public.matches;
drop policy if exists "admin insert"   on public.matches;
drop policy if exists "admin update"   on public.matches;
drop policy if exists "admin delete"   on public.matches;
drop policy if exists "read goals"     on public.goals;

create policy "read matches" on public.matches for select using (true);
create policy "admin insert" on public.matches for insert to authenticated with check (public.is_admin());
create policy "admin update" on public.matches for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin delete" on public.matches for delete to authenticated using (public.is_admin());
create policy "read goals"   on public.goals   for select using (true);
-- goals 쓰기, players 전부, login_attempts, admins 는 정책 없음 = 직접 접근 불가

-- ---------------------------------------------------------------------
-- 4. 선수용 함수 (공개 키로 호출 가능, 모두 PIN 확인)
--    결과는 {"ok": true/false, "msg": "..."} 형태
-- ---------------------------------------------------------------------
create or replace function public._check_pin(p_no int, p_pin text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare h text; last_ok timestamptz; fails int;
begin
  delete from login_attempts where at < now() - interval '1 day';
  select max(at) into last_ok from login_attempts where player_no = p_no and ok;
  select count(*) into fails from login_attempts
   where player_no = p_no and not ok
     and at > greatest(now() - interval '10 minutes', coalesce(last_ok, '-infinity'::timestamptz));
  if fails >= 5 then
    return '5번 틀려서 잠겼어요. 10분 뒤에 다시 시도해 주세요';
  end if;
  select pin_hash into h from players where number = p_no;
  if h is null or p_pin is null or crypt(p_pin, h) <> h then
    insert into login_attempts(player_no, ok) values (p_no, false);
    return format('등번호 또는 비밀번호가 맞지 않아요 (%s/5)', fails + 1);
  end if;
  insert into login_attempts(player_no, ok) values (p_no, true);
  return null;
end $$;

create or replace function public.player_login(p_no int, p_pin text) returns json
language plpgsql security definer set search_path = public as $$
declare e text;
begin
  e := _check_pin(p_no, p_pin);
  if e is not null then return json_build_object('ok', false, 'msg', e); end if;
  return json_build_object('ok', true, 'name', (select name from players where number = p_no));
end $$;

create or replace function public.submit_goals(p_no int, p_pin text, p_match bigint, p_goals int) returns json
language plpgsql security definer set search_path = public as $$
declare e text; m matches%rowtype;
begin
  e := _check_pin(p_no, p_pin);
  if e is not null then return json_build_object('ok', false, 'msg', e); end if;
  select * into m from matches where id = p_match;
  if not found then return json_build_object('ok', false, 'msg', '없는 경기예요'); end if;
  if m.locked then return json_build_object('ok', false, 'msg', '마감된 경기예요. 관리자에게 말해 주세요'); end if;
  if m.match_date > (now() at time zone 'Asia/Seoul')::date then
    return json_build_object('ok', false, 'msg', '경기가 끝난 뒤에 기록할 수 있어요');
  end if;
  if p_goals is null or p_goals < 0 or p_goals > 20 then
    return json_build_object('ok', false, 'msg', '득점은 0~20 사이로 입력해 주세요');
  end if;
  if p_goals = 0 then
    delete from goals where match_id = p_match and player_no = p_no;
  else
    insert into goals(match_id, player_no, goals) values (p_match, p_no, p_goals)
    on conflict (match_id, player_no) do update set goals = excluded.goals, updated_at = now();
  end if;
  return json_build_object('ok', true);
end $$;

create or replace function public.change_pin(p_no int, p_old text, p_new text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare e text;
begin
  e := _check_pin(p_no, p_old);
  if e is not null then return json_build_object('ok', false, 'msg', e); end if;
  if p_new is null or p_new !~ '^\d{4}$' then
    return json_build_object('ok', false, 'msg', '새 비밀번호는 숫자 4자리예요');
  end if;
  update players set pin_hash = crypt(p_new, gen_salt('bf')) where number = p_no;
  return json_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- 5. 관리자용 함수 (관리자 로그인 상태에서만 동작)
-- ---------------------------------------------------------------------
create or replace function public.admin_add_player(p_no int, p_name text, p_pin text) returns json
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not is_admin() then return json_build_object('ok', false, 'msg', '관리자만 할 수 있어요'); end if;
  if p_no is null or p_no not between 0 and 99 then return json_build_object('ok', false, 'msg', '등번호는 0~99 사이 숫자예요'); end if;
  if coalesce(length(trim(p_name)), 0) not between 1 and 20 then return json_build_object('ok', false, 'msg', '이름은 1~20자로 입력해 주세요'); end if;
  if p_pin is null or p_pin !~ '^\d{4}$' then return json_build_object('ok', false, 'msg', '비밀번호는 숫자 4자리예요'); end if;
  if exists (select 1 from players where number = p_no) then
    return json_build_object('ok', false, 'msg', format('%s번은 이미 등록돼 있어요', p_no));
  end if;
  insert into players(number, name, pin_hash) values (p_no, trim(p_name), crypt(p_pin, gen_salt('bf')));
  return json_build_object('ok', true);
end $$;

create or replace function public.admin_reset_pin(p_no int, p_pin text default '0000') returns json
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not is_admin() then return json_build_object('ok', false, 'msg', '관리자만 할 수 있어요'); end if;
  if p_pin !~ '^\d{4}$' then return json_build_object('ok', false, 'msg', '비밀번호는 숫자 4자리예요'); end if;
  update players set pin_hash = crypt(p_pin, gen_salt('bf')) where number = p_no;
  if not found then return json_build_object('ok', false, 'msg', '없는 선수예요'); end if;
  delete from login_attempts where player_no = p_no;   -- 잠금도 같이 풀어 줌
  return json_build_object('ok', true);
end $$;

create or replace function public.admin_delete_player(p_no int) returns json
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then return json_build_object('ok', false, 'msg', '관리자만 할 수 있어요'); end if;
  delete from players where number = p_no;   -- 득점 기록도 함께 삭제됨
  return json_build_object('ok', true);
end $$;

create or replace function public.admin_set_goals(p_match bigint, p_no int, p_goals int) returns json
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then return json_build_object('ok', false, 'msg', '관리자만 할 수 있어요'); end if;
  if p_goals is null or p_goals < 0 or p_goals > 20 then return json_build_object('ok', false, 'msg', '득점은 0~20 사이예요'); end if;
  if p_goals = 0 then
    delete from goals where match_id = p_match and player_no = p_no;
  else
    insert into goals(match_id, player_no, goals) values (p_match, p_no, p_goals)
    on conflict (match_id, player_no) do update set goals = excluded.goals, updated_at = now();
  end if;
  return json_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- 6. 함수 실행 권한: 기본 허용을 걷어내고 필요한 것만
-- ---------------------------------------------------------------------
revoke all on function public._check_pin(int, text)                      from public, anon, authenticated;
revoke all on function public.player_login(int, text)                    from public, anon, authenticated;
revoke all on function public.submit_goals(int, text, bigint, int)       from public, anon, authenticated;
revoke all on function public.change_pin(int, text, text)                from public, anon, authenticated;
revoke all on function public.admin_add_player(int, text, text)          from public, anon, authenticated;
revoke all on function public.admin_reset_pin(int, text)                 from public, anon, authenticated;
revoke all on function public.admin_delete_player(int)                   from public, anon, authenticated;
revoke all on function public.admin_set_goals(bigint, int, int)          from public, anon, authenticated;

grant execute on function public.is_admin()                              to anon, authenticated;
grant execute on function public.player_login(int, text)                 to anon, authenticated;
grant execute on function public.submit_goals(int, text, bigint, int)    to anon, authenticated;
grant execute on function public.change_pin(int, text, text)             to anon, authenticated;
grant execute on function public.admin_add_player(int, text, text)       to authenticated;
grant execute on function public.admin_reset_pin(int, text)              to authenticated;
grant execute on function public.admin_delete_player(int)                to authenticated;
grant execute on function public.admin_set_goals(bigint, int, int)       to authenticated;

-- =====================================================================
--  최초 설정 (한 번만)
--  ① Authentication > Users > Add user 로 내 이메일·비밀번호 계정 생성
--     (Auto Confirm User 체크)
--  ② 아래 줄의 이메일을 내 것으로 바꾸고, 앞의 -- 를 지운 뒤 그 줄만 실행
-- =====================================================================
-- insert into public.admins(user_id) select id from auth.users where email = 'me@example.com';
