---
description: "Implement planning docs (fully automated). Claude implements directly, codex handles review/debugging only"
argument-hint: <definition(overview.md)> <doclist(README.md)>
---

# 기획 문서 구현 (완전 자동화)

정의 문서(헌법)를 기준으로 문서 리스트의 각 문서를 **실제 코드로 구현**합니다.
**Claude가 직접 구현**하고, codex-cli는 **리뷰와 오류 해결**에만 사용합니다.

**핵심 원칙**:
- Claude가 계획 수립부터 코드 작성까지 직접 수행
- codex-cli는 리뷰 시점과 L2 에스컬레이션(근본 원인 분석) 시에만 호출
- 사용자에게 "진행할래?" 묻지 않음

## 인수

- 정의 문서 경로: $1
- README 경로: $2

## 0단계: Ralph Loop 자동 설정 (최우선 실행)

`Read ${CLAUDE_PLUGIN_ROOT}/templates/ralph-loop-setup.md`를 읽고, 아래 파라미터로 치환하여 공통 절차(규칙 로드→인수 파싱→복구 감지→init→init-ralph→완료 조건/Iteration 규칙)를 수행합니다.

| 파라미터 | 값 |
|----------|-----|
| PROMISE_TAG | `ALL_DOCS_VERIFIED` |
| PROGRESS_FILE | `.claude-progress.json` |
| INIT_TEMPLATE | `implement` |
| MAX_ITERATIONS | (기본값) |
| EXTRA_INIT | 인수로 받은 정의 문서/README 경로를 progress에 기록 (아래 명령) |

```bash
# EXTRA_INIT — init 직후 1회. 명령 고유 필드만 채운다 (나머지 키는 init 템플릿이 만든다)
jq --arg d "${1:-}" --arg r "${2:-}" \
  '.definitionDoc = (if $d == "" then null else $d end)
   | .readmePath = (if $r == "" then null else $r end)' \
  .claude-progress.json > .tmp.json && mv .tmp.json .claude-progress.json
```

### 인수 파싱

- 정의 문서 경로: $1
- README 경로: $2

### 복구 시 재개 규칙

`.claude-progress.json`이 존재하면 아래 "프로세스 완전 종료 후 복구 > Claude 동작 규칙" 절차를 따릅니다 (handoff → context → documentSummaries → completed 스킵 → in_progress 문서 처음부터 재구현).

### 추가 완료 조건

- `.claude-verification.json`의 모든 검증 항목이 통과:
  - build/typeCheck/lint/test: `exitCode: 0`
  - secretScan/artifactCheck/designPolish 등 result 기반 게이트: `result: "pass"` 또는 `"skip"` 또는 `"warn"` 또는 `"soft_fail"` (`fail`만 차단)
  - **smokeCheck는 예외**: `result: "pass"` 또는 `"skip"`만 허용 — **stop-hook이 `soft_fail`도 `fail`로 처리하여 완주를 차단**한다 (서버 미기동 = 완주 불가). 키 부재(스모크 미실행)는 차단하지 않음
  - **`codeReviewFindings: "pass"` 필수 (fail-closed)** — 키 부재 = `code-review-findings` 게이트 미실행 = 리뷰 미검증. `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh code-review-findings --round-kind <fix|verify|rerecord> --progress-file .claude-progress.json`을 마지막 리뷰 라운드 마감으로 실행해야 한다 (DoD `code_review_pass`도 이 게이트만 기록)

### promise 직전 체크리스트 (완주 차단 예방)

`<promise>` 출력 **직전**에 아래 3줄을 순서대로 실행/확인한다 (stop-hook이 fail-closed로 검사하는 기록 — 빠지면 완주가 차단되고 iteration이 한 번 더 돈다):

1. `handoff-update --progress-file .claude-progress.json --next-steps "..."` (`--iteration`은 생략 — frontmatter에서 자동)
2. `record-decision --what "<결정>" --why "<이유>"` — 결정이 없었으면 `record-decision --none --why "<왜 없었는지>"`
3. (full-auto·plan-docs-full만) `assumptionReview.status` 기록 확인

근거·상세는 `templates/ralph-loop-setup.md` §5 완료 조건 4·5.

### Iteration 단위

- 한 iteration에서 **1~2개 문서(또는 3~5개 티켓)**만 처리

## 0.5단계: 맥락 파악

정의 문서($1)를 읽고:

- 프로젝트의 핵심 원칙, 기술 스택, 아키텍처 파악
- 이 문서가 "헌법"으로서 모든 구현의 기준임을 인지

### DoD 로드

DoD의 단일 출처는 progress 파일의 `dod` 체크리스트다 (별도 `DONE.md`는 사용하지 않음 — 어떤 게이트도 읽지 않는다).
현재 항목은 `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh status --progress-file .claude-progress.json`으로 확인하고,
프로젝트 고유 기준이 필요하면 `add-dod-key <key> "<설명>"`으로 추가한다.

DoD를 `.claude-progress.json`의 `dod` 필드에 기록 (`shared-gate.sh init --template implement`가 생성하는 기본 키와 동일):
```json
"dod": {
  "build_pass": { "checked": false, "evidence": null },
  "test_pass": { "checked": false, "evidence": null },
  "code_review_pass": { "checked": false, "evidence": null },
  "e2e_pass": { "checked": false, "evidence": null }
}
```
각 항목의 `evidence`는 실제 실행 결과를 기록. evidence가 null이면 checked를 true로 설정 불가.

