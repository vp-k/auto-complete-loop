# 기획 문서 공통 규칙

doc-planning 스킬(모든 `{REVIEW_MODE}` 공통)과 `/plan-docs-auto`가 공유하는 규칙입니다.
solo 모드의 fresh-context 검토 서브에이전트도 이 파일을 판정 기준으로 Read합니다.

## 기획 수준 원칙

**MVP 수준 금지 — 프로덕션 릴리즈 수준 기획:**
- "나중에 추가" 식의 미완성 기획은 Critical 피드백으로 분류
- 모든 기능은 에러 처리, 유효성 검증, 보안 포함 완전한 형태
- "추후 구현", "Phase 2에서" 같은 문구 -> 현재 기획에 포함 또는 Non-Goals로 확인

**"나중에 추가"와 "명시한 한계"는 다르다:**
- 동작을 비워 둔 채 "나중에 추가"라고 쓰면 Critical이다.
- 처리하지 않는 범위를 적고, 그 경우의 동작을 정하면 완성된 기획이다. 예: "이 범위는 다루지 않는다. 감지하면 로그를 남기고 화면에 표시한다."
- 명시한 한계는 그 범위가 아래 "피드백 우선순위"의 High 결과를 정상 운영에서 일으키지 않을 때만 쓴다. 일으킨다면 막는 메커니즘을 설계한다.
- unsafe 도메인(아래 Provenance 절의 목록)의 한계는 모델이 정하지 않는다. `blocker`로 사용자에게 넘긴다.

**백엔드 TDD 지원:**
- 백엔드 API/서비스 기획 문서는 반드시 테스트 시나리오 포함
- 각 엔드포인트마다: 정상/유효성실패/인증실패/권한부족/중복 테스트 케이스 명시

**E2E Scenarios (SPEC.md 포함 필수 — Phase 2에서 테스트로 구현):**
- SPEC.md에 다음 형식의 E2E 시나리오 섹션을 포함할 것:

| ID | Scenario | Source (User Story) | Priority | Steps |
|----|----------|-------------------|----------|-------|
| E2E-001 | [시나리오명] | US-F-001, US-B-002 | high | 1. [step] 2. [step] ... |

- 핵심 E2E 시나리오 3-5개 도출 (인증 플로우, CRUD 플로우, 네비게이션 플로우 우선)
- 각 시나리오에 관련 User Story ID를 매핑
- 여러 문서에 걸치는 크로스커팅 시나리오를 명시적으로 표시

## 문서 품질 체크리스트

**기본 품질:**
- [ ] 유저스토리 또는 목적이 명시되어 있는가?
- [ ] 구체적인 데이터 구조가 정의되어 있는가? (해당 시)
- [ ] 에러/예외 시나리오가 포함되어 있는가?
- [ ] 다른 문서와의 참조 관계가 올바른가?
- [ ] 개발자가 추가 질문 없이 구현 가능한 수준인가?

**릴리즈 수준 완성도:**
- [ ] 에러 핸들링이 모든 경로에 정의되어 있는가? (happy path만 있으면 불합격)
- [ ] 인증/인가 요구사항이 명시되어 있는가? (해당 시)
- [ ] 입력 유효성 검증 규칙이 정의되어 있는가?
- [ ] 로깅/모니터링 요구사항이 포함되어 있는가? (해당 시 — `docs/logging-standard.md`가 없는 Small 프로젝트는 SPEC의 해당 섹션)
- [ ] 배포/마이그레이션 고려사항이 있는가? (해당 시)
- [ ] 성능 제약(응답시간, 동시접속, 쿼리 제한)이 명시되어 있는가?

**백엔드 TDD 준비:**
- [ ] API/서비스 문서에 테스트 시나리오가 포함되어 있는가?
- [ ] 각 엔드포인트별 성공/실패 테스트 케이스가 명시되어 있는가?
- [ ] 경계값/예외 상황의 테스트 케이스가 포함되어 있는가?

