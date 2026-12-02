# Changelog

auto-complete-loop의 릴리스 기록이다. 최신 버전이 위에 온다.
새 릴리스는 이 파일 맨 위에 절을 하나 추가한다.

2026-11-29까지의 기록은 devncat 루트 CLAUDE.md의 플러그인 설명에서 문장 그대로 옮겼다.
날짜는 plugin.json에 그 버전이 처음 적힌 커밋의 날짜다.
날짜가 없는 버전은 다음 버전과 한 커밋에 묶여 plugin.json에 따로 적힌 적이 없다.

## 4.35.0 — 2026-12-02

macOS 기본 환경에서 깨지던 곳을 고쳤다.
macOS 기본 bash는 3.2이고 기본 명령에 `timeout`이 없다.
실제 Mac에서는 돌려 보지 않았다. Windows의 bash 5에서 그 환경을 흉내 내 테스트했다.

| 대상 | 변경 |
|---|---|
| `utils.sh` | `run_with_timeout`을 더했다. `timeout`, `gtimeout` 순으로 찾고 둘 다 없으면 bash로 시간을 잰다 |
| `utils.sh` | `str_upper`를 더했다. bash 3.2에 없는 `${x^^}` 대신 쓴다 |
| `build.sh` | Docker 빌드 검사가 `timeout` 대신 `run_with_timeout`을 쓴다 |
| 게이트 다섯 개 | 결과를 대문자로 찍는 줄이 `str_upper`를 쓴다 |
| `errors.sh` | 단계별 재시도 횟수를 연관 배열 대신 `case`로 고른다 |
| `security.sh` | 외부 서비스 검사가 연관 배열 대신 `case`로 패턴을 고른다 |
| `stop-hook.sh` | 빈 배열을 펼치는 다섯 곳을 bash 3.2에서도 오류가 나지 않는 꼴로 바꿨다 |
| `bash-guards.sh` | 빈 배열을 펼치는 한 곳을 같은 꼴로 바꿨다 |
| `shared-gate.sh` | bash 4 미만이면 Homebrew의 bash를 찾아 다시 실행한다. 없으면 전처럼 멈춘다 |
| 기존 테스트 | `sed -i`를 macOS에서도 도는 꼴로 바꿨다. `timeout` 대신 `run_with_timeout`을 쓴다 |
| `portability.bats` | 새 테스트. `timeout` 없는 PATH, bash 4 전용 문법, 빈 배열 펼침을 검사한다 |

stop-hook은 `set -u` 아래에서 돈다. bash 3.2는 빈 배열을 펼치면 unbound variable 오류를 낸다.
그러면 EXIT 트랩이 종료 코드 0을 1로 바꿀 수 있다. Claude Code는 종료 코드가 0이 아니면 훅의 JSON 출력을 읽지 않는다.
그래서 훅이 막아야 할 종료를 막지 못할 수 있었다. 정적 검사로 찾았고 bash 3.2에서 재현하지는 않았다.

`shared-gate.sh`는 bash 4 미만 검사를 그대로 둔다. bash 3.2로 끝까지 돌려 본 적이 없어서다.
Finder에서 띄운 앱은 PATH에 Homebrew가 없다. 그래서 Homebrew의 두 설치 경로를 직접 본다.

`timeout`이 있으면 전처럼 그것을 쓴다. GNU coreutils를 깐 Mac도 같다.
bash로 잴 때는 감시 프로세스와 `sleep`을 하나씩 더 띄운다. 명령이 먼저 끝나면 둘 다 죽인다.
Windows에서는 `sleep`이 KILL을 피해 제 시간까지 남는 경우를 보았다.
그래서 `sleep`은 디스크립터를 닫아 띄운다. 남아도 호출한 쪽의 파이프를 쥐지 않는다.
Mac에서 KILL이 `sleep`에 닿는지는 확인하지 못했다.
시간을 넘기면 명령 프로세스에만 TERM을 보낸다. GNU `timeout`은 프로세스 그룹 전체에 보낸다.
MINOR로 올린 이유는 macOS에서 게이트와 훅이 도는 방식이 바뀌어서다.

## 4.34.0 — 2026-12-02

원인이 SQL이나 엔진 동작에 있는 버그는 Red부터 원격 테스트 DB에서 재현한다.
4.32.0은 Red와 Green을 DB 없이 돌리게 했다. 그러면 이런 버그는 실패하는 재현 테스트를 쓸 수 없었다.
mock으로 재현한 것처럼 보이면 mock이 버그를 흉내 낸 것이다.

| 대상 | 변경 |
|---|---|
| `shared-rules.md` | 엔진 동작 버그의 재현 테스트 하나는 Red부터 원격 DB에서 돌린다 |
| `shared-rules.md` | 원격에서는 그 테스트 하나만 돌린다. DB 테스트 전체는 돌리지 않는다 |
| `shared-rules.md` | Green 뒤에 코드를 더 바꾸지 않았으면 기능을 닫을 때 다시 돌리지 않는다 |
| `shared-rules.md` | 원인을 모르면 DB 없는 테스트로 먼저 재현해 본다 |
| `shared-rules.md` | mock이 버그를 흉내 내서 난 실패는 Red로 치지 않는다 |

평소보다 늘어나는 원격 실행은 Red 한 번이다. 고치는 시도가 여러 번이면 시도마다 한 번씩 늘어난다.
규칙 문서만 바꿨다. 스크립트와 게이트는 그대로다.
MINOR로 올린 이유는 모델이 원격 DB를 쓰는 시점이 바뀌어서다.
이 규칙으로 실제 프로젝트를 돌려 보지 않았다. 실행마다 DB를 만들고 마이그레이션하는 시간도 재지 않았다.

## 4.33.0 — 2026-12-02

인수 테스트 가이드에서 `docker compose up` 진입점을 뺐다.
앱도 DB도 로컬 Docker로 띄우지 않는다. 개발 PC 메모리를 많이 먹어서다.

| 대상 | 변경 |
|---|---|
| 인수 테스트 가이드 | 진입점 표에서 컨테이너 줄을 지웠다 |
| 인수 테스트 가이드 | `docker-compose.yml`이 있어도 npm, make, python 진입점 중 하나를 쓴다고 적었다 |
| 인수 테스트 가이드 | DB가 필요하면 `shared-rules.md`의 "DB 통합 테스트" 절을 따른다고 적었다 |
| 인수 테스트 가이드 | 구현 Phase가 만들어야 하는 진입점 목록에서 `docker compose up`을 뺐다 |

규칙 문서만 바꿨다. 스크립트와 게이트는 그대로다.
MINOR로 올린 이유는 컨테이너로만 뜨던 프로젝트도 구현 Phase가 다른 진입점을 만들어야 해서다.
이 규칙으로 실제 프로젝트를 돌려 보지 않았다.

## 4.32.0 — 2026-12-02

DB 통합 테스트는 원격 테스트 DB에서만 돌린다.
로컬 Docker나 testcontainers로 DB를 띄우지 않는다. 개발 PC 메모리를 많이 먹어서다.

4.31.0은 Red와 Green에서 프로젝트에 있는 로컬 실엔진 컨테이너 하네스를 쓰게 했다. 이 지시를 뺐다.
이제 Red와 Green은 DB 없이 도는 테스트로 한다.
DB를 거쳐야 보이는 동작은 기능을 닫을 때의 원격 DB 통합 테스트가 처음 확인한다.

| 대상 | 변경 |
|---|---|
| `shared-rules.md` | "DB 통합 테스트" 절을 더했다. 원격 테스트 DB의 실제 엔진에서 돌린다 |
| `shared-rules.md` | 실행마다 접두사와 난수로 이름 지은 새 데이터베이스를 만들고 그것만 지운다 |
| `shared-rules.md` | 접속 정보가 없으면 막힘으로 기록하고 묻는다. 로컬 컨테이너나 mock으로 대신하지 않는다 |
| `shared-rules.md` | 접속 URL과 비밀번호를 로그, 단언, 보고, 커밋에 넣지 않는다 |
| `/add-e2e` | `docker compose up`으로 테스트 DB를 띄우던 단계를 뺐다 |

규칙 문서만 바꿨다. 스크립트와 게이트는 그대로다.
MINOR로 올린 이유는 모델이 DB 테스트를 돌리는 곳이 바뀌어서다.
이 규칙으로 실제 프로젝트를 돌려 보지 않았다.

## 4.31.0 — 2026-12-02

full-auto 새 실행은 기획을 기능 단위로 나눈다.
Phase 1은 PRD, 기능별 인수 테스트, 짧은 SPEC, 공통 문서까지만 쓴다.
기능 문서는 Phase 2에서 그 기능을 구현하기 직전에 쓰고 동결한다.
기능 하나의 문서, 구현, 검증을 끝낸 뒤 다음 기능으로 간다.

**이 흐름은 아직 실제 프로젝트에서 돌려 보지 않았다.** 시간이 얼마나 줄어드는지도 재지 않았다.
스크립트 동작은 새 테스트 파일이 확인한다.

### 기능 단위 기획

`init`이 full-auto 템플릿의 진행 파일에 `planningMode: "feature"`를 쓴다.
아래 실행은 예전 흐름인 `docs` 모드로 돈다.

- 진행 파일에 `planningMode`가 없는 기존 실행
- `--start-phase 2` 이상으로 시작한 실행
- `/plan-docs-full`, `/plan-docs-auto` 같은 단독 명령

아래 "결정 기록과 handoff" 절과 원격 DB 시험 규칙은 모드와 상관없이 모든 실행에 적용된다.

| 대상 | 변경 |
|---|---|
| `feature-spec-freeze` | 새 하위 명령. 기능 문서 해시를 인수 테스트 manifest의 `featureSpecs`에 기록한다 |
| `acceptance-gate` | 동결 뒤 바뀌거나 사라진 기능 문서를 막는다. 동결 없이 완료로 표시한 기능 문서도 막는다 |
| `acceptance-gate` | manifest와 진행 파일 중 하나라도 `feature`면 검사한다. 한쪽 값만 바꿔서는 검사가 꺼지지 않는다 |
| `acceptance-freeze` | 동결 때의 `planningMode`를 manifest에 남긴다. 한 번 남긴 값은 재동결해도 그대로다 |
| `acceptance-freeze` | 재동결할 때 `featureSpecs`를 지우지 않는다 |
| `acceptance-freeze` | 바뀐 기능 문서의 해시는 승인 재동결에서만 다시 잰다. 무승인이면 예전 해시를 두어 gate가 막는다 |
| `acceptance-freeze` | 사라진 기능 문서의 항목은 승인 재동결에서만 뺀다. 무승인이면 남겨서 gate가 막는다 |
| 파일 보호 가드 | 동결한 기능 문서를 고치려 하면 막는다. unlock 중이면 경고만 한다 |
| 파일 보호 가드 | 경로의 `.`, `..`, 겹친 `/`를 정리한 뒤 비교한다 |
| `skip-phases` | Phase 2 이상에서 시작하면 `planningMode`를 `docs`로 바꾼다 |
| `skip-phases` | Phase 2 목록에 기능 문서가 있는 진행 중 실행은 `feature`를 유지한다 |
| `recover` | feature 모드의 Phase 2에서 다음 기능 문서와 동결 명령을 알려 준다 |
| pm-planning 스킬 | Phase 1은 기능 목록과 구현 순서만 정한다 |
| doc-planning 스킬 | 기능 문서를 Phase 2 문서 목록에 구현 순서대로 넣는다 |
| implementation 스킬 | Step 2-2.4를 더했다. 기능 문서를 250줄 안으로 쓰고 커밋한 뒤 동결한다 |
| `shared-rules.md` | 원격 DB 통합 시험은 기능이나 문서를 마칠 때 한 번만 돌린다 |

`feature-spec-freeze`는 아래 경우에 거부한다.

