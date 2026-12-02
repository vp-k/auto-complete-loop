#!/usr/bin/env bash
# shared-gate.sh — 모든 auto-complete-loop 스킬용 범용 품질 게이트 + 유틸리티
# 토큰 절약: Claude가 직접 하면 토큰 소비되는 반복 작업을 스크립트로 대체
#
# 모듈 구조:
#   lib/utils.sh      — 공통 유틸리티 (config_get, die, jq_inplace 등)
#   lib/progress.sh   — Progress 파일 관리, 스키마 마이그레이션, 게이트 이력
#   lib/server.sh     — 서버 시작/중지/헬스체크 유틸리티
#   gates/init.sh     — progress JSON / 설정 파일 / Ralph Loop 파일 초기화
#   gates/state.sh    — 상태 조회/단계 전이/복구/handoff/skip-phases/DoD 키 관리
#   gates/errors.sh   — 에러 기록 + 에스컬레이션(L0-L5) 추적, 디버그 코드 탐색
#   gates/checkpoint.sh — Git 체크포인트 생성/조회/롤백 제안
#   gates/build.sh    — 빌드 아티팩트 존재 검증, Dockerfile 빌드 검증
#   gates/quality.sh  — 빌드/타입체크/린트/테스트 품질 게이트
#   gates/security.sh — 취약점/시크릿/플레이스홀더 검사
#   gates/smoke.sh    — 서버 기동, 통합 스모크, 기능 흐름 검증
#   gates/docs.sh     — 문서 일관성, 문서↔코드, 스펙 완전성
#   gates/test.sh     — E2E, 구현 깊이, 테스트 품질
#   gates/design.sh   — 디자인 폴리시(WCAG), 페이지 렌더링
#   gates/acceptance.sh — 인수 테스트 선작성+동결(freeze) + 실행 게이트
#   gates/decisions.sh  — 결정 기록 단일 출처(record-decision) + assumption 일괄 확인 기록
#   gates/context.sh    — 컨텍스트 창 브리지 설정(statusline-setup): stop-hook 사용률 계측의 분모 공급
#   gates/readers.sh    — 컨텍스트 절약 읽기(doc-section: 문서 섹션 추출, run-capped: 출력 상한 실행)
#
# 서브커맨드:
#   init [--template <type>] [project] [requirement]  - progress JSON 초기화
#   init-ralph <promise> <progress_file> [max_iter]    - Ralph Loop 파일 생성
#   status [--progress-file <path>]                    - 현재 상태 요약 출력
#   update-step <step_name> <status> [--progress-file] - 단계 상태 전이
#   quality-gate [--force] [--progress-file <path>]    - 빌드/타입/린트/테스트 일괄 실행 (pass 결과는 git 지문으로 캐시, --force로 무시)
#   e2e-gate [--progress-file <path>]                  - E2E 테스트 프레임워크 감지/실행
#   vuln-scan [--progress-file <path>]                  - 의존성 취약점 자동 검사 (언어별 감지)
#   secret-scan                                        - 시크릿 유출 스캔 (HARD_FAIL)
#   artifact-check                                     - 빌드 아티팩트 존재/크기 검증
#   smoke-check [--strict] [port] [timeout]             - 서버 기동 + 헬스체크 + 엔드포인트 검증 (--strict: FAIL 승격)
#   record-error --file <f> --type <t> --msg <m> [--level L0-L5] [--action "..."] - 에러 기록 + 에스컬레이션
#   check-tools                                         - codex CLI 존재 확인
#   find-debug-code [dir]                              - console.log/print/debugger 탐색
#   doc-consistency [docs_dir]                         - 문서 간 일관성 검사
#   doc-code-check [docs_dir]                          - 문서↔코드 매칭
#   design-polish-gate [--strict]                       - WCAG 체크 + 스크린샷 캡처 (--strict: FAIL 승격)
#   placeholder-check                                  - TODO/placeholder/FIXME 잔존 감지 (HARD_FAIL)
#   external-service-check                             - SPEC.md 기반 외부 서비스 SDK/config 존재 확인 (HARD_FAIL)
#   service-test-check                                 - 백엔드 서비스/라우트 통합 테스트 존재 확인 (HARD_FAIL)
#   integration-smoke                                  - 프론트↔백 연동 검증: API URL, CORS, 서버 기동 (HARD_FAIL)
#   runtime-gate [port] [--strict]                      - 서버 1회 기동으로 엔드포인트/연동/기능플로우 통합 실행
#   live-testing-gate                                   - progress의 open LIVE-CRITICAL/HIGH 계수 (HARD_FAIL, 기록 없으면 skip)
#   acceptance-unlock --approved-by-user --reason "<사유>" - 승인 하 동결 해제 토큰 발급 (SPEC/인수 테스트 편집 허용)
#   acceptance-freeze [--approved-by-user] [--reason <r>] [--approved-by <who>]
#                                                       - tests/acceptance/ 해시 동결 (구현 시작 후 재동결은 사용자 승인 필수, unlock 토큰 소비)
#   feature-spec-freeze --file docs/features/<f>.md     - 기능 문서 해시를 manifest.featureSpecs에 동결 (planningMode=feature, 구현 전)
#   acceptance-gate                                     - 동결 무결성 검증 + run.sh 실행 (HARD_FAIL, 디렉토리 없으면 skip)
#   layer-coverage                                      - projectScope 대비 레이어 아티팩트 검증 (HARD_FAIL, scope 없으면 skip)
#   code-review-findings [--round-kind fix|verify|rerecord] - progress의 open CRITICAL/HIGH 리뷰 finding 계수 + 리뷰 라운드 계수 (HARD_FAIL; 신고 kind는 소스 지문으로 교차검증 — 지문이 바뀌었으면 fix로 계상)
#   provenance-gate                                     - SPEC 핵심 섹션 provenance 마커 검증 (HARD_FAIL)
#   doc-split record --parent <p> --children <a,b>      - TOO_BIG 문서 분할 기록 (record-error exit 4 후에만)
#   review-escalation-check [--mark-complete]           - 위험 트리거 기반 리뷰 승격 판정/증거 검증
#   source-hash                                         - 리뷰 라운드 귀속용 소스 지문 출력 (비-git이면 no-git)
#   record-dimension <key> <result> [evidence...]        - 소프트 품질 차원 기록 (qualityDimensions.<key>, layerCoverage 금지)
#   implementation-depth [--threshold N] [--dir D]       - stub/빈 함수 탐지 (SOFT gate, 임계값 기반)
#   test-quality                                        - 테스트 assertion 비율/skip 비율/US 커버리지 (SOFT gate)
#   page-render-check [--port N] [--strict]             - 프론트엔드 페이지 렌더링 검증 (빈 페이지/console.error/404 탐지)
#   functional-flow                                     - 프로젝트 유형별 smoke 스크립트 실행 (api/frontend/fullstack/library)
#   recover                                            - 복구/재개 정보 자동 출력 (handoff + next steps, 긴 칸은 자르고 결정은 최근 5건)
#   handoff-update --next-steps <s> [--phase <p>] ...  - Handoff 필드 일괄 갱신 (--iteration 생략 시 ralph frontmatter)
#   record-decision --what <s> --why <s> [...]         - 결정 1건 기록 (why 필수, append-only 로그)
#   record-decision ... --supersedes D-NNNN            - 이전 결정을 뒤집는 결정 (옛 결정에 표시, 중복 뒤집기 거부)
#   record-decision --none --why <s>                   - 이번 iteration에 결정 없음 기록
#   record-decision --list [--iteration N] [--last N] [--all] - 결정 로그 조회 (기본: 이번 run만)
#   assumption-review --status <s> --count <N>         - assumption 일괄 확인 결과 기록
#                                                        (confirmed는 --count를 scope=interview 결정 기록 수와 대조)
#   statusline-setup [--apply|--remove] [--settings <path>] - statusLine 브리지 등록 (컨텍스트 창 크기를 세션 파일로 기록 → stop-hook 사용률 계측)
#   doc-section [--file <path>] [--list] [--max-lines N] <query> - 문서에서 제목/US-ID 섹션만 추출 (긴 SPEC 통째 읽기 대체)
#   run-capped [--tail N] [--name s] -- <cmd>          - 명령 실행 후 전체 로그는 파일에, 컨텍스트엔 종료코드·실패 줄·tail만

