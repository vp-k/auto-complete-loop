# Phase 2: Implementation

Loaded by the full-auto orchestrator at Phase 2 entry via Read.
No Ralph/progress/promise code — managed by the orchestrator.

> `{PROGRESS_FILE}`은 오케스트레이터(full-auto.md "파라미터" 표)가 정한 값으로 치환한다
> (codex/solo: `.claude-full-auto-progress.json`, teams: `.claude-full-auto-teams-progress.json`).

## 전제 조건

- Phase 1 완료 (기획 문서 완성)
- Pre-mortem 가드 통과 (blocking Tiger 모두 mitigation 완료)
- `shared-rules.md`가 이미 로드된 상태

## Phase 2 절차

### Step 2-1: 맥락 파악

1. overview.md (정의 문서) 읽기 — 기술 스택, 아키텍처 파악
2. SPEC.md 확인 (없으면 기획 문서들로부터 자동 생성)
3. README.md에서 구현할 문서 목록 추출
3.5. **hasFrontend=true이면 `docs/DESIGN.md` 읽기** — 색·간격·모서리·폰트·상태 표현의 계약. UI 코드를 쓰기 전에 반드시 로드한다 (이 문서 없이 UI를 구현하면 매 화면 값이 새로 발명된다).
4. 구현 순서 결정:
   - progress 파일의 `phases.phase_0.outputs.implementationOrder` 확인
   - 배열이 존재하고 비어있지 않으면 → 해당 순서대로 구현 (Phase 0에서 의존성 분석 완료)
   - 배열이 없거나 비어있으면 → 의존성 기반으로 직접 순서 결정 (DB → API → UI)

#### DoD 로드
DoD의 단일 출처는 progress 파일의 `dod` 체크리스트다 (별도 `DONE.md`는 사용하지 않음 — 어떤 게이트도 읽지 않는다).
`bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh status --progress-file {PROGRESS_FILE}`로 현재 항목을 확인하고,
프로젝트 고유 기준이 필요하면 `add-dod-key <key> "<설명>"`으로 추가한다 (evidence 없이 checked=true 불가).

### Step 2-1.5: DRY 사전 분석

구현 시작 전 기존 코드베이스에서 재사용 가능한 패턴/유틸리티를 탐색합니다:

1. **유사 패턴 탐색**: 기존 코드에서 새 기능과 유사한 패턴, 헬퍼, 유틸리티 함수 검색
2. **공통 모듈 확인**: 프로젝트에 이미 존재하는 공통 모듈(utils, helpers, shared 등) 파악
3. **중복 방지 목록 작성**: 재사용할 수 있는 기존 코드 목록을 progress의 `context`에 기록
   ```json
   "context": {
     "reusablePatterns": ["기존 auth middleware 재사용", "shared/validators.ts 활용"]
   }
   ```
4. **위반 시**: 구현 중 기존 유틸리티와 동일 기능을 새로 작성하려 하면 기존 것을 사용
5. **같이 고쳐야 할 곳부터 찾는다**: 함수나 데이터 모양을 바꾸면 그것을 쓰던 다른 코드도 영향을 받는다.
   손대기 전에 grep으로 그런 곳을 찾아 적어 둔다. 그 함수를 부르는 코드, 그것을 검사하는 테스트와 테스트용 샘플 데이터, 설정 파일, 다른 모듈에 내보내는 부분이 대상이다.
   목록을 다 만든 다음에 고치기 시작한다.
6. **구현 사다리**: 새 코드는 마지막 수단이다. 아래 표를 1번부터 차례로 확인한다. 요구를 빠짐없이 채우는 줄을 만나면 그 방법을 쓰고 멈춘다.

   | 순서 | 확인할 것 | 맞으면 |
   |------|-----------|--------|
   | 1 | SPEC에 없고 지금 작업에도 필요 없는 기능인가 | 만들지 않는다 |
   | 2 | 같은 일을 하는 코드가 이 프로젝트에 이미 있는가 | 그 코드를 쓴다 |
   | 3 | 언어의 표준 라이브러리나 브라우저, 운영체제, DB가 기본으로 주는 기능으로 되는가 | 그 기능을 쓴다 |
   | 4 | 이미 설치된 라이브러리로 되는가 | 그 라이브러리를 쓴다 |
   | 5 | 위 넷이 모두 아니다 | 요구를 채우는 만큼만 새로 쓴다 |

   SPEC에 있는 기능은 1번을 이유로 빼지 않는다. 직접 짜도 몇 줄이면 끝나는 일이라면 그 때문에 새 라이브러리를 추가하지 않는다.
7. **줄이지 않는 것**: 코드를 짧게 만들려고 아래를 생략하지 않는다. 구현 사다리도 이것을 빼는 이유가 되지 않는다.
   - 밖에서 들어오는 값의 검사. 사용자 입력, 외부 API 응답, 업로드 파일처럼 우리가 통제하지 못하는 값이다.
   - 실패했을 때 데이터가 사라지거나 망가지지 않게 하는 에러 처리
   - 보안
   - 접근성. 키보드만 쓰거나 화면 낭독기를 쓰는 사람도 쓸 수 있게 하는 것이다.
   - SPEC이 요구한 것
8. **버그는 원인이 있는 곳을 고친다**: 증상이 드러난 곳에 땜질 코드를 붙이지 않는다.
   원인이 여러 곳에서 함께 쓰는 코드에 있으면 그 코드 한 곳을 고친다. 그 코드를 쓰는 다른 곳도 grep으로 찾아 같은 버그가 남지 않았는지 본다.