**dod 키별 기록 주체:**

| dod 키 | 기록 주체 |
|--------|----------|
| `build_pass` / `test_pass` | `shared-gate.sh quality-gate`가 실행 결과로 자동 기록 |
| `e2e_pass` | `shared-gate.sh e2e-gate`가 실행 결과로 자동 기록 |
| `code_review_pass` | `shared-gate.sh code-review-findings`가 PASS 시 자동 기록 (**모델 직접 세팅 금지** — 아래 참조) |

`code_review_pass`의 유일한 기록자는 게이트다. 리뷰 라운드를 마감할 때마다 다음을 실행한다:

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh code-review-findings \
  --round-kind <fix|verify|rerecord> --progress-file .claude-progress.json
```

**`--round-kind` 판정 (생략 금지)** — 생략하면 기본값 `verify`로 떨어져 수정 라운드가 상한(5)에 계수되지 않는다:

| 이번 라운드 | 넘길 값 |
|------------|--------|
| 소스 수정이 **1건이라도** 있었다 | `fix` |
| 확인 전용 — 수정 0건 (Medium/Low만 남아 전부 `deferred`) | `verify` |
| 귀속용 재기록 라운드 (직전 소스 변경을 새 지문에 귀속하려 리뷰를 1회 더 돌린 라운드) | `rerecord` |

게이트는 open CRITICAL/HIGH(=`deferred`/`regressed` 포함)가 0건이고 마지막 라운드의 `sourceHash`가 현재 지문과
일치할 때만 PASS하며, 그때 `dod.code_review_pass`를 `{checked:true, evidence:"code-review-findings PASS at ..."}`로
기록한다. **stop-hook이 이 워크플로우(`.claude-progress.json`)의 완주 조건으로 `codeReviewFindings=pass`를
fail-closed로 요구한다** — 게이트를 한 번도 돌리지 않았으면 promise를 내도 완주가 차단된다.

## 1단계: 문서 목록 파악

README($2)에서:

- 구현할 문서 목록 추출
- 각 문서의 유형 자동 감지 (DB, API, 프론트엔드, 인증, 인덱싱 등)
- 백엔드/프론트엔드 구분하여 구현 방식 결정
- 구현 순서 결정 (README에 명시된 순서 또는 의존성 기반)

## 1.5단계: SPEC 확인

프로젝트 루트에서 `SPEC.md` 확인:
- 파일 있음: 이를 구현 기준으로 사용
- 파일 없음: 기획 문서들로부터 SPEC.md 자동 생성
  1. 각 기획 문서에서 유저스토리 추출
  2. 데이터 모델 정리
  3. API 계약 정리
  4. 제약 조건 명시
  5. codex-cli에게 SPEC 검토 요청:
     ```bash
     codex exec --skip-git-repo-check '## SPEC 검토
     [생성된 SPEC.md 내용]
     기획 문서 대비 누락된 항목이 있는지 검토해주세요.'
     ```
  6. 검토 통과 후 SPEC.md 저장

## 2단계: 프로젝트 구조 설계

맥락 파악 후 Claude가 직접 최적의 구조 설계:

1. **구조 설계**
   - 디렉토리 구조
   - 기술 스택 세부 결정 (버전, 라이브러리)
   - 설정 파일 구성

2. **프로젝트 스캐폴딩 생성**

3. **진행 상황 파일 생성** (`.claude-progress.json`)

4. **아키텍처 맥락 저장** (크래시 복구용)
   - `.claude-progress.json`의 `context` 필드에 기록
   - `architecture`: 기술 스택 + 핵심 결정 (예: "Next.js 14 + Prisma + PostgreSQL, JWT 인증 (세션 서버 불필요)")
   - `patterns`: 설계 패턴 (예: "Repository 패턴, Controller-Service 구조")

5. **초기 커밋** (롤백 기준점)
   - `git add -A && git commit -m "[auto] 프로젝트 스캐폴딩 완료"`
   - `lastCommitSha` 설정 (이후 롤백의 기준점)

## 3단계: 자동 구현 루프

모든 문서에 대해 순차적으로 구현 수행:

### 티켓 분할 (문서별 구현 전 필수)

문서 구현 시작 전 해당 문서를 티켓으로 분할:

1. DB/스키마 변경 -> 별도 티켓
2. API 엔드포인트별 -> 별도 티켓
3. 프론트엔드 페이지/컴포넌트별 -> 별도 티켓
4. 각 티켓은 독립적으로 빌드/테스트 검증 가능해야 함

티켓 목록을 `.claude-progress.json`의 해당 문서 `tickets` 배열에 기록:
```json
"tickets": [
  { "id": "T-001", "title": "users 테이블 마이그레이션", "status": "pending" },
  { "id": "T-002", "title": "POST /api/auth/register", "status": "pending" }
]
```

### 구현 프로세스

1. **문서 읽기 -> 구현 항목 추출**
   - `.claude-progress.json`에서 해당 문서를 `in_progress`로 변경

2. **Claude가 구현 계획 수립 및 직접 코드 작성**
   - **백엔드**: 테스트 우선 개발 방식 적용
   - **프론트엔드**: 일반 구현 방식

3. **품질 게이트 통과 확인** (빌드/타입/린트/테스트)
   - 실패 시 L0-L5 에스컬레이션 적용 (에러 자동 복구 섹션 참조)
   - L0 즉시 수정 → L1 다른 방법 → L2 codex 분석 → L3 다른 접근법 → L4 범위 축소 → L5 사용자 개입

4. **codex-cli에게 코드 리뷰 요청**
   - 리뷰 피드백 있으면 -> 수정 후 다시 리뷰
   - 권장사항 있으면 -> 즉시 구현 (사용자에게 묻지 않음)
   - 리뷰 통과 + 권장사항 모두 처리 -> 구현 완료

5. **다음 문서로 자동 진행**
   - `.claude-progress.json`에서 해당 문서를 `completed`로 변경
   - `documentSummaries`에 해당 문서의 핵심 결정 요약 추가
     - 예: `"auth.md": "JWT 인증 (세션 서버 불필요), refresh token 7일, bcrypt 해싱"`
     - 결정 사항 + 간단한 이유 포함 (읽고 이해 가능한 수준)
   - **자동 커밋**: `git add -A && git commit -m "[auto] {문서명} 구현 완료"`
   - `lastCommitSha` 업데이트
   - 목록 끝까지 반복

### 백엔드 테스트 우선 개발 (백엔드만 적용)

API, 서비스 로직, DB 관련 코드에 적용:

1. **테스트 먼저 작성** - 실패하는 테스트 코드 작성
2. **최소 구현** - 테스트 통과하는 최소한의 코드 작성
3. **리팩토링** - 코드 정리 및 최적화

codex 리뷰 시 테스트 우선 개발 준수 여부도 확인:

- 테스트 커버리지
- 테스트 품질 (경계 조건, 에러 케이스)
- 테스트와 구현의 일관성

### 프론트엔드 테스트 전략

**단위 테스트 (필수):** 비즈니스 로직 단위 테스트 (상태 관리, 유틸 함수)

**E2E 테스트 (필수):** 핵심 사용자 플로우를 커버하는 E2E 테스트 작성
- Web: Playwright (헤드리스) — `npm init playwright@latest`로 설정
- Flutter: integration_test/ — `flutter test integration_test/`
- Mobile: Maestro — `.maestro/` 디렉토리에 YAML 플로우

**작성 원칙:**
- 핵심 시나리오 3-5개 (가입→로그인→핵심기능→결과확인)
- 헤드리스 CLI 실행 가능해야 함
- 테스트 데이터 셋업/클린업 자체 포함

**언어별 특화 지침:** codex 토론에서 결정 (아키텍처, 테스트 전략 등)

### 문서별 품질 게이트

각 문서 구현 완료 후 codex 리뷰 전에 자동 검증:

**검증 항목:**

1. **빌드 성공** - 언어별 빌드 명령 실행
2. **타입 체크 통과** - TypeScript: `tsc --noEmit`, Go: `go vet`, Dart: `dart analyze`
3. **린트 통과** - ESLint, gofmt, dart format 등
4. **테스트 통과** - 해당 문서 관련 테스트 실행

**품질 게이트 실패 처리 흐름 (L0-L5 에스컬레이션):**

```
빌드/타입/린트/테스트 실패
        |
  [L0] Claude 즉시 수정 (3회)
        | (예산 소진)
  [L1] 다른 방법 시도 (3회)
        | (예산 소진)
  [L2] codex-cli 근본 원인 분석 (1회) + git stash 안전 지점
        |
  [L3] 완전히 다른 접근법 (3회, codex 분석 기반)
        | (예산 소진)
  [L4] 범위 축소 (1회, 핵심 경로 제외)
        | (예산 소진)
  [L5] 사용자 개입 요청
