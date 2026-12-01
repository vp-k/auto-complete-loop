---
description: "PM Planning + Doc Planning end-to-end. One-line requirement → overview.md + all planning docs + SPEC + smoke scripts + frozen acceptance tests, with 6 strict gates"
argument-hint: <요구사항 (자연어)>
---

# Plan Docs Full: 한 줄 요구사항 → 임의 판단 없는 기획문서 (오케스트레이터)

한 줄 요구사항으로 **PM Planning(Phase 0) + Doc Planning(Phase 1)**을 자동 수행해, **구현자가 추가 판단 없이 코딩 가능한** 수준의 기획 산출물을 생성합니다.

`full-auto`의 Phase 0~1만 추출한 형태입니다. Phase 2(구현)부터는 별도로 `/full-auto --start-phase 2` 또는 `/implement-docs-auto`로 실행하세요.

**역할 분담** (모드별):
- **codex** (기본): Claude = PM, codex-cli = 기획 토론 상대
- **solo**: Claude = PM + 자기 토론 (외부 AI 불필요)
- **teams**: Claude(리드) + Agent Teams 병렬 검토
- **dual**: Claude + codex 1차 + codex 2차 3자 토론 (codex-cli 두 번 독립 호출)

**핵심 원칙**:
- Phase 0에서만 사용자 질문 (overview.md 승인 + Critical 잔존 시 결정 위임)
- MVP 금지, 릴리즈 수준 기획
- **게이트 7종이 모두 PASS해야 promise 발행** (임의 판단 자동 차단)
- **인수 테스트 선작성+동결**: SPEC의 AC로부터 실행 가능한 인수 테스트를 만들어 해시 동결 — 구현 Phase는 이 테스트를 수정할 수 없음
- 스크립트로 토큰 절약

## 파라미터 (모드별)

| 파라미터 | codex (기본) | solo | teams | dual |
|----------|-------------|------|-------|--------|
| PROMISE_TAG | `PLAN_DOCS_FULL_COMPLETE` | `PLAN_DOCS_FULL_COMPLETE` | `PLAN_DOCS_FULL_TEAMS_COMPLETE` | `PLAN_DOCS_FULL_DUAL_COMPLETE` |
| PROGRESS_FILE | `.claude-plan-docs-full-progress.json` | `.claude-plan-docs-full-progress.json` | `.claude-plan-docs-full-teams-progress.json` | `.claude-plan-docs-full-dual-progress.json` |
| PHASE_1_SKILL | `skills/doc-planning/SKILL.md` | `skills/doc-planning/SKILL.md` | `skills/doc-planning/SKILL.md` | `skills/doc-planning/SKILL.md` |
| REVIEW_MODE | `codex` | `solo` | `teams` | `dual` |

`--mode` 미지정 시 codex 모드를 사용합니다.

PHASE_1_SKILL은 모든 모드가 **동일한 통합 스킬**이며, 모드 차이는 그 스킬 안의 `{REVIEW_MODE}` 분기 두 곳(Step 1-2 검토자, Step 1-6 아키텍처 리뷰)으로만 나타납니다 — Step 1-9의 게이트 5종(provenance-gate, clarification-gate, doc-consistency, acceptance-freeze, 표준 문서 존재 검증)은 모드와 무관하게 동일합니다.

## 인수

- `$ARGUMENTS`: 자연어 요구사항 (예: "학생들이 일일 학습 목표를 등록하고 달성률을 보는 웹 대시보드")
- `--mode <solo|codex|teams|dual>` (선택, 기본: codex)
  - `codex`: Claude + codex-cli 2자 토론
  - `solo`: Claude 단독 다관점 토론 (외부 AI 불필요)
  - `teams`: Agent Teams 병렬 검토 (`CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` 필요)
  - `dual`: Claude + codex 1차 + codex 2차 3자 토론 (codex-cli 두 번 독립 호출)

## 아키텍처: 오케스트레이터 + Phase 스킬 재사용