- 인수 테스트가 아직 동결되지 않았다.
- 문서가 250줄을 넘는다.
- 그 문서 말고 커밋하지 않은 변경이 있다.
- 동결한 뒤 내용이 바뀌었다. 고치려면 unlock 절차를 밟는다.

feature 모드의 문서 리뷰는 Critical과 High만 보고한다. 리뷰는 2라운드까지다.
두 번째 라운드는 Critical이나 High가 남았을 때만 돈다. Medium과 Low는 코드 리뷰가 잡는다.

Red와 Green에서는 프로젝트에 이미 있는 로컬 실엔진 컨테이너 하네스를 쓴다.
하네스가 없으면 새로 들이지 않는다.

아래 한계는 이번에 막지 않았다. 가드는 깜빡 건너뛰는 것을 막는 장치이고 일부러 피하는 것까지 막지는 않는다.

- 구현을 마친 뒤에 쓴 기능 문서를 동결해도 막지 않는다. 동결 순서는 스킬 안내와 recover 안내에만 있다.
- 가드는 끝의 점, 스트림 접미사, 링크로 바꾼 경로를 같은 파일로 보지 않는다. 내용이 바뀌면 gate의 해시 대조가 막는다.
- 첫 동결 전에 진행 파일의 모드를 `docs`로 바꾸면 기존 방식 검사로 돈다.
- 기능 문서를 나눠 만든 하위 문서는 각각 따로 동결해야 한다. 스킬 안내에는 아직 이 내용이 없다.

### 결정 기록과 handoff

| 대상 | 변경 |
|---|---|
| stop-hook | 반복마다 결정 기록을 독촉하던 안내를 뺐다. stop마다 결정 로그 전체를 읽던 jq도 뺐다 |
| stop-hook | handoff가 갱신되지 않았을 때의 안내는 남겼다. `--next-steps` 한 줄만 쓰라고 알린다 |
| `handoff-update` | `--completed`를 생략하면 직전 handoff 이후 커밋 제목으로 채운다. 제목은 5개, 300자까지다 |
| 규칙 문서 | 결정은 실제로 내렸을 때만 기록한다. 완주 iteration에는 1건이나 `--none`이 있어야 한다 |

완주 때 stop-hook이 결정 기록을 확인하는 검사는 그대로다.

### 컨텍스트 주입 상한

진행 파일과 결정 로그가 100KB를 넘는 실행이 있었다. 이때 훅 두 곳이 실패했다.
Windows에서 명령줄이 약 32KB를 넘으면 jq가 "Argument list too long"으로 뜨지 못했다.
session-start는 복구 요약과 보고 규칙을 하나도 주입하지 못했다.
stop-hook은 block JSON을 내지 못해 루프가 말없이 끝났다.

| 대상 | 변경 |
|---|---|
| session-start | 큰 본문을 jq 인자 대신 표준 입력으로 넘긴다 |
| session-start | 주입 합계를 9,500자 안으로 자른다. 보고 규칙은 온전히 남기고 교훈부터 자른다 |
| stop-hook | 루프 프롬프트와 nextSteps를 표준 입력으로 넘긴다 |
| session-start, pre-compact, init 루프 파일 | 진행 파일 전체를 Read하라는 지시를 뺐다. jq로 키를 지정해 읽게 한다 |
| stop-hook | 4.31.0 전 루프 파일의 Read 지시는 다시 넣을 때 새 안내로 바꾼다 |
| pre-compact, `recover` | 요약을 jq 한 번으로 만든다. 칸마다 글자 수 상한을 둔다 |
| `recover` | 결정은 최근 5건과 총 건수만 보인다 |
| `handoff-update` | 갱신한 handoff 전체 대신 세 줄만 출력한다 |
| 스키마 이전 | 버전을 한 번만 읽는다. 최신 파일이면 jq를 더 띄우지 않는다 |

`record-error`의 반복 오류 계수도 고쳤다.
예전에는 한글 34자가 넘는 오류가 반복돼도 카운터가 1에 머물렀다.
정규화가 바이트 단위로 잘라 한글 글자를 중간에서 갈랐기 때문이다. 그래서 에스컬레이션이 걸리지 않았다.
이제 글자 단위로 자르고 비교 전에 CR을 지운다.
메시지와 조치는 1,500자까지만 저장하고 `attempts`는 최근 200건만 둔다.

| 테스트 | 내용 |
|---|---|
| `tests/feature-mode.bats` | 새 파일, 30개. 기능 문서 동결, 게이트, 가드, 모드 전환과 그 우회 |
| `tests/context-cap.bats` | 새 파일, 15개. 주입 상한, 표준 입력 전달, 오류 계수 |
| 기존 테스트 파일 5개 | 바뀐 안내 문구와 결정 독촉 제거에 맞췄다 |

## 4.30.0 — 2026-12-01

테스트를 돌리는 범위를 시점별로 정했다. 고치는 동안에는 바꾼 부분의 테스트만 돌린다.
전체 테스트는 커밋 전과 검증 단계에서 돌린다.

| 시점 | 돌리는 것 |
|---|---|
| TDD의 Red, Green | 새로 쓴 테스트 파일 하나 |
| 실패를 고치는 동안 | 실패한 테스트 파일만. 빌드, 타입, 린트 실패면 그 명령 하나만 |
| 커밋 전, 리뷰 라운드 수정 뒤 | `quality-gate` 한 번 |
| Self-check, Phase 4 검증 | 전체 빌드와 테스트 |

| 대상 | 변경 |
|---|---|
| `rules/shared-rules.md` | "테스트 범위" 절 추가 |
| 구현 스킬 | Red, Green과 에스컬레이션 시도마다 실패한 것만 다시 돌린다 |
| `/implement-docs-auto` L0 | 시도마다 돌리던 품질 게이트를 실패한 것만으로 바꿨다 |
| 라이브 테스트 finding 수정 | finding마다 돌리던 품질 게이트를 관련 테스트로 바꿨다. 끝에서 한 번 돈다 |
| `/add-e2e` 수정 루프 | 실패한 파일만 다시 돌리고, 통과하면 `e2e-gate`를 한 번 돌린다 |

전에는 에스컬레이션 시도와 finding 수정마다 전체 품질 게이트를 다시 돌렸다.
게이트 스크립트와 stop-hook 검사는 바꾸지 않았다. 커밋 전 게이트와 Phase 4 전체 검증이 회귀를 잡는다.

### 중괄호 확장 우회는 막지 않는다

중괄호 확장 우회는 `{git,}`처럼 중괄호로 명령 이름을 만들어 가드를 피하는 방식이다.
4.29.3 절에는 다음 버전에서 막는다고 적었다. 검토한 뒤 막지 않기로 했다.
4.29.3 절의 그 줄도 이 결정에 맞게 고쳤다. 이 절의 설명이 맞다.

- 가드는 검사를 무심코 건너뛰는 명령을 막는다. 일부러 피하려는 명령까지 막는 장치가 아니다.
- 중괄호로 git을 만드는 명령은 일부러 피하려 할 때만 나온다.
- 같은 목적이면 더 쉬운 길이 이미 열려 있다. 변수 값, alias, 스크립트 파일 안의 명령은 가드가 보지 않는다.
- 막으려면 중괄호가 있는 명령을 모두 펼쳐 봐야 한다. 평범한 명령의 분석 시간과 오탐 위험이 는다.

| 실제 세션 명령 표본 | 건수 |
|---|---|
| 전체 | 4120 |
| 중괄호 확장 포함 | 84 |
| 그중 commit이나 push 포함 | 10 |

## 4.29.3 — 2026-12-01

Bash 가드가 놓치던 hook 우회를 더 막는다. 줄 잇기로 나눈 heredoc 오탐도 없앴다.

### 새로 막는 형태

