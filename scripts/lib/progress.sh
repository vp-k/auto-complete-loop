# lib/progress.sh — Progress 파일 관리, 스키마 마이그레이션, 게이트 이력

# ─── schemaVersion 마이그레이션 (idempotent) ───

# full-auto progress 파일을 v1 → v2로 마이그레이션
# 여러 번 실행해도 안전 (idempotent)
migrate_schema_v2() {
  local file="$1"
  [[ -f "$file" ]] || return 0

  # schemaVersion이 이미 2 이상이면 스킵
  local current_ver
  current_ver=$(jq '.schemaVersion // 1' "$file" 2>/dev/null || echo "1")
  [[ "$current_ver" -ge 2 ]] && return 0

  # full-auto progress 파일인지 확인 (steps 배열에 phase_0가 있는지)
  local is_full_auto
  is_full_auto=$(jq 'if .steps then [.steps[].name] | any(. == "phase_0") else false end' "$file" 2>/dev/null || echo "false")
  [[ "$is_full_auto" == "true" ]] || return 0

  echo "Migrating $file to schemaVersion 2..."
  jq_inplace "$file" '
    .schemaVersion = 2
    | .phases.phase_0.outputs.assumptions //= []
    | .phases.phase_0.outputs.nsm //= null
    | .phases.phase_0.outputs.successCriteria //= []
    | .phases.phase_0.outputs.premortem //= {"tigers":[],"paperTigers":[],"elephants":[]}
    | .phases.phase_0.outputs.projectSize //= null
    | .phases.phase_0.outputs.stakeholders //= null
    | .dod.assumptions_documented //= {"checked":false,"evidence":null}
    | .dod.premortem_done //= {"checked":false,"evidence":null}
    | .dod.launch_ready //= {"checked":false,"evidence":null}
  '
  echo "OK: $file migrated to schemaVersion 2"
}

migrate_schema_v3() {
  local file="$1"
  [[ -f "$file" ]] || return 0

  # schemaVersion이 이미 3 이상이면 스킵
  local current_ver
  current_ver=$(jq '.schemaVersion // 1' "$file" 2>/dev/null || echo "1")
  [[ "$current_ver" -ge 3 ]] && return 0

  # full-auto progress 파일인지 확인
  local is_full_auto
  is_full_auto=$(jq 'if .steps then [.steps[].name] | any(. == "phase_0") else false end' "$file" 2>/dev/null || echo "false")
  [[ "$is_full_auto" == "true" ]] || return 0

  echo "Migrating $file to schemaVersion 3 (E2E support)..."
  jq_inplace "$file" '
    .schemaVersion = 3
    | .phases.phase_2.e2e //= {"applicable":null,"projectType":null,"dataStrategy":null,"e2eFramework":null,"fallbackReason":null,"scenarios":[]}
  '
  echo "OK: $file migrated to schemaVersion 3"
}

migrate_schema_v4() {
  local file="$1"
  [[ -f "$file" ]] || return 0

  local current_ver
  current_ver=$(jq '.schemaVersion // 1' "$file" 2>/dev/null || echo "1")
  [[ "$current_ver" -ge 4 ]] && return 0

  local is_full_auto
  is_full_auto=$(jq 'if .steps then [.steps[].name] | any(. == "phase_0") else false end' "$file" 2>/dev/null || echo "false")
  [[ "$is_full_auto" == "true" ]] || return 0

  echo "Migrating $file to schemaVersion 4 (projectScope support)..."
  jq_inplace "$file" '
    .schemaVersion = 4
    | .phases.phase_0.outputs.projectScope //= null
  '
  echo "OK: $file migrated to schemaVersion 4"
}

migrate_schema_v5() {
  local file="$1"
  [[ -f "$file" ]] || return 0

  local current_ver
  current_ver=$(jq '.schemaVersion // 1' "$file" 2>/dev/null || echo "1")
  [[ "$current_ver" -ge 5 ]] && return 0

  local is_full_auto
  is_full_auto=$(jq 'if .steps then [.steps[].name] | any(. == "phase_0") else false end' "$file" 2>/dev/null || echo "false")
  [[ "$is_full_auto" == "true" ]] || return 0

  echo "Migrating $file to schemaVersion 5 (gateHistory + implementation quality gates)..."
  jq_inplace "$file" '
    .schemaVersion = 5
    | .gateHistory //= []
  '
  echo "OK: $file migrated to schemaVersion 5"
}

migrate_schema_v6() {
  local file="$1"
  [[ -f "$file" ]] || return 0

  local current_ver
  current_ver=$(jq '.schemaVersion // 1' "$file" 2>/dev/null || echo "1")
  [[ "$current_ver" -ge 6 ]] && return 0

  local is_full_auto
  is_full_auto=$(jq 'if .steps then [.steps[].name] | any(. == "phase_0") else false end' "$file" 2>/dev/null || echo "false")
  [[ "$is_full_auto" == "true" ]] || return 0

  echo "Migrating $file to schemaVersion 6 (implementationOrder + config support)..."
  jq_inplace "$file" '
    .schemaVersion = 6
    | .phases.phase_0.outputs.implementationOrder //= []
  '
  echo "OK: $file migrated to schemaVersion 6"
}