```
이 파일 (오케스트레이터) — Ralph Loop, Phase 전이, Progress 관리, 게이트 호출 소유
    ↓ Read로 Phase별 스킬 로드 (코드 중복 없음)
    ├── skills/pm-planning/SKILL.md        (Phase 0 — 기존 재사용)
    └── {PHASE_1_SKILL}                    (Phase 1 — 모드별 스킬 재사용)

→ [게이트 7종 — 모두 PASS여야 promise 발행]
   0. spec-completeness    (HARD_FAIL: 필수 섹션 + 핵심 섹션 TBD 0건 + 4차원(Goal/Constraints/SC/Context) 검사)
   0.5 provenance-gate     (HARD_FAIL: SPEC 핵심 섹션 출처 마커 — user-fact/repo-fact/assumption/blocker)
   1. doc-completeness     (HARD_FAIL: API 블록 정량 임계값)
   2. doc-consistency      (WARN: 모델/엔드포인트/네이밍 교차 검증)
   3. definition-conflict  (SOFT_FAIL: Non-Goals 침범 탐지 + Claude 판정 기록)
   4. spec-to-tests        (HARD_FAIL: SPEC ↔ smoke 1:1 매핑)
   5. acceptance-freeze    (HARD_FAIL: tests/acceptance/ 해시 동결 — run.sh 필수, 구현 Phase 수정 불가)

→ <promise>{PROMISE_TAG}</promise>
```

**단일 소스 원칙**: Phase 0/1 로직은 기존 스킬 그대로 사용. 이 파일은 오케스트레이션 + 신규 게이트 호출만 담당.

## --mode 처리

`$ARGUMENTS`에서 `--mode <value>`를 감지하면:

1. `$ARGUMENTS`에서 `--mode <value>` 부분을 제거하여 순수 요구사항만 추출
2. value 검증: `solo`, `codex`, `teams`, `dual` 중 하나
3. 위 "파라미터" 테이블에서 해당 모드의 값을 적용
4. **teams 모드 전제 조건**: `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` 환경 변수 확인
   - 미설정 시: `~/.claude/settings.json`에 자동 추가 후 새 세션 안내 및 중단
5. **dual 모드 전제 조건**: `codex` CLI 존재 확인 (`bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh check-tools`)
   - 미설치 시: codex 모드로 자동 폴백 + 경고 출력
6. `--mode` 미지정 시 기본값 `codex` 적용

## 공통 규칙 로드

```
Read ${CLAUDE_PLUGIN_ROOT}/rules/shared-rules.md
```