| 형태 | 예 |
|---|---|
| `$'…'`, `$"…"`로 쪼갠 이름 | `g$'i't commit -n` |
| `$'…'` 안의 이스케이프 | `g$'\x69't commit -n` |
| 실행 때 정해지는 명령 이름 | `"$GIT" commit -n`, `$(which git) commit -n` |
| 값이 빈 낱말 뒤의 git | `$EMPTY git commit -n` |
| 연산자 글자 사이의 줄 잇기 | `<\` 다음 줄의 `<`로 쓴 heredoc |
| eval로 넘긴 heredoc | 마지막 줄이 끝 구분자인 경우 |
| 끝 구분자가 없는 heredoc | 셸에 넘긴 남은 글 전체 |
| 스크립트로 실행한 git | `bash git commit -n` |

`$'…'`는 bash로 풀어 값을 본다. 닫는 `'`가 있어야 한다. 이스케이프 짝을 지운 뒤 `'`와 `\`가 남지 않아야 한다.
이 조건을 넘지 못하면 값을 모르는 낱말로 본다. 풀 때 안의 글자는 실행되지 않는다.

명령 이름을 실행 때 정하면 git이나 셸로 본다. 그 뒤 인자에 commit과 hook 우회 옵션이 있으면 막는다.

### 없앤 오탐

`<\` 다음 줄의 `<`도 셸은 heredoc으로 읽는다. 예전 분석기는 본문을 명령으로 읽고 막았다.

### 사전 필터

필터 기준을 git 이름에서 commit과 push 글자로 바꿨다.
이름을 실행 때 정하면 원문에 git 글자가 없을 수 있다.
분석기는 낱말을 만들 때 원문에서 따옴표, 백슬래시, `$`, 줄바꿈, 탭만 뺀다.
이 글자를 모두 빼도 commit과 push가 없으면 분석기도 막지 못한다. 그런 명령은 건너뛴다.
예외는 `$'…'`다. 이스케이프로 글자를 만들 수 있어서 분석기로 넘긴다.
필터는 bash 내장 비교만 쓰고 프로세스를 띄우지 않는다.

### 검증

우회 명령을 무작위로 800개 만들었다. 실제 bash로 돌려 git이 hook 우회 인자로 불렸는지를 정답으로 삼았다.

| 항목 | 마지막 세 수정 전 | 4.29.3 |
|---|---|---|
| 정답을 정한 명령 | 796 | 796 |
| 놓친 우회 | 3 | 0 |
| 막을 필요 없는데 막은 명령 | 10 | 10 |

정답을 못 정한 4개는 실제 bash가 시간 상한에 걸린 명령이다.
왼쪽 열은 개발 중인 판이다. eval, 끝 구분자 없는 heredoc, 스크립트 git을 고치기 전이다. 4.29.2로는 돌리지 않았다.

### 성능

실제 명령 기록 4120개로 검사 1과 2의 시간을 쟀다. 다른 작업과 함께 Idle 우선순위로 돌렸다.

| 항목 | 4.29.2 | 4.29.3 |
|---|---|---|
| 합계, 초 | 23.7 | 10.7 |
| 가장 긴 명령, 밀리초 | 641 | 227 |
| 막은 명령 | 4 | 4 |

### 알려진 한계

| 범위 | 막지 못하거나 잘못 막는 것 |
|---|---|
| 검사 1, 2 | 인자 낱말 안의 명령 치환 `com$()mit` |
| 검사 1, 2 | 변수 값, alias, glob |
| 검사 1, 2 | 중괄호 확장 `{git,}`, `g{i..i}t`. 막지 않는다. 처음에 "다음 버전에서 막는다"고 적었다가 4.30.0에서 고쳤다 |
| 오탐 | 따옴표 없는 `<<-` 본문에서 줄 잇기 다음 줄의 탭을 빼고 읽는다. 셸이 실행하지 않는 commit도 막는다 |

위 표에 없는 4.29.2의 한계도 그대로 남아 있다.

긴 명령의 분석 시간은 길이보다 빠르게 는다. 4.29.2도 같다.
새 필터는 git 글자가 없어도 commit이 있으면 분석한다. 4.29.2가 건너뛰던 긴 heredoc을 이제 분석한다.
아래는 검사 1과 2만 잰 시간이다. 단위는 밀리초다.

| 명령, 32KB | 4.29.2 | 4.29.3 |
|---|---|---|
| git 없는 `<<-` heredoc | 1 | 19867 |
| 끝 구분자 없는 heredoc | 1 | 21519 |
| `$'…'`가 촘촘한 명령 | 25초 넘음 | 17491 |
| `$( )`가 촘촘한 큰따옴표 | 25초 넘음 | 40초 넘음 |

8KB에서는 모두 4초 안에 끝났다. 실제 명령 기록에서 가장 긴 것은 위 성능 표의 값이다.
다음 버전에서 긴 명령의 분석 시간을 줄인다.

### 테스트

bash-guards.bats에 17건을 더해 88건이 됐다.
고치기 전에 16건을 돌렸고 11건이 실패했다.
통과한 5건과 나중에 더한 1건은 오탐, 안전, 필터 회귀를 지키는 테스트다.
고친 뒤 88건이 모두 통과했다. Windows Git Bash에서만 돌렸다.

## 4.29.2 — 2026-12-01

Bash 가드가 놓치던 hook 우회를 막는다. heredoc 커밋 본문 오탐도 없앴다.

검사 1과 2를 셸 어휘 분석기 하나로 다시 썼다. 어휘 분석기는 명령을 셸이 실행할 낱말로 나누는 부분이다.
예전 검사는 정규식과 줄 단위 sed로 명령 전체를 훑었다.
그 방식으로는 줄바꿈, 줄 잇기, 따옴표, heredoc을 함께 맞출 수 없었다.
분석기는 따옴표, 이스케이프, heredoc, 명령 치환, 서브셸을 bash 규칙대로 나눈다.

### 새로 막는 형태

| 형태 | 예 |
|---|---|
| 둘째 줄 이후의 커밋 | `cd app` 다음 줄의 `git commit -n` |
| 백슬래시 줄 잇기 | `git commit \` 다음 줄의 `--no-verify` |
| 명령 이름 표기 | `GIT`, `git.exe`, `/usr/bin/git` |
| 줄인 옵션과 따옴표 | `--no-veri`, `"--no-verify"` |
| 설정으로 hook 끄기 | `-c core.hooksPath=/dev/null`, `--config-env` |
| 앞에 붙는 것 | `NAME=val`, `if` 같은 예약어, `env`와 `sudo`와 `time` 같은 감싸는 명령 |
| 중첩 실행 | `( )`, `$( )`, 백틱, `bash -c`, `eval`, 셸에 넘긴 heredoc |
| [auto] 메시지 | 대문자 `[AUTO]`, `-F -`로 읽는 heredoc 메시지 |

줄인 옵션은 git이 받아들이는 가장 짧은 형태까지 막는다.
값을 받는 옵션도 git과 같은 줄임 규칙으로 알아본다. `-m --no-verify`의 `--no-verify`는 메시지라서 막지 않는다.
push의 `-n`은 dry-run이라 막지 않는다.

### 없앤 오탐

heredoc 커밋 본문에 `--no-verify`라는 글자가 있으면 커밋을 막았다.
이제 heredoc 본문은 명령이 아니라 데이터로 본다.

### 보호 파일 검사

- 검사 3~6은 쓰기 명령을 경로, `.exe`, 대문자, 앞 백슬래시로 써도 잡는다. 예는 `/usr/bin/rm`, `RM`, `\rm`이다.
- 검사 3~6과 protect-files-guard는 이름과 경로를 대소문자 구분 없이 비교한다.
- Windows와 macOS 기본 파일 시스템은 `SPEC.md`와 `spec.md`를 같은 파일로 연다. 대소문자만 바꿔 보호를 피할 수 있었다.
- 대소문자를 가리는 Linux에서는 이름만 같은 다른 파일도 막을 수 있다. 막는 쪽으로 틀리게 했다.

### 알려진 한계

가드는 실수와 첫 시도를 막는 장치다. 의도적인 우회를 모두 막지는 못한다. 이번에도 막지 못하는 형태는 아래와 같다.

| 범위 | 막지 못하는 것 |
|---|---|
| 검사 1, 2 | 변수 값으로 만든 명령, alias, 스크립트 파일 안의 명령, glob |
| 검사 1, 2 | `$'…'` 안의 이스케이프, 겹친 이스케이프 백틱, 따옴표 친 `}`가 든 `${…}` |
| 검사 1, 2 | `GIT_CONFIG_*` 환경 변수, `git config core.hooksPath`, hook 파일 편집 |
| 검사 1, 2 | merge, am, rebase의 hook 우회 |
| 검사 1, 2 | `echo … \| bash` 같은 파이프, `pwsh -c`, `cmd /c` |
| 검사 2 | `-F <파일>`로 읽는 메시지 파일의 내용 |
| 검사 3~6 | 따옴표나 이스케이프로 감싼 명령 이름, 따옴표로 쪼갠 파일 이름, `find -delete` |
| 도구 | PowerShell 도구 호출에는 이 가드가 걸리지 않는다 |

남은 오탐은 둘이다.

| 범위 | 막는 것 |
|---|---|
| 검사 1 | 배열 대입 `a=(git commit -n)` |
| 검사 3~6 | heredoc 본문에 보호 파일 이름과 쓰기 명령이 함께 있는 명령 |

### 성능

분석기는 남은 원문을 512바이트 창으로 잘라 본다.
매 단계 남은 원문 전체를 복사하면 긴 명령에서 시간이 제곱으로 늘었다.

훅 전체를 4.29.1과 번갈아 9번씩 돌린 중앙값이다. 단위는 밀리초다.
우선순위 Idle, 코어 1개로 돌렸고 메모리가 부족한 상태였다. 절대값보다 두 버전의 비율을 본다.
행마다 잰 시각이 달라 부하도 다르다. 같은 행 안에서만 비교한다.

| 명령 | 4.29.1 | 4.29.2 |
|---|---|---|
| `ls -la` | 1402 | 1080 |
| `git status` | 1459 | 1071 |
| `git add` 뒤 `git commit -m` | 4872 | 1585 |
| `npm test` | 1012 | 386 |
| 64줄 heredoc 커밋, 5.6KB | 3536 | 937 |
| 64줄 heredoc 커밋, 7.7KB | 3327 | 1227 |

긴 명령은 검사 1과 2만 따로 쟀다. 단위는 밀리초다.

| 명령 | 4.29.1 | 4.29.2 |
|---|---|---|
| heredoc 커밋, 32KB, 따옴표 친 구분자 | 14849 | 416 |
| heredoc 커밋, 32KB, 따옴표 없는 구분자 | 11430 | 344 |
| 특수 문자가 촘촘한 명령, 8KB | 874 | 652 |
| 특수 문자가 촘촘한 명령, 32KB | 9408 | 8298 |

특수 문자가 촘촘한 32KB 명령은 아직 몇 초 걸린다. 4.29.1보다 느리지는 않다.

### 테스트

bash-guards.bats 71건은 창 없는 분석과 3바이트 창에서 모두 통과했다.
3바이트 창은 거의 모든 낱말에서 창 경계를 넘게 만든다.
테스트 명령은 모두 512바이트보다 짧다. 그런 명령에서 512바이트 창은 창 없는 분석과 같은 경로로 돈다.
긴 명령이 섞인 명령 29개에서는 창 3바이트, 창 512바이트, 창 없는 분석을 비교했다. 낱말과 판정이 모두 같았다.

bash-guards.bats에 21건을 더했다. decisions.bats와 acceptance-unlock.bats에는 대소문자 테스트를 1건씩 더했다.
Git Bash는 jq.exe에 넘기는 `/usr/bin/...` 인자를 Windows 경로로 바꾼다. 그 경로를 쓰는 테스트 2건만 변환을 끈다.
훅은 입력을 stdin으로 받으므로 실제 동작은 이 변환과 무관하다.
테스트는 Windows Git Bash에서만 돌렸다. macOS, Linux, bash 3.2에서는 돌리지 않았다.

## 4.29.1 — 2026-12-01

리뷰 기록과 수정 진행 로그의 위치를 `.claude-doc-review/` 폴더로 옮겼다.
리뷰 기록은 `<문서명>.md`, 진행 로그는 `<문서명>.fix.log`다.
폴더를 처음 만들 때 그 안에 `*` 한 줄짜리 `.gitignore`를 둔다.

4.29.0의 루트 파일 이름은 흔한 `.gitignore` 규칙에 걸리지 않는다.
`.claude/`와 `.claude-*.json`만 무시하는 프로젝트가 그 예다.
그러면 구현 단계의 `git add -A`가 리뷰 기록을 사용자 레포에 커밋한다.
폴더 자체의 `.gitignore`는 프로젝트 설정과 상관없이 기록을 커밋에서 뺀다.
이 플러그인의 테스트 로그와 아카이브 폴더도 같은 방식을 쓴다.

## 4.29.0 — 2026-12-01

기획 문서 리뷰 규칙을 고쳤다. 규칙 문서만 바뀌었고 게이트 스크립트는 그대로다.
근거는 Large 백엔드 실행 하나의 세션 기록이다. 다른 실행에서 효과를 다시 재야 한다.

| 바뀐 규칙 | 이유 |
|---|---|
| 등급을 영향 기준으로 매긴다 | 예전 기준은 "누락된 필수 정보"를 모두 High로 쳤다. 실행 리드가 리뷰 프롬프트에 영향 기준을 직접 넣어 썼다. 그 기준을 규칙으로 옮겼다 |
| 명시한 한계는 결함이 아니다 | 처리하지 않는 범위와 그때 동작을 적으면 완성된 기획이다. 동작을 비운 "나중에 추가"는 여전히 Critical이다 |
| 지적된 절만 고친다 | 첫 수정이 문서 전체를 다시 썼다. 다음 라운드 지적 33개 중 23~26개를 두 분류자가 그 수정이 만든 결함으로 봤다 |
| 수정 위임 규칙 | 수정 에이전트 하나가 출력 517k 토큰을 쓰고 압축 8회 뒤 문서를 하나도 고치지 못했다 |
| 재검토 요청 형식 | 직전 지적 점검표, 수정이 만든 결함, 다른 문서와 계약 불일치, 새 Critical/High를 본다. diff만 보게 줄이지 않는다 |
| 데이터 모델 교차 대조 | doc-consistency 게이트는 컬럼과 키를 보지 않는다. 기획을 통과한 결함 2건이 컬럼 수 불일치와 UNIQUE 없는 외래 키 대상이었다 |
| 질의를 동결 전으로 | 질의가 인수 테스트 동결 뒤에 있었다. 답이 SPEC을 바꾸면 테스트를 다시 만들고 재동결해야 했다 |

질의를 Step 1-6.5로 옮겼다. 질의를 열기 전에 아키텍처 리뷰 에이전트를 백그라운드로 띄운다.
리뷰 처리에서 새 결정이 필요해지면 Step 1-7 전에 한 번 더 묻는다.
Step 1-9의 provenance-gate와 clarification-gate는 검증으로 남는다.

처분 목록과 다시 열지 않을 결정은 문서마다 리뷰 기록 파일에 남긴다. 복구할 때 이 파일을 읽는다.
리뷰 기록과 수정 진행 로그는 프로젝트 루트의 `.claude-doc-review-*`, `.claude-doc-fix-*`에 둔다.
`.claude/` 폴더는 Claude Code의 보호 경로라 쓸 때마다 확인을 물을 수 있다.

재검토 라운드 상한과 문서 길이는 그대로 둔다.
늦은 라운드도 수정이 만든 고비용 결함을 잡았다. 구현 단계에서 긴 문서 두 개가 95~100% 읽혔다.

## 4.28.2 — 2026-11-30

훅 명령이 bash로 스크립트를 직접 부른다.
예전에는 run-hook.cmd를 거쳐 스크립트를 불렀다.
훅 스크립트의 내용은 바뀌지 않았다.

Claude Code는 Windows에서 훅 명령을 Git Bash에 넘겨 실행한다.
run-hook.cmd는 그 bash 안에서 cmd.exe를 다시 띄운다.
cmd.exe는 git을 띄워 Git 설치 경로를 찾고, 그다음 bash를 또 띄운다.
이번 형식에서는 이 단계가 모두 빠진다.
공식 플러그인 ralph-loop와 security-guidance도 같은 형식을 쓴다.

걸린 시간은 15번 돌린 중앙값이고 단위는 ms다.
Claude Code처럼 Git Bash에 `bash -c`로 명령을 넘겨 쟀다.
다른 작업이 몰린 PC에서 Idle 우선순위, 코어 1개로 쟀다.
두 형식의 출력은 모든 실행에서 같았다.

| 훅 | 입력 | run-hook.cmd | bash 직접 |
|---|---|---|---|
| Bash 가드 | `git status` | 3497 | 1460 |
| 보호 파일 가드 | `src/app.ts` 쓰기 | 4211 | 1818 |

나머지 두 경우는 PC 메모리가 모자라 측정이 중단됐다.
4.28.1의 시간 표는 bash로 스크립트를 바로 돌려 쟀다.
그래서 그 표에는 run-hook.cmd 비용이 들어 있지 않다.

PowerShell에서는 `bash`가 WSL의 bash.exe로 먼저 잡힌다.
그래서 실제 claude 세션을 PowerShell에서 띄워 확인했다.
설치본은 끄고 개발 사본만 불러 같은 작업을 시켰다.
훅 명령의 bash는 Git Bash로 잡혔다.

| 확인 | run-hook.cmd | bash 직접 |
|---|---|---|
| 세션 시작 규칙 주입 | 1922자 | 1922자 |
| `.claude/acl-decisions.jsonl` 쓰기 | 차단 | 차단 |
| `git commit --no-verify` | 차단, 커밋 없음 | 차단, 커밋 없음 |
| 이 플러그인 훅 8회의 종료 코드 | 모두 0 | 모두 0 |

같은 세션에서 훅마다 한 번씩 잰 시간이다.
한 번씩만 잰 값이라 흔들림이 크다.

| 훅 | run-hook.cmd | bash 직접 |
|---|---|---|
| 세션 시작 | 6351 | 5664 |
| Bash 가드 | 1444 | 908 |
| 보호 파일 가드, 두 번째 쓰기 | 941 | 636 |
| 문서 경고, 두 번째 쓰기 | 882 | 717 |
| 디버그 코드 경고 | 1466 | 2833 |
| 완료 검증 | 4043 | 3774 |

run-hook.cmd와 훅 스크립트는 저장소에 실행 권한 없이 들어 있다.
예외는 stop-hook.sh 하나다.
그래서 macOS와 Linux에서는 예전 형식의 훅이 돌지 않았을 수 있다.
이번 형식은 bash에 파일을 넘기므로 실행 권한이 필요 없다.
그렇다면 이번 버전부터 macOS와 Linux에서 가드가 실제로 돈다.
jq가 없으면 Bash 가드는 모든 명령을 막는다.
macOS와 Linux에서는 확인하지 못했다.

macOS의 기본 bash는 3.2다.
훅과 훅이 읽는 라이브러리에서 bash 4 전용 문법을 찾지 못했다.
문법만 찾아봤고 bash 3.2로 돌려 보지는 않았다.

run-hook.cmd는 지우지 않았다.
상태줄 설치가 이 파일을 계속 쓴다.

hooks-json.bats를 새로 만들었다.
모든 훅 명령이 이 형식인지, 부르는 스크립트가 있는지 검사한다.
subagent-start.bats의 등록 검사도 새 형식으로 바꿨다.

## 4.28.1 — 2026-11-30

훅이 호출마다 띄우는 프로그램 수를 줄였다.
ACL 실행 중 Bash 가드는 호출마다 jq 하나만 띄운다.
차단, 통과, 관측 판정은 실제 훅 입력에서 바뀌지 않는다.

Bash 가드는 검사마다 bash 내장 비교로 먼저 거른다.
git, commit, 보호 파일 이름이 없는 명령은 grep 없이 통과한다.

컨텍스트 관측 검사도 같은 방식으로 먼저 거른다.
따옴표가 없는 명령은 인용부 벗기기를 건너뛴다.
iteration 값은 이벤트를 남길 때만 읽는다.

인용부 벗기기를 건너뛸 때도 줄 끝 CR을 지운다.
Windows의 jq는 줄 끝을 CRLF로 쓴다.
이 처리가 없으면 여러 줄 명령의 큰 파일 읽기 관측이 빠진다.
배포 전 비교에서 찾았고, 재현 테스트를 먼저 더했다.

디버그 코드 경고 훅은 확장자를 case 하나로 판정한다.
대소문자 구분과 경고 문구는 예전과 같다.

훅 다섯 개는 jq가 stdin을 직접 읽는다.
예전에는 cat으로 받은 입력을 jq에 다시 넘겼다.
호출마다 cat 하나와 서브셸 둘이 줄어든다.
대상은 Bash 가드, 보호 파일 가드, 문서 경고, 디버그 코드 경고, Read 관측 훅이다.

CLAUDE_HOOK_INPUT은 stdin에 JSON 값이 없을 때만 읽는다.
jq -e는 읽은 값이 없으면 종료 코드 4를 낸다.
그 밖의 실패는 예전처럼 파싱 실패로 다룬다.

문서 경고 훅과 디버그 코드 경고 훅은 활성 여부를 먼저 본다.
비활성 프로젝트에서는 jq를 띄우지 않는다.

보호 파일 가드와 문서 경고 훅은 파일 이름을 bash 안에서 자른다.
흔한 경로에서는 basename 프로그램을 띄우지 않는다.
드라이브 밖 콜론이 있거나 구분자만 있는 경로는 예전처럼 basename에 맡긴다.
Windows의 basename은 이런 경로를 따로 다루기 때문이다.

예전과 결과가 다른 입력은 네 가지다.
Claude Code는 늘 JSON 객체를 보내므로 앞의 둘은 실제로 생기지 않는다.

| 입력 | 4.28.0 | 4.28.1 |
|---|---|---|
| 공백만 있는 stdin과 CLAUDE_HOOK_INPUT | 그냥 통과 | 환경변수의 입력을 검사 |
| stdin이 정확히 `-n` (보호 파일 가드) | echo가 삼켜 통과 | 파싱 실패로 차단 |
| 파일 경로가 `-n` | basename 오류, 종료 코드 1 | 오류 없이 통과 |
| stdin에 NUL 바이트 | stderr에 bash 경고 | 경고 없음, 판정 같음 |

호출 한 번에 띄우는 수를 bash 추적으로 셌다.
이 수는 CPU 부하와 무관하다.
서브셸은 추적에 찍힌 별도 bash 프로세스 수다.

| 훅 | 경우 | 프로그램 4.28.0 | 프로그램 4.28.1 | 서브셸 4.28.0 | 서브셸 4.28.1 |
|---|---|---|---|---|---|
| Bash 가드 | 일반 프로젝트 | 7 | 1 | 14 | 1 |
| Bash 가드 | ACL 실행 중 | 13 | 1 | 26 | 1 |
| 보호 파일 가드 | 모든 프로젝트 | 3 | 1 | 4 | 1 |
| 문서 경고 | ACL 실행 중 | 3 | 1 | 4 | 1 |
| 디버그 코드 경고 | ACL 실행 중 | 8 | 2 | 14 | 2 |
| Read 관측 | ACL 실행 중, 작은 파일 | 4 | 3 | 5 | 3 |

걸린 시간은 중앙값이고 단위는 ms다.
다른 작업이 도는 PC에서 Idle 우선순위, 코어 1개로 쟀다.
절댓값이 흔들리므로 두 버전을 번갈아 돌렸다.

| 훅 | 경우 | 반복 | 4.28.0 | 4.28.1 |
|---|---|---|---|---|
| Bash 가드 | ACL 실행 중, `ls -la` | 15 | 1741 | 81 |
| Bash 가드 | 일반 프로젝트, `npm run build` | 15 | 966 | 94 |
| 보호 파일 가드 | ACL 실행 중, 200KB 쓰기 | 40 | 848 | 195 |
| 문서 경고 | ACL 실행 중 | 15 | 647 | 100 |
| 디버그 코드 경고 | ACL 실행 중 | 15 | 1444 | 210 |
| Read 관측 | ACL 실행 중, 작은 파일 | 15 | 326 | 213 |

4.28.0 훅과 같은 입력을 넣어 결과를 비교했다.
출력, 종료 코드, stderr, 이벤트를 모두 비교했다.

| 비교 | 사례 | 4.28.0과 다른 결과 |
|---|---|---|
| Bash 가드 명령 말뭉치 | 249 | 0 |
| Bash 가드 철자와 여러 줄 변형 | 213 | 0 |
| 디버그 코드 경고 확장자 | 18 | 0 |
| 훅 다섯 개의 입력 경로 | 408 | 18, 모두 위 네 가지 |
| bash 안 파일 이름 자르기와 basename | 2972 | 0 |

경계 사례 테스트를 bash-guards.bats에 더했다.
console-warn.bats를 새로 만들었다.
입력 읽기와 Windows 경로 테스트를 bash-guards.bats와 decisions.bats에 더했다.

## 4.28.0 — 2026-11-30

글쓰기 규칙이 보고 밖의 글에도 적용된다.
기획 문서, README, CHANGELOG, 커밋 메시지, PR 본문이 여기에 든다.
보고 양식은 보고에만 쓴다.

규칙 파일에 AI 말투 절을 더했다.
이 플러그인이 쓴 커밋과 CHANGELOG에서 실제로 센 버릇만 넣었다.
기호로 절을 잇는 글과 60자를 넘는 문장이 가장 많았다.
연결어미 뒤 쉼표, 굵게 남용, 끝에 붙인 제안도 금지한다.

고쳐 쓸 때 지킬 것도 적었다.
숫자, 이름, 명령, 경로는 그대로 둔다.
"확인 못 함"을 단정으로 바꾸지 않는다.

참고한 레포는 `blader/humanizer`와 `epoko77-ai/im-not-ai`다.
넣은 것과 뺀 것은 `docs/benchmarks/humanizer-im-not-ai.md`에 있다.
커밋을 막는 검사는 넣지 않았다.
규칙 파일 크기 상한과 새 절의 주입은 테스트로 확인한다.

## 4.27.3 — 2026-11-29

릴리스 기록을 이 파일로 옮겼다.
전에는 devncat 루트 CLAUDE.md의 플러그인 설명에 쌓여 있었다.
설치본에도 이 파일이 들어가도록 버전을 올렸다.
동작은 바뀌지 않았다.

## 4.27.2 — 2026-11-27

v4.27.2에서 설계 기록을 `docs/notes/v4.27.0.md`로 옮기고 plugin.json author를 vp-k로 맞췄다. v4.27.0~4.27.2는 커밋 하나로 합쳤다(동작 무변경, subagent-start 9/9·review-rounds 8/8). v4.26.0의 pstack 유래 문구는 아직 원문과 표현을 대조하지 않아 그 작업을 TODO.md에 남겼다.

## 4.27.1

v4.27.1에서 구현 Step 2-1.5와 리뷰 템플릿의 새 문구를 처음 보는 사람도 읽을 수 있는 문장으로 다시 썼다(신뢰 경계·픽스처 같은 용어는 풀어 쓰고 구현 사다리는 질문 표로). 규칙의 뜻은 그대로라 동작 무변경, review-rounds 8/8(Idle·1코어). 같은 버전에서 MIT `LICENSE` 파일과 plugin.json `license` 키를 추가했다.

## 4.27.0

v4.27.0에서 **서브에이전트 착수 규칙 주입과 구현 범위 규칙** — 7항목: (A) **`SubagentStart` 훅**(`hooks/subagent-start.sh`) — v4.26.0 서브에이전트 착수 규칙은 오케스트레이터가 지시문에 옮겨 적어야만 닿았다. ACL 활성 프로젝트(ralph-loop 파일 또는 progress 파일 존재)에서만 `rules/subagent-briefing.md`(지시문이 기준의 전부·사용자에게 묻지 않음·증거는 명령+종료코드+출력, 확인 못 한 것 한 줄)를 additionalContext로 주입한다. 지시문의 출력 형식이 우선하고, 보고 작성 규칙은 리뷰 finding 형식과 충돌해 넣지 않았다. stdin을 읽지 않고(서브에이전트 생성 대기 방지, 읽는 변형 훅이 10초 제한에 걸리는 것을 확인) 차단하지 않으며 모든 경로 exit 0. 세 항목 제목이 `shared-rules.md`와 같은지 bats가 검사한다. **주입이 서브에이전트 모델에 닿는 것을 카나리아 실행으로 확인**했다(Claude Code 2.1.332 — 최소 플러그인을 붙인 중첩 `claude -p` 세션에서 general-purpose·플러그인 정의 에이전트 모두 무작위 문자열을 인용, progress 파일 없으면 `NONE`, 부모는 호출 전에 문자열을 보지 못함). 그래서 ACL 활성 프로젝트에서는 세 항목을 지시문에 다시 옮겨 적지 않고, 훅이 알 수 없는 완료 기준·출력 형식만 지시문에 쓴다. 훅이 돌지 않는 경우(progress/ralph 파일 생성 전·jq 부재·외부 CLI 리뷰어·미확인인 팀 모드 팀원)는 세 항목도 지시문에 넣는다(`shared-rules.md` 표). (B) 리뷰어가 diff 밖 호출부·테스트를 읽는다 — 라운드 2+ 래칫은 이번 diff가 깨뜨린 호출부를 미변경 코드 지적이 아니라 delta 영향으로 원 severity 보고(이전 라운드부터 있던 결함은 제외). (C) PERF 관점에 공유돼야 하는데 프로세스마다 따로 가진 상태·프로세스마다 반복되는 초기화·상한 없이 커지는 맵/큐/캐시 추가, 부하 기준은 SPEC 비기능 요구(없으면 가정 규모 1줄 — "트래픽이 많으면" 논증 금지). (D) 리뷰 출력의 선택적 **`NOT_CHECKED:` 줄**(review-perspectives 출력 형식·검증, code-review-loop 검증 단계, team-code-review 종합 단계) — "0건"과 "확인 못 함"을 분리, 0건이면 `NO_FINDINGS` 대신 `NOT_CHECKED`+`FINDING_COUNT: 0`(팀 모드 완료 게이트 통과를 실행으로 확인, `NO_FINDINGS`+`NOT_CHECKED`만 있으면 거부), finding이 아니라 "남은 것"으로 옮기고 변경 파일을 못 읽은 라운드는 0건 라운드로 치지 않는다. (E) **`shortcut: <한계>, <업그레이드 조건>` 표시** — 그 한계 안에서는 리뷰가 결정으로 다루고, SPEC 규모가 한계를 넘거나 한계 밖에서 데이터가 조용히 사라지면 finding, 되돌리기 비싼 한계는 record-decision. (F) implementation Step 2-1.5에 고치기 전 같이 고쳐야 할 곳 목록(부르는 코드, 테스트와 샘플 데이터, 설정, 내보내는 부분)과 **구현 사다리**(새 코드는 마지막 수단 — 필요 없는 SPEC 밖 기능은 만들지 않음, 프로젝트에 있는 코드, 표준 라이브러리와 브라우저·OS·DB 기본 기능, 설치된 라이브러리, 요구만큼의 새 코드 순으로 확인하고 SPEC 기능은 첫 칸을 이유로 빼지 않음)와 **줄이지 않는 것**(밖에서 들어오는 값 검사, 데이터를 지키는 에러 처리, 보안, 접근성, SPEC 요구), (G) 버그는 원인에서 한 번 고치고 다른 호출부도 grep으로 닫으며, 옮기거나 합친 코드는 검증과 에러 처리를 가져간다. 넣지 않은 항목과 이유는 `docs/notes/v4.27.0.md`, 후속 4건(팀 모드 팀원 발화 확인·작업 디렉토리가 옮겨진 세션의 ACL 활성 판정·shortcut 장부·NOT_CHECKED 반복 상한)은 TODO.md. TDD 적용: 훅 테스트 9종 red(8/9 실패) 확인 후 green 9/9. 영향 파일 테스트 40개 중 37 통과·3 skip(기존 jq 부재 skip)·실패 0(subagent-start 9·session-start 13·review-rounds 8·stop-hook-v422 10, Idle·1코어).

## 4.26.1 — 2026-11-26

v4.26.1에서 그 기존 결함 2건을 재현 테스트 먼저(red 확인) 작성해 고쳤다 — (1) doc-section 본문 검색 폴백을 grep 대신 awk `tolower`+`index` 두 번 읽기 고정 문자열 검색으로 교체(출력은 `N:`/`N-`/`--` grep -C 모양·매치 수는 상한과 무관하게 전수 유지, 질의는 `-v` 대신 환경변수로 넘겨 백슬래시 보존, 검색 실패는 "매치 없음" exit 1이 아니라 exit 2로 보고). `-i -F` 크래시 조합을 쓰는 곳은 scripts·hooks 전체에서 이 두 곳뿐이었다. `LC_ALL=C` 회귀 테스트 6종(대소문자·한글·정규식 메타문자·문맥 형식·상한). (2) 결정 로그 락 대기를 반복 횟수(0.1초 sleep 50회)에서 bash 내장 `SECONDS` 경과 초로 바꾸고 `DECISION_LOCK_WAIT_SEC = STALE_SEC / 6`으로 파생해 두 값을 묶었다(대기 5초 유지, 상한 검사를 루프 맨 앞에 둬 회수 경로의 `continue`도 종료). sleep 1회가 1초 걸리는 PATH shim으로 느린 환경을 재현하는 테스트 1종. 영향 파일 6개 123 테스트 통과(decisions 52·readers 28·read-guard 11·memory-hooks 9·stop-hook-decisions 17·bash-guards decision-log 6, Idle·1코어·빈 로케일). 이후 같은 조건으로 전체 428개를 재실행해 425 통과·3 skip·실패 0을 확인했다(이름 대조로 누락·중복 0). skip 3건은 jq 부재 stop-hook 테스트로, Git for Windows에서 jq와 date가 같은 `/usr/bin`에 있어 축소 PATH가 date까지 지워 항상 건너뛴다 — 미검증 사실과 고칠 방향을 TODO.md에 기록.

## 4.26.0 — 2026-11-26

v4.26.0에서 **pstack(`backnotprop/pstack` v0.15.48) 벤치마킹** — 반영 8항목: (A) CRITICAL/HIGH 지적에 재현 명령·출력 증거 요구 + 같은 근본 원인 지적 병합(review-perspectives·code-review-loop·team-code-review), (B) 에스컬레이션 레벨을 올리기 전에 실패한 수정들의 공통 전제를 적고 직접 검증 — 전제가 틀렸으면 `record-error --reset-count`로 같은 레벨 재시작 1회(문서 규칙, `error.recorded` 이벤트의 `reset` 필드로 관측), (C) 효과 없던 시도는 파일 단위로 되돌린 뒤 다음 시도(작업 트리 전체 초기화 금지), (D) **`record-decision --supersedes D-NNNN`** — 없는 id·`kind=none`·이미 뒤집힌 결정은 거부하고 현재 결정을 안내, `--list`·pre-compact 요약·`handoff.keyDecisions`가 옛 결정에 `[superseded by D-xxxx]` 표시(컴팩션 뒤 죽은 결정 이어받기 차단), assumption-review 교차검증은 뒤집힌 interview 결정을 빼고 계수, (E) 동결 인수 테스트는 동작을 검증하고 내부를 단언하지 않는다(두 가지 상상 수정 점검을 가이드에), (F) 서브에이전트 착수 지시 3항목(기준이 전부·사용자에게 묻지 않음·증거 동반, 비가역 행동 앞에서는 멈추고 보고), (G) handoff 이어받기 신뢰 수준(결정은 따르고 게이트 결과·자기신고는 재실행, warnings/nextSteps는 출발점), (H) CONTRIBUTING에 검사 추가 사다리(구조 → 스크립트 검증 → 게이트 → 훅 관측 → 문서 규칙, 같은 실수 두 번일 때 만들고 실수가 불가능해지면 삭제). 원칙 충돌(계획 불신·사용자에게 절대 묻지 않음·베이스 문제 비차단)·Cursor 전용 인프라·PR 수명주기·병렬 시도(arena/swarm)·형식 검증·성능·언어 특화·설계 철학 principle 등 반영하지 않은 항목은 이유와 함께 `docs/benchmarks/pstack.md`에 전부 기록. 후속 4건(C/H `proof` 게이트 승격·성능 주장 체크리스트·프로젝트별 기능 지도·재시작 1회 스크립트 강제)은 관측 데이터를 본 뒤 결정하도록 TODO.md에. 검증 중 발견한 **기존 결함 2건**(v4.26 이전 코드, 미수정·TODO 기록): doc-section 본문 검색 폴백이 C/빈 로케일에서 Git for Windows grep 3.0의 `-i -F` abort를 `|| true`가 삼켜 "매치 없음"으로 둔갑, 결정 로그 락 대기가 경과 시간이 아닌 반복 횟수 기준이라 Idle·1코어에서 30초 스테일 기준을 넘어 방금 생긴 락을 회수. bats 421개 중 419 ok(skip 3 포함) — 락 테스트는 부하 중 1회 실패·단독 재실행 통과, grep 폴백 테스트는 빈 로케일에서 실패·`C.UTF-8`에서 통과.

## 4.25.0 — 2026-09-22

v4.25.0에서 **컨텍스트 채움 관측 + 범위 한정 읽기** — 긴 SPEC·테스트 로그를 통째로 읽어 컨텍스트를 채우고 /compact를 반복하던 실패 모드에 대한 1·2단계(계측 + 대체 도구). 차단하지 않는다: 모델의 판단을 훅이 대신 막으면 필요한 읽기까지 막히므로, **관측 훅 2종**(`hooks/read-guard.sh` PreToolUse:Read — `limit` 없는 임계 초과 파일 읽기, bash-guards 검사 7 — 긴 파일 `cat`·상한 없는 테스트 러너 실행)이 `context.read.large`/`context.run.uncapped` 이벤트를 `.claude/acl-events.jsonl`에 기록하고 additionalContext로 대체 명령을 안내만 한다(ACL 활성 프로젝트 한정, 임계 `ACL_LARGE_READ_LINES` 기본 300, 인용 문자열·heredoc·리디렉션 세그먼트는 제외). session-start가 교차 실행 집계에 두 이벤트를 편입해 3회 이상이면 다음 세션 경고로 주입. **대체 도구 2종**: `doc-section`(제목/US-ID 섹션만 추출, 코드 펜스 안 `#` 무시, `--list` 제목 지도, 제목 미매치 시 grep -C 폴백, `--max-lines` 절단 표기, 종료코드 0/1/2/3)과 `run-capped`(전체 출력은 `.claude/acl-logs/`에, 컨텍스트엔 종료코드·실패 줄·tail만 — 인자 1개면 셸 문자열, 2개 이상이면 argv 보존, stdin 닫음, `--keep` 보존 수). 구현 스킬의 AC 추출·컨텍스트 재로드·단일 US 인수 실행이 두 도구를 쓰도록 배선, shared-rules "긴 파일 읽기 규칙" 표 추가. fresh-context 리뷰 반영 — HIGH(다중 인자 인용 소실: argv 배열로 교체) + MEDIUM 4(jq type 오류로 경고 소실·인용된 러너 이름 미탐·`cat > file <<EOF` 오탐·ACL 비활성 프로젝트에서 jq 선실행) + LOW 5. 정직하게 남기는 것: PreToolUse additionalContext가 모델에 보이는지는 버전 의존이라 미확인(이벤트 로그가 신뢰 채널), 3단계(대량 읽기 서브에이전트 위임)·4단계(상태 JSON cat 차단)는 실제 실행의 이벤트 데이터를 본 뒤 결정, run-capped 타임아웃 없음. bats 411/411.