9. **코드를 옮기거나 합칠 때**는 원래 있던 입력 검사와 에러 처리도 함께 옮긴다. 옮기는 도중에 가장 쉽게 빠지는 것이 이런 안전장치다.
10. **일부러 단순하게 둔 곳은 주석으로 알린다**: 지금 규모에서는 충분하지만 커지면 바꿔야 하는 코드가 있다.
    그런 곳에는 `shortcut: <어디까지 버티는지>, <언제 바꿀지>` 형식의 주석을 단다. 예: `// shortcut: 요청 횟수 제한을 서버 메모리에만 저장, 서버가 2대 이상이 되면 Redis로 옮긴다`.
    리뷰어는 이 주석을 실수가 아니라 알고 내린 결정으로 본다. 나중에 바꾸기 비싼 결정이면 `record-decision`에도 남긴다.

### Step 2-1.8: 구현 스코프 검증

progress 파일의 `phases.phase_0.outputs.projectScope`를 읽어 레이어별 구현 계획을 확인합니다.

1. `hasFrontend: true` → 구현 문서/티켓 목록에 프론트엔드 항목이 1개 이상 존재하는지 확인
2. `hasBackend: true` → 구현 문서/티켓 목록에 백엔드 항목이 1개 이상 존재하는지 확인
3. **누락 발견 시**: SPEC.md의 해당 레이어 User Stories를 기반으로 문서를 자동 생성하고 티켓 분할에 포함
4. `projectScope`가 null이면: **Phase 0 Step 0-2.5로 되돌아가 projectScope를 정의한 후 재시도** (Phase 1→2 게이트에서 이미 차단되어야 하지만 이중 안전장치)

**절대 금지**: 한 레이어만 구현하고 Phase 3으로 넘어가는 것. `hasFrontend: true`인데 프론트엔드 구현 없이 Phase 2를 완료할 수 없습니다.

### Step 2-1.9: 스펙 공백 대응 절차 (임의 구현 금지)

구현 중 SPEC/설계 문서에 없는 **동작 결정**(새 엔드포인트, 스키마 필드, UX 흐름, 외부 서비스 연동 등)이 필요해지면 **임의로 구현하지 않는다**. 반드시 다음 중 하나로 처리:

- **(a) 자유 구현 허용 범위**: 사소하고 스펙과 모순 없는 구현 세부(변수명, 내부 구조, private 헬퍼 분리 등)는 자유롭게 결정. 단, **"동작 계약"에 영향을 주는 것(API 응답 형태, 저장 스키마, 사용자 가시 동작, 외부 연동)은 전부 (b) 또는 (c)로** 처리한다.
  자유 구현이라도 **되돌리기 비싼 것은 기록한다** — 판정 기준은 하나다: **다른 US가 이것에 의존하게 되는가?**
  (공용 유틸·상태 관리 방식·에러 처리 규약·디렉토리 경계·공유 타입 정의 등) 예 → 기록, 아니오 → 기록 불필요.
  ```bash
  bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision \
    --progress-file {PROGRESS_FILE} \
    --what "서버 상태를 TanStack Query로, 클라이언트 상태를 Zustand로 분리" \
    --why "US-B-004 이후 모든 화면이 이 규약 위에 작성되므로 나중에 바꾸면 전 화면을 고쳐야 한다" \
    --alternatives "Redux Toolkit 단일화(보일러플레이트 과다)" --reversible no \
    --scope implementation --source inline
  ```
- **(b) 보류 + 태깅**: `docs/CLARIFICATIONS.md`(없으면 생성)에 항목을 **append**하고, 해당 US 구현을 보류한 뒤 다른 태스크를 진행한다. 형식:
  ```markdown
  ## US-B-003
  - 질문: [NEEDS-CLARIFICATION: 리프레시 토큰 만료 후 재로그인 흐름이 정의되지 않음]
  - 보류 중인 구현: POST /auth/refresh 만료 분기
  ```
  **SPEC.md·overview.md·docs/specs/·docs/plans/에 쓰지 않는다** — 구현 Phase에서 이 파일들은 protect-files-guard가 차단하고(동결된 SPEC 해시 보호), 태그를 넣으려다 훅에 막혀 질문이 통째로 사라지는 것이 실제 실패 모드였다. `docs/CLARIFICATIONS.md`는 보호 대상이 아니므로 차단 없이 기록된다. clarification-gate는 Phase 1→2 전이에서 한 번 실행되고 Phase 2 이후에는 자동 실행되지 않으므로, Phase 4 Step 4-6.6이 이 게이트를 **재실행**해 `docs/` 아래 `*.md`의 잔존 태그를 다시 잡는다(재기록 → stop-hook fail-closed). 그래서 Phase 2에 남긴 질문도 완주를 차단한다 — 조용히 묻히지 않는다.
- **(c) 즉시 질의**: 즉답이 필요하면 AskUserQuestion으로 사용자에게 질문한다. 결정되면 **스펙 문서에 먼저 반영한 후** 구현한다 (스펙이 항상 코드보다 먼저 갱신된다). SPEC.md는 동결 후 protect-files-guard가 차단하므로 반영은 Step 2-1.10의 unlock 절차(`acceptance-unlock --approved-by-user` → 수정 → `acceptance-freeze --approved-by-user`)로만 한다. 이 사용자 답변이 그 절차의 승인이다. (b)로 보류했던 항목을 해소할 때는 `docs/CLARIFICATIONS.md`의 해당 태그를 결정 내용으로 **교체**한다.

**(b)·(c)가 해소되면 결정 로그에도 기록한다 (필수)** — `docs/CLARIFICATIONS.md`는 "무엇을 물었나"를 추적하고,
결정 로그는 "무엇으로 확정했고 왜인가"를 iteration 단위로 남긴다:

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision \
  --progress-file {PROGRESS_FILE} \
  --what "리프레시 토큰 만료 후에는 재로그인으로 보내고 자동 갱신하지 않기로 확정 (US-B-003)" \
  --why "사용자가 만료를 보안 경계로 쓰겠다고 답했고 SPEC AC-B-003-2를 그에 맞춰 갱신했다" \
  --reversible no --scope implementation --source clarification