```

- **L0~L1**: "에러 자동 복구" 섹션의 규칙 적용
- **L2**: codex-cli 근본 원인 분석 + `git stash`로 안전 지점 확보
- **L3~L4**: codex 분석 기반 접근법 전환 + 범위 축소
- **phase 변화**: `testing` -> (실패) -> `implementing` -> (수정) -> `testing`
- **레벨 전환 시**: `record-error --reset-count`로 카운터 리셋

**codex 품질 게이트 해결 요청:**

```bash
codex exec --skip-git-repo-check '## 품질 게이트 실패 해결

### 실패 항목
[빌드/타입/린트/테스트]

### 에러 메시지
[에러 내용]

### 관련 코드
[문제 코드 스니펫]

### 요청
비판적 시각으로 근본 원인과 해결책을 제시해주세요.
'
```

### 검증 결과 기록 (강제)

스크립트로 품질 게이트를 일괄 실행하고 결과를 기록합니다:

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh quality-gate --progress-file .claude-progress.json
```

스크립트가 자동으로:
1. 프로젝트 유형을 감지하고 빌드/타입/린트/테스트 명령을 결정
2. 각 명령을 실행하고 결과를 `.claude-verification.json`에 기록 (stop-hook 호환 포맷)
3. progress 파일의 DoD를 업데이트

**규칙:**
- 코드 변경 후 반드시 재실행 및 재기록
- timestamp가 마지막 git commit보다 이전이면 재실행 필요
- exitCode가 0이 아닌 항목이 있으면 문서/티켓 완료 불가

### codex-cli 호출 방법

**코드 리뷰 (구현 완료 후):**

