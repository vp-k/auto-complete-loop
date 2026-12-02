# Phase 0: PM Planning

Loaded by the full-auto orchestrator at Phase 0 entry via Read.
No Ralph/progress/promise code — managed by the orchestrator.

> `{PROGRESS_FILE}`은 오케스트레이터(full-auto.md / plan-docs-full.md의 "파라미터" 표)가 정한 값으로 치환한다
> (예: full-auto codex/solo: `.claude-full-auto-progress.json`, teams: `.claude-full-auto-teams-progress.json`,
> plan-docs-full: `.claude-plan-docs-full-progress.json`).

## 전제 조건

- `shared-rules.md`가 이미 로드된 상태
- progress 파일이 이미 초기화된 상태 (오케스트레이터에서 init 완료)
- `$ARGUMENTS`에 사용자 요구사항 존재

## Phase 0 절차

### Step 0-0: 프로젝트 규모 1차 판별

**프로젝트 설정 파일 초기화** (1회성):
```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh init-config
```
`.claude-auto-config.json`이 없으면 기본값으로 생성. 이미 있으면 스킵.

사용자 요구사항을 분석하여 규모를 추정합니다.

**기준** (`Read ${CLAUDE_PLUGIN_ROOT}/rules/project-size-rules.md` — 규모 기준과 규모별 활성화 항목의 단일 출처):
- **Small**: 기능 5개 미만
- **Medium**: 기능 5~15개
- **Large**: 기능 16개 이상, 또는 기획 문서 8개+, 모듈/기능 그룹 4개+, 외부/타팀 이해관계자 3팀+ 중 1개 이상

1차 판별은 요구사항 텍스트 기반 추정. Step 0-9.5에서 확정된 문서/모듈 수로 2차 재판정.

결과를 progress 파일에 기록:
```bash
jq '.phases.phase_0.outputs.projectSize = "Medium"' ...
```

**Large로 판별된 경우 즉시 DoD 키 추가**:
```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh add-dod-key stakeholders_mapped --progress-file {PROGRESS_FILE}
```

---

### Step 0-0.5: 명확성 선행 인터뷰 (Ambiguity Gate)

**목적**: 문서 작성 **전에** 요구사항의 애매함을 정량 채점해, 임의 해석으로 잘못 구현→재작업하는 낭비를 차단한다. 목표는 "무애매(100%)"가 아니라 **"임의 해석이 재작업을 부를 부분만 충분히 해소"** — 과잉 질문으로 시간을 낭비하지 않는다.

**핵심 원칙 — 아껴야 할 자원은 사용자 주의(개입)이지 모델 토큰이 아니다:**
> 레포로 풀 수 있는 건 서브에이전트가 스스로 확인하고, 사용자만 답할 수 있는 것만 딱 한 번(batch) 묻는다.

#### 루브릭 (4차원 가중 채점, 0.0~1.0)

| 차원 | 가중 | 무엇을 보는가 | 만점(1.0) 기준 |
|------|------|--------------|----------------|
| **Goal** | 0.30 | 무엇을/왜 만드는가 | 문제·목표·대상 사용자가 한 문장으로 확정, 해석 여지 없음 |
| **SuccessCriteria** | 0.25 | 완료·검증을 어떻게 판정하나 | 측정 가능한 성공 기준이 관측 가능한 형태로 존재 |
| **Constraints** | 0.25 | 성능/보안/기술/범위 제약 | 스택·성능·보안·Non-Goals가 결정됨 (미정 없음) |
| **Context** | 0.20 | 기존 시스템/브라운필드 제약 | 통합 대상·기존 코드 제약 파악 (greenfield면 1.0) |

채점은 요구사항 원문(`$ARGUMENTS`)을 근거로, 재현성을 위해 **보수적으로(낮게)** 매긴다. 근거 없이 높게 주지 않는다. (Phase 1 완료 시 `spec-completeness`가 같은 4축을 파일 기반으로 재검증하므로 거짓 고득점은 뒤에서 잡힌다.)

#### 루프 (PASS 또는 ESCALATED까지)

