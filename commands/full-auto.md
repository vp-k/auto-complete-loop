---
description: "End-to-end project automation. One-line requirement to planning → implementation → code review → verification"
argument-hint: <요구사항 (자연어)>
---

# Full Auto: 기획→구현→검수 올인원 (오케스트레이터)

한 줄 요구사항으로 **기획 문서 작성 → 코드 구현 → 코드 리뷰 → 최종 검증**까지 자동 완주합니다.

**역할 분담** (모드별):
- **codex** (기본): Claude = PM + 구현자, Codex = 기획 토론 + 코드 리뷰
- **solo**: Claude = PM + 구현자 + 기획 토론(다관점) + 코드 리뷰(다관점)
- **teams**: Claude(리드) = PM + 구현 + 리뷰 조율, Teammates = 독립 리뷰 + 상호 도전

**핵심 원칙**: Phase 0에서만 사용자 질문, 이후 완전 자동 | MVP 금지, 릴리즈 수준 | 스크립트로 토큰 절약

## 파라미터 (모드별)

| 파라미터 | codex (기본) | solo | teams |
|----------|-------------|------|-------|
| PROMISE_TAG | `FULL_AUTO_COMPLETE` | `FULL_AUTO_COMPLETE` | `FULL_AUTO_TEAMS_COMPLETE` |
| PROGRESS_FILE | `.claude-full-auto-progress.json` | `.claude-full-auto-progress.json` | `.claude-full-auto-teams-progress.json` |
| PHASE_1_SKILL | `skills/doc-planning/SKILL.md` | `skills/doc-planning/SKILL.md` | `skills/doc-planning/SKILL.md` |
| REVIEW_MODE | `codex` | `solo` | `teams` |
| PHASE_3_SKILL | `skills/code-review/SKILL.md` | `skills/code-review-solo/SKILL.md` | `skills/team-code-review/SKILL.md` |
| PHASE_3_STEPS | Step 3-1 ~ 3-2 | Step 3-1 ~ 3-2 | Step 3-0 ~ 3-7 |
| INIT_TEMPLATE | `full-auto` | `full-auto` | `full-auto` |
| MAX_ITERATIONS | (기본값) | (기본값) | (기본값) |
| EXTRA_INIT | (없음) | (없음) | (없음) |

`--mode` 미지정 시 codex 모드를 사용합니다.

`INIT_TEMPLATE`/`MAX_ITERATIONS`/`EXTRA_INIT`은 `templates/ralph-loop-setup.md`가 요구하는 공통 파라미터입니다
(§1 init·§2 init-ralph). init은 `--template full-auto`를 명시하고 파일명은 `--progress-file {PROGRESS_FILE}`로
결정합니다 — teams 모드는 같은 템플릿을 `.claude-full-auto-teams-progress.json`으로 생성합니다:

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh init --template {INIT_TEMPLATE} "<프로젝트명>" "<요구사항>" --progress-file {PROGRESS_FILE}
```

## 인수

- `$ARGUMENTS`: 자연어 요구사항 (예: "커뮤니티 사이트를 만들어줘")
- `--mode <solo|codex|teams>` (선택): 리뷰 모드 선택 (기본: codex)
  - `codex`: Claude + codex-cli 2자 (기본값)
  - `solo`: Claude 단독 다관점 리뷰 (외부 AI 불필요)
  - `teams`: Agent Teams 3자 병렬 리뷰 (CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1 필요)
- `--start-phase N` (선택): Phase N부터 시작 (0-4). 이미 기획 문서가 있는 프로젝트에서 Phase 0-1 스킵용.
  - 예: `/full-auto --start-phase 2 커뮤니티 사이트` → Phase 2(구현)부터 시작
  - 스킵된 Phase의 DoD는 자동으로 `{checked: true, evidence: "skipped by user (--start-phase N)"}` 처리
  - `--start-phase 2` 사용 시 docs/ 폴더에 기획 문서가 존재해야 함 (없으면 경고 후 Phase 0부터 시작)

## 아키텍처: 오케스트레이터 + Phase 스킬

```
이 파일 (오케스트레이터) — Ralph Loop, Phase 전이, Progress 관리 소유 (유일)
    ↓ Read로 Phase별 스킬 로드
    ├── skills/pm-planning/SKILL.md        (Phase 0 순수 로직)
    ├── {PHASE_1_SKILL}                    (Phase 1 — 모드별 스킬 참조)
    ├── skills/implementation/SKILL.md     (Phase 2 순수 로직)
    ├── {PHASE_3_SKILL}                    (Phase 3 — 모드별 스킬 참조)
    └── skills/verification/SKILL.md       (Phase 4 순수 로직)