```bash
codex exec --skip-git-repo-check '## 코드 리뷰

### 원본 문서 스펙
[문서 핵심 요구사항]

### 구현된 코드
파일: [파일 경로]
[코드 내용 - 핵심 부분만]

### 요청
비판적 시각으로 문제점, 누락, 개선점을 탐색하고 우선순위별로 제시해주세요.
권장사항이 있으면 함께 제시해주세요.
'
```

### 리뷰 피드백 처리

**codex-cli 리뷰 피드백 수신 시:**

1. 피드백 우선순위 확인 (Critical > High > Medium > Low)
2. Critical/High는 즉시 수정
3. Medium/Low는 **리뷰 3회 이내에만** 수정 (판단하여 수용 또는 사유와 함께 스킵) — 이후에는 기록만 하고 진행
4. 수정 후 재리뷰 요청
5. **Critical/High가 0건이 될 때까지** 반복 — 단 **수정 라운드 상한 5회**: 라운드를 마감할 때마다 `code-review-findings --round-kind fix`(수정 발생) / `--round-kind verify`(확인 전용) / `--round-kind rerecord`(귀속 재기록)를 호출한다. 상한 계수는 게이트가 하며(`reviewRounds.withFixes`), 도달 후에도 open C/H가 남으면 게이트가 `REVIEW_ROUND_CAP reached`를 출력하고 `record-error --type REVIEW_ROUND_CAP --level L2` 실행을 요구한다 (무한 재리뷰 금지, "모든 피드백 소멸"을 종료 조건으로 삼지 않는다)

**권장사항 처리:**

- 권장사항도 즉시 구현 (사용자에게 묻지 않음)
- 구현 후 재리뷰
- **리뷰 사이클 최대 3회 (Medium/Low·권장사항 공통)** - 3회 후에도 새 권장사항·Medium/Low가 있으면 Low 우선순위로 기록만 하고 진행 (Critical/High만 위 5회 상한 내에서 계속 수정)

### Fresh Context Verification (문서/티켓 완료 전 필수)

Self-check 통과 후, **Task 도구로 검증 에이전트를 별도 생성**하여 fresh context에서 검증:

```
Task(subagent_type="general-purpose", prompt="
## Fresh Context 검증 요청

### 검증 대상
[변경된 파일 목록]

### 검증 항목
1. 빌드: [빌드 명령어] 실행 -> exit code 0 확인
2. 타입체크: [타입체크 명령어] 실행 -> 에러 없음 확인
3. 린트: [린트 명령어] 실행 -> 경고 없음 확인
4. 테스트: [테스트 명령어] 실행 -> 전체 통과 확인

### 요구사항 대조
[SPEC.md 또는 기획 문서의 해당 항목]

구현이 요구사항을 충족하는지 확인하고, 결과를 다음 명령으로 기록해주세요
(.claude-verification.json 직접 편집은 가드가 차단함):
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-dimension featureCompleteness <pass|warn|fail> \"<evidence>\"
(빌드/테스트 결과는 quality-gate 서브커맨드 실행 시 자동 기록됨)
")
```

**왜 Task 도구인가:**
- 서브에이전트는 fresh context로 시작 -> 구현 AI의 편향 없음
- 부모 세션의 컨텍스트를 소비하지 않음
- codex-cli보다 더 깊은 검증 가능 (실제 빌드/테스트 실행)

**기존 codex-cli 리뷰와의 관계:**
- codex-cli 리뷰: 코드 품질/설계 관점 (유지)
- Fresh Context Verification: 빌드/테스트/요구사항 충족 관점 (신규)
- 둘 다 통과해야 완료

### 피드백 우선순위

1. **Critical**: 정의 문서와 충돌, 보안 취약점, 치명적 버그
2. **High**: 성능 심각한 저하, 주요 기능 누락
3. **Medium**: 최적화 기회, UX 개선 가능
4. **Low**: 코드 스타일, 사소한 개선

## 에러 자동 복구

> 이 섹션은 "문서별 품질 게이트"의 L0-L5 에스컬레이션에 해당합니다.

### 에러 분류 (Error Classification)

에러 발생 시 먼저 `Read ${CLAUDE_PLUGIN_ROOT}/rules/error-escalation-rules.md`를 실행한다 (단일 출처 — 아래 표는 그 요약이며 충돌 시 규칙 파일이 우선):

| 레벨 | 분류 | 예시 |
|------|------|------|
| L0 | environment | 패키지 미설치, PATH, 권한 |
| L1 | build | 컴파일 에러, 번들 실패 |
| L2 | type | 타입 불일치, 인터페이스 누락 |
| L3 | runtime | 테스트 실패, 런타임 에러 |
| L4 | quality | 린트, 코드 스타일, 경고 |

**방향 판별**: L0→L1→...→L4 = 진행(forward), 역방향 = 회귀(backward)
회귀 2회 연속 시 현재 접근법을 재검토 (codex 호출 또는 다른 접근법)

### 동일 에러 판별 기준

**다음 조건이 모두 일치하면 "동일 에러"로 판단:**

- 에러 유형 (TypeError, BuildError, SyntaxError 등)
- 에러 발생 파일
- 에러 메시지의 핵심 부분 (줄 번호는 무시)

**에러 발생 시 스크립트로 에러 기록 및 에스컬레이션 판별:**

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-error \
  --file "src/auth.ts" --type "TypeError" --msg "Property 'user' does not exist" \
  --level L2 --action "타입 가드 추가 시도" \
  --progress-file .claude-progress.json