## Ralph Loop 자동 설정 (최우선 실행)

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh init-ralph "{PROMISE_TAG}" "{PROGRESS_FILE}"
```

### Ralph Loop 완료 조건

`<promise>{PROMISE_TAG}</promise>`를 출력하려면 다음이 **모두** 참이어야 합니다:

1. `{PROGRESS_FILE}`의 **최상위 `documents` 배열**이 비어 있지 않고 모든 항목이 `completed`
   (`status: "split"`인 부모 문서는 제외 — 자식 문서 완료가 대신한다)
   - 이것이 stop-hook이 이 progress 파일에서 **실제로 검사하는** 진행 조건이다. `plan` 템플릿
     (`scripts/gates/init.sh`)에는 `phases`·`steps`가 없고 stop-hook은 없는 키를 건너뛰므로,
     "phase_0/phase_1의 step이 전부 completed"는 검사되지 않는 문장이었다 → 실제 스키마로 정정(v4.22.0).
   - Phase 진행 상태는 `phases.phase_*.outputs`에 기록해도 좋지만(게이트·훅이 읽지 않는 기록용),
     **완주 판정의 근거는 최상위 `documents` + `dod`뿐이다**.
2. `{PROGRESS_FILE}`의 `dod`(아래 DoD 키 목록) 모두 `checked: true`
3. **게이트 7종 모두 통과** (직전 실행 결과 — 이전 iteration 재사용 금지):
   - `spec-completeness` exit 0 (CRITICAL 0건)
   - `provenance-gate` exit 0 (핵심 섹션 마커 완비, blocker/unsafe-assumption 0건)
   - `doc-completeness` exit 0
   - `doc-consistency` exit 0 (이슈 0건)
   - `definition-conflict` exit 0 + 매치가 있다면 progress의 `nonGoalsAudit`에 모든 매치 판정 기록 완료
   - `spec-to-tests` exit 0
   - `acceptance-freeze` exit 0 (verification.json의 `acceptanceFreeze = pass` — stop-hook이 fail-closed로 요구)
4. 기존 Phase 1 게이트 통과:
   - `clarification-gate` exit 0 (`[NEEDS-CLARIFICATION]` 잔존 0건)
   - `placeholder-check` exit 0
5. **기록 3종** (stop-hook이 fail-closed로 검사 — 게이트 스크립트가 아니라 progress/로그를 직접 본다):
   - handoff 갱신 + 이번 iteration 결정 기록 1건 이상 — 공통 조건 (`templates/ralph-loop-setup.md` §5 완료 조건 4·5)
   - `assumptionReview.status`가 `confirmed` | `none` | `escalated` (pm-planning Step 0-0.6 — `assumption-review` 서브커맨드, 이 워크플로우 전용)
     - `confirmed`일 때 `--count`는 이번 run의 `record-decision --scope interview` 기록 건수와 **교차 검증**된다 (불일치 시 exit 1)
6. 위 조건을 **직전에 확인**한 결과여야 함

### promise 직전 체크리스트 (완주 차단 예방)

`<promise>` 출력 **직전**에 아래 3줄을 순서대로 실행/확인한다 (stop-hook이 fail-closed로 검사하는 기록 — 빠지면 완주가 차단되고 iteration이 한 번 더 돈다):

1. `handoff-update --progress-file {PROGRESS_FILE} --next-steps "..."` (`--iteration`은 생략 — frontmatter에서 자동)
2. `record-decision --what "<결정>" --why "<이유>"` — 결정이 없었으면 `record-decision --none --why "<왜 없었는지>"`
3. (full-auto·plan-docs-full만) `assumptionReview.status` 기록 확인

근거·상세는 `templates/ralph-loop-setup.md` §5 완료 조건 4·5.

### Iteration 단위 작업 규칙

- 한 iteration에서 다음 중 하나만 처리:
  - Phase 0의 한 단계 그룹 (Step 0-0~0-5, Step 0-6~0-10)
  - Phase 1의 1~2개 문서
  - 게이트 검증 + 게이트 실패 수정
- 처리 완료 후 handoff 업데이트하고 자연스럽게 종료
- Stop Hook이 promise 미발행 감지 시 자동으로 다음 iteration 시작

## DoD 키 목록 (이 명령 전용)

`shared-gate.sh init`로 progress 파일을 만든 후 다음 DoD 키를 추가합니다:

```bash
for key in pm_approved assumptions_documented premortem_done all_docs_complete \
           spec_md_generated smoke_scripts_generated spec_completeness_passed \
           doc_completeness_passed provenance_recorded \
           doc_consistency_passed definition_conflict_resolved spec_to_tests_passed \
           acceptance_frozen clarification_resolved; do
  bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh add-dod-key "$key" --progress-file {PROGRESS_FILE}
done
```

Large 프로젝트인 경우 `pm-planning` Step 0-9.5에서 `stakeholders_mapped`가 추가됩니다.

## 2-Phase 워크플로우

```
Phase 0: PM Planning ───── 사용자 승인 (유일한 상호작용)
    ↓ pm_approved.checked, assumptions_documented.checked, premortem_done.checked
Phase 1: Doc Planning ──── {PHASE_1_SKILL}로 기획문서 + SPEC.md + smoke 스크립트 + 인수 테스트(tests/acceptance/) 완성
    ↓ all_docs_complete.checked, spec_md_generated.checked, smoke_scripts_generated.checked
[게이트 7종 검증]
    ↓ spec_completeness_passed, provenance_recorded, doc_completeness_passed, doc_consistency_passed, definition_conflict_resolved, spec_to_tests_passed, acceptance_frozen
[기존 게이트 2종 검증]
    ↓ clarification_resolved (placeholder는 자동)