## 4.24.0 — 2026-09-21

v4.24.0에서 **컨텍스트 사용률 계측 + statusline 브리지** — 턴 수 기준 컴팩션 트리거("단일 Phase 12턴 이상 → /compact", 모델이 손으로 세던 값)를 폐지하고 stop-hook이 매 iteration 트랜스크립트 마지막 assistant 메시지의 `usage`(input + cache_read + cache_creation ≈ 현재 컨텍스트 점유량)를 창 크기로 나눠 사용률을 계산해 `context.usage` 이벤트로 기록, 임계(`ACL_COMPACT_THRESHOLD_PCT`, 기본 60) 이상이면 다음 프롬프트에 **비차단** 마감 리마인더(논리 단위 마무리 → handoff-update + record-decision → 사용자에게 /compact 권고)를 덧붙인다. 모델은 /compact를 직접 실행할 수 없으므로(문서 확인) 규칙 문구를 "실행"에서 "마감 후 권고"로 정정. 훅은 창 크기(200K/1M)를 받지 못하므로(Stop 입력에 model/context 필드 없음) `hooks/statusline-bridge.sh`를 statusLine으로 등록해 세션별 파일(`~/.claude/acl-context/<session_id>.json`)에 `context_window_size`를 기록하고 stop-hook이 분모로 읽는다(우선순위 브리지 > `ACL_CONTEXT_WINDOW` > 200000 — 브리지 없으면 1M 세션도 200K로 계산되어 일찍 울리는 fail-safe). `statusline-setup [--apply|--remove]` 서브커맨드가 settings.json에 병합(기존 statusLine 명령은 chain.json에 보존해 브리지가 출력을 위임, 백업 생성). 마켓플레이스 설치 경로가 버전마다 바뀌므로(`plugins/cache/<mp>/<plugin>/<version>/`) settings에는 플러그인 경로가 아니라 `~/.claude/acl-context/bin/`의 런처를 등록하고, 런처가 매 호출마다 캐시 최고 버전 브리지를 고른다(없으면 사본 폴백). Windows에서 statusLine이 Git usr/bin 없는 PATH로 spawn되는 경우를 실측해 런처/브리지가 PATH를 자가 복구. fresh-context 리뷰 3건(MEDIUM) 반영 — `--remove`가 bin 디렉토리를 통째로 지우던 것을 `source.json` 소유 확인 후 설치 파일만 삭제로 교체(남의 파일이 섞이면 디렉토리 보존), `--apply` 재실행이 실행 중일 수 있는 사본을 제자리에서 덮어쓰던 것을 temp+rename으로 교체, 보존한 기존 statusLine 명령을 `bash -c`로 돌려 Windows 네이티브 경로가 깨지고 실패가 조용히 삼켜지던 것을 `chain.cmd`+`cmd.exe` 위임과 상태줄 `(chain failed)` 표시로 교체. statusLine 없는 `--remove`도 이전 설치 고아를 정리하고, 비어 있는 statusLine 위에 `--apply`하면 stale chain을 지운다. bats 362/362.