set -euo pipefail

# ─── bash 4+ 요구 검사 (M4) ───
# macOS 기본 /bin/bash는 3.2다. 연관 배열과 ${var^^} 같은 bash 4 문법은 게이트에서 뺐다.
# tests/portability.bats가 이 문법이 다시 들어오지 않게 막는다.
# 실제 bash 3.2에서 전체 게이트를 돌려 본 적은 아직 없다. 그래서 검사는 남긴다.
# Finder로 띄운 앱은 PATH에 Homebrew가 없다. 그때 Homebrew bash가 있으면 그것으로 다시 실행한다.
if [[ -z "${BASH_VERSINFO:-}" ]] || (( BASH_VERSINFO[0] < 4 )); then
  for _acl_bash in /opt/homebrew/bin/bash /usr/local/bin/bash; do
    if [[ -x "$_acl_bash" ]] && "$_acl_bash" -c '(( BASH_VERSINFO[0] >= 4 ))' 2>/dev/null; then
      exec "$_acl_bash" "${BASH_SOURCE[0]}" ${1+"$@"}
    fi
  done
  echo "ERROR: shared-gate.sh requires bash 4 or newer (current: ${BASH_VERSION:-unknown})." >&2
  echo "  macOS ships bash 3.2 by default. Install a newer bash (e.g. 'brew install bash')" >&2
  echo "  and run with bash>=4." >&2
  exit 1