```

레벨 전환 시 카운터 리셋:
```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-error \
  --file "src/auth.ts" --type "TypeError" --msg "Property 'user' does not exist" \
  --level L2 --reset-count \
  --progress-file .claude-progress.json
```

스크립트 exit code로 다음 액션 결정:
- `0`: 현재 레벨 예산 내 → 계속 시도
- `1`: 현재 레벨 예산 소진 → 다음 레벨로 에스컬레이트
- `2`: L2 도달 → codex 분석 필요
- `3`: L5 도달 → 사용자 개입 필요
- `4`: L3 예산 소진 + 현재 문서 분할 가능 → TOO_BIG 문서 분할 (아래 L3.5 참조)

### 빌드/테스트 실패 처리 (레벨별 에스컬레이션)

**L0: 즉시 수정 (3회)**

1. 에러 분석 → 원인 파악 → 수정
2. 실패한 것만 다시 돌린다. 테스트면 실패한 테스트 파일, 빌드·타입·린트면 그 명령 하나다
3. 통과하면 품질 게이트를 한 번 돌리고 다음 단계로 간다. 실패하면 재시도한다
4. 3회 소진 시 → L1로 에스컬레이트 (`record-error --reset-count`)

**L1: 다른 방법 시도 (3회)**

같은 설계, 다른 구현으로 시도:
- 라이브러리 교체, 패턴 변경, API 변경
- **전환 시 결정 기록 (필수)** — 무엇으로 바꿨고 왜인지가 없으면 다음 세션이 버린 방법을 다시 시도한다:
  ```bash
  bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision \
    --progress-file .claude-progress.json \
    --what "<바꾼 구현>" --why "<이전 방법이 왜 못 쓰게 됐는지 + 새 방법이 왜 되는지>" \
    --alternatives "<버린 방법과 사유>" --reversible yes --scope escalation --source inline
  ```
- 3회 소진 시 → L2로 에스컬레이트

**L2: codex 분석 + 라운드테이블 (1회)**

1. **안전 지점 확보**: 변경 파일만 `git stash push -- <변경 파일 목록>`으로 저장 (repo-wide `git stash` 금지 — 다른 작업의 변경을 보호)
2. **라운드테이블 토론**: `roundtable` 에이전트 호출 (error-escalation-rules.md "L2+ 라운드테이블 토론" — Senior Developer(리드)·Architect·QA·Devil's Advocate)
3. **codex-cli 호출**:

```bash
codex exec --skip-git-repo-check '## 근본 원인 분석 요청

### 에러 내용 (L0-L1 총 6회 시도 후)
[에러 메시지 핵심]

### 시도한 해결책
[이전 시도 목록]

### 요청
근본 원인을 분석하고 완전히 다른 접근법을 제시해주세요.
'
```

4. codex 분석 결과 확보 → L3로 진행

**L3: 완전히 다른 접근법 (3회, codex 분석 기반)**

설계/아키텍처 수준 전환 (REST→GraphQL, CSR→SSR, WebSocket→폴링 등):
1. **롤백**: 현재 문서/티켓에서 변경한 파일만 대상으로 `git restore --source={lastCommitSha} -- <변경된 파일 목록>` (전체 `.` 롤백 금지 — 다른 작업의 변경을 보호)
2. codex 분석 결과 기반으로 다시 구현
3. `phase` → `implementing` (처음부터 다시 구현)
4. **접근법 전환 결정 기록 (필수)** — 아키텍처 수준 전환은 되돌리기 비싸므로 `--reversible no`:
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision \
     --progress-file .claude-progress.json \
     --what "<전환한 접근법>" --why "<codex/라운드테이블 분석이 지목한 근본 원인>" \
     --alternatives "<버린 접근법과 사유>" --reversible no --scope escalation --source inline
   ```
5. 3회 소진 시 → L4로 에스컬레이트

**L3.5: TOO_BIG 문서 분할 (record-error exit 4 수신 시, 문서당 1회)**

L3 예산 소진 시 record-error가 자동 판정 (in_progress 문서 1개 + 미분할):
1. 부모 문서 + SPEC을 재독하여 2~5개 자식 문서(`docs/<부모스템>-part1.md`, ...) 작성 — **AC 합집합 = 부모 AC (누락 금지)**
2. README.md 문서 목록에 자식 추가
3. `shared-gate.sh doc-split record --parent <부모.md> --children <a.md,b.md,...> --progress-file .claude-progress.json` 실행 (부모 split 전환 + 자식 등록 + L1 리셋 원자 처리 — `--progress-file` 생략 시 다른 워크플로우의 progress를 오탐지할 수 있음)
4. 첫 자식 문서부터 구현 재개
5. 분할 불가(내용이 원자적) 또는 자식이 다시 L3 소진 시 → L4로 진행

**L4: 범위 축소 (1회)**

