# 오케스트레이션 공통 규칙

이 파일은 full-auto 계열 오케스트레이터(`full-auto`, `full-auto-teams` 등)의 공통 규칙입니다.
각 오케스트레이터가 `Read`로 로드하며, 커맨드별 차별화 항목은 `{파라미터}`로 표시합니다.

## 파라미터 (오케스트레이터에서 정의)

| 파라미터 | 설명 | full-auto | full-auto-teams |
|----------|------|-----------|-----------------|
| `{PROMISE_TAG}` | Ralph Loop 완료 promise | FULL_AUTO_COMPLETE | FULL_AUTO_TEAMS_COMPLETE |
| `{PROGRESS_FILE}` | 진행 상태 파일 | .claude-full-auto-progress.json | .claude-full-auto-teams-progress.json |
| `{PHASE_3_SKILL}` | Phase 3 스킬 파일 | skills/code-review/SKILL.md | skills/team-code-review/SKILL.md |

## Ralph Loop 자동 설정 (최우선 실행)

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh init-ralph "{PROMISE_TAG}" "{PROGRESS_FILE}"
```

### 추가 완료 조건 (ralph-loop-setup §5 조건 3)

> **완료 조건의 단일 출처는 `templates/ralph-loop-setup.md` §5**입니다 — steps/dod 완료(조건 1·2),
> **handoff 갱신(조건 4)**, **이번 iteration의 결정 기록(조건 5)**, 직전 확인(조건 6)은 거기에만 적습니다.
> 이 절은 그 §5 **조건 3("명령 문서의 추가 완료 조건")**에 해당하는 full-auto 계열 고유 항목만 정의합니다.

`<promise>{PROMISE_TAG}</promise>` 발행 전, §5의 6개 조건에 더해 아래가 모두 참이어야 합니다:

1. `.claude-verification.json`의 모든 검증 항목이 통과:
   - build/typeCheck/lint/test: `exitCode: 0`
   - secretScan/artifactCheck/designPolish/functionalFlow/integrationSmoke 등 result 기반 게이트: `result: "pass"` 또는 `"skip"` 또는 `"warn"` 또는 `"soft_fail"` (**`fail`은 하드 차단** — 특히 functionalFlow/integrationSmoke가 fail이면 완주 불가. `page-render-check` non-strict의 `soft_fail` 기록은 허용됨)
   - **smokeCheck**: `result: "pass"` 또는 `result: "skip"` (**`soft_fail`은 stop-hook이 `fail`로 처리** — `soft_fail`과 `fail` 모두 불합격, 서버가 기동되지 않으면 완주 불가)
     - `skip`은 start 스크립트가 없는 프로젝트(라이브러리, CLI, serverless)에서 smoke-check가 기록. **키 부재**(smoke-check 자체가 실행되지 않은 워크플로우)도 차단하지 않음 — smokeCheck는 기록된 경우에만 강제된다
     - `soft_fail`(서버 기동 실패) 및 `fail`(--strict 모드 하드 실패)은 반드시 해결 후 `pass`로 전환해야 함
     - 서버 기동 판정 기준은 **"HTTP 응답 존재"** — 404 응답도 서버 기동으로 인정. SPEC의 부정 케이스 줄(4xx 기대 테스트)은 엔드포인트 검증 대상에서 제외됨
     - Phase 4에서는 `runtime-gate`가 서버 1회 기동으로 smoke 3종(smoke-check + integration-smoke + functional-flow)을 통합 실행
   - **하드 게이트 키** (stop-hook이 워크플로우별로 fail-closed로 요구 — **기록 없음 = 미실행 = 불합격**):
     - full-auto 계열: `specCompleteness` / `clarificationGate` / `docCompleteness`(pass) + `liveTesting` / `layerCoverage` / `docCodeCheck` / `serviceTestCheck`(pass|skip) + `codeReviewFindings`(pass) + `acceptanceTests`(pass — `acceptance-gate` 실행 결과)
     - plan-docs-full 계열: `specCompleteness` / `clarificationGate` / `docCompleteness` / `specToTests` / `acceptanceFreeze` (모두 pass — `acceptanceFreeze`는 `acceptance-freeze` 실행 결과)
     — 각 키는 대응 게이트 서브커맨드 실행 결과로만 기록된다 (모델 직접 기록 금지)
   - **명확화 게이트 재실행** (Phase 4 Step 4-6.6): `clarification-gate`를 다시 실행해 구현 Phase가 `docs/CLARIFICATIONS.md`에 남긴 [NEEDS-CLARIFICATION] 잔존을 재기록 — Phase 1의 옛 pass 기록으로 완주하는 공백 차단
   - **인수 테스트 flaky**: `acceptanceTests`가 `soft_fail`(1회차 red·2회차 green)이면 pass가 아니다 — 비결정성을 제거한 뒤 재실행해 1회차 green을 받아야 한다
   - **통합 검증 게이트** (Phase 4 Step 4-6.5에서 실행, 모두 exit 0이어야 함):
     - `placeholder-check`: TODO/placeholder/FIXME 잔존 0건
     - `external-service-check`: SPEC.md 명시 외부 서비스의 SDK/config 존재
     - `service-test-check`: `hasBackend=true` 시 서비스/라우트 테스트 파일 존재
     - `integration-smoke`: `hasFrontend+hasBackend` 시 연동 검증 (API URL, CORS, 서버 기동) 통과
2. 구현 품질 게이트 확인:
   - `implementation-depth`: 소스 stub 5건 미만 (SOFT — 5건 이상이면 수정 권장)
   - `functional-flow`: smoke 스크립트 통과 (존재 시, SKIP 허용)
   - `test-quality`: assertion 비율 ≥ 70%, skip 비율 ≤ 20% (SOFT)

### 게이트 등급 — 무엇이 진짜 차단인가

| 등급 | 강제 주체 | 항목 | 실패 시 |
|------|----------|------|---------|
| **훅 강제 (하드)** | stop-hook (fail-closed) | build/typeCheck/lint/test, **functionalFlow/integrationSmoke (`fail` 시 하드 차단)**, smokeCheck(`soft_fail`=fail), **secretScan(`fail` 차단)**, specCompleteness, clarificationGate, docCompleteness, liveTesting, layerCoverage, codeReviewFindings — 워크플로우 스코프 키: **specToTests(plan-docs-full 전용)**, **docCodeCheck/serviceTestCheck(full-auto 전용)**, **acceptanceTests(full-auto 계열 — `skip`은 미통과, `tests/acceptance/` 필수, `pass`만 인정)**, acceptanceFreeze(plan-docs-full 계열) | 완주(promise 출력) 불가 — 해결 전까지 iteration 반복 |
| **훅 강제 (하드)** | protect-files-guard | 동결된 `tests/acceptance/**` — `acceptance-freeze` 이후 Edit/Write 차단 (우회 수정도 `acceptance-gate` 해시 무결성이 감지) | 수정 시도 자체가 차단. 변경은 사용자 승인 → `acceptance-unlock --approved-by-user --reason "<사유>"`(토큰 발급, 가드가 SPEC.md·tests/acceptance/** 한시 허용) → 수정 → `acceptance-freeze --approved-by-user`(토큰 소비)로만 가능. 토큰 잔존 시 acceptance-gate FAIL + stop-hook 완주 차단 |
| **게이트 기록 (전이 차단)** | shared-gate.sh 서브커맨드 | live-testing-gate, layer-coverage, code-review-findings, runtime-gate, e2e-gate, spec-completeness, clarification-gate, doc-completeness, placeholder-check, external-service-check, service-test-check, acceptance-freeze, acceptance-gate, secret-scan(HARD) | 해당 스텝/Phase 전이 차단. 결과는 스크립트가 verification.json에 기록 — **모델 직접 기록 금지** |
| **자문 (SOFT)** | 경고만 출력 | implementation-depth(5건 미만 WARN), test-quality, page-render-check(non-strict — `soft_fail`로 기록, 차단 없음), artifact-check(`soft_fail` 기록), visualRegression | WARN 출력 후 진행 가능 (수정 권장). **SOFT→HARD 자동 승격은 implementation-depth · test-quality에만 적용**: 연속 2회 실패(직전 fail/warn 포함) 시 HARD로 승격되어 exit 1, pass가 나오면 warn 등급으로 복귀. 단 test-quality의 "테스트 0건" warn은 승격 대상에서 제외. page-render-check(non-strict)/artifact-check/visualRegression은 승격 없음 |

어떤 오버라이드도 "훅 강제" 등급을 우회할 수 없다.

### Iteration 단위 작업 규칙
- 한 iteration에서 **한 Phase의 일부 작업**만 처리
- Phase 0/1: 1~2개 문서 처리
- Phase 2: 1~2개 문서 또는 3~5개 티켓
- Phase 3: 1 리뷰 라운드 (커맨드별 상세는 오케스트레이터 파일 참조)
- Phase 4: 두 그룹으로 분할 가능 — Group A(Step 4-1~4-4), Group B(Step 4-5~4-7)
- 처리 완료 후 진행 상태를 파일에 저장하고 세션을 자연스럽게 종료
- Stop Hook이 완료 조건 미달을 감지하면 자동으로 다음 iteration 시작

## 토큰 절약 스크립트 활용

```bash
# Progress 초기화
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh init "프로젝트명" "요구사항" --progress-file {PROGRESS_FILE}
# 현재 상태 확인
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh status --progress-file {PROGRESS_FILE}
# Phase 전이
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh update-phase phase_N completed --progress-file {PROGRESS_FILE}
# 품질 게이트/시크릿/아티팩트/스모크/E2E/에러기록/문서일관성/문서코드체크/디자인폴리싱
# → shared-gate.sh의 각 서브커맨드 사용

# 구현 품질 게이트 (Phase 2 문서 완료 후 + Phase 4에서 실행)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh implementation-depth --progress-file {PROGRESS_FILE}
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh test-quality --progress-file {PROGRESS_FILE}
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh functional-flow --progress-file {PROGRESS_FILE}
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh page-render-check --progress-file {PROGRESS_FILE}

# 컨텍스트 절약 읽기 (shared-rules "긴 파일 읽기 규칙")
# SPEC/설계 문서의 제목 좌표만 → 필요한 US 섹션만 (긴 문서 통째 Read 금지)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh doc-section --list
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh doc-section US-B-001
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh doc-section --file docs/DESIGN.md "색상"
# 게이트 밖에서 테스트를 직접 돌릴 때: 전체 로그는 .claude/acl-logs/, 컨텍스트에는 종료코드·실패 줄·tail 만
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh run-capped --name us-b-001 -- bash tests/acceptance/us-b-001-login.sh
# 인자 1개면 셸 문자열(bash -c), 2개 이상이면 인용·글롭을 보존해 그대로 실행한다
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh run-capped -- 'npm test 2>&1'
```

## 구현 품질 게이트 실행 시점

| 게이트 | Phase 2 (문서별) | Phase 4 |
|--------|-----------------|---------|
| `implementation-depth` | 각 문서 구현 완료 후 | Step 4-1.7 |
| `functional-flow` | — (smoke 스크립트 없을 수 있음) | Step 4-6 (`runtime-gate`에 통합 실행) |
| `test-quality` | — | Step 4-1.9 |
| `page-render-check` | — | Step 4-5 (hasFrontend=true 시) |

**Phase 2 규칙**: 문서 구현 완료 후 `implementation-depth` 실행. 5건 이상이면 즉시 수정 후 재실행 (다음 문서로 넘어가지 않음).

**Phase 2 smoke 검증**: `tests/api-smoke.sh` 존재 시, 해당 문서의 API 엔드포인트를 서버 시작 후 curl로 검증. 응답이 빈 객체/빈 배열이면 수정 필요.

**Phase 4 규칙**: Step 4-1 (quality-gate) 직후 Step 4-1.7/4-1.8/4-1.9 순서로 실행. SOFT gate이므로 WARN은 진행 가능, FAIL은 수정 필요.

**SOFT→HARD 승격**: `implementation-depth` · `test-quality` 두 게이트만 **연속 2회 실패(직전 fail/warn 포함) 시 HARD로 자동 승격되어 exit 1** — pass가 나오면 warn 등급으로 복귀한다. 즉 SOFT 실패를 방치한 채 재실행만 반복할 수 없다. 예외: test-quality의 "테스트 0건(no tests)" warn은 승격 대상이 아니다. `page-render-check`(non-strict)는 승격 없이 `soft_fail`만 기록한다.

## 복구 감지 (0단계 전 실행)

먼저 `Read ${CLAUDE_PLUGIN_ROOT}/rules/shared-rules.md`를 실행하여 공통 규칙을 로드합니다.

스킬 시작 시 `{PROGRESS_FILE}` 파일 확인:

**파일이 존재하는 경우 (재시작):**
```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh recover --progress-file {PROGRESS_FILE}
```
스크립트가 자동으로 현재 Phase, handoff 정보, 미완료 DoD, 다음 행동을 출력합니다.
출력된 `Next Steps`를 따라 재개합니다. 결정은 최근 5건만 보입니다. 이전 결정은 `record-decision --list --last 20`으로 봅니다. 진행 파일은 통째로 Read하지 않습니다.
(커맨드별 Phase 3 특화 처리는 오케스트레이터 참조)

**파일이 없는 경우 (신규):**
- Phase 0부터 정상 시작

## Handoff (Iteration 종료 전 필수)

> handoff 필드 구조와 읽기 절차는 shared-rules.md 참조. 아래는 오케스트레이터의 스크립트 기반 일괄 갱신 방법:

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh handoff-update \
  --progress-file {PROGRESS_FILE} \
  --phase "phase_2" \
  --completed "Phase 2: auth.md, user-profile.md 구현 완료" \
  --next-steps "Phase 2: post.md 구현 시작" \
  --warnings "rate limiting 미구현" \
  --approach ""
```

**필수 옵션**: `--next-steps` (최소 이것만 있어도 동작). 다음 단계는 한 줄로 쓴다.
**선택 옵션**: `--phase`, `--completed`, `--iteration`, `--warnings`, `--approach`
`--completed`는 생략해도 된다. 생략하면 직전 handoff 이후의 커밋 제목으로 채운다 (v4.31.0). 한 일을 다시 요약해 쓰지 않는다.
`--iteration`은 **생략**한다 — Ralph frontmatter의 현재 iteration이 자동으로 들어가고, 그 값이 stop-hook이 검사하는 값과 같은 출처다.

> `handoff-update --decision`은 하위호환으로 남아 있으며 `keyDecisions`에 **append**한다(치환 아님).
> 다만 이것으로는 결정 로그(`.claude/acl-decisions.jsonl`)에 아무것도 남지 않아 stop-hook의
> "이번 iteration 결정 기록" 검사를 통과하지 못한다. **결정을 남기는 경로는 아래 `record-decision`뿐**이다
> — 이유(`--why`) 검사·append-only 로그·keyDecisions append를 함께 수행한다.
> 규칙은 shared-rules.md "결정 기록 (단일 출처)" 참조.

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision \
  --progress-file {PROGRESS_FILE} \
  --what "JWT + refresh token 방식 확정" \
  --why "세션 스토어 없이 수평 확장해야 하고 만료·갱신 규약이 SPEC에 이미 명시되어 있다" \
  --alternatives "서버 세션 쿠키" --reversible no --scope planning --source adr
```

**Iteration 종료 체크리스트:**
1. `handoff-update --next-steps "<다음 단계 한 줄>"` 실행 (stop-hook이 `handoff.lastIteration`을 검사 — `--iteration` 생략 시 frontmatter 값 자동)
2. 이번 iteration에 실제로 내린 결정이 있을 때만 `record-decision`으로 남긴다. 결정이 없는 iteration은 기록하지 않는다 (v4.31.0).
3. 완주를 선언하는 iteration에는 결정 기록이 1건 있어야 한다. 없으면 `record-decision --none --why "<왜 없었는지>"`를 남긴다. stop-hook이 완주 시점에 이것을 검사한다.

## 컨텍스트 관리 (Prompt Too Long 방지)

> 상세 컴팩션 원칙/시점/복구 절차는 shared-rules.md 참조. 아래는 오케스트레이터 추가 트리거:

| 조건 | 트리거 |
|------|--------|
| stop-hook 리마인더 "컨텍스트 사용률 N% ≥ 임계" 수신 | 현재 논리 단위 마무리 → `handoff-update` (실제 결정이 있으면 `record-decision`) → 응답 끝에 사용자 `/compact` 권고 (모델은 `/compact`를 직접 실행할 수 없다. 컴팩션은 Claude Code가 자동 수행하며, 리마인더의 목적은 그 전에 마감을 끝내는 것) |
| 문서 완료 후 | 직전 iteration에 사용률 리마인더가 있었으면 다음 문서 시작 전 `/compact` 권고. 리마인더가 없었으면 그대로 진행 (턴 수 기준 컴팩션은 v4.24.0에서 폐지) |

**사용률 계측 (v4.24.0)**: stop-hook이 매 iteration 트랜스크립트의 `usage`(input + cache_read + cache_creation)를 창 크기로 나눠 사용률을 계산하고 `.claude/acl-events.jsonl`에 `context.usage` 이벤트로 남긴다. 창 크기는 statusline 브리지 실측값 > `ACL_CONTEXT_WINDOW` > 200000(기본) 순으로 정한다. 임계는 `ACL_COMPACT_THRESHOLD_PCT`(기본 60). 브리지가 없으면 1M 세션도 200K로 계산되어 일찍 울린다 — 이는 의도된 fail-safe이며, 리마인더 본문의 `statusline-setup --apply` 안내로 해소한다.

## 사용자 개입 시점 (최소화)

**허용된 질문 시점 (Phase 0에서만):** 프로젝트 계획 승인/수정
**예외적 허용:** L5 에스컬레이션 도달, 외부 서비스 API 키 입력 필요
**금지된 질문:** "다음 Phase로 진행할까요?" 등 확인성 질문

## 강제 규칙 (오케스트레이터 전용 — 절대 위반 금지)

> 공통 강제 규칙(1~7)은 shared-rules.md 참조

8. **자체 탐색**: codex 호출 규약은 shared-rules.md "외부 AI 자체 탐색 (codex 호출 시)" 참조
9. **handoff 필수, 결정은 실제로 내렸을 때만**: 매 iteration 종료 시 handoff를 갱신한다(`--iteration`은 생략 — frontmatter 자동). 결정은 실제로 내린 것만 `record-decision`으로 남긴다. 완주 iteration에 결정이 없으면 `--none --why`를 남긴다. 둘 다 stop-hook이 완주 시점에 fail-closed로 검사한다.
10. **스크립트 우선**: 구조적/기계적 검사는 `shared-gate.sh`로 먼저 실행

## 포기 방지 규칙 (강제)

L0→L5 에스컬레이션 사다리와 범위 축소 예외는 `${CLAUDE_PLUGIN_ROOT}/rules/error-escalation-rules.md`("포기 방지")를 단일 출처로 따른다.

**오케스트레이터 추가 원칙:** 모든 Phase가 `completed` 될 때까지 멈추지 않는다 (L5 도달 전 자체 해결).
