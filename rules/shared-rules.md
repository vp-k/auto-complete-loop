# 공통 규칙 (모든 스킬 적용)

## 검증 결과 기록 (필수)
모든 검증(빌드/테스트/린트) 결과는 `.claude-verification.json`에 기록되어야 합니다.
증거 없는 완료 선언은 금지입니다.
- 빌드/테스트/린트: `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh quality-gate` 실행 — 스크립트가 자동 기록
- 소프트 품질 차원(featureCompleteness/security/visualRegression 등): `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-dimension <key> <result> "<evidence>"` 로 기록
- **verification.json 직접 편집(Edit/Write/Bash 리다이렉트)은 가드가 차단함** — 반드시 위 서브커맨드를 사용 (읽기는 허용)

## DoD 확인
DoD의 단일 출처는 **progress 파일의 `dod` 체크리스트**입니다 (`.claude-*-progress.json`).
별도의 `DONE.md` 체크리스트 파일은 사용하지 않습니다 — 어떤 게이트도 그 파일을 읽지 않으므로
거기에 체크를 남겨도 완주 판정에 반영되지 않습니다.
- 항목 확인: `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh status`
- 키 추가: `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh add-dod-key <key> "<설명>"`
- 각 항목은 evidence 없이 checked=true 불가 (아래 "증거 기반 완료 선언" 참조)
- 게이트 결과(`.claude-verification.json`)와 `dod`가 모두 충족되어야 완주 promise 출력 가능

## Ralph Loop 모드
`.claude/ralph-loop.local.md`가 존재하면 Ralph Loop 모드입니다.
- 한 iteration에서 처리할 작업 단위를 최소화
- Iteration 종료 전 handoff 필드를 반드시 업데이트
- 모든 조건 충족 시에만 <promise> 태그를 출력
- Ralph Loop 파일 생성: `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh init-ralph <promise> <progress_file> [max_iter]`

## 테스트 범위 (반복 중에는 바꾼 부분만)

고치는 동안에는 바꾼 부분의 테스트만 돌린다. 전체 테스트는 단위를 닫을 때 한 번 돌린다.
반복마다 전체 스위트를 돌리면 같은 결과를 기다리는 데 시간 대부분을 쓴다.

| 시점 | 돌리는 것 |
|---|---|
| TDD의 Red, Green | 새로 쓴 테스트 파일 하나 |
| 실패를 고치는 동안 | 실패한 테스트 파일만. 빌드, 타입, 린트 실패면 그 명령 하나만 |
| 커밋 전, 리뷰 라운드 수정 뒤 | `quality-gate` 한 번. 빌드, 타입, 린트, 전체 테스트를 본다 |
| Self-check, Phase 4 검증 | 전체 빌드와 테스트 |

- 파일 하나도 `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh run-capped --name <이름> -- <명령>`으로 돌린다. 로그는 파일에 남는다.
- 파일 하나만 돌리는 명령의 예: `npx vitest run <파일>`, `npx jest <파일>`, `pytest <파일>`, `go test ./<패키지> -run <이름>`, `flutter test <파일>`.
- `quality-gate`가 실패하면 실패한 파일만 다시 돌려 고친다. 모두 통과하면 `quality-gate`를 한 번 더 돌린다.
- 원격 DB나 외부 서비스를 쓰는 통합 테스트도 같다. 바꾼 부분의 통합 테스트만 돌린다.
- 원격 DB 통합 테스트는 Red와 Green마다 돌리지 않는다. 기능이나 문서 하나를 닫을 때 한 번 돌린다.
- Red와 Green은 DB 없이 도는 테스트로 한다. DB를 거쳐야 보이는 동작은 기능을 닫을 때의 원격 DB 통합 테스트가 처음 확인한다.
- 예외는 원인이 SQL이나 엔진 동작에 있는 버그의 재현 테스트 하나다. 이 테스트는 Red부터 원격 DB에서 돌린다.
  - 해당하는 경우는 NULL이 낀 UNIQUE, 잠금, JSON, 정렬 규칙, 타임스탬프 기본값 같은 엔진 차이다.
  - 원격에서는 그 테스트 하나만 돌린다. Green 뒤에 코드를 더 바꾸지 않았으면 기능을 닫을 때 다시 돌리지 않는다.
  - 원인을 모르면 DB 없는 테스트로 먼저 재현해 본다. 재현되지 않을 때만 원격 DB로 간다.
  - mock이 버그를 흉내 내서 난 실패는 Red로 치지 않는다.