1. 현재 정보로 4차원을 채점하고 게이트 실행 (greenfield면 `--greenfield`로 Context 자동 1.0):
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh ambiguity-score \
     --goal <0.0~1.0> --sc <0.0~1.0> --constraints <0.0~1.0> --context <0.0~1.0> \
     --round <N> [--greenfield]
   ```
2. **PASS** (exit 0): 인터뷰 종료 → Step 0-1로 진행.
3. **CONTINUE** (exit 1, **오류 아님**): 게이트가 지목한 **가장 약한 차원**의 애매점만, 아래 순서로 해소 (개입 최소):
   - **repo-fact**(기존 코드로 확인 가능): `Explore`/`general-purpose` 서브에이전트를 포크해 레포에서 자동 확인 — **사용자에게 묻지 않는다** (auto-research).
     - 가드: 한 애매점에 서브에이전트가 3회 연속 "확인됨"을 주장하면 환각 의심 → 사용자 확인으로 라우팅.
   - **safe assumption**(국소·가역·비파괴 기본값): 기본값을 정하고 나중에 SPEC에 `assumption` provenance로 기록.
     채택한 항목은 **Step 0-0.6의 일괄 확인 대상**이므로 (항목·채택값·근거·가역성)을 그때까지 목록으로 보관한다.
   - **user-fact / blocker**(사용자만 답할 수 있음): 큐에 적재 → 큐가 비지 않으면 **한 번의 AskUserQuestion으로 batch 질의** (N번 왕복 금지).
   - 답변/확인 반영 → `--round`를 1 올려 1로 돌아가 재채점.
4. **ESCALATED** (exit 0): max-rounds(기본 3) 도달 → 잔여 애매점을 문서에 `[NEEDS-CLARIFICATION: ...]`로 남기고 Step 0-1로 진행. (doc-planning Step 1-6.5 batch-ask가 인수 테스트 동결 전에 묻고, `clarification-gate`/`provenance-gate`가 최종 fail-closed 차단)

#### 규모별 처리 (효율 우선)
- **Small**: 요구사항이 대개 이미 명확 → 보통 round 1에서 PASS. 억지 질문 금지.
- **Medium/Large**: 애매하면 CONTINUE 루프. 단 max-rounds로 무한 인터뷰 차단.

정량 게이트라 **명확한 요구사항엔 자동으로 적게, 애매한 요구사항엔만 더** 작동한다 — 이것이 "명확하게 하고 시작해 시간을 아낀다"의 구현이다. (AskUserQuestion 가용성은 기존 batch-ask 플로우와 동일 — 비대화형 실행에선 ESCALATED 경로로 잔여를 뒤 게이트에 넘긴다.)

---

### Step 0-0.6: assumption 일괄 확인 (착수 전 1회)

**목적**: 모델이 혼자 정한 기본값(safe assumption)을 착수 전에 **한 번에** 사용자에게 보여주고 승인/수정받는다.
개입 최소 원칙은 "묻지 않는다"가 아니라 **"왕복을 늘리지 않는다"** — 질문은 여기 한 번으로 끝난다.
Step 0-0.5 루프가 PASS 또는 ESCALATED로 끝난 직후 **반드시** 수행한다.

**1. 표 작성** — Step 0-0.5에서 채택한 모든 safe assumption을 모은다.

| # | 항목 | 채택값 | 근거 | 가역성 |
|---|------|--------|------|--------|
| 1 | 세션 유지 방식 | JWT (15분) + refresh | 수평 확장 요구가 있고 세션 스토어 도입 계획 없음 | 되돌리기 비쌈 |
| 2 | 목록 페이지 크기 | 20건 | 일반적 기본값, 화면 하나만 영향 | 가역 |

**2. AskUserQuestion 1회** — 표 전체를 보여주고 다음 중 하나를 받는다:
- **전체 승인**: 표 그대로 진행
- **개별 수정**: Other로 "N번은 X로" 형태의 수정 지시를 받는다 (여러 항목 동시 수정 가능)

**3. 반영**
- 승인된 항목 → SPEC 작성 시 `<!-- provenance: user-fact -->`로 **승격**한다 (더 이상 assumption이 아니다).
- 수정된 항목 → 사용자 답변으로 값을 교체하고 역시 `user-fact`로 기록한다.
- 각 항목마다 결정을 기록한다:
  ```bash
  bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision \
    --what "세션 유지 방식을 JWT(15분) + refresh token으로 확정" \
    --why "수평 확장 요구가 있고 세션 스토어 도입 계획이 없어 사용자 확인에서 그대로 승인됨" \
    --alternatives "서버 세션 쿠키" --reversible no \
    --scope interview --source provenance
  ```

**4. 결과 기록 (필수)**
```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh assumption-review \
  --progress-file {PROGRESS_FILE} --status confirmed --count 2
