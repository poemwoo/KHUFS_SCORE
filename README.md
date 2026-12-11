# 팀 득점 기록

선수들이 경기 후 자기 골 수를 기록하면 시즌 득점 순위가 자동으로 합산되는 웹앱입니다.
화면은 Cloudflare Pages, 데이터는 Supabase, 보관과 자동화는 GitHub에서 돌아가고 모두 무료입니다.

## 폴더 구성

```
public/index.html            앱 (위쪽 CONFIG 4줄만 수정)
public/_headers              보안 헤더 (수정 불필요)
supabase_schema.sql          DB·권한·보안 함수 (Supabase SQL Editor에서 1회 실행)
.github/workflows/keepalive.yml   3일마다 Supabase 깨우기
```

## 세팅 순서 요약 (약 40분)

1. **Supabase**: 프로젝트 생성(Seoul) → SQL Editor에서 `supabase_schema.sql` 실행
   → 설정에서 "Allow new users to sign up" 끄기 → Users에서 관리자 계정 생성(Auto Confirm)
   → 파일 맨 아래 `insert into public.admins ...` 줄을 내 이메일로 실행
2. **CONFIG**: `public/index.html` 위쪽에 Project URL과 Publishable key(`sb_publishable_...`) 입력
3. **GitHub**: Private 저장소에 전체 업로드 → Actions secrets에 `SUPABASE_URL`, `SUPABASE_KEY` 등록
   → Actions 탭에서 keepalive 수동 실행해 초록 체크 확인
4. **Cloudflare Pages**: Git 저장소 연결 → Framework None, Build command 비움, Output `public`
5. **오픈**: 관리 탭 로그인 → 선수 등록 → 경기 만들기 → 단톡에 주소·번호·초기 PIN 공지

절대 넣으면 안 되는 키: `sb_secret_...`, `service_role`.

자세한 설명은 "팀 득점 기록 배포 가이드" 문서를 보세요.