### DB 통합 테스트

- 프로젝트가 지정한 원격 테스트 DB의 실제 엔진에서 돌린다. 접속 정보는 gitignore된 `.env.test.local`에 있다.
- 로컬 Docker나 testcontainers로 DB를 띄우지 않는다. 개발 PC 메모리를 많이 먹는다. 프로젝트에 그 하네스가 이미 있어도 같다.
- mock, SQLite, in-memory로 대신하지 않는다. 엔진마다 NULL, 잠금, JSON 동작이 달라 실제 엔진이 실패할 테스트를 통과시킨다.
- 접속 정보가 없으면 DB 통합 테스트를 막힘으로 기록하고 사용자에게 묻는다. 로컬 컨테이너로 대신하지 않는다.
- 접속 URL과 비밀번호는 로그, 오류 메시지, 단언, 보고, 커밋에 넣지 않는다.
- 실행마다 고정 접두사와 난수로 이름 지은 새 데이터베이스를 만든다. DDL 전에 이름이 접두사 정규식에 맞는지 확인한다.
- 스키마는 실제 마이그레이션으로 넣는다. 끝나면 이번 실행이 만든 데이터베이스만 지운다.
- 원격 DB는 여러 세션이 같이 쓴다. DB 테스트 프로세스는 하나만 띄우고 연결 풀은 작게 잡는다.

## Self-check (완료 선언 전 필수)
1. 원래 요구사항 다시 읽기
2. 구현이 요구사항을 충족하는지 항목별 대조
3. 빌드/테스트를 **지금** 실행 (이전 결과 재사용 금지)
3.5. **E2E 테스트 실행** (phases.phase_2.e2e.applicable==true인 경우):
     - `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh e2e-gate --progress-file {PROGRESS_FILE}`
     - phases.phase_2.e2e.scenarios의 모든 시나리오 status=="completed" 확인
     - E2E 결과는 e2e-gate 스크립트가 `.claude-verification.json`의 `e2e` 필드에 자동 기록
4. 결과가 `.claude-verification.json`에 기록되었는지 확인 — 게이트 결과는 각 서브커맨드가 자동 기록하고, 소프트 품질 차원은 `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-dimension <key> <result> "<evidence>"` 로 기록 (직접 편집은 가드가 차단함)
5. 해당 progress 파일의 dod 체크리스트 업데이트 (evidence 포함)

## 이 파일에 없는 규칙 (분리된 규칙 파일)

아래 주제는 이 파일이 아니라 각 규칙 파일이 단일 출처다. 여기에 요약을 두지 않으므로 미리 읽지 않고, **로드 시점**에 아래 지시를 그대로 실행한다. 인용할 때도 해당 파일을 직접 가리킨다.

| 주제 | 로드 시점 → 지시 |
|------|------------------|
| 에러 레벨 분류, L0→L5 에스컬레이션 예산, L2+ 라운드테이블, TOO_BIG 분할, 범위 축소(L4) 절차, 막힘 패턴 | 첫 에러/게이트 실패를 처리하기 직전 → `Read ${CLAUDE_PLUGIN_ROOT}/rules/error-escalation-rules.md` |
| 프로젝트 규모 판정(Small/Medium/Large)과 규모별 활성화 항목 | 규모를 판정(pm-planning Step 0-1)하거나 규모 분기를 적용(doc-planning·phase-transition)하기 직전 → `Read ${CLAUDE_PLUGIN_ROOT}/rules/project-size-rules.md` |
| Phase 전이 조건·DoD evidence | full-auto 오케스트레이터가 시작 시 Read (`full-auto.md` "규칙 로드") |
| 오케스트레이터 전용 규칙(복구 감지, handoff-update, 컴팩션 트리거) | full-auto 오케스트레이터가 시작 시 Read (`full-auto.md` "규칙 로드"; plan-docs-full은 읽지 않는다) |
| 글쓰기 규칙. 보고에는 양식까지 전부 적용한다. 기획 문서, README, CHANGELOG, 커밋, PR 본문에는 문장 규칙과 AI 말투 금지를 적용한다 | 세션 시작 시 `hooks/session-start.sh`가 `rules/report-writing-rules.md` 본문을 자동 주입한다. 별도 Read 불필요. 규칙 변경은 그 파일에서만 |