```

**단일 소스 원칙**: 규칙은 각 스킬 파일과 공유 규칙 파일에만 존재. 이 파일은 오케스트레이션만 담당.

**기능 단위 기획 (v4.31.0)**: `init`이 새 실행의 progress에 `planningMode: "feature"`를 넣는다.
이때 Phase 1은 SPEC과 동결 인수 테스트, 공유 문서만 쓴다. 기능 문서는 Phase 2에서 기능마다 쓰고 동결한 뒤 구현한다.
`--start-phase 2` 이상으로 새로 시작하거나 `planningMode`가 없는 기존 progress는 기존 방식(`docs`)으로 돈다.
Phase 2 목록에 기능 문서가 있는 진행 중 실행은 `--start-phase 2`로 재개해도 `feature`를 유지한다.
상세는 doc-planning Step 1-1과 implementation Step 2-2.4에 있다.

## 5-Phase 워크플로우

```
Phase 0: PM Planning ─── 사용자 승인 (유일한 상호작용)
    ↓
Phase 1: Planning ───── {PHASE_1_SKILL}로 기획 문서 완성
    ↓ [일관성 검사 #1: doc↔doc]
    ↓ [Pre-mortem 가드: blocking Tiger 미해결 시 Phase 2 진입 금지]
Phase 2: Implementation ── Claude 직접 구현 + TDD
    ↓ [일관성 검사 #2: doc↔code]
Phase 3: Code Review ──── {PHASE_3_SKILL}로 리뷰 + Claude 수정 (MEDIUM/LOW deferred·severity 강등은 record-decision 필수)
    ↓ [리뷰 승격: review-escalation-check — L2+/범위축소/재동결 트리거 시 dual/roundtable 추가 라운드 의무]
    ↓ [일관성 검사 #3: code quality]
Phase 4: Verification ─── 최종 검증 + 폴리싱 + Launch Readiness
    ↓
<promise>FULL_AUTO_COMPLETE</promise>
```

## --mode 처리

`$ARGUMENTS`에서 `--mode <value>`를 감지하면:

1. `$ARGUMENTS`에서 `--mode <value>` 부분을 제거하여 순수 요구사항만 추출
2. value 검증: `solo`, `codex`, `teams` 중 하나
3. 위 "파라미터 (모드별)" 테이블에서 해당 모드의 값을 적용
4. **teams 모드 전제 조건**: `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` 환경 변수 확인
   - 미설정 시: `~/.claude/settings.json`에 자동 추가 후 새 세션 안내 및 중단
5. `--mode` 미지정 시 기본값 `codex` 적용

## --start-phase 처리

`$ARGUMENTS`에서 `--start-phase N`을 감지하면:

1. `$ARGUMENTS`에서 `--start-phase N` 부분을 제거하여 순수 요구사항만 추출
2. N 값 검증 (0-4 정수)
3. docs/ 폴더 존재 확인 (N >= 2일 때):
   - docs/ 존재 + 기획 문서 1개 이상 → 정상 진행
   - docs/ 미존재 또는 빈 폴더 → "기획 문서가 없습니다. Phase 0부터 시작합니다." 경고 후 N=0으로 폴백
4. init 후 Phase 스킵 실행:
   ```
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh init --template {INIT_TEMPLATE} "<프로젝트명>" "<요구사항>" --progress-file {PROGRESS_FILE}
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh skip-phases <N> --progress-file {PROGRESS_FILE}
   ```
5. Phase N의 스킬을 Read하여 해당 Phase부터 시작
6. **인수 테스트 동결 (N >= 2일 때)**: `tests/acceptance/.manifest.json`이 없으면 — 기획 Phase를 건너뛰었으므로 인수 테스트가 없는 상태. **사용자가 `--start-phase N`(N≥2)을 명시한 행위 자체가 "기획 산출물을 건너뛴다"는 승인**이므로 AskUserQuestion을 다시 하지 않는다(무인 재개 보장). `templates/acceptance-tests-guide.md` 기준으로 SPEC의 AC에서 인수 테스트를 생성한 뒤 동결한다:
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh acceptance-freeze --progress-file {PROGRESS_FILE}      --approved-by-user --reason "start-phase skip" --approved-by "--start-phase flag"
   ```
   (구현 단계의 신규 동결은 승인 플래그 없이는 거부되며, `approvedBy`가 manifest의 `refreezeHistory`에 남아 사후 추적이 가능하다.) 동결 후 SPEC/인수 테스트를 고쳐야 하면 `acceptance-unlock --approved-by-user --reason "<사유>"` → 수정 → `acceptance-freeze --approved-by-user`(토큰 소비) 절차만 허용된다.
7. **신규 fail-closed 키 기록 (N >= 2일 때)**: 스톱훅이 요구하는 키를 미기록 상태로 두지 않도록 즉시 실행:
   ```bash
   # provenanceGate: 마커 있는 SPEC이면 pass, pre-4.7 SPEC이면 skip-phases 증거로 skip 기록
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh provenance-gate --progress-file {PROGRESS_FILE}
   ```
   `reviewEscalation`은 Phase 3 진입 시 `review-escalation-check`가 기록한다 (phase-transition-rules.md). `--start-phase 4`로 Phase 3까지 건너뛴 경우에는 위 명령과 함께 `review-escalation-check --progress-file {PROGRESS_FILE}`도 즉시 실행한다 (트리거 없으면 skip 기록).
8. **assumption 확인 기록 (N >= 1일 때)**: Phase 0을 건너뛰면 pm-planning Step 0-0.6(assumption 일괄 확인)이
   실행되지 않아 `assumptionReview` 키가 비고, stop-hook이 완주를 차단한다. 건너뛴 사실 그대로 기록한다:
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh assumption-review --progress-file {PROGRESS_FILE} \
     --status escalated --count 0 --note "--start-phase N: Phase 0 건너뜀, 잔존 assumption은 provenance-gate가 차단"
   ```
   `confirmed`로 위조하지 않는다 — 사용자에게 보여준 적이 없는 것을 확인받았다고 기록하는 것이 세탁이다.

## 완주 시 기록 요구 (stop-hook fail-closed)

promise 발행 시 스톱훅이 게이트 키와 별개로 다음 **기록 3종**을 직접 검사한다. 어느 하나라도 없으면 차단된다:

1. **handoff 갱신** + 2. **결정 기록** — 모든 Ralph 워크플로우 공통 조건 (`templates/ralph-loop-setup.md` §5 완료 조건 4·5).
   각 지점에서 언제 무엇을 기록하는지는 `rules/shared-rules.md`의 "결정 기록 (단일 출처)" 참조.
3. **assumptionReview** — `confirmed` | `none` | `escalated` 중 하나 (pm-planning Step 0-0.6) — full-auto·plan-docs-full 전용
   - `confirmed`로 기록할 때 `--count`는 자기신고가 아니라 이번 run의 `record-decision --scope interview`
     기록 건수와 **교차 검증**된다 (불일치 시 게이트가 실측값을 출력하고 exit 1).

**promise 직전 체크리스트**: `handoff-update`(`--iteration` 생략) → `record-decision`(또는 `--none --why`) → `assumptionReview` 기록 확인.
세 줄을 promise 출력 **직전에** 실행/확인한다 (`templates/ralph-loop-setup.md` §5 완료 조건 4·5).

## 공통 규칙 로드

```
Read ${CLAUDE_PLUGIN_ROOT}/templates/ralph-loop-setup.md
Read ${CLAUDE_PLUGIN_ROOT}/rules/orchestration-rules.md
Read ${CLAUDE_PLUGIN_ROOT}/rules/phase-transition-rules.md
```

`ralph-loop-setup.md` §5가 **Ralph 워크플로우 공통 완료 조건의 단일 출처**입니다 — 이 명령의 완료 조건은
그 6개 조건 + 아래 "추가 완료 조건"(orchestration-rules.md)으로 구성됩니다.

위 세 파일 및 **Read로 로드하는 모든 Phase 스킬**(pm-planning, doc-planning, implementation,
code-review, verification 등)에 등장하는 파라미터(`{PROMISE_TAG}`, `{PROGRESS_FILE}`, `{PHASE_1_SKILL}`, `{PHASE_3_SKILL}`, `{REVIEW_MODE}`)는
이 파일 상단의 "파라미터" 섹션 값으로 치환하여 적용합니다.