`rules/error-escalation-rules.md`의 범위 축소(L4) 절차를 따른다:
1. 기능을 최소 동작 버전으로 구현
2. `scopeReductions` 배열에 기록
3. `SCOPE_REDUCTIONS.md` 생성/업데이트
4. **결정 기록 (필수)** — `--scope escalation --source scope-reduction`:
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision \
     --progress-file .claude-progress.json \
     --what "<축소한 기능과 티켓 번호>" --why "<왜 이 최소 버전이 받아들일 만한지>" \
     --reversible yes --scope escalation --source scope-reduction
   ```
5. **핵심 경로(인증, CRUD 기본, 빌드)는 범위 축소 불가**
6. 범위 축소 후에도 실패 시 → L5로 에스컬레이트

**L5: 사용자 개입 요청**

선택지를 제시하여 사용자에게 개입 요청

**errorHistory 초기화 시점:**

- 품질 게이트 통과 시 → 전체 초기화
- 레벨 전환 시 → `record-error --reset-count`로 카운터 리셋
- codex 해결책으로 다른 에러 발생 시 → `currentError` 갱신

### Edit 도구 에러 처리

**Edit 실패 시 (old_string 불일치 등):**

1. 즉시 파일 다시 읽기 (`Read` 도구)
2. `old_string` 재확인 후 재시도
3. 최대 3회 재시도
4. 3회 실패 시 -> **안전한 Write 덮어쓰기**:
   - git이 있으므로 별도 백업 불필요 (`git diff`로 복구 가능)
   - `Write` 도구로 전체 파일 덮어쓰기
   - 즉시 빌드/테스트로 검증
   - 실패 시 `git restore --source=HEAD -- {파일}`로 해당 파일만 복구

**원칙:** Edit 실패는 즉시 해결 (다음 작업 진행 금지)

### 세션 중단 대비

**상태는 `.claude-progress.json`에 자동 저장됨:**

- 현재 진행 중인 문서명 (`currentDocument`)
- 완료된 문서 목록 (`documents[].status`)
- 현재 단계 (`phase`: implementing/testing/reviewing)

**재개 방법 (정상 중단):**

- `claude -c` 또는 `claude -r`로 세션 재개
- 세션 시작 복구 요약의 Next Steps부터 계속. 진행 파일은 통째로 읽지 않고 `jq '.handoff | del(.keyDecisions)' .claude-progress.json`처럼 키를 지정해 읽는다

### 프로세스 완전 종료 후 복구

**정전, 크래시 등으로 프로세스가 완전 종료된 경우:**

**`.claude-progress.json`으로 복구 가능:**
- `context`로 아키텍처/패턴 맥락 복구
- `documentSummaries`로 완료된 문서의 결정 사항 파악
- `completed` 문서들 스킵 (다시 구현 안 함)
- 생성된 파일 목록 확인 (`completedFiles`)
- `handoff`로 이전 iteration의 맥락 복구

**복구 불가능한 것:**
- `in_progress` 문서의 진행 중이던 작업 (처음부터 다시)
- codex 리뷰 상세 내용 (요약만 있음)

**재시작 방법:**

1. 새 Claude Code 세션 시작
2. `/implement-docs-auto <정의문서> <README>` 실행
3. Claude가 `.claude-progress.json` 파일 감지

**Claude 동작 규칙 (0단계에서):**

프로젝트 루트에 `.claude-progress.json` 파일이 존재하면:

1. 파일 읽기
2. `handoff` 필드를 최우선으로 확인 -> 이전 iteration 맥락 복구
3. `context.architecture`, `context.patterns`로 아키텍처 맥락 주입
4. `documentSummaries`로 각 완료 문서의 결정 사항 파악
5. `completed` 문서들 -> 스킵
6. `in_progress` 문서 -> **해당 문서 처음부터 다시** (맥락 있으므로 일관성 유지)

## TODO 완료 강제 (파일 기반)

### 진행 상황 파일

0단계의 `shared-gate.sh init --template implement`가 아래 키를 만들어 둡니다 — 이 문서는 그 키를 참조만 하고, 파일을 직접 작성하지 않습니다 (구조의 단일 출처는 `scripts/gates/init.sh`의 implement 템플릿):

| 키 | 용도 |
|----|------|
| `project` · `created` · `status` · `runId` | 실행 식별 (`runId`는 결정 기록 귀속에 쓰임) |
| `definitionDoc` · `readmePath` | EXTRA_INIT가 채우는 명령 고유 인수 |
| `documents[]` (`name` `status` `phase` `tickets`) | 문서별 구현 진행 |
| `dod` (`build_pass` `test_pass` `code_review_pass` `e2e_pass`) | 완주 조건 |
| `currentDocument` · `lastCommitSha` · `lastVerifiedAt` | 진행 커서 |
| `errorHistory` (`currentError` `attempts`) | 에러 에스컬레이션 |
| `completedFiles` · `context`(`architecture` `patterns`) · `documentSummaries` | 맥락 복구 |
| `decisionLog.enabled` | 결정 기록 fail-closed 대상 표시 |
| `handoff` | iteration 인계 |


**상태 전이:**

- `pending` -> `in_progress`: 해당 문서 구현 시작 시
- `in_progress` -> `completed`: 품질 게이트 + codex 리뷰 통과 시
- `in_progress` -> `split`: TOO_BIG 분할 시 (`record-error` exit 4 → `doc-split record` — 게이트가 전환, 모델 직접 세팅 금지)

**TOO_BIG 분할 필드 (doc-split 게이트가 기록):**

- 부모: `status: "split"`, `children: ["auth-part1.md", ...]`
- 자식: `{"name": "auth-part1.md", "status": "pending", "phase": null, "tickets": [], "splitDepth": 1, "parentDoc": "auth.md"}`
- `status=split` 문서는 완료 판정에서 제외된다 (자식 완료가 커버) — stop-hook이 자동 처리

**phase 값 (3단계):**

- `implementing`: 계획 수립 + 코드 작성 중
- `testing`: 품질 게이트 검증 중
- `reviewing`: codex 리뷰 중

**phase 전이 시점:**

- `implementing` -> `testing`: 코드 작성 완료 후
- `testing` -> `reviewing`: 품질 게이트 통과 후
- `testing` -> `implementing`: 품질 게이트 실패 시 (수정 필요)
- `reviewing` -> `completed`: 리뷰 통과 + 권장사항 처리 완료

### 강제 규칙

> `shared-rules.md`의 공통 강제 규칙 + 증거 기반 완료 선언 규칙을 따릅니다.

### 파일 저장 시점 (최소화)

**`.claude-progress.json` 업데이트 시점:**

| 시점 | 업데이트 내용 |
|------|--------------|
| 2단계 완료 | `context.architecture`, `context.patterns` (1회) |
| 문서 시작 | status -> `in_progress`, phase 설정 |
| phase 변경 | phase 값만 |
| 에러 발생 | errorHistory (3회 이상 반복 시만) |
| `/compact` 실행 | turnCount, lastCompactAt |
| 문서 완료 | status -> `completed`, completedFiles, `documentSummaries` 추가 |
| Iteration 종료 전 | `handoff` 필드 업데이트 |

**저장하지 않는 것:**
- 매 턴의 turnCount (메모리로만 관리)
- 1~2회차 에러 (L0 예산 소진 전까지는 저장 안 함)

### 체크포인트 (문서 완료 조건)

각 문서가 completed가 되려면 **모두 충족**:

1. 품질 게이트 통과 (빌드/타입/린트/테스트)
2. codex 리뷰 통과
3. 권장사항 처리 (Critical/High 전부, Medium/Low는 리뷰 3회 이내만)
4. `.claude-progress.json` 파일 업데이트

### Self-check (문서/티켓 완료 전 필수)

완료 선언 전 다음을 **순서대로** 실행:

1. 원래 요구사항(SPEC.md 또는 기획 문서) 다시 읽기
2. 구현이 요구사항을 충족하는지 항목별 대조
3. 빌드/테스트를 **지금** 실행 (이전 결과 재사용 금지) — `quality-gate` 서브커맨드가 결과를 `.claude-verification.json`에 자동 기록
4. 소프트 품질 차원은 `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-dimension <key> <result> "<evidence>"` 로 기록 (verification.json 직접 편집은 가드가 차단함)
5. `.claude-progress.json`의 dod 체크리스트 업데이트 (evidence 포함) — `build_pass`/`test_pass`는 quality-gate, `e2e_pass`는 e2e-gate가 자동 기록. `code_review_pass`만 리뷰 통과 시 jq로 직접 세팅 ("dod 키별 기록 주체" 표 참조)

**5개 중 하나라도 미완료면 완료 불가. 미충족 항목부터 해결.**

### Handoff (Iteration 종료 전 필수)

> `shared-rules.md`의 Handoff 업데이트 규칙을 따릅니다. progress 파일: `.claude-progress.json`

### 증거 기반 완료 선언

> `shared-rules.md`의 증거 기반 완료 선언 규칙을 따릅니다. 추가: Fresh Context Verification도 통과해야 완료.

## 컨텍스트 관리

> `shared-rules.md`의 컨텍스트 관리 + 외부 AI 자체 탐색 규칙을 따릅니다.

### 대용량 작업 시

문서가 10개 이상이거나 복잡한 프로젝트인 경우:

- `sonnet[1m]` 모델 사용 권장 (1백만 토큰 컨텍스트)
- 또는 모듈별로 새 세션에서 진행

## 4단계: 전체 검증

모든 문서 구현 완료 후 릴리즈 품질 검증 수행:

### 4.1 전체 빌드/테스트

1. **전체 빌드 재실행** - 모든 모듈 빌드 성공 확인
2. **전체 테스트 재실행** - 모든 테스트 통과 확인
3. **린트/포맷 전체 검사** - 코드 스타일 일관성 확인

### 4.1.5 E2E 테스트 검증

1. 기존 E2E 테스트 점검:
   - 누락된 핵심 시나리오 확인 → 추가
   - 실패 테스트 원인 분석 → 수정

2. E2E 실행:
```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh e2e-gate
```

3. 프레임워크 미감지 시: 이 시점에서 E2E 설정 + 테스트 작성 후 재실행.

### 4.1.6 Live App Testing

E2E 스크립트 테스트 완료 후, Claude가 직접 앱에 접속하여 사용자 플로우를 검증합니다.
스크립트 테스트가 잡지 못하는 런타임 버그와 UX 이슈를 탐지합니다.

```
Read ${CLAUDE_PLUGIN_ROOT}/skills/live-testing/SKILL.md
```

위 스킬의 절차를 순서대로 따릅니다:
1. Step 1: 프로젝트 타입 감지 (웹앱 / Flutter Mobile / API 서버)
2. Step 2: 앱 기동
3. Step 3: 핵심 user flow 테스트 (SPEC.md 또는 기획 문서 기반)
4. Step 4: Finding 보고
5. Step 4.5: LIVE-CRITICAL/HIGH 자동 수정 루프
6. Step 5: 앱 종료 + 정리

수정 사항이 있으면:
```bash
git add -A && git commit -m "[auto] Live 테스트 이슈 수정 완료"
```

### 4.2 보안 검토

1. **민감 정보 노출 확인**
   - .env 파일이 .gitignore에 포함되어 있는지
   - 하드코딩된 API 키, 비밀번호 없는지
   - 로그에 민감 정보 출력하지 않는지

2. **의존성 취약점 스캔**
   - `npm audit`, `go mod verify`, `pub outdated` 등

```bash
codex exec --skip-git-repo-check '## 보안 검토