## 의존성 관리 (패키지 설치)

의존성 추가/제거 시 반드시 **패키지 매니저 명령어**를 사용합니다. 의존성 파일 직접 편집은 금지입니다.

| 플랫폼 | 추가 명령어 | 제거 명령어 | 직접 편집 금지 파일 |
|--------|-----------|-----------|-----------------|
| Node.js | `npm install <pkg>` | `npm uninstall <pkg>` | `package.json` |
| Flutter | `flutter pub add <pkg>` | `flutter pub remove <pkg>` | `pubspec.yaml` |
| Python | `pip install <pkg>` 또는 `uv add <pkg>` | `pip uninstall <pkg>` | `requirements.txt`, `pyproject.toml` |
| Go | `go get <pkg>` | `go mod tidy` | `go.mod` |

**이유**: 패키지 매니저가 버전 해석, lock 파일 갱신, post-install 스크립트 실행을 자동 처리합니다.

**예외**: 패키지 매니저 명령어로 표현할 수 없는 의존성 구성(예: 버전 override, 복합 조건)에 한해 직접 편집 허용.

## 중간 커밋 정책

긴 자동화 실행 중 작업 손실을 방지하기 위해, 검증 통과된 수정 사항을 즉시 커밋합니다.

### 커밋 원칙
1. **검증 후 커밋**: 빌드/테스트(품질 게이트) 통과 후에만 커밋. 깨진 상태를 커밋하지 않음
2. **`[auto]` prefix**: 모든 자동 커밋 메시지는 `[auto]` prefix 사용
3. **`git add -A && git commit -m`**: 신규 생성 파일 포함을 보장 (`.gitignore` 규칙 준수)

### 커밋 시점 (스킬별)
| 스킬 | 커밋 시점 | 메시지 형식 |
|------|----------|-------------|
| implement-docs-auto | 문서 구현 완료 시 | `[auto] {문서명} 구현 완료 [US-X-###]` |
| code-review-loop | 라운드 수정 + 품질 게이트 통과 후 | `[auto] 코드 리뷰 Round {N} 수정 완료 [US-X-###]` |
| full-auto Phase 3 | 라운드 수정 + 품질 게이트 통과 후 | `[auto] Phase 3 코드 리뷰 Round {N} 수정 완료 [US-X-###]` |
| full-auto Phase 4 | Step 4-6.8 진입 시 (잔여 변경 전부 커밋 → 델타 리뷰) | `[auto] Phase 4 폴리싱 변경 커밋 (델타 리뷰 대상)` |
| full-auto Phase 4 design | 디자인 수정 + 품질 게이트 통과 후 | `[auto] Phase 4 디자인 폴리싱 완료` |

### 요구사항 ID (US-*) suffix 규칙

**원칙**: 기능 구현/수정 커밋은 메시지 말미에 관련 User Story ID를 `[US-F-###]` 또는 `[US-B-###]` 형식으로 포함한다. 이를 통해 RTM(Requirements Traceability Matrix)에서 코드 → 요구사항 역추적이 가능하다.

**형식**: `[auto] <내용> [US-X-###]` (여러 US 관련 시 `[US-F-001,US-B-003]` 처럼 쉼표 구분)

**예시**:
- `[auto] 로그인 API 구현 완료 [US-B-001]`
- `[auto] 대시보드 카드 레이아웃 구현 [US-F-003,US-F-004]`
- `[auto] 코드 리뷰 Round 2 수정 완료 [US-B-001]`

**면제 대상 (suffix 불필요)**:
- 프로젝트 스캐폴딩, 의존성/인프라 설정, E2E 프레임워크 설치
- 최종 검증/폴리싱 단계 (여러 US에 걸쳐 적용)
- `Directive:` 트레일러가 포함된 아키텍처 결정 커밋

**검증**: `hooks/bash-guards.sh`(검사 2)가 US-suffix 형식을 검증. `[auto]` prefix 커밋에서 suffix 누락 시 에러 반환. 면제 키워드(`스캐폴딩|scaffolding|infrastructure|E2E 프레임워크|최종 검증|폴리싱|polishing`) 포함 시 통과.

### Git 트레일러 (핵심 결정 시점만)

일반 커밋에는 트레일러 불필요. **다음 상황에서만** 커밋 메시지 본문 뒤에 트레일러를 추가:

| 상황 | 트레일러 | 예시 |
|------|----------|------|
| 스코프 축소 (L4) | `Scope-risk: reduced` | `Scope-risk: WebSocket→polling (L3 3회 실패)` |
| L2+ 에러 에스컬레이션 | `Rejected: <이전 접근법>` | `Rejected: prisma ORM (SQLite 호환 실패)` |
| 아키텍처 결정 (Phase 0-1) | `Directive: <결정>` | `Directive: monorepo with turborepo` |
| 라운드테이블 합의 | `Consensus: <합의 내용>` | `Consensus: REST over GraphQL (roundtable 7/9)` |

형식:
```
[auto] Phase 2 auth 모듈 구현 완료

Directive: JWT + refresh token rotation
Rejected: session-based auth (stateless 요구)
```

## 문서 우선순위 (충돌 해결 규칙)

여러 문서 간 내용이 충돌할 때 아래 우선순위로 해결한다. 상위가 하위를 override한다.

| 순위 | 문서 | 이유 |
|------|------|------|
| 1 | `docs/adr/*.md` (ADR) | 명시적 아키텍처 결정 — 최우선 |
| 2 | `docs/security-authn-authz.md` | 보안은 기능 설계를 제약한다 |
| 3 | `docs/SPEC.md` (API Contract) | 계약 우선 — 엔드포인트/스키마 |
| 4 | `docs/*.md` (기능별 문서) | 기능 상세 |
| 5 | `docs/error-policy.md` | 에러 응답 포맷/코드 체계 |
| 6 | `docs/logging-standard.md` | 관측성 세부 |
| 7 | `docs/DESIGN.md` (디자인 계약) | 시각 결정 — 색/간격/모서리/폰트/상태 표현 |
| 8 | `overview.md` 디자인 원칙 / UI 명세 | DESIGN.md 이전에 적힌 초안 |
| 9 | 기타 | 용어집/README 등 |

**적용 시점**:
- Phase 1 Doc Planning 중 2자 토론에서 문서 간 모순 발견 시 → 상위 문서 유지, 하위 문서 수정
- Phase 2 구현 중 문서가 상충할 때 → 상위 문서 기준 구현, 하위 문서 수정 후 재검증
- 충돌 해결 근거를 `phases.phase_X.conflictResolutions`에 기록

## 강제 규칙 (모든 스킬 공통)
1. **단일 in_progress**: 동시에 하나의 문서/단계만 `in_progress` 상태
2. **완료 전 진행 금지**: `in_progress` 작업이 `completed` 되기 전 다음 작업 시작 금지
3. **스킵 금지**: 어떤 이유로도 `pending` 작업을 건너뛰지 않음
4. **중간 종료 금지**: 모든 작업이 `completed` 될 때까지 종료하지 않음
5. **상태 파일 동기화**: 상태 변경 시 반드시 progress 파일 업데이트
6. **자동 전환**: 작업 완료 → 다음 작업으로 확인 없이 자동 진행
7. **질문 금지**: 명시적으로 허용된 시점 외에는 AskUserQuestion 사용 금지

## 컨텍스트 관리 (전략적 컴팩션)

### 컴팩션 원칙
- **구현 중 컴팩션 금지**: 코드 작성/수정 도중에는 `/compact` 실행하지 않음
- **논리적 경계에서만 실행**: 아래 시점에서 `/compact`를 권고. 모델은 `/compact`를 직접 실행할 수 없다 — 컴팩션은 사용자 명령 또는 Claude Code 자동 컴팩션으로만 일어나므로, 모델이 할 일은 그 전에 handoff·결정 기록을 마감하고 큰 단계를 새로 시작하지 않는 것이다
- **트리거는 사용률**: stop-hook이 컨텍스트 사용률(트랜스크립트 usage / 창 크기)이 임계(기본 60%) 이상이면 다음 프롬프트에 마감 리마인더를 덧붙인다 (턴 수 기준 없음, 상세는 orchestration-rules "컨텍스트 관리")
- **PreCompact 훅이 컨텍스트 요약 출력**: compact 요약에 현재 상태가 포함됨 (파일 수정 없음, handoff는 수동 업데이트 필요)