```

> **`--count`는 자기신고가 아니다.** `--status confirmed`일 때 게이트가 이번 run의
> `record-decision --scope interview` 기록 건수를 세어 `--count`와 **대조**하고, 다르면 실측값을 출력하며
> exit 1로 거부한다. 따라서 3단계에서 **항목마다 record-decision을 빠짐없이** 남겨야 하고,
> `--count`는 그 건수와 정확히 일치해야 한다.

| 상황 | status | 처리 |
|------|--------|------|
| assumption이 1건 이상, 사용자 확인 완료 | `confirmed` | 승인/수정 결과를 반영 후 진행 |
| assumption이 0건 | `none` | **묻지 않는다.** `--count 0`으로 기록만 하고 진행 |
| 비대화형 실행 (AskUserQuestion 불가) | `escalated` | assumption 마커를 그대로 둔 채 진행 — Phase 1의 provenance-gate·clarification-gate가 최종 차단한다 |

**stop-hook이 `assumptionReview.status`를 fail-closed로 요구한다** (full-auto·plan-docs-full).
키가 없으면 = 이 단계를 통째로 건너뛴 것으로 간주하고 완주를 차단한다.

---

### Step 0-1: 사용자/가치 이해

기능 도출 **전에** 다음을 먼저 정의합니다:

#### Problem Statement
"왜 이 앱이 필요한가" 1단락.
- 현재 상태(As-Is) → 문제점 → 바람직한 상태(To-Be)

#### 경량 페르소나 (1~2개)
```
- 이름: [가상 이름]
- 역할: [직업/상황]
- 핵심 니즈: [가장 중요한 1가지]
- 페인포인트: [현재 겪는 가장 큰 불편]
```

#### Core Jobs (JTBD, 3~5개)
```
When [상황], I want to [행동], So I can [가치]
```

#### 의도된 트레이드오프
```
- [X]를 위해 [Y]를 포기한다 (이유: ...)
```

Non-Goals의 "이유" 버전. 왜 특정 기능/접근을 의도적으로 제외하는지 명시.

---

### Step 0-2: 요구사항 확장 + 우선순위

#### 1. 기능 도출
페르소나 + JTBD 기반으로 필요 기능을 도출합니다.
"당연히 있어야 할 기능"이 아닌 "이 페르소나의 이 Job을 해결하는 기능" 관점.

#### 2. MoSCoW 분류 (모든 규모)
- **Must**: 없으면 앱이 동작하지 않음
- **Should**: 릴리즈에 강하게 기대됨
- **Could**: 있으면 좋지만 없어도 릴리즈 가능
- **Won't**: 이번 프로젝트에서 하지 않음 → Non-Goals로 이동

#### 3. ICE 점수 (Medium/Large만)
Must/Should 내에서 세밀 정렬:
- **Impact** (1-10): 사용자 가치 영향도
- **Confidence** (1-10): 구현 확신도
- **Ease** (1-10): 구현 용이성

ICE = Impact x Confidence x Ease → 점수순 정렬

#### 4. Kano 조정 (Medium/Large만)
ICE 점수에 Kano 보정:
- **Basic** (없으면 불만): 무조건 Must, Round 1 배치
- **Performance** (많을수록 만족): ICE 점수 유지
- **Excitement** (있으면 감동): ICE 점수가 높아도 후순위 Round로

#### 5. Round 배치
MoSCoW → ICE → Kano 결과에 따라 기능을 Round로 배치.
Won't 항목은 Non-Goals로 이동.

#### 6. 기술 스택 결정
요구사항에 맞는 기술 스택을 결정하고 근거를 기록합니다.
다음 항목을 **명시적으로** 선택하여 overview.md에 기록:
- Framework (웹/앱 프레임워크)
- ORM / Query Layer (DB 접근 도구)
- Migration Tool (스키마 마이그레이션)
- Test Framework (테스트 실행기 + assertion)
- Linter / Formatter (코드 품질 도구)

#### 6.5. ADR 기록 (아키텍처 결정 레코드 — 조건부)
**구조적 결정이 실제로 있을 때만** `docs/adr/NNN-<slug>.md`로 기록한다. 대상은 나중에 뒤집기 비싼 결정
— 프레임워크 선택, 저장소/영속화 전략, 인증·권한 방식, 서비스 간 통신 방식 등. ADR은 문서 충돌 시
**최우선 순위**(shared-rules.md 문서 우선순위 1위)로 참조되므로, 결정이 있었다면 여기에 남겨야 그 규칙이 작동한다.
형식 (파일당 ~10줄, 결정 1개당 1파일):

```markdown
# ADR-001: <결정 제목>
- 상태: accepted
- 맥락: <왜 이 결정이 필요했나 — 1~2줄>
- 결정: <무엇을 선택했나>
- 대안과 기각 사유: <검토한 대안 → 왜 아닌가>
- 결과: <이 결정이 제약하는 것>
```

**건수 하한은 없다.** 기존 스택을 그대로 쓰거나 대안 검토 없이 자명하게 결정된 프로젝트라면 ADR을
생략해도 된다 (검사하는 게이트도 없다) — 근거 없는 ADR을 채워 넣는 것이 문서 우선순위 1위 자리를
차지하는 편이 더 해롭다. Phase 1 토론에서 새 아키텍처 합의가 나오면 그때 추가한다.

**ADR을 작성했다면 결정 로그에도 미러링한다 (필수)** — ADR 파일은 "구조를 설명"하고, 결정 로그는
"언제 무엇을 왜 정했는지"를 iteration 단위로 추적한다. 둘 다 필요하다:

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision \
  --what "docs/adr/001-persistence.md: 영속화를 PostgreSQL + Prisma로 결정" \
  --why "관계형 제약이 도메인에 강하게 존재하고 마이그레이션 도구가 팀 표준에 이미 있다" \
  --alternatives "MongoDB(스키마 유연성은 불필요)" --reversible no \
  --scope planning --source adr
```