<promise>{PROMISE_TAG}</promise>
```

## 0단계: 초기화 (최초 1회)

`{PROGRESS_FILE}`이 없으면:

```bash
# 1. progress 파일 생성 (plan 템플릿)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh init --template plan \
  "<프로젝트명>" "$ARGUMENTS" --progress-file {PROGRESS_FILE}

# 2. 이 명령 전용 DoD 키 추가 (위 'DoD 키 목록' 블록 실행)
```

`{PROGRESS_FILE}`이 있으면 복구 모드로 진입:

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh recover --progress-file {PROGRESS_FILE}
```

handoff + next steps를 읽어 직전에 멈춘 지점부터 재개합니다.

## 1단계: Phase 0 — PM Planning

```
Read ${CLAUDE_PLUGIN_ROOT}/skills/pm-planning/SKILL.md
```

스킬 절차 그대로 수행. 산출:
- `overview.md` (정의 문서)
- `README.md` (문서 목록 + 빌드/실행 뼈대)
- progress의 `phases.phase_0.outputs`: assumptions, nsm, successCriteria, premortem, projectSize, projectScope, implementationOrder

**Step 0-10에서 사용자 승인 받은 후** 다음 진행. 미승인 상태로 Phase 1 진입 금지.

DoD 갱신은 스킬의 Step 0-11에서 처리합니다.

## 2단계: Phase 1 — Doc Planning

```
Read ${PHASE_1_SKILL}
```

**치환 규칙** (스킬은 full-auto 오케스트레이터의 progress 스키마 기준으로 쓰여 있고, 이 명령은 `plan` 템플릿을 쓴다):

| 스킬의 표기 | 이 명령에서의 값 |
|-------------|------------------|
| `{PROGRESS_FILE}` | 위 파라미터 표의 값 |
| `{REVIEW_MODE}` | `--mode` 값 (`codex`·`solo`·`teams`·`dual`) |
| `phases.phase_1.documents` (Step 1-1 문서 등록·상태 전이) | **최상위 `documents` 배열** — stop-hook이 완주 판정에 쓰는 유일한 진행 배열이다. 여기에 등록하지 않으면 `documents array is empty`로 완주가 차단된다 |
| `phases.phase_*.outputs.*` | 그대로 사용 (plan 템플릿에 없으면 jq가 생성 — 게이트·훅이 읽지 않는 기록용) |

스킬 절차 그대로 수행. 산출:
- `docs/*.md` (각 도메인 기획문서, 모두 `completed` 상태 — 최상위 `documents`에도 동일 상태 반영)
- `SPEC.md` (또는 `docs/SPEC.md`) — User Stories + API Contract + Data Model
- `tests/api-smoke.sh` (hasBackend=true 시) / `tests/ui-smoke.*` (hasFrontend=true 시) / `tests/lib-smoke.sh` (library/CLI 시)
- `tests/acceptance/` — run.sh + US별 인수 테스트 (스킬 Step 1-7.5에서 생성 + `acceptance-freeze` 실행. red 상태가 정상 — TDD red→green)
- progress의 `phases.phase_1.outputs`

사용자 질의는 스킬 Step 1-6.5에서 인수 테스트 동결 전에 한 번에 합니다. 스킬 내 Step 1-9에서 이미 `clarification-gate`가 호출됩니다. HARD_FAIL이면 사용자 질의로 모두 해소.

**Phase 1 산출 확인 직후 DoD 기록** (`spec_md_generated` · `smoke_scripts_generated`의 기록 시점은 여기 — 각 파일의 실존을 확인한 후에만 세팅):

```bash
# SPEC.md + smoke 스크립트 실존 확인 후 즉시 기록
jq '.dod.spec_md_generated = {checked:true, evidence:"SPEC.md 생성 확인 (경로: <SPEC.md 또는 docs/SPEC.md>)"}
    | .dod.smoke_scripts_generated = {checked:true, evidence:"projectScope 기준 smoke 스크립트 존재 확인 (tests/api-smoke.sh 등)"}' \
  {PROGRESS_FILE} > {PROGRESS_FILE}.tmp && mv {PROGRESS_FILE}.tmp {PROGRESS_FILE}
```