### `/compact` 권고 시점 (논리적 경계)
| 시점 | 설명 |
|------|------|
| Phase 전환 | Phase 0→1, 1→2 등 단계 전환 직전 |
| 마일스톤 완료 | 주요 문서/기능 구현 완료 후 |
| 작업 방향 전환 | 실패한 접근법 → 새 접근법 전환 시 |
| 리서치 → 구현 전환 | 조사/탐색 → 코드 작성 전환 시 |
| "prompt too long" 에러 | 즉시 사용자에게 `/compact` 요청 |

### 컴팩션 전 컨텍스트 출력 (PreCompact 훅)
PreCompact 훅이 progress 파일의 현재 상태를 stdout에 출력 → compact 요약에 포함됨.
**주의**: 이 훅은 progress 파일을 수정하지 않음. `/compact` 전에 handoff 필드를 수동 업데이트할 것.

### 컴팩션 후 복구 불가 시
- `/compact` 후에도 "prompt too long" 반복 시:
  1. 현재 진행 상황을 progress 파일에 저장
  2. handoff 필드 업데이트
  3. 세션을 자연스럽게 종료 (Stop Hook이 다음 iteration 자동 시작)

### 메모리 관리
- 각 작업 완료 시 해당 내용은 요약으로만 기억
- 이전 작업의 전체 코드/토론을 누적하지 않음
- 현재 작업에만 집중, 필요시 다른 파일은 다시 읽기

### 긴 파일 읽기 규칙 (컨텍스트 채움 방지)
compact 를 부르는 주범은 "긴 파일을 통째로 읽고, compact 뒤에 같은 파일을 또 읽는" 순환이다. 게이트 스크립트 출력은 이미 상한이 있으므로 남는 원인은 모델이 직접 하는 Read/cat 과 직접 테스트 실행이다.

| 대상 | 통째 읽기 대신 | 명령 |
|------|----------------|------|
| progress / verification JSON | 요약만 본다 | `shared-gate.sh status` |
| 결정 로그 | 최근 것만 본다 | `shared-gate.sh record-decision --list --last 5` |
| SPEC·설계 문서 (긴 .md) | 제목 좌표 → 해당 섹션만 | `shared-gate.sh doc-section --list`, `doc-section <US-ID\|제목>` 또는 Read `offset`/`limit` |
| 테스트 실행 | 전체 로그는 파일에, 컨텍스트에는 실패 줄·tail 만 | `shared-gate.sh run-capped -- <명령>` (게이트 경유 `quality-gate`/`acceptance-gate` 는 이미 상한 있음) |
| 테스트 로그·긴 텍스트 | 실패 줄만 | `grep -n -E 'FAIL\|Error' <파일> \| head -40` |

- 임계(`ACL_LARGE_READ_LINES`, 기본 300줄)를 넘는 파일을 `limit` 없이 Read 하거나 필터 없이 `cat` 하면 훅이 `context.read.large` 이벤트를 기록하고 대안을 안내한다(안내 문구가 모델에 보이는지는 Claude Code 버전에 따라 다르다. 이벤트 기록이 확실한 채널이다). 상한 없는 테스트 실행은 `context.run.uncapped` 로 기록된다. **차단하지 않는다** — 관측이 목적이며 session-start 가 누적치(3회 이상)를 다음 세션 경고로 주입한다.
- 같은 파일을 compact 후 다시 통째로 읽지 않는다. 처음 읽을 때 필요한 좌표(줄 번호·섹션 제목)를 handoff 에 남기고 그 구간만 다시 읽는다.

## Handoff 업데이트 (Iteration 종료 전 필수)

progress 파일의 `handoff` 필드를 반드시 업데이트합니다:

```json
"handoff": {
  "lastIteration": N,
  "completedInThisIteration": "이번 iteration에서 완료한 작업 요약",
  "nextSteps": "다음 iteration에서 바로 시작할 작업 + 필요한 맥락",
  "keyDecisions": ["이번 iteration에서 내린 설계 결정과 이유"],
  "warnings": "주의사항, 알려진 이슈, 기술 부채",
  "currentApproach": "현재 사용 중인 아키텍처/패턴/구조"
}
```

**Iteration 시작 시 handoff 읽기:**
1. progress 파일 로드
2. `handoff.nextSteps`를 최우선으로 확인 → 여기서 시작
3. `handoff.keyDecisions`로 이전 결정 맥락 복구
4. `handoff.warnings`로 주의사항 인지
5. `handoff.currentApproach`로 진행 구조 맥락 복구

**읽은 것을 어디까지 믿나 (v4.26.0)** — 이전 iteration이 남긴 기록은 종류에 따라 다르게 다룬다.