fi

# ─── 모듈 로드 ───

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "$SCRIPT_DIR/lib/utils.sh"
source "$SCRIPT_DIR/lib/progress.sh"
source "$SCRIPT_DIR/lib/server.sh"

for _gate_file in "$SCRIPT_DIR/gates/"*.sh; do
  [[ -f "$_gate_file" ]] && source "$_gate_file"
done
unset _gate_file

# ─── 메인 디스패치 ───

main() {
  local subcmd="${1:-help}"
  shift || true

  # --progress-file를 글로벌로 파싱
  parse_progress_file_arg "$@"
  set -- "${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"}"

  case "$subcmd" in
    init)              cmd_init "$@" ;;
    init-config)       cmd_init_config "$@" ;;
    init-ralph)        cmd_init_ralph "$@" ;;
    status)            cmd_status "$@" ;;
    update-step)       cmd_update_step "$@" ;;
    # 하위 호환: update-phase도 update-step으로 처리
    update-phase)      cmd_update_step "$@" ;;
    quality-gate)      cmd_quality_gate "$@" ;;
    vuln-scan)         cmd_vuln_scan "$@" ;;
    secret-scan)       cmd_secret_scan "$@" ;;
    artifact-check)    cmd_artifact_check "$@" ;;
    smoke-check)       cmd_smoke_check "$@" ;;
    record-error)      cmd_record_error "$@" ;;
    check-tools)       cmd_check_tools "$@" ;;
    find-debug-code)   cmd_find_debug_code "$@" ;;
    doc-consistency)   cmd_doc_consistency "$@" ;;
    doc-code-check)    cmd_doc_code_check "$@" ;;
    e2e-gate)           cmd_e2e_gate "$@" ;;
    design-polish-gate) cmd_design_polish_gate "$@" ;;
    placeholder-check)  cmd_placeholder_check "$@" ;;
    external-service-check) cmd_external_service_check "$@" ;;
    service-test-check) cmd_service_test_check "$@" ;;
    integration-smoke)  cmd_integration_smoke "$@" ;;
    runtime-gate)      cmd_runtime_gate "$@" ;;
    live-testing-gate) cmd_live_testing_gate "$@" ;;
    acceptance-unlock) cmd_acceptance_unlock "$@" ;;
    acceptance-freeze) cmd_acceptance_freeze "$@" ;;
    feature-spec-freeze) cmd_feature_spec_freeze "$@" ;;
    acceptance-gate)   cmd_acceptance_gate "$@" ;;
    layer-coverage)    cmd_layer_coverage "$@" ;;
    code-review-findings) cmd_code_review_findings "$@" ;;
    record-dimension)  cmd_record_dimension "$@" ;;
    implementation-depth) cmd_implementation_depth "$@" ;;
    test-quality)      cmd_test_quality "$@" ;;
    page-render-check) cmd_page_render_check "$@" ;;
    functional-flow)   cmd_functional_flow "$@" ;;
    skip-phases)       cmd_skip_phases "$@" ;;
    checkpoint)        cmd_checkpoint "$@" ;;
    docker-build-check) cmd_docker_build_check "$@" ;;
    clarification-gate) cmd_clarification_gate "$@" ;;
    spec-completeness) cmd_spec_completeness "$@" ;;
    ambiguity-score)   cmd_ambiguity_score "$@" ;;
    doc-completeness)  cmd_doc_completeness "$@" ;;
    definition-conflict) cmd_definition_conflict "$@" ;;
    spec-to-tests)     cmd_spec_to_tests "$@" ;;
    provenance-gate)   cmd_provenance_gate "$@" ;;
    doc-split)         cmd_doc_split "$@" ;;
    review-escalation-check) cmd_review_escalation_check "$@" ;;
    source-hash)       cmd_source_hash "$@" ;;
    add-dod-key)       cmd_add_dod_key "$@" ;;
    recover)           cmd_recover "$@" ;;
    handoff-update)    cmd_handoff_update "$@" ;;
    record-decision)   cmd_record_decision "$@" ;;
    assumption-review) cmd_assumption_review "$@" ;;
    statusline-setup)  cmd_statusline_setup "$@" ;;
    doc-section)       cmd_doc_section "$@" ;;
    run-capped)        cmd_run_capped "$@" ;;
    help|--help|-h)
      echo "Usage: shared-gate.sh <subcommand> [--progress-file <path>] [args]"
      echo ""
      echo "Subcommands:"
      echo "  init [--template <type>] [project] [req]  - Initialize progress JSON"
      echo "    Templates: full-auto, plan, implement, review, polish, e2e, doc-check"
      echo "  init-config                                  - Initialize .claude-auto-config.json"
      echo "  init-ralph <promise> <progress_file> [max] - Create Ralph Loop file"
      echo "  status                                     - Show current status"
      echo "  update-step <step> <status>                - Transition step state"
      echo "  quality-gate [--force]                     - Run build/type/lint/test (+ env manifest)"
      echo "    Caches pass results by git fingerprint (HEAD + status hash); skips when code unchanged."
      echo "    --force  Ignore cache and re-run all gates"
      echo "  vuln-scan                                  - Dependency vulnerability scan (auto-detect)"
      echo "  secret-scan                                - Scan for hardcoded secrets (HARD_FAIL)"
      echo "  artifact-check                             - Check build artifact exists (SOFT_FAIL)"
      echo "  smoke-check [port] [timeout] [--max-retries N] [--backoff S] - Server start + healthcheck (SOFT_FAIL)"
      echo "  record-error --file <f> --type <t> --msg <m> [--level L0-L5] [--action '...']"
      echo "                                             - Record error + escalation tracking"
      echo "    --level L0-L5    Error level (L0=env, L1=build, L2=type, L3=runtime, L4=quality, L5=user)"
      echo "    --action '...'   Description of attempted fix"
      echo "    --result pass|fail  Result of the action"
      echo "    --reset-count    Reset attempt counter (on escalation level change)"
      echo "    Exit codes: 0=continue, 1=escalate, 2=codex needed, 3=user intervention, 4=doc split required"
      echo "  check-tools                                - Check codex availability"
      echo "  find-debug-code [dir]                      - Find debug code"
      echo "  doc-consistency [docs_dir]                 - Check doc consistency"
      echo "  doc-code-check [docs_dir]                  - Check doc-code matching"
      echo "  e2e-gate                                   - Run E2E tests (auto-detect framework)"
      echo "  design-polish-gate                         - WCAG check + screenshot capture (SOFT_FAIL)"
      echo "  implementation-depth [--threshold N] [--dir D] - Detect stub/empty implementations (SOFT)"
      echo "  test-quality                               - Check test assertion ratio, skip ratio, US coverage (SOFT)"
      echo "  page-render-check [--port N] [--strict]    - Playwright page render check (blank/errors/404)"
      echo "  functional-flow                            - Run project-type-specific smoke scripts (api/frontend/fullstack)"
      echo "  skip-phases <N>                              - Skip Phase 0~(N-1), start from Phase N"
      echo "  checkpoint create|list|suggest-rollback       - Git checkpoint management"
      echo "  docker-build-check                           - Dockerfile build verification"
      echo "  clarification-gate [docs_dir]                - Block on unresolved [NEEDS-CLARIFICATION] tags (HARD_FAIL)"
      echo "  spec-completeness                            - Planning doc completeness check (HARD on CRITICAL)"
      echo "  ambiguity-score --goal N --sc N --constraints N --context N [--round R] [--greenfield]"
      echo "                                             - Quantitative 4-dim clarity gate BEFORE doc-writing (upfront interview)"
      echo "                                               Weights: Goal .30 / SuccessCriteria .25 / Constraints .25 / Context .20"
      echo "                                               pass (composite>=0.8 & all>=0.6) | continue (exit 1) | escalated (max-rounds)"
      echo "  doc-completeness [docs_dir]                  - Quantitative API/section thresholds for plan-docs-full (HARD_FAIL)"
      echo "  definition-conflict [docs_dir]               - Detect Non-Goals violations across docs (SOFT_FAIL)"
      echo "  spec-to-tests                                - Verify SPEC.md endpoints map 1:1 to tests/api-smoke.sh (HARD_FAIL)"
      echo "  provenance-gate                              - Verify SPEC core sections carry provenance markers (HARD_FAIL)"
      echo "                                               user-fact | repo-fact:<path> | assumption: <rationale> | blocker"
      echo "                                               Unsafe domains (credentials/payments/prod deploy/destructive data) must not be 'assumption'"
      echo "  doc-split record --parent <doc.md> --children <a.md,b.md[,...]>"
      echo "                                             - Record TOO_BIG document split (only after record-error exit 4)"
      echo "                                               Parent -> status=split, children registered pending, escalation reset to L1"
      echo "  review-escalation-check [--mark-complete]    - Evaluate risk triggers (L2+ escalation / scope reduction / re-freeze)"
      echo "                                               No flag: record required/skip. --mark-complete: verify escalated review evidence"
      echo "  source-hash                                  - Print source fingerprint for review-round binding (or 'no-git')"
      echo "                                               Record output as roundResults.sourceHash at each review round start"
      echo "  runtime-gate [port] [--timeout S] [--strict] - Start server ONCE, run endpoint smoke + FE-BE integration + functional flows, stop once"
      echo "                                               Records smokeCheck/integrationSmoke/functionalFlow in .claude-verification.json"
      echo "  live-testing-gate                            - Count open LIVE-CRITICAL/HIGH findings in progress (HARD_FAIL; skip if no live records)"
      echo "  acceptance-unlock --approved-by-user --reason '<why>'"
      echo "                                             - Issue an approval token that temporarily unblocks edits to"
      echo "                                               SPEC.md and tests/acceptance/** (protect-files-guard honours it)."
      echo "                                               Refuses without --approved-by-user (AskUserQuestion first)."
      echo "                                               The token MUST be closed by a re-freeze — while it exists"
      echo "                                               acceptance-gate FAILs and stop-hook blocks completion."
      echo "  acceptance-freeze [--approved-by-user] [--reason '<why>'] [--approved-by '<who>']"
      echo "                                             - Freeze tests/acceptance/ into .manifest.json (sha256)"
      echo "                                               Re-freeze after implementation started requires --approved-by-user"
      echo "                                               Consumes an outstanding acceptance-unlock token; records reason/approvedBy"
      echo "                                               in manifest.refreezeHistory"
      echo "  feature-spec-freeze --file docs/features/<f>.md"
      echo "                                             - Freeze one feature doc hash into manifest.featureSpecs (before coding it)"
      echo "                                               Refuses: no manifest, >250 lines, uncommitted changes elsewhere, changed after freeze"
      echo "  acceptance-gate                              - Verify freeze integrity + run tests/acceptance/run.sh (HARD_FAIL)"
      echo "                                               Runner contract: exit 0 + 'ACCEPTANCE_RESULT: total=N passed=N failed=N'"
      echo "                                               Retries the runner once on failure; a 2nd-run green records flaky=true+firstRun"
      echo "                                               Files ADDED after freeze are a WARN (addedFiles); modified/deleted stay FAIL"
      echo "  layer-coverage                               - Verify projectScope layers exist on filesystem (HARD_FAIL; skip if no projectScope)"
      echo "                                               Sole writer of qualityDimensions.layerCoverage (checked by stop-hook)"
      echo "  code-review-findings [--round-kind fix|verify|rerecord] - Count open CRITICAL/HIGH review findings + review rounds (HARD_FAIL; kind cross-checked with source fingerprint)"
      echo "  record-dimension <key> <result> [evidence...] - Record soft quality dimension to qualityDimensions.<key>"
      echo "                                               result: pass|warn|fail|skip. 'layerCoverage' rejected (layer-coverage gate only)."
      echo "                                               Only sanctioned write path for soft dimensions — direct edits to .claude-verification.json are blocked by the guard."
      echo "  add-dod-key <key>                          - Add DoD key dynamically (idempotent)"
      echo "  recover                                     - Show recovery info (handoff + next steps; long text capped, last 5 decisions)"
      echo "  handoff-update --next-steps <s> [--phase <p>] [--completed <c>] [--warnings <w>] [--iteration <n>]"
      echo "                                             - Update handoff fields atomically (prints a 3-line summary)"
      echo "                                               --iteration omitted → ralph-loop frontmatter iteration (what stop-hook checks)"
      echo "  record-decision --what '<what>' --why '<why>' [--alternatives '<alt>']..."
      echo "                  [--reversible yes|no] [--scope interview|planning|implementation|review|escalation|other]"
      echo "                  [--source adr|provenance|clarification|severity|scope-reduction|inline]"
      echo "                  [--phase <p>] [--iteration <n>] [--supersedes D-NNNN]"
      echo "                                             - Append one decision record to .claude/acl-decisions.jsonl"
      echo "                                               --why is REQUIRED (>=10 chars after whitespace strip) — a decision"
      echo "                                               without a reason is a wrong decision; the script refuses it (exit 1)."
      echo "                                               Also mirrors 'D-NNNN: what - why' into handoff.keyDecisions (append)."
      echo "                                               --supersedes: this decision reverses D-NNNN. The target must exist,"
      echo "                                               be kind=decision and not already be superseded (else exit 1 naming"
      echo "                                               the current decision). --list and keyDecisions mark the old entry."
      echo "  record-decision --none --why '<why>'       - Record that this iteration had no decision (keyDecisions untouched)"
      echo "  record-decision --list [--iteration N] [--last N] [--all] - Query the decision log (default: current run only)"
      echo "  assumption-review --status confirmed|none|escalated --count <N> [--note '<s>']"
      echo "                                            - confirmed cross-checks --count against scope=interview decisions"
      echo "                                             - Record the pre-start assumption bulk review into progress.assumptionReview"
      echo "                                               (stop-hook requires this key in full-auto / plan-docs-full)"
      echo "  statusline-setup [--apply|--remove] [--settings <path>]"
      echo "                                             - Register hooks/statusline-bridge.sh as the Claude Code statusLine"
      echo "                                               (prints the snippet; --apply merges it, preserving any existing command in chain.json)"
      echo "                                               The bridge records context_window_size per session; stop-hook uses it as the"
      echo "                                               denominator for the context-usage reminder (ACL_COMPACT_THRESHOLD_PCT, default 60)."
      echo "  doc-section [--file <path>] [--list] [--max-lines N] [--context N] <query>"
      echo "                                             - Print only the section(s) of a Markdown doc whose heading matches <query>"
      echo "                                               (case-insensitive substring, e.g. a US-ID). Falls back to grep -C when no"
      echo "                                               heading matches. Default file = SPEC (SPEC.md|docs/SPEC.md|docs/api-spec.md|spec.md)."
      echo "                                               --list prints the heading map (line: heading). Output is capped at --max-lines (200)."
      echo "                                               Exit 0 match / 1 no match / 2 file missing or search failed. Replaces reading a long SPEC whole."
      echo "  run-capped [--tail N] [--name <slug>] [--log-dir D] [--fail-lines N] [--keep N] -- <command...>"
      echo "                                             - Run a command with the full output written to .claude/acl-logs/<ts>-<slug>.log;"
      echo "                                               the context only receives exit code, failure-pattern lines (--fail-lines, 40)"
      echo "                                               and the last --tail (30) lines. Returns the command's exit code."
      echo "                                               Use for direct test runs outside the gates (quality-gate/acceptance-gate cap themselves)."
      echo ""
      echo "Global options:"
      echo "  --progress-file <path>  Specify progress file (auto-detected if omitted)"
      ;;
    *)
      die "Unknown subcommand: $subcmd. Run with 'help' for usage."
      ;;
  esac
}

main "$@"