## 4.23.0 — 2026-09-07

v4.23.0에서 **보고 작성 규칙을 플러그인 단일 출처로 이관**. 규칙은 `rules/report-writing-rules.md` 한 파일에 둔다(양식 4항목: 결론 → 변경 표 → 근거 숫자 표 → 남은 것 / 하드 규칙 7개: 한 문장 한 뜻·용어 첫 등장 시 풀이·본문에 파일:줄번호·함수명 금지·본문 숫자 표로 분리·괄호 속 문장 금지·항목 두 문장 이내·500자 미만 보고 헤더 금지 / 금지 사례 2개). `hooks/session-start.sh`가 매 세션 시작 시 이 파일을 additionalContext로 주입하므로 사용자 CLAUDE.md에 의존하지 않고 어느 PC에서든 같은 양식이 적용된다. 주입은 progress 없는 fresh 세션, 완료 정리, Auto-Recovery 세 경로 전부에서 문서 힌트 뒤에 덧붙고(출력 조립을 `emit_session_context` 함수로 단일화), 규칙 파일이 없으면 주입 없이 exit 0. `shared-rules.md` 인덱스 표에 "별도 Read 불필요" 행 추가. 세션당 약 700토큰. bats 329/329.

## 4.22.0 — 2026-09-07

v4.22.0에서 v4.21.0 fresh-context 감사 12건 반영 — **fail-open 잔존 4곳 봉쇄**: (1) stop-hook jq 부재 시 `approve`(검증 0인 완주 승인)하던 단일 우회 지점을 Ralph 루프 활성 시 **block + 설치 안내**로 전환(`ACL_ALLOW_NO_JQ=1`만 명시적·이벤트 기록 탈출구, 루프 비활성 세션은 차단하지 않음), (2) `record-decision` 락 대기 소진 후 **무락 append**(`D-NNNN` 중복 가능)를 fail-closed 거부(5초 대기 후 재시도 안내, 죽은 프로세스 락은 30초 후 회수 유지), (3) implement-docs-auto의 `dod.code_review_pass`가 게이트 없는 모델 자기신고였던 것을 **stop-hook이 `codeReviewFindings=pass`를 fail-closed 요구**(`.claude-progress.json` 워크플로우 편입)하고 게이트만이 그 DoD를 기록하도록 배선, (4) `code-review-findings` 인자 파서가 미지 인자를 삼켜 `--round-kind` 오타가 기본값 `verify`로 떨어지던 것을 die로 거부(`--round-kind=fix` 등호 형식 지원). **라운드 예산 정직화**: 리뷰 증거 없음·sourceHash stale 실패는 "성립하지 않은 라운드"이므로 `reviewRounds` 계수를 올리지 않음(stale 재실행만으로 상한 5가 소진되던 문제). **호출부 정합**: full-auto·team-code-review·verification·phase-transition-rules의 `code-review-findings` 호출 4곳에 `--round-kind` 판정표(fix/verify/rerecord) 명시, bats가 문서의 모든 호출 예시에 `--round-kind`가 있는지 검사. plan-docs-full 완료 조건 1을 stop-hook이 실제로 검사하는 스키마(최상위 `documents`)로 정정, 문서의 `jq_inplace`(내부 함수) CLI 지시를 `jq … > tmp && mv` 패턴으로 교체, full-auto 파라미터 표에 INIT_TEMPLATE/MAX_ITERATIONS/EXTRA_INIT 행. **추출 버그 2건**: 완주 LESSON이 `handoff.scopeReductions`(없는 경로)·`warnings` 배열(실제는 문자열)을 읽어 빈 줄만 남기던 것을 `phases.phase_2.scopeReductions` 객체 배열(`feature → reduced (reason) [ticket]`)·문자열/배열 양쪽 수용으로 수정, session-start `ACL_RUN_ID`를 글롭 첫 매치가 아니라 **가장 최근 갱신된 progress 파일**에서 선택(옛 실행의 runId가 이번 결정 기록을 감추던 문제). stop-hook.sh CRLF 정규화. 감사 항목 중 1건(세션 에이전트 레지스트리의 director/code-simplifier 잔존)은 설치본 캐시로 레포 결함이 아니라 제외. bats 324/324.