| 종류 | 다루는 법 | 이유 |
|------|-----------|------|
| 결정 (`keyDecisions`, 결정 로그) | **그대로 따른다.** 다시 따지지 않는다 | 이유와 함께 이미 기록됐다. 다시 고르면 같은 비교를 반복하고 결과만 흔들린다 |
| 결정을 바꿔야 할 새 사실 | `--supersedes`로 새 결정을 기록하고 따른다 | 말없이 다른 길로 가면 옛 결정이 살아 있는 것처럼 남는다 |
| 게이트 결과, "통과함", "고쳤음" 같은 자기신고 | **믿지 않는다.** 이번 iteration에서 다시 실행한다 | 그 뒤로 코드가 바뀌었을 수 있다. "이전 결과 재사용 금지"(Self-check 3번)와 같은 규칙이다 |
| `warnings`, `nextSteps` | 출발점으로 쓴다. 맞는지는 첫 실행으로 확인한다 | 작성 시점의 판단이지 현재 상태의 증거가 아니다 |

**handoff 갱신은 stop-hook이 검사한다** — 완주 선언 시 `handoff.lastIteration`이 방금 끝난 iteration과 다르면 차단된다.
`bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh handoff-update --next-steps "..."`로 갱신한다
(`--iteration`을 생략하면 Ralph frontmatter의 현재 iteration — stop-hook이 보는 값 — 이 자동으로 들어간다).

## 결정 기록 (단일 출처)

**이유 없는 결정은 잘못된 결정이다.** 어떤 결정을 어떤 이유로 내렸는지가 남지 않으면
다음 iteration·다음 세션·다음 사람이 같은 것을 다시 결정하고, 되돌리는 비용은 그때 발생한다.

### 원칙

1. **모든 결정에는 이유가 있어야 한다.** 사유 없이 내린 결정은 기록할 수 없고(스크립트가 거부),
   기록할 수 없는 결정은 내려서는 안 된다.
2. 기록 항목은 4가지다 — **무엇을(what) / 왜(why) / 무엇과 비교했나(alternatives) / 되돌릴 수 있나(reversible)**.
   되돌리기 비싼 결정(다른 US가 의존하게 되는 구조·공용 유틸·상태 관리 방식)은 `--reversible no`로 남긴다.
3. **기록 위치는 한 곳이다** — `.claude/acl-decisions.jsonl` (append-only, `record-decision`만 쓴다 —
   Edit/Write·Bash 경유 직접 쓰기는 훅이 차단한다. 이유 검사를 우회한 줄은 기록이 아니다).
   ADR·provenance 마커·`docs/CLARIFICATIONS.md`·`severityAdjustments`는 각자의 목적(구조 설명·출처 표시·질문 추적·심각도 근거)
   그대로 유지하되, **결정이 발생한 사실 자체는 반드시 이 로그에도 미러링**한다(`--source`로 원 채널 표시).
4. **실제로 내린 결정만 기록한다 (v4.31.0).** 결정이 없는 iteration은 기록하지 않는다.
   완주를 선언하는 iteration에만 1건이 필요하다. 그때 결정이 없었으면 `--none --why "<왜 없었는지>"`를 남긴다.
5. **뒤집은 결정은 옛 결정에 잇는다 (v4.26.0).** 로그는 고쳐 쓰지 않는다. 대신 새 결정에 `--supersedes D-NNNN`을 붙인다.
   `--why`에는 옛 결정의 전제 중 무엇이 틀렸는지를 쓴다. 이미 뒤집힌 결정을 다시 지정하면 거부되고, 최신 결정을 알려준다.
   `--list`와 PreCompact 요약에 `[superseded by D-xxxx]` 표시가 붙어, 다음 iteration이 죽은 결정을 이어받지 않는다.

### 사용법