### 프로젝트 구조
[주요 파일 목록]

### 환경 변수 처리
[.env 파일, 환경 변수 사용 패턴]

### 요청
비판적 시각으로 보안 문제점을 탐색해주세요.
'
```

### 4.3 문서화 확인

1. **README 완성도**
   - 프로젝트 설명, 설치 방법, 실행 방법
   - 환경 변수 설명

2. **환경 설정 가이드**
   - .env.example 존재 여부
   - 필수 환경 변수 목록

3. **API 문서** (해당시)

```bash
codex exec --skip-git-repo-check '## 문서화 검토

### 현재 README
[README 내용 요약]

### 프로젝트 구조
[주요 기능, 파일 구조]

### 요청
README에 추가해야 할 내용을 제시해주세요.
'
```

### 4.4 코드 정리

1. **디버그 코드 제거** - console.log, print 등
2. **주석 처리된 코드 정리**
3. **미사용 import 제거**
4. **불필요한 파일 정리**

```bash
codex exec --skip-git-repo-check '## 릴리즈 전 정리

### 코드 상태
[주요 파일 목록, 코드 스니펫]

### 요청
릴리즈 전 정리해야 할 항목을 비판적 시각으로 제시해주세요.
'
```

### 4.5 최종 검증

모든 정리 완료 후:

1. 빌드 재실행 -> 성공
2. 테스트 재실행 -> 전체 통과
3. 린트 재실행 -> 경고 없음
4. 결과 기록 — `quality-gate` 서브커맨드가 자동 기록, 소프트 품질 차원은 `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-dimension <key> <result> "<evidence>"` 사용 (verification.json 직접 편집은 가드가 차단함)
5. `.claude-progress.json`의 dod 체크리스트 최종 업데이트 — `build_pass`/`test_pass`(quality-gate)·`e2e_pass`(e2e-gate)는 자동 기록 확인만, `code_review_pass`는 최종 리뷰 통과 evidence와 함께 jq 세팅 확인

## 5단계: 완료 보고

**완료 조건**: 모든 문서 구현 + 전체 검증 통과 + codex 리뷰 통과 + dod 체크리스트 전체 checked

모든 작업 완료 시 **간결하게** 보고:

- 문서별 한 줄 요약 (생성된 파일 + 주요 결정사항)
- 전체 검증 결과 요약
- 처리된 권장사항 요약
- 외부 서비스 설정 안내 (API 키 등)

**Ralph Loop 완료:** 모든 조건 충족 시 `<promise>ALL_DOCS_VERIFIED</promise>` 출력

## 포기 방지 규칙 (강제)

**절대 금지:**

- "이 문제는 해결할 수 없습니다"
- "사용자가 직접 확인해주세요"
- "다른 접근법을 시도해보세요" (본인이 시도하지 않고)
- 중간에 사용자에게 넘기기

**강제 행동 (레벨별 에스컬레이션):**
- L0 즉시 수정 (3회) → L1 다른 방법 (3회) → L2 codex 분석 → L3 다른 접근법 (3회) → L4 범위 축소 → L5 사용자 개입
- 각 레벨에서 예산만큼 시도 후 다음 레벨로 자동 에스컬레이트
- 레벨 전환 시 `record-error --reset-count`로 카운터 리셋
- 범위 축소는 핵심 경로(인증, CRUD 기본, 빌드) 제외

**원칙:** L5(사용자 개입) 전까지 스스로 해결

## 사용자 개입 시점 (최소화)

### 교착 상태 처리 (레벨별)

- **L2 도달 시**: codex에게 교착 상태 근본 원인 분석 요청

```bash
codex exec --skip-git-repo-check '## 교착 상태 근본 원인 분석

L0-L1 총 6회 시도 후 해결 실패.

### 지적 내용
[핵심 지적 요약]

### 기존 시도 (L0: 즉시 수정 3회 + L1: 다른 방법 3회)
[시도한 해결책들]

### 해결 안 되는 이유 추정
[왜 안 되는지]

### 요청
근본 원인을 분석하고 완전히 다른 접근법을 제시해달라.
'
```

- **L3-L4**: 자동 처리 (codex 분석 기반 다른 접근법 + 범위 축소)
- **L5 도달 시**: 사용자에게 개입 요청

### 사용자 개입 필요

- L5 에스컬레이션 도달 (L0~L4 모든 시도 소진)
- 외부 서비스 API 키 입력 필요
- 보안 관련 결정 (민감 정보 처리 방식)

**주의**: 권장사항 진행 여부는 묻지 않음 - 자동으로 구현

## 외부 서비스 설정 필요시

- API 키는 환경설정 등 중앙화 후 작업 완료 후 안내
- 환경설정 필요시 마찬가지로 완료 후 같이 안내