파일이 없으면 기록하지 말고 Phase 1(Step 1-7)을 재수행합니다.

## 3단계: 게이트 7종 순차 검증 (Phase 1 종료 직후)

스킬 완료 후 오케스트레이터가 다음 게이트를 **순차** 실행합니다. 하나라도 실패하면 Phase 1 재진입(해당 이슈 수정).

> 게이트 결과는 `.claude-verification.json`에 자동 기록되며, stop-hook이 `specCompleteness` · `provenanceGate` · `clarificationGate` · `docCompleteness` · `specToTests` · `acceptanceFreeze` 키가 전부 `pass`인지 최종 검증합니다 (미실행 = 완주 불가, fail-closed).
>
> plan 템플릿 기본 dod 5키(`user_story`/`data_model`/`api_contract`/`error_scenarios`/`no_definition_conflict`)와 `provenance_recorded`는 spec-completeness · definition-conflict · provenance-gate 게이트가 PASS 시 **자동 기록**합니다 (모델 직접 세팅 금지).

```bash
# 게이트 0: spec-completeness (HARD_FAIL: CRITICAL 이슈 0건 — 핵심 섹션 TBD + 4차원 검사 포함)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh spec-completeness \
  --progress-file {PROGRESS_FILE}
# 실패 → overview/SPEC의 누락 섹션·핵심 섹션 내 TBD를 구체 결정으로 교체 후 재실행

# 게이트 0.5: provenance-gate (HARD_FAIL: SPEC 핵심 섹션 출처 마커)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh provenance-gate \
  --progress-file {PROGRESS_FILE}
# 실패(마커 누락/근거 없는 assumption/unsafe-assumption) → 해당 섹션 마커 보완 후 재실행
# 실패(blocker 잔존) → [NEEDS-CLARIFICATION]으로 전환해 batch-ask로 해소 → user-fact 교체 후 재실행

# 게이트 1: doc-completeness (HARD_FAIL)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh doc-completeness docs/ \
  --progress-file {PROGRESS_FILE}
# 실패 → SPEC.md API 블록의 Request/Response/테스트케이스 보강 후 재실행

# 게이트 2: doc-consistency (WARN — 이슈 0건이어야 통과)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh doc-consistency docs/
# WARN → 모델 용어/엔드포인트/네이밍/상호참조/수치 단위를 일치시킴
# 컬럼과 키는 이 게이트가 보지 않는다. 스킬 Step 1-6의 "데이터 모델 교차 대조"에서 잡는다

# 게이트 3: definition-conflict (SOFT_FAIL — 매치 시 모든 라인을 Claude가 판정)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh definition-conflict docs/
# 매치된 라인 각각에 대해:
#  (a) 의도된 명시적 예외인지 확인 — overview.md에 근거 추가
#  (b) 또는 해당 부분을 docs/*.md / SPEC.md에서 삭제
# 판정을 progress.phases.phase_1.outputs.nonGoalsAudit 배열에 기록:
#   { "file": "docs/auth.md", "line": 42, "keyword": "OAuth", "decision": "exception|removed", "rationale": "..." }

# 게이트 4: spec-to-tests (HARD_FAIL)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh spec-to-tests \
  --progress-file {PROGRESS_FILE}
# 실패 → tests/api-smoke.sh에 누락된 엔드포인트 curl 호출 추가

# 게이트 5: acceptance-freeze (HARD_FAIL — 인수 테스트 + SPEC 해시 동결)
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh acceptance-freeze \
  --progress-file {PROGRESS_FILE}
# tests/acceptance/ 전체(run.sh 필수) + SPEC 파일 해시를 동결 → tests/acceptance/.manifest.json 생성
# (v4.8.0: 구현 Phase에서 SPEC이 수정되면 acceptance-gate가 해시 불일치로 완주 차단 —
#  스펙 변경은 사용자 승인 → acceptance-unlock --approved-by-user → 수정 → --approved-by-user 재동결로만)
# 인수 테스트 생성 자체는 Phase 1 스킬 Step 1-7.5가 수행 — 이 게이트는 동결 실행/확인만 담당
# 실패(run.sh 없음 등) → Phase 1 재진입, Step 1-7.5에서 tests/acceptance/ 생성 후 재실행
# 주의: 이 시점 인수 테스트는 red가 정상 (앱 미구현 — TDD red→green). 동결은 실행 결과와 무관.
```

