# gates/errors.sh — 에러 기록 + 에스컬레이션(L0-L5) 추적, 디버그 코드 탐색

# ─── escalation lesson: L3 이상으로 상승하는 순간 lesson ledger에 기록 ───
# .claude/acl-learnings.local.md에 LESSON 항목 append — session-start.sh가
# 다음 세션 시작 시 실행 조건으로 주입한다. 실패해도 게이트 동작에 영향 없음.
# 순환 방지: 동일한 "다음 실행 조건" 문자열이 이미 있으면 skip.
_append_escalation_lesson() {
  local _new_level="$1" _file="$2" _type="$3" _msg="$4" _from_level="${5:-}"
  local _n="${_new_level#L}"
  [[ "$_n" =~ ^[0-9]+$ ]] || return 0
  [[ "$_n" -ge 3 ]] || return 0   # L3 미만 상승은 lesson 대상 아님
  # 직전 레벨은 실제 상승 전 레벨 사용 (L0→L3 직행 시 "L2 실패"로 오기록 방지)
  local _prev="${_from_level:-L$((_n - 1))}"
  local _learnings=".claude/acl-learnings.local.md"
  local _next="${_prev} 접근이 3회 실패한 문제 — 같은 유형(${_type})이면 처음부터 ${_new_level} 접근 고려"
  _msg=$(printf '%s' "$_msg" | tr '\r\n' '  ' 2>/dev/null || true); _msg="${_msg:0:300}"
  # 순환 방지 (grep -F: 리터럴 매치)
  if [[ -f "$_learnings" ]] && grep -qF -- "- 다음 실행 조건: ${_next}" "$_learnings" 2>/dev/null; then
    return 0
  fi
  mkdir -p .claude 2>/dev/null || return 0
  {
    printf '\n## LESSON | %s | source=escalation\n' "$(timestamp 2>/dev/null || date -u '+%Y-%m-%dT%H:%M:%SZ')"
    printf -- '- 상황: %s / %s — %s\n' "$_file" "$_type" "${_msg:-unknown}"
    printf -- '- 실패/결정: 에스컬레이션 %s → %s (예산 소진)\n' "$_prev" "$_new_level"
    printf -- '- 다음 실행 조건: %s\n' "$_next"
  } >> "$_learnings" 2>/dev/null || true
  return 0
}

# ─── record-error: 에러 반복 판별 + errorHistory 업데이트 ───

# 오류 메시지와 조치 설명의 글자 수 상한.
# 아래에서 메시지는 jq 인자로 두 번, 조치는 한 번 넘어간다. Git Bash가 네이티브 jq를 띄울 때
# 명령줄은 UTF-8 바이트로 약 32KB에서 끊긴다. 한글 2만 자 메시지에서 jq가 "Argument list too long"으로
# 뜨지 못했고, errorHistory가 그대로라 같은 오류가 반복돼도 카운터가 오르지 않았다.
# 1500자면 한글 세 칸을 합쳐도 14KB 남짓이다. 원인을 가리기에는 앞부분이면 충분하다.
ERR_TEXT_CAP=1500

# 긴 자유 텍스트를 글자 단위로 자른다. 표준 입력으로 넘겨 인자 길이 한도를 피한다.
# jq length와 슬라이스는 코드포인트를 세므로 한글이 글자 중간에서 끊기지 않는다.
# 에스컬레이션 레벨별 예산을 변수 $1에 넣는다. L0=3, L1=3, L2=1, L3=3, L4=1, L5=0.
# 표에 없는 레벨은 3이다. bash 3.2에는 연관 배열이 없어 case로 고른다.
# Usage: _err_level_budget <var_name> <level>
_err_level_budget() {
  case "$2" in
    L2|L4) printf -v "$1" '%s' 1 ;;
    L5) printf -v "$1" '%s' 0 ;;
    *) printf -v "$1" '%s' 3 ;;
  esac
}