```

**디자인 값도 동작 계약이다 (hasFrontend=true)**: 색상·간격·모서리·폰트·그림자·상태 표현(빈/로딩/에러/disabled/focus)은
사용자에게 보이는 결정이므로 위 (a)의 "자유 구현 세부"가 **아니다**. `docs/DESIGN.md`에 있는 값만 사용하고,
없는 값이 필요하면 코드에 넣기 전에 DESIGN.md의 결정 표를 먼저 고친다(= (c) 절차). 근거 없이 새 값을 코드에
넣는 것이 디자인 드리프트의 유일한 발생 경로다. design-polish 계약(`.design-polish/design-decisions.json`)이
설정된 프로젝트에서는 이 위반이 `design-polish-gate`의 `tokenDrift.newViolationCount`로 계측된다.

**Scope 추가 금지**: 스펙에 없는 기능을 "있으면 좋을 것 같아서" 추가하지 않는다. 리뷰에서 IMPL-* finding으로 잡히는 것과 별개로, 구현 단계에서 사전 차단한다.

**e2e.applicable 기록 규칙**: 모델이 임의로 `phases.phase_2.e2e.applicable = false`를 기록하는 것 금지. 프로젝트 유형 감지 결과에 따라서만 기록한다 — 감지 로직/서브커맨드가 있으면 그 결과를 사용하고, 없으면 AskUserQuestion으로 사용자 확인 후 기록한다.

### Step 2-1.10: 인수 테스트 + SPEC 동결 준수 (수정 금지)

Phase 1에서 생성된 `tests/acceptance/`는 `acceptance-freeze`로 해시 동결된 상태이며,
**동결 시점의 SPEC 파일 해시도 manifest에 함께 동결**됩니다 (v4.8.0).

- **tests/acceptance/** 수정 금지**: protect-files-guard 훅이 동결 후 Edit/Write를 차단하며, 훅을 우회한 수정도 `acceptance-gate`의 해시 무결성 검사가 잡는다 (**변조·삭제 = FAIL**, 동결 목록에 없는 **파일 추가 = WARN**: 추가는 기존 어서션을 약화시키지 못하므로 차단하지 않고 `addedFiles`로 기록한다 — 추가 파일도 run.sh가 실행하므로 total 증가는 정상). 구현 Phase의 목표는 **자신이 수정할 수 없는 이 테스트를 green으로 만드는 것**이다.
- **SPEC 수정 금지**: `acceptance-gate`가 동결된 SPEC 해시를 대조한다 — 동결 후 SPEC이 조금이라도 바뀌면 완주 불가. 게이트를 재실행해도 우회되지 않는다 (해시 갱신은 승인 재동결로만).
- **테스트/SPEC이 틀렸다고 판단되면 = 스펙 문제**: 아래 **동결 해제 절차**를 따른다. 훅이 파일을 차단하므로 절차 없이는 편집 자체가 불가능하다 (예전 지침대로 "승인받고 그냥 고친다"를 시도하면 훅에 막혀 교착된다).
- **구현 편의를 위한 테스트 완화·스펙 약화는 스펙 변경이 아니다 — 금지.**

**동결 해제 절차 (unlock → 수정 → 재동결)**

1. **사용자 승인**: AskUserQuestion으로 "무엇이 왜 틀렸고, 어떻게 고칠 것인지"를 제시해 승인받는다. 승인 없이 다음 단계로 가지 않는다.
2. **해제**: `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh acceptance-unlock --approved-by-user --reason "<승인받은 사유>"`
   → `.claude/acceptance-unlock.json` 토큰이 생성되고, protect-files-guard가 `SPEC.md`와 `tests/acceptance/**` 편집을 한시 허용한다(차단 대신 경고만). `--approved-by-user` 없이 실행하면 거부된다. overview.md·docs/specs/·docs/plans/는 여전히 차단된다.
3. **수정**: SPEC과 인수 테스트를 고친다. 스펙이 바뀌었으니 테스트가 바뀌는 것이지, 그 역이 아니다.
4. **재동결**: `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh acceptance-freeze --approved-by-user`
   → 토큰이 **소비(삭제)**되고, 사유가 manifest의 `refreezeHistory`에 기록된다 (테스트 + SPEC 해시 동시 갱신).
5. **재검증**: `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh acceptance-gate` 재실행.
   토큰이 남아 있으면 게이트가 FAIL(`unlock pending — re-freeze first`)하고 stop-hook이 완주를 차단한다 — 즉 **해제하고 재동결하지 않은 채로는 끝낼 수 없다**.

**manifest 부재 (Phase 1을 `--start-phase`로 건너뛴 경우)**

`tests/acceptance/.manifest.json`이 없으면 동결할 인수 테스트 자체가 없다. 이때는 **사용자가 명시적으로 `--start-phase N`(N≥2)을 지정한 행위 자체가 "기획 산출물을 건너뛴다"는 승인**이므로 AskUserQuestion을 다시 하지 않는다 (무인 재개 경로):

1. `templates/acceptance-tests-guide.md`를 Read하고, SPEC의 AC로부터 인수 테스트를 **구현 착수 전에** 생성한다 (지금은 red가 정상).
2. `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh acceptance-freeze --approved-by-user --reason "start-phase skip" --approved-by "--start-phase flag"`로 동결한다 (manifest에 `approvedBy: "--start-phase flag"`가 기록되어 사후에 근거를 추적할 수 있다).
3. 이후는 일반 동결과 동일하다 — 고치려면 위 **동결 해제 절차**를 거친다.

manifest가 **있는데** 내용이 틀린 경우는 이 경로가 아니라 동결 해제 절차다.

---

### Step 2-2: 프로젝트 구조 설계

Claude가 직접 최적의 구조 설계:
1. 디렉토리 구조
2. 기술 스택 세부 결정 (버전, 라이브러리)
3. 설정 파일 구성
4. 프로젝트 스캐폴딩 생성

**기술 스택 세부 결정은 결정 로그에 남긴다 (필수)** — 여기서 고른 라이브러리·버전은 이후 모든 US가
그 위에 얹히므로 사실상 되돌릴 수 없다. SPEC이 "무엇을"만 정하고 "무엇으로"는 이 단계가 정하기 때문에,
기록하지 않으면 왜 그 라이브러리인지 아무 곳에도 남지 않는다. 항목별로 1건씩:

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision \
  --progress-file {PROGRESS_FILE} \
  --what "ORM을 Prisma 5.x로, 마이그레이션을 prisma migrate로 고정" \
  --why "SPEC의 관계형 제약이 강하고 타입 생성이 TS 계약 검증과 직결되며 팀 표준에 이미 존재한다" \
  --alternatives "Drizzle(마이그레이션 성숙도 부족)" --reversible no \
  --scope implementation --source inline
```

아래 `context.architecture`는 **요약 스냅샷**이고, 결정 로그는 **이유가 붙은 이력**이다. 둘 다 남긴다.

progress 파일에 아키텍처 맥락 저장 (크래시 복구용):
```json
"context": {
  "architecture": "기술 스택 + 핵심 결정",
  "patterns": "설계 패턴"
}
```

초기 커밋 (롤백 기준점):
```bash
git add -A && git commit -m "[auto] 프로젝트 스캐폴딩 완료"
```

**Docker 빌드 검증** (Dockerfile 존재 시):
```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh docker-build-check --progress-file {PROGRESS_FILE}
```
- PASS → 진행
- FAIL → Dockerfile 수정 후 재시도 (L0-L5 에스컬레이션). 코드 구현 전에 빌드 환경 확보.
- SKIP → Dockerfile 없음 (정상)

### Step 2-2.7: E2E 인프라 셋업 (1회성)

프로젝트 스캐폴딩 완료 후, 티켓 분할 전에 E2E 테스트 인프라를 구성합니다.

#### 적용성 판단
- 순수 라이브러리/CLI 도구 → `phases.phase_2.e2e.applicable = false`, `dod.e2e_pass = {"checked": true, "evidence": "N/A: pure library"}`, 이후 E2E 스텝 전부 스킵
- 나머지(web/API/flutter/mobile) → 진행
- `applicable = false` 기록은 Step 2-1.9의 e2e.applicable 기록 규칙을 따른다 (프로젝트 유형 감지 결과 기반만 허용, 임의 기록 금지)

#### E2E 스킬 로드 + 프로젝트 분석
```
Read ${CLAUDE_PLUGIN_ROOT}/skills/e2e-setup/SKILL.md
```
스킬의 섹션 1(프로젝트 분석)에 따라:
1. 프로젝트 유형 감지 (web/flutter_mobile/flutter_web/api/native_mobile)
2. 데이터 전략 결정 (real-server vs mock-server)
3. 플랫폼별 환경 검증 (에뮬레이터, 브라우저 등)
   - 환경 미충족 시: 스킬의 폴백 전략 적용

**데이터 전략은 결정 로그에 남긴다 (필수)** — real-server/mock-server 선택은 이후 작성될 모든 E2E
시나리오의 형태를 결정하고, 폴백으로 강등된 경우 "왜 진짜 서버를 못 썼는지"가 남지 않으면
나중에 그 시나리오들의 신뢰도를 판단할 수 없다:

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-decision \
  --progress-file {PROGRESS_FILE} \
  --what "E2E 데이터 전략을 mock-server(MSW)로 결정" \
  --why "결제 게이트웨이 샌드박스 자격증명이 없어 real-server로는 US-B-007 시나리오를 완주할 수 없다" \
  --alternatives "real-server(외부 의존으로 비결정적)" --reversible yes \
  --scope implementation --source inline
```

`fallbackReason`에 폴백 사유를 적었다면 같은 사유를 `--why`에 그대로 쓴다.

#### SPEC.md에서 E2E 시나리오 도출

SPEC.md에 E2E Scenarios 섹션이 있으면 해당 시나리오를 사용.
없으면 스킬의 섹션 4(시나리오 도출)에 따라 3-5개 도출:
- Web: 페이지 네비게이션 + 폼 제출 + API 연동 시나리오
- Flutter: 화면 이동 + 위젯 인터랙션 + 상태 변경 시나리오
- API: 엔드포인트 체인 시나리오 (인증 → CRUD → 권한 검증)

#### progress 파일에 E2E 정보 기록

```json
"phases": {
  "phase_2": {
    "e2e": {
      "applicable": true,
      "projectType": "web | flutter_mobile | flutter_web | api | native_mobile",
      "dataStrategy": "real-server | mock-server",
      "e2eFramework": "playwright | integration_test | supertest | pytest | maestro",
      "fallbackReason": null,
      "scenarios": [
        {"id": "E2E-001", "title": "회원가입→로그인→대시보드", "source": "SPEC.md US-001,US-002", "priority": "high", "status": "pending", "testFile": null}
      ]
    }
  }
}
```

#### 프레임워크 설치 + 데이터 인프라 구성

스킬의 섹션 2(플랫폼별 E2E 전략)에 따라 프레임워크 설치 및 데이터 인프라(seed/cleanup 또는 MSW) 구성.

설치 후 기존 빌드 확인:
```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh quality-gate --progress-file {PROGRESS_FILE}
```

커밋:
```bash
git add -A && git commit -m "[auto] E2E 프레임워크 + 인프라 설정"
```

**Iteration 관점**: 이 스텝은 독립 iteration으로 분리 가능 (프레임워크 설치 + 시나리오 도출).

### Step 2-2.4: 기능 문서 작성과 동결 (`planningMode=feature`일 때만)

기능 단위 기획에서는 기능 문서가 아직 없다. Step 2-4 루프에서 기능 하나를 시작할 때마다 이 순서를 따른다.
`jq -r '.planningMode // "docs"' {PROGRESS_FILE}` 값이 `docs`이면 이 절을 건너뛴다.

1. `docs/features/<기능>.md`를 쓴다. 250줄 안에서 아래만 쓴다.
   - 모듈과 파일 배치, 내부 흐름, 경계 조건과 에러를 SPEC 에러 코드에 대응시킨 표, 이 기능에서 쓸 테스트 목록
   - API 필드, 데이터 모델, 에러 코드 같은 외부 계약은 SPEC.md에 있다. 다시 쓰지 않고 US-ID로 가리킨다.
2. SPEC에 없는 API 필드, 에러 코드, 테이블을 기능 문서에서 새로 만들지 않는다. 필요하면 Step 2-1.9 스펙 공백 절차를 따른다.
   이 문서는 따로 리뷰 라운드를 돌지 않는다. 구현 뒤 문서당 코드 리뷰(Step 2-4의 4)가 문서와 코드를 함께 본다.
3. 기능 문서만 커밋한 뒤 동결한다.
   ```bash
   git add docs/features/<기능>.md && git commit -m "docs: <기능> 기능 문서 [US-X-###]"
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh feature-spec-freeze --file docs/features/<기능>.md
   ```
   - 다른 파일에 커밋 안 된 변경이 있으면 동결이 거부된다. 기능 문서는 구현 전에 쓰고 동결한다.
   - 250줄을 넘으면 거부된다. 기능을 나누거나 SPEC에 있는 내용을 지운다.
4. 동결 뒤에는 protect-files-guard가 그 문서 편집을 막는다. 고쳐야 하면 Step 2-1.10의 동결 해제 절차를 따른다.
   재동결(`acceptance-freeze --approved-by-user`)이 기능 문서 해시도 다시 계산한다.
5. `acceptance-gate`는 완료된 기능마다 동결 기록이 있는지 보고, 동결 뒤 문서가 바뀌었으면 FAIL한다.

통합 테스트 시점은 shared-rules.md의 "테스트 범위"를 따른다. 원격 DB 통합 테스트는 기능을 닫을 때 한 번 돌리고, E2E는 모든 기능이 끝난 뒤 Step 2-6.7에서 돌린다.

### Step 2-2.5: Acceptance Criteria 매핑 (문서별 — AI 호출 없음)

각 문서 구현 시작 전, Phase 3 리뷰 기준을 **이미 존재하는 계약에서 매핑**한다. v4.2.0부터 SPEC AC가 동결 인수 테스트(`tests/acceptance/`)로 존재하므로, 별도 AI 호출로 기준을 새로 도출하는 것은 중복이다 — codex를 호출하지 않는다:

1. SPEC.md에서 이 문서가 커버하는 US(US-F-*/US-B-*)의 AC(AC-F-*/AC-B-*) 문장을 추출 — SPEC 을 통째로 읽지 않고 `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh doc-section <US-ID>` 로 해당 US 섹션만 뽑는다 (제목 매치가 없으면 본문 grep 으로 폴백, `--list` 로 제목 좌표 확인)
   - 매핑되는 US가 없는 횡단 문서(logging-standard, error-policy 등)는 **빈 배열 `[]`이 정상**이다 — AC를 억지로 만들어내지 않는다 (Phase 3 리뷰는 해당 문서의 규칙 준수 자체를 검토)