# 위 v2~v7을 차례로 적용하는 단일 진입점.
# 개별 함수는 저마다 schemaVersion을 jq로 다시 읽어서, 최신 파일에서도 jq를 6번 띄운다.
# 버전과 full-auto 여부를 한 번에 읽고, 최신이거나 full-auto가 아니면 바로 끝낸다.
# 개별 함수가 하는 일은 그대로다 (오래된 파일만 개별 함수로 내려간다).
migrate_schema_all() {
  local file="$1" _info _ver _fa
  [[ -f "$file" ]] || return 0
  _info=$(jq -r '[(.schemaVersion // 1),
                  (if .steps then ([.steps[].name] | any(. == "phase_0")) else false end)]
                 | map(tostring) | join(" ")' "$file" 2>/dev/null) || return 0
  _ver="${_info%% *}"
  _fa="${_info##* }"
  [[ "$_ver" =~ ^[0-9]+$ ]] || _ver=1
  (( _ver >= 7 )) && return 0
  [[ "$_fa" == "true" ]] || return 0
  migrate_schema_v2 "$file"
  migrate_schema_v3 "$file"
  migrate_schema_v4 "$file"
  migrate_schema_v5 "$file"
  migrate_schema_v6 "$file"
  migrate_schema_v7 "$file"
}

migrate_schema_v7() {
  local file="$1"
  [[ -f "$file" ]] || return 0

  local current_ver
  current_ver=$(jq '.schemaVersion // 1' "$file" 2>/dev/null || echo "1")
  [[ "$current_ver" -ge 7 ]] && return 0

  local is_full_auto
  is_full_auto=$(jq 'if .steps then [.steps[].name] | any(. == "phase_0") else false end' "$file" 2>/dev/null || echo "false")
  [[ "$is_full_auto" == "true" ]] || return 0

  # v7: 과거 conditionalGoItems(Director CONDITIONAL GO 항목)를 주입했으나 v4.18.0에서 Director 와
  # 함께 제거 — 이제 schemaVersion 승격만 수행하고 폐기 키는 남아 있으면 정리한다.
  echo "Migrating $file to schemaVersion 7 (phase timestamps)..."
  jq_inplace "$file" '
    .schemaVersion = 7
    | del(.conditionalGoItems)
  '
  echo "OK: $file migrated to schemaVersion 7"
}