`--what`에는 **ADR 경로를 포함**해 로그에서 원문으로 바로 이동할 수 있게 한다.

---

### Step 0-2.5: 아키텍처 레이어 매핑

요구사항에서 필요한 아키텍처 레이어를 **명시적으로** 식별합니다.

#### 1. 기능별 레이어 태깅

각 기능이 어떤 레이어에 걸치는지 매핑합니다:

| 기능 | Frontend | Backend (API + DB 포함) |
|------|----------|------------------------|
| (예) 로그인 | ✅ 로그인 페이지 | ✅ Auth API + users 테이블 |
| (예) 대시보드 | ✅ 대시보드 UI | ✅ Stats API + 집계 쿼리 |

#### 2. 프로젝트 스코프 결정

- Frontend 있는 기능이 1개 이상 → `hasFrontend: true`
- Backend 있는 기능이 1개 이상 → `hasBackend: true`

#### 3. progress 파일에 기록

```bash
_tmp=$(mktemp)
jq '.phases.phase_0.outputs.projectScope = {"hasFrontend": true, "hasBackend": true}' {PROGRESS_FILE} > "$_tmp" && mv "$_tmp" {PROGRESS_FILE}
```

#### 4. overview.md에 레이어 섹션 추가

기술 스택 아래에 다음 섹션을 반드시 포함:

```markdown
## 아키텍처 레이어
- Frontend: [프레임워크] — pages, components, hooks
- Backend: [프레임워크 + DB/ORM] — endpoints, services, middleware, schema, migrations
```

**주의**: 이 레이어 매핑은 이후 Phase 1→2 전이 게이트, Phase 2 구현 검증, Phase 4 아티팩트 검증에서 사용됩니다. 누락 시 전체 워크플로우가 차단됩니다.

---

### Step 0-3: 가정 식별 + 우선순위화 (Discovery)

기능 목록 도출 후, **"이 기능이 필요하다는 가정"**을 명시합니다.

#### 가정 식별 (5~10개)
각 핵심 가정에 대해:

```json
{
  "assumption": "기능/행동 설명",
  "category": "value|usability|feasibility|viability|accessibility",
  "impact": "1-5 (틀렸을 때 영향)",
  "confidence": "1-5 (현재 확신도)",
  "priority": "critical|high|medium|low",
  "validation_owner": "user"
}
```

5가지 카테고리:
- **value**: 이 기능이 사용자에게 가치가 있는가?
- **usability**: 사용자가 이 방식으로 사용할 수 있는가?
- **feasibility**: 기술적으로 구현 가능한가?
- **viability**: 사업적으로 지속 가능한가?
- **accessibility**: 대상 사용자가 접근 가능한가?

#### 가정 우선순위화
Impact x (6 - Confidence) 매트릭스로 검증 필요 순위 결정:
- Impact 높고 Confidence 낮음 → **critical** (반드시 검증)
- Impact 높고 Confidence 높음 → **medium** (모니터링)
- Impact 낮음 → **low** (무시 가능)

#### 미검증 가정 리스크 기록
검증되지 않은 가정은 리스크로 기록합니다.
AI가 실험을 수행할 수는 없으므로, "가정을 의식적으로 드러내는 것" 자체가 가치.

progress 파일에 기록:
```bash
jq '.phases.phase_0.outputs.assumptions = [...]' ...
```

---

### Step 0-4: 핵심 User Stories + 플로우