2. `tests/acceptance/`에서 해당 US의 동결 테스트 파일명을 확인
3. AC 문장(+ 동결 테스트 파일 참조)을 아래 형태로 progress 파일에 저장 — Phase 3 리뷰 프롬프트와 doc-split의 AC 분배(Step 2-3.5)가 이 필드를 소비한다:
```json
"phases": {
  "phase_2": {
    "documents": [{
      "name": "auth.md",
      "acceptanceCriteria": [
        "AC-B-001-1: 유효한 자격증명으로 200 + Access/Refresh 발급 (tests/acceptance/us-b-001-*.sh)",
        "AC-B-001-2: 잘못된 비밀번호로 401 + AUTH_INVALID_CREDENTIALS",
        "..."
      ]
    }]
  }
}
```

Phase 3 코드 리뷰 시 이 기준을 codex 프롬프트에 포함하여 검증.

### Step 2-3: 문서별 티켓 분할

문서 구현 시작 전 해당 문서를 티켓으로 분할:
1. DB/스키마 변경 -> 별도 티켓
2. API 엔드포인트별 -> 별도 티켓
3. 프론트엔드 페이지/컴포넌트별 -> 별도 티켓
4. 각 티켓은 독립적으로 빌드/테스트 검증 가능

#### Scope Challenge Gate