## 4.21.0 — 2026-09-07

v4.21.0에서 v4.20.0 전수 감사 13건 반영 — **결정 로그 실행 격리(`runId`)**: init이 `run-<UTC>-<8hex>`를 생성해 7종 템플릿에 심고 record-decision이 매 레코드에 스탬프, stop-hook 마감 조건·`--list`(기본 현재 run, `--all` 전체)·pre-compact·session-start(`.claude-*progress*.json` 글롭)가 runId로 필터(runId 없는 v4.20 progress는 iteration만 보는 하위호환), 완주 시 `.claude/acl-decisions.jsonl`을 `archive_or_remove`로 정리해 다음 실행의 결정 건수 오염 차단. **assumption-review 교차검증**: `--status confirmed`는 이번 run의 `scope==interview && kind==decision` 결정 건수와 `--count`가 일치해야 기록(불일치 exit 1 — 표만 보여주고 record-decision을 건너뛴 위조 차단). **리뷰 라운드 상한을 게이트 계수로 이관**: `code-review-findings --round-kind fix|verify|rerecord`(기본 verify)가 `reviewRounds.{withFixes,total,cap=5,lastKind}`를 verification.json에 누적하고 `REVIEW_ROUND_CAP=5` 도달+open C/H 잔존 시 `record-error --type REVIEW_ROUND_CAP --level L2`를 요구(모델이 손으로 세던 "수정 라운드 5회"를 결정론화). `handoff-update --decision`이 덮어쓰기에서 append로 전환(NOTE 출력), `--iteration` 생략 시 frontmatter 자동 채움을 7종 워크플로우에 통일, 완료 조건 문구를 ralph-loop-setup 공통 조건 단일 출처로 정리, polish-for-release/implement-docs-auto가 수기 progress JSON 대신 `init --template`로 전환(polish `e2e_pass`/`secret_scan`, implement `definitionDoc`/`readmePath` 추가), 스킬 4종(pm-planning·verification·code-review·team-code-review)에 결정 기록 포인터, 워크플로우 7종에 "promise 직전 체크리스트"(handoff-update → record-decision → status 확인). 직접 리뷰 2건 반영 — (1) decisions.sh 락 회수가 owner 메타 부재를 즉시 스테일로 판정해 mkdir↔메타 기록 사이 찰나에 두 프로세스가 락을 쥐고 `D-NNNN` 채번이 충돌하던 경합을 **디렉토리 mtime 기반 30초 판정·못 재면 대기(fail-closed)**로 수정, (2) `--round-kind`가 모델 자기신고라 수정하고도 `verify`로 신고하면 상한을 피하던 세탁을 **소스 지문 교차검증**으로 차단(마지막 마감 이후 지문이 바뀌었으면 신고와 무관하게 `fix`로 계상, 신고값은 `declaredKind`에 보존). bats 306/306(v4.21.0 커밋 메시지의 318은 중단된 실행의 자식 프로세스가 같은 로그에 이어 쓴 집계 오염 — 고유 테스트 수 306이 정확).

## 4.20.0 — 2026-09-07

v4.20.0에서 **결정 기록 단일 출처 + 자가 루프 마감 강제 + 착수 전 assumption 일괄 확인** — "이유 없는 결정은 잘못된 결정"을 형식적으로 불가능하게 만드는 배선. (1) `record-decision` 서브커맨드: 무엇/왜/대안/가역성/scope/source를 `.claude/acl-decisions.jsonl`(append-only, `D-NNNN` 연번)에 기록하고 `decision.recorded` 이벤트·`handoff.keyDecisions`에 미러링. **`--why`가 공백 제외 10자 미만이면 거부**(jq 코드포인트 계수로 로케일 무관), `--none --why`로 "이번 iteration 결정 없음"도 이유와 함께 명시. 기존 채널(ADR·provenance 마커·CLARIFICATIONS·severityAdjustments)은 유지하고 `--source`로 같은 로그에 미러. 규칙 본문은 `shared-rules.md` "결정 기록 (단일 출처)" 한 곳. (2) 결정 지점 배선: 인터뷰 safe assumption·ADR·Step 2-2 기술 스택 세부·Step 2-2.7 데이터 전략·Step 2-1.9(a) 자유 구현 중 되돌리기 비싼 것(다른 US가 의존하는 결정)·에러 복구 L1/L3 접근 전환·L4 범위 축소·리뷰 deferred/강등(review-perspectives 1곳)에 기록 의무. (3) **stop-hook fail-closed 3종**(`decisionLog.enabled` progress만; v4.19 이하 파일은 NOTE만): `handoff.lastIteration==현재 iteration`(handoff 미갱신 차단), 현재 iteration 결정 기록 ≥1건(decision 또는 none), `assumptionReview.status∈{confirmed,none,escalated}`(full-auto·plan-docs-full). 하드 차단은 완주(promise) 경로에만, continue 경로는 리마인더(무한 block 방지). pre-compact가 최근 결정 5건을 "요약에 보존" 지시와 함께 주입, session-start가 결정 건수·마지막 결정 1줄 주입. `status`에 최근 결정 3건. (4) **Step 0-0.6 assumption 일괄 확인**: 인터뷰(PASS/ESCALATED) 직후 모델이 정한 safe assumption 전부를 표(항목·채택값·근거·가역성)로 AskUserQuestion 1회 승인/수정 → 승인분은 SPEC에 `user-fact`로 승격 + 각 항목 record-decision + `assumption-review --status/--count` 기록(`none`+count≠0, `confirmed`+count==0 위조 거부). 비대화형은 `escalated`. Phase 1 신규 assumption은 Step 1-9 clarification batch-ask에 합류(왕복 추가 없음) 후 provenance-gate 재실행. `--start-phase N≥1`은 `--status escalated --count 0` 명시 필수(confirmed 위조 금지). 직접 리뷰 4건(H1·M2·L1) 전부 반영 — 결정 로그 파일 Edit/Write·Bash 쓰기 가드(verification.json과 동급), 마감 2종을 ralph-loop-setup 공통 조건으로 단일 출처화(7개 워크플로우 전부 적용), handoff-update --iteration 생략 시 frontmatter 자동, README 서브커맨드 수 정정. bats 281/281.