# Gate 실행 이력을 progress 파일에 추가
# Usage: append_gate_history <gate_name> <result> [details_json]
append_gate_history() {
  local gate="$1" result="$2" details="${3:-"{}"}"

  # 이벤트 로그 (관측용 — progress 유무/템플릿과 무관하게 기록, 실패해도 무시)
  local _ge_phase="unknown"
  if [[ -n "$PROGRESS_FILE" ]] && [[ -f "$PROGRESS_FILE" ]]; then
    _ge_phase=$(jq -r '.currentPhase // "unknown"' "$PROGRESS_FILE" 2>/dev/null || echo "unknown")
  fi
  log_event "gate.result" "$(jq -cn --arg g "$gate" --arg r "$result" --arg p "$_ge_phase" \
    '{gate: $g, phase: $p, result: $r}' 2>/dev/null || echo '{}')" 2>/dev/null || true

  if [[ -z "$PROGRESS_FILE" ]] || [[ ! -f "$PROGRESS_FILE" ]]; then
    return 0
  fi

  # full-auto progress인지 확인
  local has_steps
  has_steps=$(jq 'has("steps")' "$PROGRESS_FILE" 2>/dev/null || echo "false")
  [[ "$has_steps" == "true" ]] || return 0

  local current_phase ts
  current_phase=$(jq -r '.currentPhase // "unknown"' "$PROGRESS_FILE" 2>/dev/null || echo "unknown")
  ts=$(timestamp)

  # gateHistory 초기화 + 항목 추가를 단일 jq 호출로 처리 (원자성 보장)
  jq_inplace "$PROGRESS_FILE" \
    --arg g "$gate" --arg r "$result" --arg p "$current_phase" --arg t "$ts" --argjson d "$details" '
    .gateHistory = (((.gateHistory // []) + [{"gate":$g,"phase":$p,"result":$r,"ts":$t,"details":$d}])[-100:])
  '

  # 동일 gate + 동일 phase에서 3회 연속 fail 감지
  local consecutive_fails
  consecutive_fails=$(jq --arg g "$gate" --arg p "$current_phase" '
    [.gateHistory | to_entries | reverse | .[] |
     select(.value.gate == $g and .value.phase == $p)] |
    [limit(3; .[])] |
    if length == 3 and (map(.value.result) | all(. == "fail")) then true else false end
  ' "$PROGRESS_FILE" 2>/dev/null || echo "false")

  if [[ "$consecutive_fails" == "true" ]]; then
    echo ""
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║  ⚠ CIRCULAR FAILURE DETECTED                               ║"
    echo "║  Gate: $gate"
    echo "║  Phase: $current_phase — 3 consecutive failures"
    echo "║                                                            ║"
    echo "║  ACTION REQUIRED:                                          ║"
    echo "║  1. Stop retrying the same approach                        ║"
    echo "║  2. Escalate to L3 (different approach)                    ║"
    echo "║  3. If L3 also fails, use 'checkpoint suggest-rollback'    ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo ""
  fi
}

# SOFT 게이트 연속 실패 → HARD 승격 판정 (키노트 slide 33: 규칙은 적는 게 아니라 강제되어야 한다)
# 같은 게이트가 2회 연속 fail/warn이면 승격 — 호출측이 exit 1을 결정한다.
#
# Usage: soft_gate_escalation <gate_name> <this_result>
# 반환: 0 = 승격 (직전 gateHistory 기록도 fail/warn 계열 — "연속 실패")
#       1 = 승격 없음 (첫 실패, 직전이 pass/skip, progress 파일 없음 등)
# 의도된 래칫: 직전이 하드 fail이었어도(escalated fail 포함) 이번이 fail/warn이면
#   승격 유지 — 문제가 pass로 해소될 때까지 HARD가 지속되고, pass 후 warn 등급 복귀.
# 주의: 반드시 이번 실행의 append_gate_history 호출 **전에** 호출할 것
#       (gateHistory의 마지막 항목 = 직전 실행 기록이어야 함).
#       출력은 없음 — 메시지는 호출측이 구성한다.
soft_gate_escalation() {
  local gate="$1" this_result="$2"

  # 이번 결과가 fail/warn 계열이 아니면 승격 대상 아님
  case "$this_result" in
    fail|warn) ;;
    *) return 1 ;;
  esac

  command -v jq >/dev/null 2>&1 || return 1

  # progress 파일: PROGRESS_FILE 우선, 없으면 자동 탐지. 없으면 승격 없음 (조용히)
  local pf="${PROGRESS_FILE:-}"
  if [[ -z "$pf" ]] || [[ ! -f "$pf" ]]; then
    pf=$(detect_progress_file 2>/dev/null) || return 1
  fi
  [[ -f "$pf" ]] || return 1

  # gateHistory 스키마 (append_gate_history 기록 형식):
  #   {"gate": <name>, "phase": <phase>, "result": <pass|fail|warn|skip>, "ts": <ts>, "details": {...}}
  # 해당 게이트의 마지막(직전) 기록 result 조회
  local prev
  prev=$(jq -r --arg g "$gate" '
    [ (.gateHistory // [])[] | select(.gate == $g) ] | last | .result // empty
  ' "$pf" 2>/dev/null) || return 1

  case "$prev" in
    fail|warn)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

# Progress 파일 자동 탐지
detect_progress_file() {
  for f in .claude-full-auto-progress.json .claude-full-auto-teams-progress.json \
           .claude-progress.json \
           .claude-plan-docs-full-progress.json .claude-plan-docs-full-teams-progress.json \
           .claude-plan-docs-full-dual-progress.json \
           .claude-plan-progress.json .claude-polish-progress.json \
           .claude-review-loop-progress.json .claude-e2e-progress.json \
           .claude-doc-check-progress.json; do
    [[ -f "$f" ]] && echo "$f" && return 0
  done
  return 1
}

# --progress-file 인수 파싱 (글로벌)
PROGRESS_FILE=""
parse_progress_file_arg() {
  local args=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --progress-file)
        PROGRESS_FILE="${2:?--progress-file requires a path}"
        # 경로 검증: 절대경로/.. 차단, allowlist 패턴
        if [[ "$PROGRESS_FILE" == /* ]]; then
          die "--progress-file must be a relative path, got '$PROGRESS_FILE'"
        fi
        if [[ "$PROGRESS_FILE" == *..* ]]; then
          die "--progress-file must not contain '..', got '$PROGRESS_FILE'"
        fi
        if [[ ! "$PROGRESS_FILE" =~ ^\.claude-.*progress.*\.json$ ]]; then
          die "--progress-file must match pattern '.claude-*progress*.json', got '$PROGRESS_FILE'"
        fi
        shift 2
        ;;
      *)
        args+=("$1")
        shift
        ;;
    esac
  done
  # PROGRESS_FILE이 설정되지 않았으면 자동 탐지
  if [[ -z "$PROGRESS_FILE" ]]; then
    PROGRESS_FILE=$(detect_progress_file) || true
  fi
  # 나머지 인수를 REMAINING_ARGS에 저장
  REMAINING_ARGS=("${args[@]+"${args[@]}"}")
}

require_progress() {
  [[ -n "$PROGRESS_FILE" ]] && [[ -f "$PROGRESS_FILE" ]] || die "Progress file not found. Specify --progress-file or run 'init' first."
}