#### User Stories (5~10개, 규모별)
```
US-F-001: As a [페르소나], I want to [프론트엔드 행동], so that [가치]
US-B-001: As a [페르소나], I want to [백엔드 행동], so that [가치]
  - AC-F-001-1: [수락 기준]
  - AC-F-001-2: [예외 케이스]
  - AC-F-001-3: [에러 시나리오]
```

#### (Medium+) 핵심 사용자 플로우 (3개)
주요 사용 시나리오의 단계별 흐름.
```
플로우 1: [시나리오명]
1. 사용자가 [행동]
2. 시스템이 [반응]
3. ...
```

---

### Step 0-5: 디자인 원칙 수립

#### Part A: 아키텍처 원칙 (기존)
기술 스택에 맞는 구체적 원칙 (예: Clean Architecture 레이어, 상태 관리 패턴 등).

**코드 컨벤션** (overview.md에 기록):
- 네이밍 컨벤션: 기술 스택에 맞는 표기법 (예: camelCase for JS/TS, snake_case for Python/Go)
- 에러 핸들링 패턴: 중앙화 전략 (예: try-catch at controller, custom error classes)
- 파일 구조 패턴: 기능 기반 vs 레이어 기반 (예: feature-based modules)

#### Part B: 비주얼 디자인 방향 (3가지 결정)

Step 0-1의 페르소나 + JTBD + 사용 맥락에서 도출합니다.
overview.md "디자인 원칙" 섹션에 아래 테이블로 기록:

| 영역 | 결정 | 근거 | 구현 제약 |
|------|------|------|-----------|
| 디자인 자세 | 톤 / 밀도 / 금지 규칙 | 페르소나+JTBD+맥락 | Phase 2 금지/우선순위 |
| UI 시스템 | 라이브러리 / 커스터마이징 정책 | 일관성, 속도 | override 허용 범위 |
| 앱 쉘+반응형 | 내비게이션 / 반응형 / 다크모드 / 전환 규칙 | 사용 환경, 디바이스 | 모바일 전환 규칙 |

**1. 디자인 자세 (Design Posture)**

| 요소 | 설명 | 예시 |
|------|------|------|
| 톤 | 전체적 분위기 | 전문적 / 캐주얼 / 따뜻한 / 냉철한 |
| 정보 밀도 | 화면당 정보량 | 고밀도(대시보드) / 중밀도(SaaS) / 저밀도(랜딩) |
| 금지 규칙 | 하지 말 것 (2-4개, 관찰 가능한 것만) | "장식용 애니메이션 금지" / "3단 이상 중첩 금지" / "카드 안 카드 금지" |

예: "톤: 전문적, 밀도: 고밀도, 금지: 장식적 애니메이션, 3단 이상 중첩 네비게이션"

금지 규칙 원칙: 추상적 금지 불가("세련되지 않은 느낌" X), 관찰 가능한 것만("그라데이션 배경 금지" O), 2-4개 제한.

**2. UI 시스템**

| 결정 | 예시 |
|------|------|
| 컴포넌트 라이브러리 | Tailwind + shadcn/ui, MUI, Ant Design, Chakra UI |
| 커스터마이징 정책 | "라이브러리 기본 primitives 우선, custom variant 최소화" |

**3. 앱 쉘 + 반응형**

| 결정 | 예시 |
|------|------|
| 내비게이션 구조 | sidebar + content, top-nav + content, bottom-tab(mobile) |
| 반응형 전략 | mobile-first / desktop-first / desktop-only |
| 다크모드 | 지원 / 미지원 / 후속 |
| 핵심 전환 규칙 | "sidebar→drawer, 2열→1열 붕괴, table→card 전환" |

> **역할 분리**: Phase 0 = 구조와 제약, design-polish = 시각 완성도(색상/타이포/아이콘)

---

### Step 0-6: 성공 기준 정의

#### North Star Metric (1개)
"이 앱의 성공을 측정하는 단일 지표"

예시:
- "주간 활성 사용자의 핵심 플로우 완수율"
- "게시글 작성 후 24시간 내 댓글 비율"

#### Success Criteria (3~5개)
정성적/정량적 기준:
```
- SC-1: 사용자가 핵심 플로우를 N분 내 완수
- SC-2: 첫 방문 시 가입 전환율 N% 이상
- SC-3: ...
```

progress 파일에 기록:
```bash
jq '.phases.phase_0.outputs.nsm = "..." | .phases.phase_0.outputs.successCriteria = [...]' ...
```

---

### Step 0-7: 다관점 라운드테이블 + Codex 병렬 검토

**Roundtable Agent**(다관점 합의)와 **Codex 검토**를 병렬로 실행합니다.