## 4.19.0 — 2026-09-07

v4.19.0에서 **규칙·커맨드 단일 출처화** — (1) `/plan-docs-auto`가 doc-planning 스킬 Step 1-2·`doc-planning-common.md`와 인라인 중복하던 토론 프로세스·codex 프롬프트·토론 규칙·체크리스트 약 190줄을 제거하고 "SKILL.md Read + 치환 규칙 표({PROGRESS_FILE}·{REVIEW_MODE}·최상위 documents·$1) + 적용 범위(Step 1-0 overview 검증·1-2·1-4만)"로 위임 — 검토자 분기(2-A codex/dual, 2-B solo)·수렴 기준·라운드 상한(codex/dual 5, solo 3; 기존 5회/7회/7라운드 혼재 제거)이 full-auto Phase 1과 동일해짐. (2) `shared-rules.md`의 2줄짜리 포인터 스텁 2개(에러 에스컬레이션·규모 판정 — 규칙 파일과 어긋난 Large 기준 요약 포함)를 삭제하고 "이 파일에 없는 규칙" 인덱스 표로 교체 — 스텁 삭제로 사라진 유일한 실행형 Read 지시를 표의 **로드 시점별 `Read ${CLAUDE_PLUGIN_ROOT}/rules/…` 지시**로 복원하고 pm-planning·implementation·implement-docs-auto의 상대 경로 인용도 실행형 Read로 승격, implement-docs-auto L2 절차를 규칙 파일과 정합(변경 파일만 `git stash push -- <files>` + 라운드테이블). (3) 리뷰 반영: **단순 approve 금지**를 solo 전용에서 모드 공통 토론 규칙으로 승격(근거 없는 approve 라운드는 수렴 라운드로 계상하지 않음 + codex 프롬프트에 총평 반환 금지), doc-planning-common 체크리스트 3항목(로깅/모니터링·배포/마이그레이션·경계값 테스트) 복원 + projectScope 부재 시 문서 내용으로 판단, plan-docs-auto 표준 템플릿 1라운드 상한을 실제 템플릿 사본(placeholder 잔존)에 한정·provenance-gate 부재 명시, README solo 다이어그램 현행화, 별칭 argument-hint 통일. fresh-context opus 리뷰 13건(H2·M6·L5) 전부 반영. bats 227/227.

## 4.18.0 — 2026-09-07

v4.18.0에서 **의식 단계 제거 + 동결 탈출구 배선 + 규모 비례 축소** — 역할 프롬프트·불필요 단계·TDD 정체 전수 점검 결과 권장 7항목 반영. (1) 결정론 게이트를 중복하던 **Director 4회 호출·code-simplifier 에이전트 제거**(phase-transition은 게이트 통과 → `update-phase` 직행, `conditionalGoItems` 초기화·v7 마이그레이션 주입 제거), 리뷰 관점 템플릿의 강제 지적/severity 상향 규칙 삭제, verification-auditor는 Large 전용·관측 전용, pm-planning ADR 필수 완화. (2) **동결 탈출구 배선** — "승인받아도 고칠 도구가 없던" 모순을 `acceptance-unlock --approved-by-user --reason` 토큰(`.claude/acceptance-unlock.json`)으로 해소: protect-files-guard가 토큰 존재 시 SPEC.md·`tests/acceptance/**`만 한시 허용(overview/docs/specs/plans는 계속 차단), `acceptance-freeze --approved-by-user`가 토큰을 소비하며 `refreezeHistory`에 사유 기록, 토큰 잔존은 acceptance-gate FAIL + stop-hook(full-auto·plan-docs-full 공통) 차단. 토큰 파일 자체는 Edit/Write 하드 차단 + bash-guards 검사 5(Bash 경유 생성/수정/삭제)로 위조 불가. `--start-phase` 무인 재개는 `--approved-by`로 승인 출처 기록. (3) acceptance-gate 현실화: 동결 외 파일 추가는 WARN(`addedFiles`)으로 완화(변조·삭제는 FAIL 유지), 러너 실패 1회 재시도 — 2회차 green은 pass가 아니라 **`soft_fail`(flaky, `firstRun`)**로 기록해 완주 차단, 비결정성 제거 후 1회차 green이어야 pass. 구현 Phase는 US 파일 단독 실행(전체 러너는 Step 2-7·Phase 4만 — 남의 red 떠안기 방지), `_helper.sh` 필수(freeze WARN), 서버 재사용은 같은 셸이 띄운 프로세스로 한정(파일/env/열린 포트 신호로 재사용 판정 금지 — env 스크럽 우회 세탁 채널 봉쇄). (4) 스펙 공백은 `docs/CLARIFICATIONS.md` append(보호 파일에 태그를 넣다 훅에 막혀 질문이 통째로 사라지던 실패 모드 제거) + **Phase 4 Step 4-6.6 clarification-gate 재실행**(Phase 1의 옛 pass 기록으로 미해결 질문을 안은 채 완주하던 공백 차단). (5) **solo 통합**: doc-planning-solo 스킬을 doc-planning의 `{REVIEW_MODE}`(codex|solo|teams) 분기로 흡수, full-auto·plan-docs-full 파라미터 표에 REVIEW_MODE 행. (6) **Small 규모 축소**: 백엔드 표준 문서 3종·test-strategist는 Medium+만, spec-completeness test-plan 검사 Small skip(`testPlan.verdict=SKIPPED_SMALL`), `rules/project-size-rules.md`가 규모 분기 단일 출처. (7) 정리: commit-msg-guard·verification-write-guard 훅 파일·DONE.md 템플릿 삭제(bash-guards 단일 디스패처, DoD는 progress.dod 기준), doc-file-warning ALLOWED_DOCS 축소, CONTRIBUTING.md 신설, README 현행화. fresh-context opus 리뷰 8건(H2·M4·L2) 전부 반영. bats 227/227.

## 4.17.0 — 2026-09-01

v4.17.0에서 오픈 딜레이 유발 지점 8건 제거 — (1) 문서 합의 루프 조기 종료: doc-planning/solo/plan-docs-auto/polish-for-release 수렴 기준을 "신규 C/H 0건 라운드에서 즉시 합의"로 통일(최소 라운드 하한·확정 문서 재검토 라운드 제거, 1라운드 수렴 정상), 표준 템플릿 문서(logging-standard·error-policy·security-authn-authz·DESIGN.md)는 1라운드 상한, (2) **규모 비례 호출**: projectSize=Small이면 Phase 0-7 roundtable(codex 단독 대체)·Phase 1-6 아키텍처 리뷰·0→1/2→3 Director를 스킵(`SKIPPED_SMALL`/`directorSkipped` 증거를 outputs에 기록, 1→2/3→4는 항상 호출), (3) Step 2-2.5 AI 호출 제거 — AC를 SPEC+동결 테스트에서 직접 매핑(횡단 문서는 빈 배열 정상) + Step 2-4 문서당 리뷰를 C/H 전용 1사이클로 축소(M/L은 Phase 3 위임), (4) Step 4-2 codex 보안 리뷰를 Phase 3 SEC finding 이력 있을 때만으로 조건부화(secret-scan·vuln-scan은 무조건), (5) **Step 4-6.8 최종 델타 리뷰 신설** — 소스 지문이 HEAD를 포함해 Phase 4 폴리싱 커밋마다 code-review-findings가 stale FAIL하던 배선 공백을 "잔여 변경 전부 커밋 → 지문 대조 → 다르면 델타 리뷰 1회(재기록 라운드)"로 선제 해소, C/H 수정 커밋 시 acceptance-gate(+런타임 변경 시 runtime-gate) 재실행, 4-7c 말미 자동 커밋을 커밋 가드로 교체(리뷰 후 무리뷰 커밋 금지), 4-8 version bump는 버전 파일 한정 커밋으로 불변식 명시 예외, (6) Step 4-7.5 감사를 모델 기록분으로 축소 — write-guard된 fail-closed 키는 존재 확인만, 소프트 차원 evidence·DoD evidence·SPEC US spot-check·**Test Plan P0 전수/P1 샘플 spot-check**(계약 유지)만 fresh-context 감사. fresh-context 리뷰 9건(H1·M5·L3) 전부 반영. bats 199/199.

## 4.16.0 — 2026-09-01

v4.16.0에서 v4.15.0 fresh-context 리뷰 9건 반영 — (1) 수렴 라운드를 **라운드 3+·재기록 라운드로 한정**(라운드 1~2는 Medium 즉시 수정 우선 → 1라운드 무수정 완주 구멍 봉쇄, "즉시 완료"는 추가 리뷰 라운드 불요의 의미일 뿐 품질/E2E 게이트·escalation pending은 여전히 필수), (2) 상한을 "**수정이 발생한 라운드 5회**"로 재정의 — 확인 전용(수정 0건) 라운드·귀속용 재기록 라운드는 상한 비포함(재기록 라운드가 게이트 필수 절차인데 상한에 막히는 데드락 해소), 예산 소진 후 C/H 잔존 시 `record-error --type REVIEW_ROUND_CAP --level L2`로 review-escalation 트리거를 명시 배선(승격 라운드는 상한 예외), (3) **게이트 결정론 백스톱**: code-review-findings가 deferred/regressed CRITICAL/HIGH를 open으로 계수(상태값 세탁 차단, MEDIUM/LOW deferred는 비차단 유지) + interactive Acknowledge의 C/H는 dismissed 경로로 변경, (4) C/H→M/L **severity 강등에 사유 기록 의무**(`severityAdjustments`) + 강등분은 그 라운드 수렴 판정에서 원 severity 취급(강등 세탁 차단), (5) regressed C/H 완료 차단 명문화, findingHistory status enum 5값 통일, implement-docs-auto 리뷰 사이클 상한 5회 + M/L 3회 규칙 일원화. bats 199/199.

## 4.15.0 — 2026-09-01