티켓 분할 후 다음 기준으로 범위를 점검:
- **경고 조건**: 티켓당 예상 변경 파일 10개 초과 또는 신규 클래스/모듈 3개 이상
- **경고 발생 시**: 추가 분할을 시도하고, 분할 불가 시 사유를 progress에 기록
- **기록**: `phases.phase_2.scopeChallenges`에 경고 발생 티켓과 조치 결과 기록

### Step 2-3.5: TOO_BIG 문서 분할 (record-error exit 4 수신 시)

`record-error`가 **exit 4**를 반환하면 (L3 예산 소진 + 현재 문서 분할 가능),
L4 범위 축소 전에 문서를 분할해 재시도한다:

1. 부모 문서 + SPEC.md를 다시 읽고 내용을 2~5개 자식 문서로 분할 작성:
   `docs/<부모스템>-part1.md`, `docs/<부모스템>-part2.md`, ...
2. **AC 합집합 = 부모 AC** — 부모의 acceptanceCriteria가 자식들에 누락 없이 분배되어야 한다
3. README.md 문서 목록에 자식 문서 추가
4. 분할 기록 (부모 split 전환 + 자식 pending 등록 + 에스컬레이션 L1 리셋을 원자 처리):
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh doc-split record --parent <부모.md> --children <a.md,b.md,...> --progress-file {PROGRESS_FILE}
   ```
5. 첫 자식 문서부터 Step 2-4 루프를 재개

제약: `doc-split record`는 exit 4가 기록한 `pendingSplit` 없이는 거부된다. 분할은 문서당
1회만 가능 (자식이 다시 L3를 소진하면 L4 범위 축소). 상세: error-escalation-rules.md.

### Step 2-4: 자동 구현 루프

모든 문서에 대해 순차적으로:

1. **문서 읽기 -> 구현 항목 추출**
   - progress: 해당 문서를 `in_progress`로 변경

   **컨텍스트 재로드 (각 문서 시작 시)**:
   - SPEC.md (또는 docs/api-spec.md)에서 해당 문서의 API 엔드포인트 + 데이터 모델 섹션을 다시 읽는다 — **섹션만**: `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh doc-section <US-ID|섹션 제목>` (통째 Read 는 `context.read.large` 로 기록된다. shared-rules "긴 파일 읽기 규칙")
   - 이전 문서에서 확립된 패턴 (인증 방식, 응답 래퍼 구조, 에러 형식)을 확인한다
   - progress.phases.phase_2.context.reusablePatterns를 참조한다

2. **Claude가 구현 계획 수립 + 직접 코드 작성**
   - 백엔드: 테스트 우선 개발 (TDD)
     1. 실패하는 테스트 먼저 작성 — **describe/it 타이틀에 User Story ID 태깅 필수**
        ```ts
        // 예시 (Jest/Vitest)
        describe('[US-B-001] AuthController.login', () => {
          it('[US-B-001] 유효한 자격증명으로 200 + Access/Refresh 발급', async () => {...});
          it('[US-B-001] 잘못된 비밀번호로 401 + AUTH_INVALID_CREDENTIALS', async () => {...});
        });
        ```
        ```python
        # 예시 (pytest)
        class TestAuthLogin:
            """[US-B-001] 로그인 엔드포인트"""
            def test_us_b_001_valid_credentials_returns_200(self): ...
        ```
        - **규칙**: 테스트 파일당 최소 1개의 `US-F-*` 또는 `US-B-*` 식별자가 describe 또는 함수 이름에 포함되어야 한다
        - **목적**: `shared-gate.sh test-quality`의 US 커버리지 측정 + RTM 역추적
     2. 테스트 통과하는 최소 코드 작성
     3. 리팩토링
     - Red와 Green은 새로 쓴 테스트 파일만 돌린다. 전체 테스트는 3번 품질 게이트에서 한 번 돌린다. 범위 규칙은 shared-rules.md의 "테스트 범위"에 있다.
     - **테스트가 지키는 것 확인 (v4.26.0)**: 테스트마다 두 가지 수정을 상상한다. 동작은 그대로 두고 내부만 바꿨을 때 깨지면 구현을 되뇌는 테스트다. 동작을 깨뜨렸는데 통과하면 아무것도 지키지 않는 테스트다. 둘 다 고친다. 상세는 `templates/acceptance-tests-guide.md`의 "품질 기준"을 따른다.
     - 구현을 그대로 되뇌기만 하는 테스트는 추가하지 않는다. US-ID 태깅 규칙은 그대로다. 그 US의 동작을 지키는 테스트 하나면 커버리지 요건을 채운다.
   - 프론트엔드: 일반 구현 방식 (위젯/컴포넌트 테스트도 동일 US-ID 태깅)

3. **품질 게이트 통과 확인**
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh quality-gate --progress-file {PROGRESS_FILE}
   ```
   - 실패 시 L0-L5 에스컬레이션 적용
   - 에스컬레이션의 각 시도는 실패한 테스트 파일만 다시 돌린다. 빌드, 타입, 린트 실패면 그 명령 하나만 돌린다. 모두 통과하면 `quality-gate`를 한 번 더 돌린다.
   - L0 즉시 수정(3회) -> L1 다른 방법(3회) -> L2 codex 분석 -> L3 다른 접근법(3회) -> **TOO_BIG 문서 분할(exit 4, Step 2-3.5)** -> L4 범위 축소 -> L5 사용자 개입

   - **implementation-depth 검증**: 해당 문서에서 구현한 파일들에 대해 stub 검사 실행
     ```bash
     bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh implementation-depth --dir src/ --progress-file {PROGRESS_FILE}
     ```
     5건 이상이면 즉시 수정 (다음 문서로 넘어가지 않음)

   - **smoke 스크립트 부분 검증** (tests/api-smoke.sh 존재 시):
     서버를 시작하고 해당 문서와 관련된 API 엔드포인트를 curl로 호출하여 응답 확인.
     전체 smoke 스크립트가 아닌 해당 문서 관련 플로우만 테스트.
     실패 시 즉시 수정 후 재검증.