**조건부 완성도 (projectScope 기반 — progress 파일에 `projectScope`가 없으면(`/plan-docs-auto`) 문서 내용으로 백엔드/프론트 여부를 판단한다):**
- [ ] `hasBackend=true` + status 필드 존재 → 상태 전이 테이블이 있는가? (from→to, 트리거, 부작용)
- [ ] `hasBackend=true` + REST API → 표준 에러 응답 포맷이 정의되어 있는가? (JSON 스키마)
- [ ] `hasFrontend=true AND hasBackend=true` → 핵심 3개 플로우의 레이어별 데이터 흐름이 추적되어 있는가?

## 검토 기준

- 정의 문서 원칙과 충돌하지 않는가?
- Non-Goals를 침범하지 않는가?
- 이미 작성된 문서들과 충돌하지 않는가?
- 데이터 구조/스키마가 일치하는가?
- 용어/명명 규칙이 통일되어 있는가?

## 피드백 우선순위 (영향 기준)

등급은 "이 문서대로 구현해 정상 운영하면 무엇이 잘못되는가"로 매긴다.
설명이 부족하다는 것만으로는 High가 아니다. Critical/High만 재검토 라운드를 부르므로 이 기준이 라운드 수를 정한다.
codex 검토 프롬프트(doc-planning Step 1-2의 2-A)에 같은 기준이 들어 있다. 바꿀 때는 두 곳을 함께 바꾼다.

1. **Critical**: 정의 문서와 충돌, Non-Goals 침범, 동작을 정하지 않은 채 미룬 기능 (위 "MVP 수준 금지")
2. **High**: 정상 운영에서 일어나고 스스로 회복되지 않는 다음 결과
   - 데이터 유실이나 오염, 이중 반영
   - 영구히 멈추는 상태, 복구 경로가 없는 실패
   - 보안이나 인가 우회, 개인정보 노출
   - 비용이나 호출 한도 초과, 금액 오류
   - 문서 간 계약 불일치로 구현이 틀려지는 경우 (테이블, 키, API 필드, 이벤트 형식)
   - 위 결과를 막는 데 필요한 정보가 빠져 구현자가 추측해야 하는 경우
3. **Medium**: 그 밖의 누락, 모호함, 예시 부족, 테스트 시나리오 보강. 스스로 회복되고 그 한계가 문서에 적힌 경우도 Medium까지다
4. **Low**: 표현, 명명, 로그 세부, 형식

**명시한 한계는 결함이 아니다.** 위 "기획 수준 원칙"의 조건을 지킨 한계 문장은 그 자체로 지적하지 않는다.

## [NEEDS-CLARIFICATION] 태그 프로토콜

**원칙**: AI는 문서에 근거 없는 결정을 **추측으로 채우지 않는다**. 정보가 부족하거나 결정이 필요한 지점은 `[NEEDS-CLARIFICATION: <질문>]` 리터럴 태그로 마크업한다.

### 사용 규칙

**태그 형식**:
```markdown
[NEEDS-CLARIFICATION: 비밀번호 재설정 시 이메일 링크 유효기간은 몇 분인가?]
[NEEDS-CLARIFICATION: 주문 취소 가능 시점 — 결제완료 후 N시간 또는 배송시작 전?]
```

**사용 시점 (문서 작성 중)**:
- 기술 결정이 사용자 입력을 요구하지만 아직 답이 없을 때
- 여러 해석이 가능한 요구사항에서 합의 전 단계
- 외부 서비스 사양/API 키/정책이 확인 필요할 때
- 보안/성능 임계값이 명시되지 않아 추정해야 할 때

**금지 사용**:
- 단순 구현 디테일(코드 레벨) 결정에는 사용하지 않음 (그런 건 Phase 2에서 해결)
- "나중에 결정" 용도로 방치 금지 — 반드시 Phase 1 완료 전 모두 해소

### 해소 프로세스

1. **작성 중**: 문서에 `[NEEDS-CLARIFICATION: ...]` 태그 삽입 후 계속 작성 (블로킹되지 않음)
2. **smoke 스크립트와 인수 테스트를 만들기 전**: 각 태그를 목록으로 추출 → AskUserQuestion으로 한 번에 질의 (doc-planning Step 1-6.5)
3. **사용자 답변 수신**: 해당 태그를 구체 결정으로 치환 + `docs/adr/` 하위에 결정 ADR 추가 권장
4. **Phase 1 완료 게이트**: `shared-gate.sh clarification-gate` 통과 필수 (잔존 0건 요구)