**규모 게이트 (Small은 roundtable 스킵)**: Step 0-0의 `projectSize`가 `Small`이면 7-A(Roundtable Agent)를 호출하지 않는다 — 기능 5개 미만 기획에 9-페르소나 다관점 합의는 과잉이다. 7-B(Codex 검토)만 실행하고, 7-C 교차 검증은 codex 결과 단독으로 수행한다. 스킵 증거는 `roundtableConsensus`에 기록:
```bash
jq '.phases.phase_0.outputs.roundtableConsensus = {"skipped": "Small — codex 단독 검토로 대체", "consensusItems": [], "unresolvedConflicts": []}' ...
```
(Step 0-9.5의 2차 재판정에서 Medium/Large로 상향되면 이미 지나간 Step 0-7을 재실행하지 않는다 — Phase 1 Step 1-6 roundtable이 커버.)

#### 7-A. Roundtable Agent (병렬 실행 — Medium/Large만)

Agent tool로 `roundtable` 에이전트를 호출합니다:

```
프롬프트에 포함할 내용:
- 컨텍스트: "Phase 0 Step 0-7 (Planning Review)"
- overview.md 경로 (직접 읽도록 지시)
- projectScope 정보 (hasFrontend, hasBackend) → 조건부 페르소나 활성화
- 검토 범위: 페르소나/JTBD 품질, 우선순위 일관성, 리스크 분석, 10-Star Challenge, 기술 스택 적합성, 테스트 가능성
```

**라운드테이블 프로세스** (roundtable.md 참조):
1. 7개 핵심 페르소나 + 조건부 페르소나가 **독립적으로** overview.md 검토
2. 각 페르소나가 관점별 피드백 제출 (CRITICAL/HIGH/MEDIUM/LOW)
3. Claude가 피드백 교차 비교 → 충돌 지점 식별
4. 충돌 지점에 대해 관련 페르소나 간 토론 (최대 3라운드)
5. 합의 도달 → 반영. 합의 실패 → 사용자에게 결정 위임

**핵심 리드**: Product Planner (기획 품질), Devil's Advocate (가정 도전)

결과: Roundtable Review Report (Consensus Decisions + Unresolved Conflicts + Action Items)

#### 7-B. Codex 검토 (병렬 실행)

codex-cli에게 Pre-mortem 중심으로 독립 검토 요청:

```bash
codex exec --skip-git-repo-check '## Phase 0 기획 검토

### 검토 관점 (8가지)
1. 요구사항 누락 (사용자 요구 vs 기능 목록 대조)
2. 기술적 리스크 (스택 선택, 성능 병목)
3. 의존성 순서 오류 (Round 배치 검증)
4. Non-Goals 침범 (기능이 Non-Goals와 모순?)
5. 보안/인증 누락
6. 사용자 가치 관점 불필요 기능? (페르소나/JTBD와 무관한 기능 식별)
7. 10-Star Product 관점: 이 요구사항이 사용자가 진짜 원하는 것인지 의문을 제기하라. 문자 그대로의 요청이 아닌, 그 안에 숨어있는 10배 더 좋은 제품을 찾아라. 예: "사진 업로드" → "사진으로 자동 상품 등록"
8. Pre-mortem: 이 프로젝트가 실패할 수 있는 이유

### Pre-mortem 분류 기준
- Tigers (발생 가능성 높음 + 영향 큼): 반드시 대응책 필요
- Paper Tigers (발생 가능성 높음 + 영향 작음): 과대평가된 리스크, 무시 가능
- Elephants (발생 가능성 낮음 + 영향 큼): 불확실하지만 치명적, 모니터링

### 검토 대상
[overview.md 경로 — 직접 읽고 검토]

### 출력 형식
피드백을 Critical/High/Medium/Low로 분류.
Pre-mortem 결과를 Tigers/Paper Tigers/Elephants로 분류.
각 Tiger에 대해 blocking 여부와 대응책 제시.
'
```

#### 7-C. 교차 검증 및 합의

(Small — roundtable 스킵 시: codex 결과의 Critical/High를 검토·수용/반론하고 `codexAlignment: "solo-codex"`로 기록. 아래 교차 비교는 생략.)

라운드테이블과 Codex 결과를 **교차 비교**합니다:
1. 양쪽 모두 CRITICAL/HIGH로 지적한 항목 → **즉시 반영** (높은 신뢰도)
2. 한쪽만 지적한 CRITICAL → 해당 근거를 검토 후 수용/반론
3. 라운드테이블 Unresolved Conflicts → **사용자에게 결정 위임** (Step 0-10에서)
4. 결과를 progress 파일에 기록: `roundtableConsensus` 필드