3.5. **통합 검증 (백엔드 문서 구현 시)**

   `projectScope.hasBackend=true`이고 현재 문서가 API 엔드포인트를 포함하는 경우, quality-gate 통과 후 반드시 실행:

   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh smoke-check --progress-file {PROGRESS_FILE}
   ```

   - **PASS**: 서버 기동 + 헬스체크 + 엔드포인트 응답 확인 → 다음 단계 진행
   - **SOFT_FAIL**: 서버 기동 실패 → **즉시 수정 필수** (L0-L5 에스컬레이션 적용). 서버가 뜨지 않는 코드를 커밋하지 않는다.
   - **SKIP**: 라이브러리/CLI → 정상 (스킵)

   > **원칙**: "타입 체크 통과 ≠ 서비스 동작". 빌드가 되더라도 서버가 뜨지 않으면 구현 미완료.

4. **codex-cli에게 코드 리뷰 요청 (문서당 1사이클 — 조기 결함 검출용)**

   심층·전관점 리뷰는 Phase 3 소관이다. 이 단계의 목적은 다음 문서로 넘어가기 전에 이 문서의 **구조적 결함(Critical/High)을 조기에 잡는 것**뿐이며, 문서당 리뷰와 전체 리뷰를 이중으로 도는 것을 금지한다:
   ```bash
   codex exec --skip-git-repo-check '## 코드 리뷰 (조기 결함 검출)
   ### 원본 문서 스펙
   [핵심 요구사항]
   ### 구현된 코드
   파일: [경로] — 직접 읽고 검토하세요
   ### 요청
   Critical/High에 해당하는 문제만 보고하세요 — 보안 결함, 데이터 손상 가능성, 스펙 위반, 동작 오류.
   Medium/Low 수준의 개선 제안(네이밍, 구조 취향, 사소한 중복 등)은 생략하세요.
   '
   ```
   - **Critical/High** → 즉시 수정. 수정이 있었으면 확인 재리뷰 1회만 (그 외 재리뷰 없음)
   - **Medium/Low**가 보고되면 progress에 기록만 하고 Phase 3 리뷰에 위임 (여기서 수정하지 않음)
   - 문서당 리뷰 사이클 상한: 2회 (초기 1 + C/H 수정 확인 1)

5. **문서 완료 처리**
   - **US 인수 테스트 green 확인**: 해당 문서에서 구현한 US의 인수 테스트 **파일만** 실행한다 — `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh run-capped --name us-<id> -- bash tests/acceptance/us-<id>-<slug>.sh` (파일 하나를 지명한다 — 글롭이 두 파일로 펼쳐지면 둘째가 첫 스크립트의 인자로 넘어간다. 전체 로그는 `.claude/acl-logs/` 에, 컨텍스트에는 종료코드·실패 줄·tail 만). 전체 `bash tests/acceptance/run.sh`는 **Step 2-7과 Phase 4의 acceptance-gate에서만** 돌린다: 아직 구현하지 않은 다른 US가 red인 것은 이 시점에 정상이므로, 여기서 전체 러너를 돌리면 남의 red를 떠안고 원인을 오판하게 된다. 개별 파일이 단독 실행되지 않으면 그것은 인수 테스트 작성 결함이므로 동결 해제 절차(Step 2-1.10) 대상이지, 전체 러너로 우회할 사유가 아니다. red면 구현을 수정한다 (테스트 수정 금지 — Step 2-1.10).
   - progress: 해당 문서 `completed`
   - `documentSummaries`에 핵심 결정 요약
   - 자동 커밋: `git add -A && git commit -m "[auto] {문서명} 구현 완료 [US-X-###]"`
     - `US-X-###`은 해당 문서에서 구현한 User Story ID (여러 개면 쉼표 구분: `[US-B-001,US-B-002]`)
     - commit-msg 훅이 US-suffix 누락 시 커밋을 차단 (면제 키워드: 스캐폴딩/infrastructure/최종 검증/폴리싱)
   - **Git 체크포인트 생성** (롤백 지점 확보):
     ```bash
     bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh checkpoint create "{문서명}" --progress-file {PROGRESS_FILE}
     ```
     이후 문서에서 심각한 오류 발생 시 `checkpoint suggest-rollback`으로 마지막 성공 지점 확인 가능