각 게이트 통과 시 DoD 갱신:

```bash
jq '.dod.spec_completeness_passed = {checked:true, evidence:"shared-gate.sh spec-completeness PASS"}
   | .dod.doc_completeness_passed = {checked:true, evidence:"shared-gate.sh doc-completeness PASS"}
   | .dod.doc_consistency_passed = {checked:true, evidence:"shared-gate.sh doc-consistency PASS (0 issues)"}
   | .dod.definition_conflict_resolved = {checked:true, evidence:"N matches reviewed, all recorded in nonGoalsAudit"}
   | .dod.spec_to_tests_passed = {checked:true, evidence:"shared-gate.sh spec-to-tests PASS"}
   | .dod.acceptance_frozen = {checked:true, evidence:"shared-gate.sh acceptance-freeze PASS (verification.json acceptanceFreeze=pass)"}
   | .dod.clarification_resolved = {checked:true, evidence:"clarification-gate PASS in Phase 1 Step 1-9"}' \
  {PROGRESS_FILE} > {PROGRESS_FILE}.tmp && mv {PROGRESS_FILE}.tmp {PROGRESS_FILE}
```

> `jq_inplace`는 `scripts/lib/utils.sh`의 **내부 함수**다 — 셸에서 직접 호출하면 `command not found`가 난다.
> progress 파일의 모델 기록분은 위처럼 `jq … > tmp && mv` 패턴으로 쓴다. `.claude-verification.json`과
> `.claude/acl-decisions.jsonl`은 이 패턴으로도 쓰지 않는다 (bash-guards가 차단 — 게이트 서브커맨드만이 기록자다).

## 4단계: 최종 보고 + Promise 발행

모든 DoD 키가 `checked: true`인지 확인:

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh status --progress-file {PROGRESS_FILE}
```

이상 없으면 간결한 완료 보고 (각 산출물 한 줄 요약) 후:

```
<promise>{PROMISE_TAG}</promise>
```

## 사용자 개입 시점 (이 시점에만 AskUserQuestion 허용)

**허용된 질문 시점**:
- Phase 0 Step 0-10 (overview.md/README.md 사용자 승인)
- Phase 1 토론 5라운드 후 Critical 잔존 시 (스킬 내 처리)
- `clarification-gate` HARD_FAIL 시 잔존 태그 답변

**금지된 질문**: "다음 단계 진행할까요?", "이 게이트 실행할까요?" 등 확인성 질문

## 강제 규칙

- `pm-planning` / `doc-planning` 스킬 내부 로직을 이 파일에 복사하지 않는다 (단일 소스 원칙)
- 7종 게이트 중 하나라도 실패한 채로 promise를 발행하지 않는다
- 결정을 내리고 기록하지 않는다 (`record-decision`이 유일한 기록 경로 — `rules/shared-rules.md` "결정 기록")
- provenance blocker를 assumption으로 바꿔치기해 게이트를 우회하지 않는다 (unsafe 도메인은 user-fact/blocker만)
- 동결 이후 tests/acceptance/**를 수정하지 않는다 (protect-files-guard 훅 차단. 스펙 변경 시에만 사용자 승인 → `acceptance-unlock --approved-by-user --reason "<사유>"` → 수정 → `acceptance-freeze --approved-by-user` 재동결로 토큰을 닫는다)
- `definition-conflict`의 매치된 라인 각각이 `nonGoalsAudit`에 기록되지 않은 채로 진행하지 않는다 (임의 판단 회피)
- progress 파일의 DoD는 게이트 PASS evidence와 함께만 `checked: true`로 갱신한다