v4.15.0에서 리뷰 루프 발산 차단 — full-auto Phase 3 완료 조건 "Critical/High/**Medium** 0개(라운드 제한 없음)" + "Medium 즉시 수정(스킵 금지)" + 재기록 라운드 규칙(v4.9.0)의 조합이 리뷰→의무 수정→소스 변경→재기록 라운드→수정분에서 새 MEDIUM의 무한 연쇄를 만들던 것을 standalone `/code-review-loop` 정책(C/H만 하드, MEDIUM deferred, 라운드 상한)에 정렬: 하드 조건은 open CRITICAL/HIGH 0개만(게이트 `code-review-findings` 계수 기준과 일치), MEDIUM/LOW는 라운드 3+부터 `deferred` 백로그(완료 비차단), **라운드 상한 5**(도달 시 C/H 잔존이면 에스컬레이션 — 상한을 이유로 C/H deferred 금지), **수렴 라운드 규칙**(신규 finding이 MEDIUM/LOW뿐이면 수정 없이 deferred 기록 → 소스 불변 → sourceHash 정합 자동 충족·즉시 완료 — 재기록 라운드 연쇄의 종료점). teams 모드(team-code-review)·implement-docs-auto("피드백 없을 때까지 반복"→C/H 0 기준)·phase-transition DoD evidence 동일 정렬. 문서 정책 변경만으로 게이트 스크립트는 원래 C/H만 세므로 무변경.

## 4.14.0 — 2026-08-25

v4.14.0에서 doc-consistency 수치 검사를 교체 — 기존 [5]는 문서 전체에서 같은 단위가 다른 값으로 나오면 그 개수만큼 hard fail 시켰으나 "실패 사유 11개"와 "인수 테스트 8개"는 서로 다른 것을 세는 정상 문장이라 무언가를 세는 모든 문서 세트에서 구조적으로 통과 불가능했다(plan-docs-full DoD 데드락). 숫자를 마스킹한 문장을 키로 삼아 **같은 문장이 다른 숫자로 반복되는 경우만** CONFLICT로 계상하도록 바꾸고(복붙 드리프트 정조준, 20자·3토큰 미만 제외, 동일 키 1건 계상), 단위 스프레드는 INFO로 강등(판단 필요 시 `numericAudit` 기록). bats 195/195.

## 4.13.0 — 2026-08-24

v4.13.0에서 **디자인 계약 강제** — SPEC이 "무엇을"의 계약이라면 `docs/DESIGN.md`는 "어떤 인상을"의 계약이다. `hasFrontend=true`면 doc-planning Step 1-0이 `templates/DESIGN.md`를 필수 문서로 복사(lazy-load 규칙 동일)하고 Step 1-9가 존재를 검증하며, `spec-completeness`가 미생성·템플릿 잔존·**제품 성격/브랜드 섹션의 `assumption` 마커**(추측한 성격은 전 화면에 전파되어 되돌리기가 가장 비싸므로 `user-fact`|`blocker`만 허용)를 MAJOR로 잡는다. 구조적 결정은 기존 `docs/adr/`에 남겨 번호 체계를 새로 만들지 않는다. 구현 Phase는 색·간격·모서리·폰트·상태 표현을 "자유 구현 세부"가 아닌 **동작 계약**으로 취급해 DESIGN.md에 없는 값을 코드에 먼저 넣는 것을 금지. `UI States` 표가 있어도 `AC-F-*`에 빈/로딩/에러/유효성이 하나도 반영되지 않으면 MAJOR(동결 인수 테스트가 happy path만 검증하는 공백 차단). design-polish 계약이 설정된 프로젝트에서는 `design-polish-gate`가 `tokenDrift`(total/new)를 verification.json에 기록하고 **신규** 위반만 pass→soft_fail 강등(`--strict`는 fail) — 기존 부채는 래칫으로 동결. bats 186/186.

## 4.12.0 — 2026-08-10

v4.12.0에서 "애매한 채로 반복" 실패 모드 봉쇄 3종 — (1) 착수 전 명확화(`ambiguityScore`)를 stop-hook fail-closed 집합에 편입(`pass`|`escalated`만 허용, 키 부재=인터뷰 통째 스킵→차단; full-auto·plan-docs-full 양쪽) + spec-completeness가 자기신고↔파일 재검증 세탁을 교차검증(신고 ≥floor 0.6인데 실측 약한 차원 → `gate.ambiguity.mismatch` 이벤트·경고, 관측 전용), (2) session-start가 `acl-events.jsonl`을 소비해 성공 시 초기화되는 stuck-pattern이 놓치는 **교차 실행 반복**(반복 오류 타입 ≥3회·명확성 세탁·L4/L5 심층 에스컬레이션)을 다음 세션 경고로 주입(문서 힌트 없이 events만 있어도 emit), (3) exit-4 문서 분할 요구(`pendingSplit`)를 stop-hook fail-closed로 승격(분할·L4 전이 없이 완주 차단). bats 169/169.

## 4.11.1 ~ 4.11.3 — 2026-08-10

v4.11.1~4.11.3에서 block-no-verify 가드를 인용/백슬래시/세그먼트를 존중하는 실제 셸 토크나이저로 재작성(다중 라인 커밋 메시지 오탐 + `git commit -nm` 결합 단축 플래그 미탐 동시 해소, `bash-guards.bats` 16종)하고 잔존 미등록 사본 `block-no-verify.sh`를 삭제.

## 4.11.0 — 2026-08-07

v4.11.0에서 fresh-context 코드 리뷰 반영 — 게이트 fail-open 3종 차단(protect-files-guard가 teams progress 파일도 보호, acceptance-gate가 total>0 AND passed==total 강제해 스텁 러너 통과 차단, code-review-findings severity 대소문자 정규화로 소문자 critical 탈출 차단), stop-hook 하드닝(set -e 하 iteration 갱신 실패 시 block-continue 보장, jq 부재 우회 감사 기록, assistant grep 공백 내성), 포터빌리티·원자성(shared-gate bash4+ 조기 안내, atomic write 동일 디렉토리 temp, acceptance/SPEC 해시 CRLF 정규화).

## 4.10.0 — 2026-08-07

v4.10.0에서 ouroboros/gajae deep-interview 벤치마킹 — 명확성 선행 인터뷰(`ambiguity-score` 서브커맨드): Phase 0 문서 작성 前에 4차원(Goal .30/SuccessCriteria .25/Constraints .25/Context .20) 명확도를 AI가 채점하고 스크립트가 가중 합성점수를 결정론적으로 계산(채점=AI, 산술·판정·기록=스크립트, "프롬프트 임의 해석"을 게이트로 고정), composite ≥0.8 AND 모든 차원 ≥0.6(floor 맹점 차단) 통과 전까지 가장 약한 차원을 공략하는 인터뷰 루프. 개입 최소 원칙(사용자 주의 > 모델 토큰): repo-fact는 서브에이전트 auto-research로 자동 확인(사용자 안 부름), safe assumption 자동 기록, user-fact/blocker만 batch-ask 1회. max-rounds(3) 도달 시 잔여를 `[NEEDS-CLARIFICATION]`로 이관해 clarification/provenance-gate가 최종 fail-closed 차단. 거짓 고득점은 Phase 1 완료 시 spec-completeness가 같은 4축을 파일 기반으로 재검증해 backstop.

## 4.9.0 — 2026-08-03

v4.9.0에서 gajae-code 벤치마킹 — 리뷰 소스 해시 귀속(`source-hash` 서브커맨드, 각 리뷰 라운드가 캡처한 지문을 code-review-findings가 현재 상태와 대조해 리뷰 후 무리뷰 변경 차단 — 동결 3부작 완성) + 리뷰 래칫 5규칙(라운드 2+ delta-only·novelty justification·verdict monotonicity·severity scoping·dual counter-review).

## 4.8.0 — 2026-08-03

v4.8.0에서 SPEC 해시 동결 — acceptance-freeze가 SPEC 파일 해시를 manifest에 함께 동결하고 acceptance-gate가 대조, 게이트 통과 후 SPEC을 몰래 수정하는 세탁 차단(해시 갱신은 사용자 승인 재동결로만, pre-4.8 manifest는 skip 하위호환).

## 4.7.0 — 2026-08-03

v4.7.0에서 ouroboros 벤치마킹 6종 — `provenance-gate`(SPEC 핵심 섹션 출처 4분류 마커: user-fact/repo-fact/assumption/blocker, unsafe 도메인 assumption 금지, plan-docs-full 게이트 7종으로 확장), 막힘 패턴 감지 확장(3-strike 연속 판정 교정 + OSCILLATION·DIMINISHING_RETURNS, 정규화 해시, 패턴별 LESSON), `review-escalation-check`(L2+/범위 축소/재동결 트리거 시 dual/roundtable 승격 리뷰 의무, stop-hook fail-closed), TOO_BIG 문서 분할(record-error exit 4 → `doc-split record`, L4 전 단계, 깊이 1 제한), spec-completeness 4차원 명확성(Goal/Constraints/SC/Context + SPEC에 Context 섹션), append-only 이벤트 로그(`.claude/acl-events.jsonl`, 관측 전용).

## 4.6.0 — 2026-07-14

v4.6.0에서 `/check-docs` 현행화 — doc-consistency/doc-code-check가 dod·verification.json 자동 기록(모델 직접 세팅 금지, doc-check 템플릿에 `no_definition_conflict` 추가), 1단계에 definition-conflict·clarification-gate 편입([NEEDS-CLARIFICATION] 잔존 시 AskUserQuestion 예외), handoff-update 서브커맨드 사용, `--mode solo`(fresh-context 서브에이전트) 지원, 보호 파일 가드 차단 시 절차 명문화.

## 4.4.0 — 2026-07-07

v4.4.0에서 4-렌즈 독립 감사(E2E 완주 스모크·셸 견고성·계약 전수·훅 상호작용) 수정 — 훅 입력 stdin 규약(promise 감지 복구+무한루프 탈출), DoD setter 부재 데드락 해소, jq 원자성 self-heal, 권한 프롬프트 우회 제거, 비플러그인 프로젝트 오탐 게이팅, E2E 하드 트랩(루트 404 서버·SPEC 부정 케이스) 해소, Bash 훅 단일 디스패처 통합.

## 4.3.0 — 2026-07-07

v4.3.0에서 verification.json 조작 차단(Edit/Write block + Bash 쓰기 가드) + lesson 메모리 루프("기억은 다음 실행 조건": 3-strike·L3+ 에스컬레이션·완주 교훈을 `.claude/acl-learnings.local.md`에 기록, session-start가 다음 세션에 주입) + SOFT 게이트 2연속 fail→HARD 승격.

## 4.2.0 — 2026-07-07

v4.2.0에서 인수 테스트 선작성+동결(TDD red→green) — 기획 Phase가 SPEC AC로부터 실행 가능한 인수 테스트(`tests/acceptance/`)를 생성해 해시 동결(`acceptance-freeze`), 구현 Phase는 수정 불가(훅 차단+`acceptance-gate` 해시 무결성), 완주하려면 동결된 테스트 green 필수. 스펙 변경은 사용자 승인 → `--approved-by-user` 재동결(이력 기록)로만.

## 4.1.0 — 2026-07-07

v4.1.0에서 하드 게이팅 배선 완성 — 기획 게이트·live-testing·레이어 커버리지·코드리뷰 finding이 verification.json 기록을 거쳐 stop-hook에서 결정적으로 차단(fail-closed), 자기신고 DoD 제거, 스펙 공백 시 임의 구현 금지 절차, runtime-gate(서버 1회 기동 통합 검증), verification-auditor fresh-context 교차 감사 배선.

## 4.0.0 — 2026-07-06

v4.0.0에서 제품 발견 도구를 product-discovery 플러그인으로 분리(BREAKING: `/interview-*`, `/post-analysis` 제거) + solo/dual 병렬화 + admin.sh 모듈 분할,

## 3.1.0 — 2026-07-06

v3.1.0에서 리뷰 프롬프트 단일화·quality-gate 캐시·템플릿 lazy-load·stop-hook 하드닝,

## 3.0.0 — 2026-07-05

v3.0.0에서 종료된 gemini CLI를 `dual`로 교체,

## 옮기기 전 설명 첫머리

CLAUDE.md의 같은 줄에서 첫 릴리스 기록 앞에 있던 문장이다.

리뷰 모드: `solo`(Claude 서브에이전트 3개 병렬, 폴백 순차) / `codex`(기본, Claude+codex 2자) / `dual`(codex 2회 분할 병렬 독립 리뷰+Claude, 3자) / `teams`.