#### 외부 서비스 연동 규칙

기획 문서에 외부 서비스(결제, 소셜 로그인, 이메일, SMS, 지도, 알림 등)가 포함된 경우:

1. **테스트 모드 연동 우선**: 외부 서비스의 테스트/샌드박스 모드로 실제 연동을 구현한다.
   - 결제: 토스페이먼츠 테스트 키, Stripe 테스트 모드 등
   - 소셜 로그인: OAuth provider 테스트 앱 등록
   - 이메일: Mailhog, Ethereal 등 로컬 SMTP
   - 기타: 공식 문서의 sandbox/test 환경 활용

2. **API 키 필요 시**: 사용자에게 즉시 요청한다 (L5 예외 — AskUserQuestion 허용).
   - "토스페이먼츠 테스트 키를 `.env`에 설정해주세요" 형태로 구체적 안내

3. **Placeholder 금지**: `// TODO: 실제 연동`, `return { success: true }` 등 stub 코드를 최종 구현으로 남기지 않는다.
   - 테스트 모드 연동도 불가능한 경우: 실제 API 응답 스키마를 공식 문서에서 확인하여 스키마 기반 스텁을 구현하고, progress에 `"externalServiceStubs": [{"service": "toss", "reason": "API 키 미제공", "stubBasis": "공식 API 문서 v2"}]` 기록
   - 단순 placeholder vs 스키마 기반 스텁의 차이: 프론트엔드가 실제 연동 시 깨지지 않아야 함

4. **검증**: 문서 완료 처리 전 `grep -rn "TODO.*연동\|TODO.*integration\|placeholder" src/` 실행하여 잔여 placeholder 확인

#### Bisectable Commit 정책

모든 자동 커밋은 다음 규칙을 준수:
- **독립 빌드/테스트**: 각 커밋은 독립적으로 빌드 및 테스트를 통과해야 함. 커밋 전 `quality-gate` 실행 필수.
- **1 티켓 = 1 커밋**: 하나의 티켓은 하나의 커밋으로 완결. 중간 상태 커밋 금지.
- **마이그레이션/설정 분리**: DB 마이그레이션, 설정 파일 변경, 의존성 추가는 기능 코드와 별도 커밋으로 분리.
  - 예: `[auto] DB 마이그레이션: users 테이블 추가` → `[auto] 사용자 인증 API 구현`
- **목적**: `git bisect`로 문제 커밋을 추적할 수 있어야 함.

### Step 2-5: Fresh Context Verification (문서/티켓 완료 전 필수)

Self-check 후, Agent 도구로 검증 에이전트를 별도 생성하여 fresh context에서 검증:
- 빌드/타입체크/린트/테스트 실행 (`bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh quality-gate` — 결과 자동 기록)
- SPEC.md 대비 요구사항 충족 확인
- 요구사항 충족 결과는 `bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-dimension featureCompleteness <pass|warn|fail> "<evidence>"` 로 기록 — verification.json 직접 편집은 가드가 차단함

### Step 2-6: 에러 자동 복구