```bash
jq '.phases.phase_0.outputs.roundtableConsensus = {
  "consensusItems": [...],
  "unresolvedConflicts": [...],
  "codexAlignment": "N/M items aligned"
}' {PROGRESS_FILE} > "$_tmp" && mv "$_tmp" {PROGRESS_FILE}
```

#### Pre-mortem 결과 기록

```json
{
  "premortem": {
    "tigers": [
      { "risk": "설명", "impact": "high", "likelihood": "high", "mitigation": "대응책", "blocking": true }
    ],
    "paperTigers": [
      { "risk": "설명", "impact": "low", "likelihood": "high" }
    ],
    "elephants": [
      { "risk": "설명", "impact": "high", "likelihood": "low" }
    ]
  }
}
```

**blocking Tiger 규칙**:
- `blocking: true` + `mitigation: ""` → **Phase 2 진입 불가**
- Phase 1(기획 문서 작성) 중 대응책을 반드시 수립
- 대응책 수립 후 progress의 해당 tiger.mitigation 업데이트

progress 파일에 기록:
```bash
jq '.phases.phase_0.outputs.premortem = {...}' ...
```

---

### Step 0-8: (Large만) 이해관계자 맵

**활성화 조건**: Step 0-0에서 Large로 판별된 경우만.

#### Power/Interest 매트릭스 (2x2)

```
                High Interest
                    |
    Keep Satisfied  |  Manage Closely
                    |
   ---------------------------------------- Power
                    |
    Monitor         |  Keep Informed
                    |
                Low Interest
```

#### 커뮤니케이션 계획 (1~3줄)
"누구에게 무엇을 언제 알릴 것인가"

progress 파일에 기록:
```bash
jq '.phases.phase_0.outputs.stakeholders = {...}' ...
```

---

### Step 0-9: 피드백 반영 + 문서 생성

codex 검토 피드백을 분석하고 수용/반론합니다:
1. Critical/High 피드백 → 즉시 반영
2. Medium → 판단하여 수용 또는 근거 있는 반론
3. Low → 기록만

수정 반영 후 **overview.md** 생성:

```markdown
# 프로젝트 개요

## Problem Statement
## Target Users / 페르소나
## Core Jobs (JTBD)
## 의도된 트레이드오프
## 성공 기준
  - North Star Metric
  - Success Criteria
## 핵심 가정 + 리스크
## 핵심 User Stories
## (Medium+) 핵심 플로우
## 기능 목록 (MoSCoW 분류 포함)
## Round별 의존성 그룹
## 기술 스택
## Non-Goals
## 디자인 원칙
### 아키텍처 원칙
(Part A 내용)
### 비주얼 디자인 방향
| 영역 | 결정 | 근거 | 구현 제약 |
|------|------|------|-----------|
| 디자인 자세 | 톤/밀도/금지 규칙 | ... | ... |
| UI 시스템 | 라이브러리/커스터마이징 | ... | ... |
| 앱 쉘+반응형 | 내비/반응형/다크모드/전환 규칙 | ... | ... |

## (Large만) 이해관계자 맵
## 데이터 모델 목록
## (hasBackend=true) API 엔드포인트 목록
## 핵심 플로우 (자연어)
## (hasFrontend=true) 페이지 목록
```

#### 필수 Spec 상세 섹션 (목록 수준)

> **output-guard 정책 준수**: 코드 스니펫, SQL, JSON 스키마 금지. 아래 테이블은 **LISTING 수준**만 작성.
> 상세 스키마/타입/제약조건은 Phase 1 기획 문서에서 정의합니다.

overview.md에 다음 섹션이 **반드시** 포함되어야 합니다:

**1. API 엔드포인트 목록** (`hasBackend=true` 시 필수)

| Method | Path | 설명 | Auth 필요 |
|--------|------|------|----------|
| (각 엔드포인트를 한 줄로 — request/response 상세는 Phase 1에서) |

**2. 데이터 모델 목록** (필수)

| 모델명 | 주요 필드 (이름만) | 관계 |
|--------|-------------------|------|
| (각 모델을 한 줄로 — 필드 타입/제약조건은 Phase 1에서) |

**3. 핵심 플로우** (필수, 자연어로 2-3개)

```
1. 회원가입 → 로그인 → 프로필 조회
2. 로그인 → 게시글 작성 → 목록에서 확인
```
(curl 검증 가능한 상세는 Phase 1에서)

**4. 페이지 목록** (`hasFrontend=true` 시 필수)

| 페이지 | 경로 | 핵심 기능 |
|--------|------|----------|
| (각 페이지를 한 줄로) |

> **검증**: Step 0-10 사용자 승인 전, 위 섹션 누락 시 overview.md가 불완전한 것으로 간주합니다.