_err_cap_text() {
  printf '%s' "$1" | jq -Rrs --argjson n "$ERR_TEXT_CAP" \
    'if length > $n then .[0:$n] + " …(\(length - $n)자 생략)" else . end' 2>/dev/null \
    || printf '%s' "${1:0:$ERR_TEXT_CAP}"
}

cmd_record_error() {
  local err_file="" err_type="" err_msg="" err_level="" err_action="" err_result="" reset_count=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --file)        err_file="${2:?--file requires a value}"; shift 2 ;;
      --type)        err_type="${2:?--type requires a value}"; shift 2 ;;
      --msg)         err_msg="${2:?--msg requires a value}"; shift 2 ;;
      --level)       err_level="${2:?--level requires L0-L5}"; shift 2 ;;
      --action)      err_action="${2:?--action requires a description}"; shift 2 ;;
      --result)      err_result="${2:?--result requires pass|fail}"; shift 2 ;;
      --reset-count) reset_count=true; shift ;;
      *)             shift ;;
    esac
  done

  [[ -n "$err_file" ]] || die "Usage: record-error --file <f> --type <t> --msg <m> [--level L0-L5] [--action '...'] [--result pass|fail] [--reset-count]"
  [[ -n "$err_type" ]] || die "Usage: record-error --file <f> --type <t> --msg <m>"
  [[ -n "$err_msg" ]]  || die "Usage: record-error --file <f> --type <t> --msg <m>"

  require_jq
  require_progress

  # 에러 레벨 유효성 검사
  if [[ -n "$err_level" ]]; then
    echo "L0 L1 L2 L3 L4 L5" | grep -qw "$err_level" || die "Invalid level: $err_level. Valid: L0 L1 L2 L3 L4 L5"
  fi

  # 짧은 텍스트는 jq를 띄우지 않는다. ${#v}는 로캘에 따라 바이트나 글자를 세는데 어느 쪽이든 글자 수 이상이다.
  if (( ${#err_msg} > ERR_TEXT_CAP )); then err_msg=$(_err_cap_text "$err_msg"); fi
  if (( ${#err_action} > ERR_TEXT_CAP )); then err_action=$(_err_cap_text "$err_action"); fi
  # Windows의 jq는 줄 끝을 CRLF로 쓴다. 위에서 자른 여러 줄 텍스트는 줄마다 CR을 달고 온다.
  # 원래 메시지에 있던 CR도 함께 지운다. 프로세스를 띄우지 않는 치환이다.
  err_msg=${err_msg//$'\r'/}
  err_action=${err_action//$'\r'/}

  # 에스컬레이션 레벨별 예산은 _err_level_budget이 정한다.
  local l4_budget
  _err_level_budget l4_budget L4

  # 현재 errorHistory 읽기
  local current_err_type current_err_file current_count
  current_err_type=$(jq -r '.errorHistory.currentError.type // ""' "$PROGRESS_FILE")
  current_err_file=$(jq -r '.errorHistory.currentError.file // ""' "$PROGRESS_FILE")
  current_count=$(jq '.errorHistory.currentError.count // 0' "$PROGRESS_FILE")

  # 현재 에스컬레이션 레벨/예산 읽기
  local current_escalation current_budget
  current_escalation=$(jq -r '.errorHistory.escalationLevel // "L0"' "$PROGRESS_FILE")
  current_budget=$(jq '.errorHistory.escalationBudget // 3' "$PROGRESS_FILE")

  # --level이 제공되면 에스컬레이션 레벨/예산 항상 반영
  if [[ -n "$err_level" ]]; then
    # L3 이상으로 "상승"하는 순간 lesson 기록 (동일 레벨 재기록/하강은 제외)
    local _prev_lnum="${current_escalation#L}" _new_lnum="${err_level#L}"
    if [[ "$_prev_lnum" =~ ^[0-9]+$ ]] && [[ "$_new_lnum" =~ ^[0-9]+$ ]] && [[ "$_new_lnum" -gt "$_prev_lnum" ]]; then
      _append_escalation_lesson "$err_level" "$err_file" "$err_type" "$err_msg" "$current_escalation" || true
    fi
    current_escalation="$err_level"
    _err_level_budget current_budget "$err_level"
  fi

  # --reset-count 시 카운터 리셋
  if [[ "$reset_count" == "true" ]]; then
    current_count=0
  fi

  # 동일 에러 판별 (type + file + 메시지 핵심 일치)
  # 메시지 정규화: 숫자/라인번호 제거하여 핵심만 비교
  # 자르기는 글자 단위로 한다. 예전 head -c 100은 바이트를 세어 한글 글자를 중간에서 갈랐다.
  # 깨진 바이트는 jq가 저장할 때 U+FFFD로 바뀌어, 다음 기록의 값과 늘 달랐다.
  # 그래서 한글 34자가 넘는 오류는 같은 오류가 반복돼도 카운터가 1에 머물러 에스컬레이션이 걸리지 않았다.
  # ASCII 메시지는 예전과 같은 값이 나온다.
  local msg_normalized
  msg_normalized=$(printf '%s' "$err_msg" | jq -Rrs 'gsub("[0-9]"; "") | gsub(" +"; " ") | .[0:100]')
  local prev_msg_normalized
  prev_msg_normalized=$(jq -r '.errorHistory.currentError.msgNormalized // ""' "$PROGRESS_FILE" 2>/dev/null)
  # 여러 줄 메시지는 jq 출력에서 줄마다 CR이 붙는다. 저장한 값을 다시 읽을 때 CR이 한 번 더 붙는다.
  # 두 값의 CR 수가 달라 같은 오류가 늘 다르게 보였다. 비교 전에 양쪽 CR을 지운다.
  # 예전 버전이 CR을 넣어 저장한 값도 이렇게 맞춰진다.
  msg_normalized=${msg_normalized//$'\r'/}
  prev_msg_normalized=${prev_msg_normalized//$'\r'/}
  if [[ "$current_err_type" == "$err_type" ]] && [[ "$current_err_file" == "$err_file" ]] && [[ "$msg_normalized" == "$prev_msg_normalized" ]]; then
    current_count=$((current_count + 1))
  else
    current_count=1
  fi

  # 진행/회귀 판별 (에러 레벨 기반)
  local direction="same"
  if [[ -n "$err_level" ]]; then
    local level_history
    level_history=$(jq -r '.errorHistory.levelHistory // [] | .[-1] // ""' "$PROGRESS_FILE")
    if [[ -n "$level_history" ]] && [[ "$level_history" != "$err_level" ]]; then
      local prev_num=${level_history#L}
      local curr_num=${err_level#L}
      if [[ "$curr_num" -gt "$prev_num" ]]; then
        direction="forward"
      elif [[ "$curr_num" -lt "$prev_num" ]]; then
        direction="backward"
      fi
    fi

    # 회귀 연속 횟수 체크
    if [[ "$direction" == "backward" ]]; then
      local last_two_directions
      last_two_directions=$(jq -r '
        .errorHistory.levelHistory // [] |
        if length >= 2 then
          [.[length-2], .[length-1]] |
          # 레벨 문자열("L3")의 숫자부를 수치 비교 (사전순 비교는 두 자리 레벨에서 깨짐)
          try (if (.[0][1:] | tonumber) > (.[1][1:] | tonumber) then "backward" else "not" end) catch "not"
        else "not" end
      ' "$PROGRESS_FILE")
      if [[ "$last_two_directions" == "backward" ]]; then
        echo "WARNING: 회귀 2회 연속 — 현재 접근법을 재검토하세요 (codex 호출 또는 다른 접근법)"
      fi
    fi
  fi

  # 에스컬레이션 로그 엔트리 생성
  local ts
  ts=$(timestamp)
  local log_entry
  log_entry=$(jq -n \
    --arg ts "$ts" \
    --arg level "${err_level:-$current_escalation}" \
    --argjson attempt "$current_count" \
    --arg error "$err_msg" \
    --arg action "${err_action:-}" \
    --arg result "${err_result:-fail}" \
    '{ts: $ts, level: $level, attempt: $attempt, error: $error, action: $action, result: $result}')

  # errorHistory 업데이트 (확장된 구조)
  # attempts는 escalationLog처럼 최근 200건만 둔다. 끝없이 쌓이면 훅마다 읽는 진행 파일이 커진다.
  jq_inplace "$PROGRESS_FILE" \
    --arg type "$err_type" \
    --arg file "$err_file" \
    --arg msg "$err_msg" \
    --argjson count "$current_count" \
    --arg escalation "$current_escalation" \
    --argjson budget "$current_budget" \
    --arg level "${err_level:-}" \
    --arg mnorm "$msg_normalized" \
    --argjson logEntry "$log_entry" '
    .errorHistory.currentError = {
      "type": $type,
      "file": $file,
      "message": $msg,
      "msgNormalized": $mnorm,
      "count": $count,
      "escalationLevel": $escalation
    }
    | .errorHistory.attempts = (((.errorHistory.attempts // []) + [$msg])[-200:])
    | .errorHistory.escalationLevel = $escalation
    | .errorHistory.escalationBudget = $budget
    | if $level != "" then
        .errorHistory.levelHistory = ((.errorHistory.levelHistory // []) + [$level])
      else . end
    | .errorHistory.escalationLog = (((.errorHistory.escalationLog // []) + [$logEntry])[-200:])
  '

  log_event "error.recorded" "$(jq -cn \
    --arg type "$err_type" --arg file "$err_file" \
    --arg level "${err_level:-$current_escalation}" --argjson count "$current_count" \
    --argjson reset "$([[ "$reset_count" == "true" ]] && echo true || echo false)" \
    '{type: $type, file: $file, level: $level, count: $count, reset: $reset}' 2>/dev/null || echo '{}')" || true

  echo "Error recorded: $err_type in $err_file (count: $current_count, escalation: $current_escalation)"
  [[ -n "$err_level" ]] && echo "DIRECTION: $direction (error level: $err_level)"

  # exit code로 에스컬레이션 결과 전달
  # exit 0: 현재 레벨 예산 내 → 계속 시도
  # exit 1: 현재 레벨 예산 소진 → 다음 레벨로 에스컬레이트
  # exit 2: L2 도달 → codex 분석 필요
  # exit 3: L5 도달 → 사용자 개입 필요
  # exit 4: L3 예산 소진 + 현재 문서 분할 가능 → TOO_BIG 문서 분할 필요 (doc-split record 후 재개)
  if [[ "$current_escalation" == "L5" ]]; then
    # L5는 최종 단계 — 항상 사용자 개입 필요
    echo "ACTION: L5 → 사용자 개입 필요"
    exit 3
  elif [[ "$current_escalation" == "L4" ]] && [[ $current_count -ge $l4_budget ]]; then
    # L5 상태를 progress 파일에 기록 (반복 간 추적 가능)
    jq_inplace "$PROGRESS_FILE" '
      .errorHistory.escalationLevel = "L5"
      | .errorHistory.escalationBudget = 0
      | .errorHistory.levelHistory = ((.errorHistory.levelHistory // []) + ["L5"])
      | del(.errorHistory.pendingSplit)
    '
    _append_escalation_lesson "L5" "$err_file" "$err_type" "$err_msg" || true
    log_event "escalation.level" "$(jq -cn --arg from "L4" --arg to "L5" \
      '{from: $from, to: $to, reason: "budget_exhausted"}' 2>/dev/null || echo '{}')" || true
    echo "ACTION: L4 예산 소진 → L5 사용자 개입 필요"
    exit 3
  elif [[ "$current_escalation" == "L2" ]]; then
    echo "ACTION: L2 → codex 분석 필요"
    exit 2
  elif [[ $current_count -ge $current_budget ]]; then
    # L3 예산 소진 시, L4(범위 축소) 전에 TOO_BIG 문서 분할 기회를 먼저 준다 (증거 기반:
    # L3 3회 실패 자체가 "문서가 너무 크다"는 증거). 조건: in_progress 문서가 정확히 1개이고
    # 아직 분할된 적 없음(splitDepth<1 — 깊이 1 제한으로 에스컬레이션 리셋 게이밍 방지).
    # 재발화 가드: 이미 exit 4로 분할을 요구한 적 있으면(pendingSplit 존재) 다시 제안하지
    # 않고 L4로 진행한다 — "분할 불가(원자적 문서)" 판단 시의 탈출 경로. pendingSplit은
    # 아래 레벨 전이 시 함께 삭제되어 L4 진입 후 doc-split으로 L1 리셋하는 게이밍을 차단.
    local _prior_pending
    _prior_pending=$(jq -r '.errorHistory.pendingSplit.doc // ""' "$PROGRESS_FILE" 2>/dev/null || echo "")
    if [[ "$current_escalation" == "L3" ]] && [[ -z "$_prior_pending" ]]; then
      local _split_info=""
      _split_info=$(jq -r '
        ([(.documents // [])[], (.phases.phase_2.documents // [])[]]
         | map(select(.status == "in_progress")))
        | if length == 1 then "\(.[0].name)\t\(.[0].splitDepth // 0)" else empty end
      ' "$PROGRESS_FILE" 2>/dev/null || true)
      if [[ -n "$_split_info" ]]; then
        local _split_doc="${_split_info%%$'\t'*}"
        local _split_depth="${_split_info##*$'\t'}"
        if [[ "$_split_depth" =~ ^[0-9]+$ ]] && [[ "$_split_depth" -lt 1 ]]; then
          jq_inplace "$PROGRESS_FILE" --arg d "$_split_doc" --arg ts "$(timestamp)" '
            .errorHistory.pendingSplit = {doc: $d, ts: $ts}
          '
          echo "ACTION: L3 예산 소진 + 현재 문서(${_split_doc}) 과대 의심 → SPLIT_REQUIRED"
          echo "  문서를 2~5개로 분할하고 'shared-gate.sh doc-split record --parent ${_split_doc} --children <a.md,b.md,...>' 실행 후 첫 자식부터 재개하세요."
          echo "  (AC 합집합 = 부모 AC — 인수 기준 누락 금지. 분할 불가 판단 시에만 L4 범위 축소로 진행)"
          exit 4
        fi
      fi
    fi
    # 예산 소진 → 다음 레벨로 자동 전이 + 카운터 리셋
    local next_levels=("L0" "L1" "L2" "L3" "L4" "L5")
    local current_idx=0
    for i in "${!next_levels[@]}"; do
      [[ "${next_levels[$i]}" == "$current_escalation" ]] && current_idx=$i
    done
    local next_level="${next_levels[$((current_idx + 1))]:-L5}"
    local next_budget
    _err_level_budget next_budget "$next_level"
    jq_inplace "$PROGRESS_FILE" --arg nl "$next_level" --argjson nb "$next_budget" '
      .errorHistory.escalationLevel = $nl
      | .errorHistory.escalationBudget = $nb
      | .errorHistory.currentError.count = 0
      | .errorHistory.levelHistory = ((.errorHistory.levelHistory // []) + [$nl])
      | del(.errorHistory.pendingSplit)
    '
    # L3 이상으로 자동 상승하는 순간 lesson 기록
    _append_escalation_lesson "$next_level" "$err_file" "$err_type" "$err_msg" || true
    log_event "escalation.level" "$(jq -cn --arg from "$current_escalation" --arg to "$next_level" \
      '{from: $from, to: $to, reason: "budget_exhausted"}' 2>/dev/null || echo '{}')" || true
    echo "ACTION: $current_escalation 예산 소진 ($current_count/$current_budget) → $next_level 로 자동 에스컬레이트"
    exit 1
  else
    echo "ACTION: 계속 시도 ($current_count/$current_budget)"
    exit 0
  fi
}

# ─── find-debug-code: 디버그 코드 탐색 ───

cmd_find_debug_code() {
  local search_dir="${1:-.}"

  echo "=== Debug Code Scan ==="
  echo "Scanning: $search_dir"

  local found=0

  # 언어별 디버그 패턴
  # JavaScript/TypeScript
  # (globstar 미설정 환경에서 `**` glob은 재귀하지 않으므로 find로만 감지)
  if find "$search_dir" -maxdepth 5 \( -name "*.js" -o -name "*.ts" -o -name "*.jsx" -o -name "*.tsx" \) 2>/dev/null | head -1 >/dev/null 2>&1; then
    echo ""
    echo "[JS/TS] console.log/debug/debugger:"
    local js_debug
    js_debug=$(grep -rn --include="*.js" --include="*.ts" --include="*.jsx" --include="*.tsx" \
      -e 'console\.log' -e 'console\.debug' -e 'console\.warn' -e 'debugger' \
      "$search_dir" 2>/dev/null | grep -v node_modules | grep -v '.test.' | grep -v '.spec.' | head -20 || true)
    if [[ -n "$js_debug" ]]; then
      echo "$js_debug"
      found=$((found + $(echo "$js_debug" | wc -l)))
    else
      echo "  None found"
    fi
  fi

  # Python
  if find "$search_dir" -maxdepth 5 -name "*.py" 2>/dev/null | head -1 >/dev/null 2>&1; then
    echo ""
    echo "[Python] print/pdb/breakpoint:"
    local py_debug
    py_debug=$(grep -rn --include="*.py" \
      -e '^[[:space:]]*print(' -e 'pdb\.set_trace' -e 'breakpoint()' -e 'import pdb' \
      "$search_dir" 2>/dev/null | grep -v __pycache__ | grep -v test_ | head -20 || true)
    if [[ -n "$py_debug" ]]; then
      echo "$py_debug"
      found=$((found + $(echo "$py_debug" | wc -l)))
    else
      echo "  None found"
    fi
  fi

  # Dart
  if find "$search_dir" -maxdepth 5 -name "*.dart" 2>/dev/null | head -1 >/dev/null 2>&1; then
    echo ""
    echo "[Dart] print/debugPrint:"
    local dart_debug
    dart_debug=$(grep -rn --include="*.dart" \
      -e '^[[:space:]]*print(' -e 'debugPrint(' \
      "$search_dir" 2>/dev/null | grep -v _test.dart | head -20 || true)
    if [[ -n "$dart_debug" ]]; then
      echo "$dart_debug"
      found=$((found + $(echo "$dart_debug" | wc -l)))
    else
      echo "  None found"
    fi
  fi

  # Go
  if find "$search_dir" -maxdepth 5 -name "*.go" 2>/dev/null | head -1 >/dev/null 2>&1; then
    echo ""
    echo "[Go] fmt.Print/log.Print:"
    local go_debug
    go_debug=$(grep -rn --include="*.go" \
      -e 'fmt\.Print' -e 'log\.Print' \
      "$search_dir" 2>/dev/null | grep -v _test.go | head -20 || true)
    if [[ -n "$go_debug" ]]; then
      echo "$go_debug"
      found=$((found + $(echo "$go_debug" | wc -l)))
    else
      echo "  None found"
    fi
  fi

  echo ""
  echo "=== Debug code instances found: $found ==="
  [[ "$found" -eq 0 ]] && return 0 || return 1
}