### 검증

Phase 1 → Phase 2 전이 시 **clarification-gate**가 HARD_FAIL:
```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh clarification-gate docs/
```

1개라도 잔존하면 Phase 2 진입 차단. 모두 해소한 뒤에만 구현 시작 가능.

## Provenance 마커 프로토콜 (SPEC 핵심 섹션 출처 4분류)

**원칙**: SPEC의 모든 결정에는 **출처**가 있어야 한다. "태그가 없다 = 명확하다"는 부재 증명이
아니라, 섹션마다 출처를 명시하는 존재 증명을 요구한다 (스펙 공백 시 임의 구현 금지 규칙의 기획 단계 버전).

### 마커 형식 (핵심 섹션 헤딩 직후 첫 비공백 줄, 섹션당 정확히 1개)

```markdown
<!-- provenance: user-fact -->                      ← 사용자 요구사항/답변에서 직접 확인된 사실
<!-- provenance: repo-fact:src/auth/jwt.ts -->      ← 레포에서 확인된 사실 (확인 경로 인용)
<!-- provenance: assumption: REST가 관례이고 되돌리기 쉬움 -->  ← 안전한 기본값 (근거 필수)
<!-- provenance: blocker -->                        ← 사용자 결정 필요 (아래 해소 프로세스)
```

**대상 섹션**: Success Criteria, User Stories(F/B), Data Model, API Contract, Constraints, Context & Existing System

### 4분류 판정 기준

| 분류 | 조건 |
|------|------|
| `user-fact` | 요구사항 원문 또는 사용자 답변(AskUserQuestion/NEEDS-CLARIFICATION 해소)에 근거 |
| `repo-fact:<path>` | 기존 레포 코드/설정에서 확인 (브라운필드) — 확인한 경로를 반드시 인용 (**게이트가 경로 실존을 검증** — 플레이스홀더/가짜 경로는 거부됨) |
| `assumption: <근거>` | 국소적·가역적·비파괴적 기본값만 허용. 근거 없는 assumption은 게이트가 거부 |
| `blocker` | 인간 권한/외부 비용/파괴적 선택이 걸린 결정 — 추정 금지 |

**unsafe 도메인은 assumption 금지** (user-fact 또는 blocker만):
자격증명/시크릿/API 키, 결제/환불 정책, 프로덕션 배포 권한, 파괴적 데이터 작업(drop/truncate/삭제·보존 정책), 개인정보(PII) 처리.

### 해소 프로세스

1. **작성 중**: 섹션 완성 시점에 마커 1개를 기록하며 작성 (분류 판단 자체가 스펙 품질 점검)
2. **blocker 처리**: 각 blocker를 `[NEEDS-CLARIFICATION: <질문>]` 태그로 전환 → 기존 batch-ask 플로우로 사용자 질의 → 답변 반영 후 마커를 `user-fact`로 교체
3. **assumption 처리**: Phase 0에서 채택한 assumption은 착수 전에 pm-planning **Step 0-0.6**이 한 번에 확인받는다
   (확인된 항목은 `user-fact`로 승격되므로 Phase 1 문서에 assumption으로 남지 않는다).
   Phase 1 문서를 쓰다가 **새로 생긴 assumption**은 그때 따로 묻지 않고 마커만 달아 두었다가,
   Step 1-6.5의 clarification batch-ask에서 잔존 `[NEEDS-CLARIFICATION]` 태그와 **같은 질문에 합쳐** 확인한다.
   질의 왕복을 늘리지 않는 것이 개입 최소 원칙이다. 확인 후 마커를 `user-fact`로 바꾸고
   `record-decision --scope planning --source clarification`으로 결정을 남긴 뒤 **provenance-gate를 재실행**한다.
4. **게이트**: `shared-gate.sh provenance-gate` — 마커 누락/중복/근거 없는 assumption/unsafe-assumption/blocker 잔존 시 HARD_FAIL (clarification-gate 직전에 실행)