**README.md** 생성: 문서 목록 + 빌드/실행 가이드 뼈대.

> 기능 단위 기획(progress의 `planningMode`가 `feature`, full-auto 새 실행의 기본값)에서는 README 문서 목록의 기능 문서를 `features/<기능>.md`로 적는다. 기능 문서는 Phase 1에서 쓰지 않는다. Phase 2에서 그 기능을 구현하기 직전에 쓴다.

---

### Step 0-9.5: 프로젝트 규모 2차 재판정 (최종)

확정된 문서 수/모듈 수로 Large 기준 재검증:
- 기획 문서 8개+ → Large
- 모듈/기능 그룹 4개+ → Large
- 외부/타팀 이해관계자 3팀+ → Large

**1차와 다를 경우**:
- Small/Medium → Large로 변경: `add-dod-key stakeholders_mapped` 호출
  ```bash
  bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh add-dod-key stakeholders_mapped --progress-file {PROGRESS_FILE}
  ```
- Large → Medium/Small로 변경: Large 전용 DoD 키 삭제 (jq로 직접 제거)

progress 파일의 projectSize 업데이트.

---

### Step 0-10: 사용자 승인

overview.md + README.md를 사용자에게 제시하고 승인 요청.

**허용되는 AskUserQuestion**:
- "이 기획을 승인하시겠습니까? 수정이 필요한 부분이 있으면 말씀해주세요."

수정 요청 시 해당 부분 수정 후 재승인 요청.

---

### Step 0-10.5: CLAUDE.md 가드레일 자동 주입

**목적**: 후속 Claude Code 세션이 프로젝트 규칙을 자동 로드하도록 프로젝트 루트에 `CLAUDE.md`를 생성한다.

**조건부 실행**:
- 프로젝트 루트에 `CLAUDE.md`가 **존재하지 않을 때만** 생성 (기존 파일 보존 — protect-files-guard 정책과 정합)
- 이미 존재하면 이 스텝 전체 스킵

**생성 방식**:
```bash
if [[ ! -f "CLAUDE.md" ]]; then
  cp "${CLAUDE_PLUGIN_ROOT}/templates/project-claude-md.md" "CLAUDE.md"
  echo "CLAUDE.md 생성 완료 — 수동으로 Stack/Test/Lint 섹션 채워주세요"
fi
```

**후속 편집**:
- Claude는 생성 직후 Stack/Test/Lint/Package Manager 섹션을 overview.md 기술 스택 결정값으로 채워넣는다 (Read → Edit, 1회)
- 이후 이 파일은 protect-files-guard가 편집을 차단 (사용자만 수정 가능)
- 추가 변경이 필요하면 사용자에게 수정 요청

**progress 기록**:
```bash
jq '.phases.phase_0.outputs.claudeMdCreated = true' ...
```

---

### Step 0-11: Phase 0 결과 기록

**주의**: Progress init은 오케스트레이터에서 이미 완료. 여기서는 outputs 기록만.

1. Phase 0 outputs를 progress 파일에 기록 (assumptions, nsm, successCriteria, premortem, projectSize, stakeholders, implementationOrder)
   - `implementationOrder`: 기획 문서의 구현 순서 배열 (의존성 기반). 예: `["auth.md", "user-profile.md", "dashboard.md"]`
   - 순서 결정 기준: 데이터 모델 의존성 (DB → API → UI), 인증 우선, 공통 모듈 우선
   - 빈 배열이면 Phase 2에서 문서 목록 순서대로 구현
   - 기능 단위 기획이면 이름을 `features/<기능>.md`로 적는다. 예: `["features/auth.md", "features/dashboard.md"]`. 이 목록과 순서가 Phase 1에서 고정하는 전부다
2. DoD 업데이트:
   ```bash
   jq '.dod.pm_approved.checked = true | .dod.pm_approved.evidence = "사용자 승인 완료"
       | .dod.assumptions_documented.checked = true | .dod.assumptions_documented.evidence = "N개 가정 식별 + 우선순위화"
       | .dod.premortem_done.checked = true | .dod.premortem_done.evidence = "Tigers N개, blocking N개 (모두 mitigation 완료)"' ...
   ```
   **Large 프로젝트인 경우** (projectSize가 "Large"이면):
   ```bash
   jq '.dod.stakeholders_mapped.checked = true | .dod.stakeholders_mapped.evidence = "이해관계자 맵 + 커뮤니케이션 계획 완료"' ...
   ```
3. Phase 전이는 오케스트레이터가 수행 (이 스킬에서 하지 않음)
