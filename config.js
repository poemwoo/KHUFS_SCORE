/* =====================================================================
   팀 득점 기록 설정 파일
   SUPABASE_URL : Supabase 의 Project URL
   SUPABASE_KEY : Supabase 의 Publishable key (sb_publishable_ 로 시작)
                  ※ sb_secret_ / service_role 키는 절대 넣지 마세요
   TEAM_NAME    : 팀 이름 (로고를 못 불러올 때 대신 표시)
   LOGO         : 로고 파일 이름 (이 파일과 같은 docs 폴더에 올려 두세요)
   SEASON_YEAR  : 2027 처럼 숫자를 넣으면 그 해 경기만 집계, null 이면 전체 누적
   ===================================================================== */
window.FC_CONFIG = {
  SUPABASE_URL: 'https://tjpbhofnlacvszsbrwtv.supabase.co',
  SUPABASE_KEY: 'sb_publishable_dMTZJpqF0EiQNxwAnGFInA_e2s8ASyA',
  TEAM_NAME: 'KHUFS',
  LOGO: 'logo.png',
  SEASON_YEAR: null
};