```bash
# 결정 1건 기록 (why 필수 — 공백 제외 10자 미만이면 exit 1)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision \
  --what "인증을 JWT + refresh token으로 확정" \
  --why "세션 스토어 없이 수평 확장해야 하고 만료·갱신 규약이 SPEC AC-F-003에 이미 명시되어 있다" \
  --alternatives "서버 세션 쿠키(수평 확장 시 스토어 필요)" \
  --reversible no --scope planning --source adr

# 완주 iteration에 결정이 없었음
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision --none \
  --why "문서 오탈자 수정만 수행했고 설계·구현 선택지가 발생하지 않았다"

# 이전 결정을 뒤집음 (옛 결정 D-0003에 표시가 붙는다)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision \
  --what "캐시를 Redis에서 인메모리 LRU로 변경" \
  --why "D-0003은 다중 인스턴스 배포를 전제했으나 SPEC 확정본이 단일 인스턴스로 바뀌었다" \
  --supersedes D-0003 --scope implementation

# 조회 (기본은 이번 실행(runId)의 기록만 — 이전 실행까지 보려면 --all)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision --list --last 5
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision --list --all
```

| 옵션 | 값 | 의미 |
|------|-----|------|
| `--what` | 문자열 (필수) | 결정 내용 |
| `--why` | 문자열 (필수, 공백 제외 10자 이상) | 결정 이유. 없으면 기록 자체가 거부된다 |
| `--alternatives` | 문자열 (반복 가능) | 검토한 대안과 탈락 사유 |
| `--reversible` | `yes`(기본) \| `no` | 되돌리기 비용 |
| `--scope` | `interview` \| `planning` \| `implementation` \| `review` \| `escalation` \| `other` | 결정이 난 국면 |
| `--source` | `adr` \| `provenance` \| `clarification` \| `severity` \| `scope-reduction` \| `inline` | 원 채널 |
| `--phase` / `--iteration` | 문자열 / 정수 | 생략 시 ralph-loop·progress에서 자동 |
| `--supersedes` | `D-NNNN` | 이 결정이 뒤집는 이전 결정. 로그에 있는 `kind=decision`이고 아직 뒤집히지 않은 것만 받는다. `--none`과 함께 쓸 수 없다 |

기록되는 것: `.claude/acl-decisions.jsonl` 한 줄(JSON) + `decision.recorded` 이벤트 +
`handoff.keyDecisions`에 `"D-NNNN: <what> — <why>"` **append**(`--none`은 append하지 않음).
`--supersedes`를 주면 레코드에 `supersedes` 필드가 붙고, `keyDecisions`의 옛 항목 앞에 `[superseded by D-NNNN]`이 붙는다.
`assumption-review`의 교차 검증 건수에서도 뒤집힌 interview 결정은 빠진다.
각 줄에는 progress의 `runId`(init이 실행마다 발급)가 함께 박힌다 — **실행 식별자**다.

> `handoff-update --decision`은 `handoff.keyDecisions`에 **append**만 하는 하위호환 옵션이며
> 결정 로그에는 남지 않는다. 완주 검사를 통과시키는 것은 `record-decision`뿐이다.

### 강제

stop-hook이 완주 선언 시 **이번 iteration의 결정 기록이 0건이면 차단**한다
(progress에 `decisionLog.enabled`가 있는 워크플로우 — `init`으로 만든 모든 템플릿이 해당).
완주가 아닌 iteration에는 결정 기록을 독촉하지 않는다. handoff 미갱신만 다음 프롬프트에 알린다 (v4.31.0).

**실행 격리(runId)**: 검사는 iteration뿐 아니라 **현재 실행의 runId**로도 필터링한다. 이전 실행이
남긴 `.claude/acl-decisions.jsonl`의 옛 기록이 다음 실행의 검사를 대신 통과시키는 일이 없다
(progress에 `runId`가 없는 v4.20 이하 파일은 iteration만 보는 하위호환 경로). 완주에 성공하면
결정 로그도 progress·이벤트 로그와 함께 아카이브된다 — 같은 방어를 두 겹으로 둔다.

**assumption 교차 검증**: `assumption-review --status confirmed --count N`의 `N`은 자기신고가 아니라
이번 실행의 `record-decision --scope interview` 기록 건수와 대조되며, 다르면 exit 1이다.

어떤 지점에서 record-decision을 호출해야 하는지는 각 스킬/커맨드 문서에 지점별로 명시되어 있다.

## 외부 AI 자체 탐색 (codex 호출 시)
- codex에게 **파일 경로**를 전달하여 직접 읽도록 함
- Claude가 문서 내용을 요약/가공하여 프롬프트에 embed하지 않음 (요약 편향 방지)
- 코드 전체가 아닌 **핵심 부분만** 전달 (최대 100줄)
- 이전 토론 내용은 결론만 요약해서 전달

## 증거 기반 완료 선언 (필수)