`Read ${CLAUDE_PLUGIN_ROOT}/rules/error-escalation-rules.md` — 에러 레벨 분류·에스컬레이션 예산·범위 축소 절차의 단일 출처.

에러 기록:
```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh record-error \
  --file "src/auth.ts" --type "TypeError" --msg "..." \
  --level L2 --action "시도한 행동" \
  --progress-file {PROGRESS_FILE}
```

Edit 도구 에러 처리:
1. 즉시 파일 다시 읽기
2. `old_string` 재확인 후 재시도 (최대 3회)
3. 3회 실패 -> Write 덮어쓰기 -> 빌드/테스트 검증 -> 실패 시 `git restore --source=HEAD -- {파일}`로 해당 파일만 롤백 (다른 변경에 영향 없음)

**L4+ 에스컬레이션 시 체크포인트 롤백 고려**:
현재 문서 구현이 심각하게 꼬인 경우 (L4 범위 축소 전), 이전 문서의 체크포인트로 돌아가는 것을 고려:
```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh checkpoint suggest-rollback --progress-file {PROGRESS_FILE}
```
롤백은 사용자 확인 후에만 실행 (AskUserQuestion으로 확인)

### Step 2-6.5: Integration Smoke (모든 문서 구현 완료 후, E2E 전) — 하드 게이트

`projectScope.hasFrontend=true && projectScope.hasBackend=true`인 경우에만 수행.

**목적**: E2E 테스트 작성 전에 프론트↔백엔드가 실제로 연동되는지 확인.

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh integration-smoke --progress-file {PROGRESS_FILE}
```

스크립트가 자동으로 4개 항목을 검증:
1. `.env.example`에 API URL 환경 변수 존재
2. 프론트엔드 코드에 API 호출 패턴 존재
3. 백엔드 코드에 CORS 설정 존재
4. 백엔드 서버 기동 성공

- **PASS**: 4/4 통과 → E2E 스텝 진입
- **FAIL**: 1개 이상 실패 → **즉시 수정 필수** (L0-L5 에스컬레이션). E2E 스텝 진입 금지.

### Step 2-6.7: E2E 테스트 일괄 작성 (모든 문서 구현 완료 후)

`phases.phase_2.e2e.applicable == true`인 경우에만 수행.

**전제 조건**: 모든 문서 구현 + 유닛 테스트 통과. 앱이 기동 가능한 상태.
E2E는 앱이 완성된 상태에서만 실행 가능하므로, 문서별 즉시 작성이 아닌 **구현 완료 후 일괄 작성**.

1. 앱 기동 가능 확인:
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh quality-gate --progress-file {PROGRESS_FILE}
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh smoke-check
   ```

2. `phases.phase_2.e2e.scenarios`의 모든 pending 시나리오를 high 우선순위부터 작성:
   - `Read ${CLAUDE_PLUGIN_ROOT}/skills/e2e-setup/SKILL.md` (섹션 5: 테스트 작성 규칙)
   - 각 시나리오: 테스트 작성 → 개별 실행 → 통과 확인
   - 실패 시 에러 에스컬레이션 (L0-L5) 적용
   - 시나리오 `status = "completed"`, `testFile` 기록

3. E2E 전체 실행:
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh e2e-gate --progress-file {PROGRESS_FILE}
   ```

4. 커밋:
   ```bash
   git add -A && git commit -m "[auto] E2E 테스트 작성 완료"
   ```

5. DoD 업데이트: `dod.e2e_pass.checked = true`, evidence에 "N개 시나리오 전체 통과"

**Flakiness 대응**: 실패 시 1회 자동 재실행. 2회 연속 실패 시 에러 에스컬레이션.

### Step 2-7: Phase 2 완료

모든 문서 구현 + 검증 완료 시:
1. 문서-코드 일관성 검사:
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh doc-code-check docs/
   ```
2. **Placeholder 잔존 검사** (하드 게이트):
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh placeholder-check
   ```
   - FAIL 시 잔여 TODO/placeholder를 모두 제거하거나 실제 구현으로 교체
3. **외부 서비스 연동 검증** (하드 게이트):
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh external-service-check
   ```
   - FAIL 시 SPEC에 명시된 외부 서비스의 SDK/config를 실제로 구현
4. E2E 최종 확인 (`e2e.applicable == true`인 경우):
   - 모든 시나리오 `status == "completed"` 확인
   - `dod.e2e_pass.checked == true` 확인
5. **인수 테스트 게이트 실행 권장** (최종 강제는 Phase 4):
   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh acceptance-gate --progress-file {PROGRESS_FILE}
   ```
   - 무결성(변조/추가/삭제) 검사 + `bash tests/acceptance/run.sh` 실행. red 잔존 시 해당 US 구현을 수정 (테스트 수정 금지 — Step 2-1.10)
6. DoD 업데이트: `all_code_implemented.checked = true`
7. Phase 전이는 오케스트레이터가 수행

### Iteration 관리

- 문서 구현: 1개 문서 또는 3개 티켓 per iteration
- Integration Smoke + E2E 작성: Phase 2 마지막 2-3 iteration에 집중
  - Iteration N: 남은 문서 구현 완료
  - Iteration N+1: Step 2-6.5 Integration Smoke (hasFrontend+hasBackend 시)
  - Iteration N+2: E2E 시나리오 2-3개 작성
  - Iteration N+3: 나머지 E2E 시나리오 + e2e-gate 전체 실행
- Step 2-2.7 (E2E 인프라 셋업)은 독립 iteration으로 분리 가능
- 처리 완료 후 handoff 업데이트하고 자연스럽게 종료

### 복구

progress 파일에서:
- `context`로 아키텍처/패턴 맥락 복구
- `documentSummaries`로 완료된 문서의 결정 사항 파악
- `completed` 문서 스킵
- `in_progress` 문서 -> 해당 문서 처음부터 다시 (맥락 있으므로 일관성 유지)