**완료 선언 전 반드시 실행 결과 확인:**
- 빌드 성공 로그 (exit code 0 확인)
- 테스트 통과 로그 (PASSED 개수 확인)
- 린트 통과 로그
- `.claude-verification.json`에 기록 완료 (게이트 서브커맨드 자동 기록 + 소프트 차원은 `record-dimension` — 직접 편집은 가드가 차단함)
- progress 파일의 dod 체크리스트 전체 checked + evidence 포함

**금지 (실행 없이 선언):**
- "아마 통과할 것입니다"
- "테스트가 성공할 것입니다"
- 이전 실행 결과 재사용

**원칙:** evidence 없으면 checked=true 불가. 로그 없으면 완료 없음.

## 모델 라우팅 가이드

서브에이전트 또는 Agent 도구 사용 시 모델 선택 기준:

| 모델 | 용도 | 예시 |
|------|------|------|
| **Sonnet** | 메인 서브에이전트, 코드 구현, 멀티에이전트 오케스트레이션 | Explore, 코드 리뷰, 구현 에이전트 |
| **Opus** | 복잡한 아키텍처 결정, 심층 분석, 리서치 | Plan, 보안 분석, 근본 원인 분석 |

- **Haiku는 사용하지 않음**
- 모델 미지정 시 부모 세션의 모델을 상속
- Agent 도구의 `model` 파라미터로 지정: `"model": "sonnet"` 또는 `"model": "opus"`

### 서브에이전트 착수 지시 (v4.26.0)

서브에이전트는 이 세션의 규칙 파일을 읽지 않는다. 지시문에 적지 않은 규칙은 없는 규칙이다.
그래서 서브에이전트에게 일을 맡길 때는 지시문에 아래 세 가지를 문장으로 넣는다.

1. **기준은 지시문에 적힌 것이 전부다.** 무엇이 되면 끝인지 지시문에 쓴다. 서브에이전트는 거기에 게이트, 승인, 리뷰 라운드를 덧붙이지 않는다. 기준을 정하는 것은 오케스트레이터다.
2. **사용자에게 묻지 않는다.** 되돌릴 수 있는 선택은 직접 하고 무엇을 왜 골랐는지 보고에 적는다. 배포, 데이터 삭제, 공유 브랜치 force-push, 외부 전송처럼 되돌릴 수 없는 것을 만나면 멈추고 오케스트레이터에게 보고한다.
3. **증거는 명령과 그 출력이다.** "확인했다"나 "통과한다"는 증거가 아니다. 실행한 명령, 종료 코드, 핵심 출력 줄을 보고에 넣게 한다. 확인하지 못한 것은 보고 끝에 한 줄로 적게 한다.

v4.27.0부터 SubagentStart 훅이 같은 세 항목을 ACL 활성 프로젝트의 서브에이전트에 자동 주입한다. 서브에이전트에게 보이는 본문은 `rules/subagent-briefing.md`가 단일 출처다.
주입이 서브에이전트 모델에 보이는 것은 카나리아 실행으로 확인했다. 근거는 `docs/notes/v4.27.0.md`의 근거 숫자 절에 있다.
그래서 ACL 활성 프로젝트의 Claude 서브에이전트에게는 세 항목을 지시문에 다시 옮겨 적지 않아도 된다.
훅이 대신할 수 없는 것은 지시문에 반드시 쓴다. 무엇이 되면 끝인지와 출력 형식이다. 훅은 작업마다 다른 이 내용을 모른다.
아래 경우에는 훅이 돌지 않거나 확인되지 않았다. 이때는 세 항목도 지시문에 넣는다.

| 경우 | 이유 |
|------|------|
| ralph-loop 파일이나 progress 파일이 아직 없을 때 | 훅이 ACL 비활성으로 보고 아무것도 넣지 않는다 |
| jq가 없을 때 | 훅이 조용히 건너뛴다 |
| codex 같은 외부 CLI 리뷰어 | Claude Code 서브에이전트가 아니다 |
| 팀 모드 팀원 | 훅이 발화하는지 확인하지 않았다 |

사용자 질문은 오케스트레이터만 한다. 허용된 시점은 `rules/orchestration-rules.md`의 "사용자 개입 시점"이다.
서브에이전트가 보고한 통과 주장도 자기신고다. 위 Handoff 절의 "읽은 것을 어디까지 믿나" 표대로 다룬다.
