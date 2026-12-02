#!/usr/bin/env bash
# Auto Complete Loop - 커스텀 Stop Hook
# Ralph Loop의 stop-hook.sh를 기반으로 .claude-progress.json / .claude-verification.json 검증 추가
#
# 동작:
# 1. .claude/ralph-loop.local.md 상태 파일 확인 (없으면 정상 종료)
# 2. 프론트매터에서 iteration, max_iterations, completion_promise 파싱
# 3. max_iterations 도달 시 종료
# 4. <promise>TEXT</promise> 감지 시:
#    a. progress 파일에서 모든 문서/단계 completed 확인
#    b. .claude-verification.json에서 모든 exitCode 0 확인
#    c. dod 체크리스트가 모두 checked 확인 (비어있지 않아야 함)
#    d. 모든 조건 충족 시에만 종료, 아니면 루프 계속
# 5. 조건 미충족 시 iteration 증가 후 루프 계속
# 6. 컨텍스트 사용률 계측 (v4.24.0): 트랜스크립트 usage / 창 크기(statusline 브리지 > ACL_CONTEXT_WINDOW > 200K)
#    임계(ACL_COMPACT_THRESHOLD_PCT, 기본 60) 이상이면 다음 프롬프트에 마감 리마인더를 덧붙인다 (비차단)

set -euo pipefail

# ─── 훅 입력 읽기 ───
# Claude Code는 훅 입력(JSON)을 stdin으로 전달한다. stdin을 우선 읽고,
# 비어 있으면 CLAUDE_HOOK_INPUT 환경변수로 폴백 (기존 목업/테스트 호환).
HOOK_INPUT=$(cat 2>/dev/null || true)
if [[ -z "$HOOK_INPUT" ]]; then
  HOOK_INPUT="${CLAUDE_HOOK_INPUT:-}"
fi

# jq 의존성 사전 검증
# fail-closed: jq가 없으면 이 훅의 모든 검증(progress·verification·DoD·게이트)이 불가능하다.
# 예전에는 approve로 빠져나가 "증거 0인 완주"를 승인했다 — jq만 지우면 모든 게이트를 우회하는
# 단일 지점이었다. 이제는 block하고 설치를 안내한다.
# 탈출구는 ACL_ALLOW_NO_JQ=1 하나뿐이다 (사용자가 명시적으로 검증 포기를 선언한 경우).
if ! command -v jq &>/dev/null; then
  _sh_ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || echo "unknown")
  # Ralph 루프가 활성이 아니면 차단하지 않는다 — 검증할 완주가 없고, jq 없는 일반 세션을
  # 영구히 멈추지 못하게 만드는 것은 이 훅의 목적이 아니다 (차단은 활성 루프에만).
  if [[ ! -f ".claude/ralph-loop.local.md" ]]; then
    echo "Auto Complete Loop: WARNING - jq not found (Ralph 루프 비활성이라 검증을 건너뛴다). 루프 사용 전 jq를 설치하세요." >&2
    exit 0
  fi
  if [[ "${ACL_ALLOW_NO_JQ:-}" == "1" ]]; then
    echo "Auto Complete Loop: WARNING - jq not found, but ACL_ALLOW_NO_JQ=1 — 검증 없이 종료를 승인한다 (증거 없는 완주)."
    { mkdir -p .claude 2>/dev/null \
      && printf '{"ts":"%s","event":"jq_missing_bypass","hook":"stop-hook","allowFlag":true}\n' "$_sh_ts" >> .claude/acl-events.jsonl 2>/dev/null; } || true
    echo '{"decision": "approve"}'
    exit 0
  fi
  echo "Auto Complete Loop: ERROR - jq is required but not found. Install jq to use Ralph Loop." >&2
  { mkdir -p .claude 2>/dev/null \
    && printf '{"ts":"%s","event":"jq_missing_block","hook":"stop-hook","allowFlag":false}\n' "$_sh_ts" >> .claude/acl-events.jsonl 2>/dev/null; } || true
  # jq가 없으므로 JSON을 직접 조립한다 (reason에 따옴표·개행을 넣지 않는다).
  printf '%s\n' '{"decision": "block", "reason": "jq가 설치되어 있지 않아 완주 검증(progress/verification/DoD/게이트)을 수행할 수 없습니다. jq 설치 후 계속하세요 — Windows: winget install jqlang.jq, macOS: brew install jq, Debian/Ubuntu: sudo apt-get install -y jq. 검증 없이 종료해야 한다면 ACL_ALLOW_NO_JQ=1 을 설정하고 다시 시도하세요(증거 없는 완주로 이벤트 로그에 남습니다)."}'
  exit 0
fi

RALPH_STATE_FILE=".claude/ralph-loop.local.md"

# 임시 파일 정리 trap
# 배열은 ${a[@]+"${a[@]}"} 꼴로 펼친다. bash 4.4 미만은 set -u 아래에서
# 빈 배열의 "${a[@]}"를 unbound variable 오류로 본다. macOS 기본 bash는 3.2다.
# 이 오류가 EXIT 트랩에서 나면 exit 0이 1로 바뀌고 훅 결정이 무시된다.
TEMP_FILES=()
cleanup() {
  for f in ${TEMP_FILES[@]+"${TEMP_FILES[@]}"}; do
    rm -f "$f"
  done
}
trap cleanup EXIT

# <promise>TEXT</promise> 태그 내용 추출 (멀티라인/공백 내성)
# 개행(CR/LF)을 공백으로 평탄화(-s: 연속 공백 압축)한 뒤 마지막 <promise>...</promise>
# 내용을 트림하여 반환 — 앞쪽에 promise 태그를 "인용"한 텍스트가 있어도 실제 선언(마지막)을 채택.
# 태그 주변에 다른 텍스트가 있거나 태그가 여러 줄에 걸쳐 있어도 매칭된다.
extract_promise_text() {
  printf '%s' "$1" \
    | tr -s '\r\n' ' ' \
    | grep -o '<promise>[^<]*</promise>' \
    | tail -1 \
    | sed -e 's/^<promise>//' -e 's|</promise>$||' \
          -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

# 상태 파일 아카이브 (삭제 대신 보존 — misfire 시 복구 가능)
# 아카이브 실패(권한 등) 시 기존 동작(rm)으로 폴백.
# 경로는 프로젝트 루트(hook 실행 cwd) 기준 — 상태 파일들과 동일 기준.
ARCHIVE_ROOT=".claude-archive"
archive_or_remove() {
  local _f="$1" _dir="$2"
  [[ -f "$_f" ]] || return 0
  if mkdir -p "$_dir" 2>/dev/null && mv -f "$_f" "$_dir/" 2>/dev/null; then
    # 자기-ignore: 사용자 프로젝트의 `git add -A` 커밋에 아카이브가 쓸려 들어가지
    # 않도록 아카이브 루트에 전체 무시 .gitignore를 1회 생성 (.gitignore 자신도 무시됨)
    [[ -f "$ARCHIVE_ROOT/.gitignore" ]] || printf '*\n' > "$ARCHIVE_ROOT/.gitignore" 2>/dev/null || true
    return 0
  fi
  rm -f "$_f"
}

# ─── Lesson Ledger: 기억은 저장이 아니라 다음 실행 조건 ───
# .claude/acl-learnings.local.md에 LESSON 항목을 append.
# session-start.sh가 최근 LESSON을 다음 세션 시작 컨텍스트로 주입한다.
# 순환 방지: 동일한 "다음 실행 조건"이 이미 있으면 skip. 실패해도 hook 동작에 영향 없음.
LEARNINGS_FILE=".claude/acl-learnings.local.md"
append_lesson() {
  local _source="$1" _situation="$2" _failure="$3" _next="$4" _flat=""
  # 개행 평탄화 + 길이 제한 (한 줄 명령형 유지).
  # 자르기는 jq가 글자 단위로 한다. bash ${v:0:N}은 C 로캘에서 바이트를 세어 한글을 글자
  # 중간에서 끊고, 상한의 3분의 1 남짓만 남겨 결정 목록의 최근 항목을 잘라 냈다.
  # 세 칸은 NUL로 이어 표준 입력으로 넘긴다. 인자로 넘기면 긴 경고문이 길이 한도에 걸린다.
  # 칸이 정확히 셋이 아니면 jq가 실패하게 한다. NUL을 다르게 다루는 jq 판이 칸을 합치면
  # 마지막 칸이 비어 교훈이 조용히 빠지므로, 그때는 아래 bash 경로로 넘어간다.
  if command -v jq &>/dev/null; then
    _flat=$(printf '%s\0%s\0%s' "$_situation" "$_failure" "$_next" \
      | jq -Rrs 'split("\u0000") | if length != 3 then error("fields") else .[] end
          | gsub("[\r\n]"; " ") | if length > 500 then .[0:500] + "…" else . end' 2>/dev/null) || _flat=""
    # Windows의 jq는 줄 끝을 CRLF로 쓴다. 칸 안의 CR은 위에서 지웠으므로 남은 CR은 줄 끝뿐이다.
    _flat=${_flat//$'\r'/}
  fi
  if [[ -n "$_flat" ]]; then
    { IFS= read -r _situation; IFS= read -r _failure; IFS= read -r _next; } <<< "$_flat" || true
  else
    _situation=$(printf '%s' "$_situation" | tr '\r\n' '  ' 2>/dev/null || true); _situation="${_situation:0:500}"
    _failure=$(printf '%s' "$_failure" | tr '\r\n' '  ' 2>/dev/null || true); _failure="${_failure:0:500}"
    _next=$(printf '%s' "$_next" | tr '\r\n' '  ' 2>/dev/null || true); _next="${_next:0:500}"
  fi
  [[ -n "$_next" ]] || return 0
  # 순환 방지: 동일 "다음 실행 조건"이 이미 기록되어 있으면 중복 append 금지
  if [[ -f "$LEARNINGS_FILE" ]] && grep -qF -- "- 다음 실행 조건: ${_next}" "$LEARNINGS_FILE" 2>/dev/null; then
    return 0
  fi
  mkdir -p .claude 2>/dev/null || return 0
  {
    printf '\n## LESSON | %s | source=%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date '+%Y-%m-%dT%H:%M:%S')" "$_source"
    printf -- '- 상황: %s\n' "${_situation:-unknown}"
    printf -- '- 실패/결정: %s\n' "${_failure:-unknown}"
    printf -- '- 다음 실행 조건: %s\n' "$_next"
  } >> "$LEARNINGS_FILE" 2>/dev/null || true
  return 0
}

# ─── 이벤트 로그 (scripts/lib/utils.sh log_event의 최소 인라인 복제 — 훅은 standalone) ───
# 순수 관측용 append-only JSONL. 실패해도 훅 동작에 영향 없음.
EVENTS_FILE=".claude/acl-events.jsonl"
log_event() {
  local _t="${1:-}" _p="${2:-{\}}" _l
  [[ -n "$_t" ]] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  mkdir -p .claude 2>/dev/null || return 0
  _l=$(jq -cn --arg t "$_t" \
    --arg ts "$(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date '+%Y-%m-%dT%H:%M:%S')" \
    --argjson p "$_p" '{ts: $ts, event: $t} + $p' 2>/dev/null) || return 0
  printf '%s\n' "$_l" >> "$EVENTS_FILE" 2>/dev/null || true
  return 0
}

# 상태 파일이 없으면 정상 종료 허용 (단, progress 파일 미완료 시 WARNING)
if [[ ! -f "$RALPH_STATE_FILE" ]]; then
  # A1: 비-Ralph 워크플로우에서도 미완료 progress 파일 경고
  for _pf in .claude-full-auto-progress.json .claude-full-auto-teams-progress.json \
             .claude-progress.json .claude-plan-progress.json .claude-polish-progress.json \
             .claude-plan-docs-full-progress.json .claude-plan-docs-full-teams-progress.json \
             .claude-plan-docs-full-dual-progress.json \
             .claude-review-loop-progress.json .claude-e2e-progress.json .claude-doc-check-progress.json; do
    if [[ -f "$_pf" ]]; then
      _status=$(jq -r '.status // "unknown"' "$_pf" 2>/dev/null || echo "unknown")
      if [[ "$_status" != "completed" ]]; then
        # 2회째 종료 시도 시 승인 (1회 경고 후 통과)
        _confirm_file=".claude/stop-confirm.local"
        if [[ -f "$_confirm_file" ]]; then
          rm -f "$_confirm_file"
          exit 0
        fi
        # 1회째: 경고 + 플래그 파일 생성
        mkdir -p .claude
        touch "$_confirm_file"
        # nextSteps는 진행 파일에서 jq가 직접 읽는다. 셸 변수로 꺼내 --arg로 넘기면
        # 긴 nextSteps가 인자 길이 한도(Windows 약 32KB)에 걸려 block JSON이 나가지 않는다.
        # 그러면 경고 없이 종료가 허용된다. 경고문에는 앞 1,500자만 싣는다.
        jq --arg pf "$_pf" --arg st "$_status" '
          (.currentPhase // "unknown" | tostring) as $ph
          | (.handoff.nextSteps
             | (if type == "array" then .[0] else . end)
             | (if . == null or . == "" then "check progress file" else tostring end)
             | (if length > 1500 then .[0:1500] + " …(\(length - 1500)자 생략)" else . end)) as $nx
          | {
              "decision": "block",
              "reason": ("WARNING: 진행 중인 작업이 있습니다 (" + $pf + ", phase=" + $ph + ", status=" + $st + "). 다음 단계: " + $nx + "\n\n작업을 계속하려면 위 다음 단계부터 이어서 진행하세요. 정말 종료하려면 다시 종료를 시도하세요."),
              "systemMessage": ("Incomplete workflow detected: " + $pf + " (status=" + $st + ")")
            }' "$_pf" 2>/dev/null \
        || jq -n --arg pf "$_pf" --arg st "$_status" '{
              "decision": "block",
              "reason": ("WARNING: 진행 중인 작업이 있습니다 (" + $pf + ", status=" + $st + "). 진행 파일의 handoff.nextSteps부터 이어서 진행하세요. 정말 종료하려면 다시 종료를 시도하세요."),
              "systemMessage": ("Incomplete workflow detected: " + $pf + " (status=" + $st + ")")
            }'
        exit 0
      fi
    fi
  done
  exit 0
fi

# 프론트매터 파싱 (--- 사이의 YAML)
FRONTMATTER=$(awk '/^---$/{i++; if(i==2) exit; next} i==1{print}' "$RALPH_STATE_FILE")

# CR 문자 제거 (Windows CRLF 대응)
ITERATION=$(echo "$FRONTMATTER" | grep "^iteration:" | sed 's/iteration: *//' | tr -d '\r' || true)
MAX_ITERATIONS=$(echo "$FRONTMATTER" | grep "^max_iterations:" | sed 's/max_iterations: *//' | tr -d '\r' || true)
# CR 제거를 따옴표 스트립보다 먼저 (CRLF 파일에서 "…"\r 의 닫는 따옴표가 남는 버그 방지)
# + 작은따옴표도 허용 (모델이 ralph 파일을 재작성하며 '…'를 쓴 실측 사례 — 실전 검증에서 발견)
COMPLETION_PROMISE=$(echo "$FRONTMATTER" | grep "^completion_promise:" | sed 's/completion_promise: *//' | tr -d '\r' | sed -e "s/^['\"]//" -e "s/['\"]\$//" || true)
PROGRESS_FILE_FROM_FRONTMATTER=$(echo "$FRONTMATTER" | grep "^progress_file:" | sed 's/progress_file: *//' | tr -d '\r' | sed -e "s/^['\"]//" -e "s/['\"]\$//" || true)

# progress_file 경로 검증 (경로 조작 방지)
if [[ -n "${PROGRESS_FILE_FROM_FRONTMATTER:-}" ]]; then
  if [[ "$PROGRESS_FILE_FROM_FRONTMATTER" == /* ]] || [[ "$PROGRESS_FILE_FROM_FRONTMATTER" == *..* ]]; then
    echo "Auto Complete Loop: WARNING - progress_file path rejected (path traversal): $PROGRESS_FILE_FROM_FRONTMATTER"
    PROGRESS_FILE_FROM_FRONTMATTER=""
  elif [[ ! "$PROGRESS_FILE_FROM_FRONTMATTER" =~ ^\.claude-.*progress.*\.json$ ]]; then
    echo "Auto Complete Loop: WARNING - progress_file rejected (pattern mismatch): $PROGRESS_FILE_FROM_FRONTMATTER"
    PROGRESS_FILE_FROM_FRONTMATTER=""
  fi
fi

# 데이터 검증
if ! [[ "$ITERATION" =~ ^[0-9]+$ ]] || ! [[ "$MAX_ITERATIONS" =~ ^[0-9]+$ ]]; then
  echo "Auto Complete Loop: WARNING - Ralph loop state file is corrupted (iteration=$ITERATION, max=$MAX_ITERATIONS)."
  echo "Auto Complete Loop: State file preserved at $RALPH_STATE_FILE for manual inspection."
  echo "Auto Complete Loop: To recover, fix or delete $RALPH_STATE_FILE manually."
  # fail-closed: 손상 상태에서 루프 중단하되 파일 보존
  log_event "loop.exit" '{"reason":"corrupt_state"}' || true
  rm -f ".claude/ralph-loop-failure-history.local"
  exit 0
fi

# max_iterations==0(무제한) 방어: 내부 상한 50으로 간주 (무한 루프 방지)
# (init 기본값 자체의 수정은 scripts/ 소관 — 훅은 방어만 수행)
if [[ $MAX_ITERATIONS -eq 0 ]]; then
  echo "Auto Complete Loop: WARNING - max_iterations=0 (unlimited) detected; applying internal safety cap of 50 iterations."
  MAX_ITERATIONS=50
fi

# max_iterations 도달 확인
if [[ $MAX_ITERATIONS -gt 0 ]] && [[ $ITERATION -ge $MAX_ITERATIONS ]]; then
  echo "Ralph loop: Max iterations ($MAX_ITERATIONS) reached."
  log_event "loop.exit" "$(jq -cn --argjson it "$ITERATION" \
    '{reason: "max_iterations", iteration: $it}' 2>/dev/null || echo '{}')" || true
  rm -f "$RALPH_STATE_FILE" ".claude/ralph-loop-failure-history.local"
  exit 0
fi

# 트랜스크립트에서 마지막 assistant 메시지 추출 (훅 입력은 상단에서 stdin 우선으로 읽음)
TRANSCRIPT_PATH=""
if [[ -n "$HOOK_INPUT" ]]; then
  TRANSCRIPT_PATH=$(printf '%s' "$HOOK_INPUT" | jq -r '.transcript_path // empty' 2>/dev/null || true)
fi

LAST_OUTPUT=""
if [[ -n "$TRANSCRIPT_PATH" ]] && [[ -f "$TRANSCRIPT_PATH" ]]; then
  # JSONL에서 마지막 assistant 메시지 추출
  # 콜론 주변 공백 내성 (M3): "role": "assistant" 포맷도 매칭해야 LAST_OUTPUT이 비지 않는다.
  LAST_ASSISTANT_LINE=$(grep -E '"role"[[:space:]]*:[[:space:]]*"assistant"' "$TRANSCRIPT_PATH" | tail -1 || true)
  if [[ -n "$LAST_ASSISTANT_LINE" ]]; then
    LAST_OUTPUT=$(echo "$LAST_ASSISTANT_LINE" | jq -r '
      if .message.content then
        [.message.content[] | select(.type == "text") | .text] | join("\n")
      else
        ""
      end
    ' 2>/dev/null || true)
  fi
fi

# ─── 컨텍스트 사용률 계측 (v4.24.0, 관측 + 비차단 리마인더) ───
# 분자: 트랜스크립트 마지막 assistant 메시지의 usage (input + cache_read + cache_creation
#       = 그 요청 시점의 컨텍스트 점유량). 훅 입력에는 이 값이 없어 트랜스크립트에서 직접 읽는다.
# 분모(창 크기) 우선순위: statusline 브리지 파일(실측) > ACL_CONTEXT_WINDOW(수동) > 200000(안전 기본값).
#   훅은 창 크기를 알 길이 없다(Stop 입력에 model/context 필드 없음). statusLine 명령만 받으므로
#   hooks/statusline-bridge.sh 가 세션별 파일로 옮겨 놓는다. 브리지가 없으면 200K 로 보수적으로 계산해
#   1M 세션에서는 일찍 울린다 — 거짓 침묵보다 이른 경고가 낫다 (fail-safe).
# 임계: ACL_COMPACT_THRESHOLD_PCT (1..100, 기본 60). 임계 이상이면 다음 프롬프트에 마감 리마인더를 덧붙인다.
#   모델은 /compact 를 직접 실행할 수 없다. 리마인더의 목적은 자동 컴팩션 전에 handoff·결정 기록을
#   끝내고 큰 단계를 새로 시작하지 않게 하는 것이다.
CONTEXT_USED_TOKENS=0
CONTEXT_WINDOW=200000
CONTEXT_WINDOW_SOURCE="default"
CONTEXT_PCT=0
CONTEXT_THRESHOLD="${ACL_COMPACT_THRESHOLD_PCT:-60}"
if ! [[ "$CONTEXT_THRESHOLD" =~ ^[0-9]+$ ]] || [[ "$CONTEXT_THRESHOLD" -lt 1 ]] || [[ "$CONTEXT_THRESHOLD" -gt 100 ]]; then
  CONTEXT_THRESHOLD=60
fi
if [[ -n "${LAST_ASSISTANT_LINE:-}" ]]; then
  CONTEXT_USED_TOKENS=$(printf '%s' "$LAST_ASSISTANT_LINE" | jq -r '
    (.message.usage // {})
    | ((.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0))
    | if type == "number" then floor else 0 end
  ' 2>/dev/null || echo 0)
  [[ "$CONTEXT_USED_TOKENS" =~ ^[0-9]+$ ]] || CONTEXT_USED_TOKENS=0
fi
if [[ "$CONTEXT_USED_TOKENS" -gt 0 ]]; then
  _ctx_session=$(printf '%s' "$HOOK_INPUT" | jq -r '.session_id // empty' 2>/dev/null || true)
  _ctx_dir="${ACL_CONTEXT_DIR:-${CLAUDE_CONFIG_DIR:-${HOME:-.}/.claude}/acl-context}"
  _ctx_bridge=""
  if [[ -n "$_ctx_session" ]] && [[ "$_ctx_session" =~ ^[A-Za-z0-9_-]+$ ]] && [[ -f "$_ctx_dir/${_ctx_session}.json" ]]; then
    _ctx_bridge=$(jq -r '.context_window_size // empty' "$_ctx_dir/${_ctx_session}.json" 2>/dev/null || true)
  fi
  if [[ "$_ctx_bridge" =~ ^[0-9]+$ ]] && [[ "$_ctx_bridge" -gt 0 ]]; then
    CONTEXT_WINDOW="$_ctx_bridge"
    CONTEXT_WINDOW_SOURCE="bridge"
  elif [[ "${ACL_CONTEXT_WINDOW:-}" =~ ^[0-9]+$ ]] && [[ "${ACL_CONTEXT_WINDOW}" -gt 0 ]]; then
    CONTEXT_WINDOW="$ACL_CONTEXT_WINDOW"
    CONTEXT_WINDOW_SOURCE="env"
  fi
  CONTEXT_PCT=$(( CONTEXT_USED_TOKENS * 100 / CONTEXT_WINDOW ))
  log_event "context.usage" "$(jq -cn \
    --argjson it "$ITERATION" --argjson used "$CONTEXT_USED_TOKENS" --argjson win "$CONTEXT_WINDOW" \
    --arg src "$CONTEXT_WINDOW_SOURCE" --argjson pct "$CONTEXT_PCT" --argjson th "$CONTEXT_THRESHOLD" \
    '{iteration: $it, usedTokens: $used, window: $win, windowSource: $src, pct: $pct, threshold: $th, reminder: ($pct >= $th)}' 2>/dev/null || echo '{}')" || true
fi

# 완료 Promise 검사
if [[ "$COMPLETION_PROMISE" != "null" ]] && [[ -n "$COMPLETION_PROMISE" ]]; then
  # promise 태그 내용 추출 — 멀티라인/공백/주변 텍스트 내성 (extract_promise_text 참조)
  PROMISE_TEXT=""
  if [[ -n "$LAST_OUTPUT" ]]; then
    PROMISE_TEXT=$(extract_promise_text "$LAST_OUTPUT" || true)
  fi

  if [[ -n "$PROMISE_TEXT" ]] && [[ "$PROMISE_TEXT" = "$COMPLETION_PROMISE" ]]; then
    # Promise 감지 -> 추가 검증 수행
    VERIFICATION_PASSED="true"
    FAILURE_REASONS=""

    # 1. progress 파일 검증 (존재하는 경우)
    # 프론트매터에 지정된 파일만 검증. 미지정 시 기존 glob 폴백 (하위 호환)
    VERIFIED_PROGRESS_FILES=()
    if [[ -n "${PROGRESS_FILE_FROM_FRONTMATTER:-}" ]]; then
      # frontmatter에 지정된 파일만 사용 (파일 부재 시 glob fallback 금지)
      if [[ -f "$PROGRESS_FILE_FROM_FRONTMATTER" ]]; then
        PROGRESS_FILES_TO_CHECK=("$PROGRESS_FILE_FROM_FRONTMATTER")
      else
        # 지정된 파일이 없으면 검증 실패 (증거 없이 통과 방지)
        VERIFICATION_PASSED="false"
        FAILURE_REASONS="${FAILURE_REASONS}Specified progress file $PROGRESS_FILE_FROM_FRONTMATTER not found. "
        PROGRESS_FILES_TO_CHECK=()
      fi
    else
      # frontmatter 미지정 시 glob 폴백 (하위 호환)
      PROGRESS_FILES_TO_CHECK=()
      for pf in .claude-*progress*.json; do
        [[ -f "$pf" ]] && PROGRESS_FILES_TO_CHECK+=("$pf")
      done
      # fail-closed: glob 결과도 0개면 검증 실패 (progress 증거 없음)
      if [[ ${#PROGRESS_FILES_TO_CHECK[@]} -eq 0 ]]; then
        VERIFICATION_PASSED="false"
        FAILURE_REASONS="${FAILURE_REASONS}No progress files found (frontmatter unset, glob empty). "
      fi
    fi
    for PROGRESS_FILE in ${PROGRESS_FILES_TO_CHECK[@]+"${PROGRESS_FILES_TO_CHECK[@]}"}; do
      VERIFIED_PROGRESS_FILES+=("$PROGRESS_FILE")
      if [[ -f "$PROGRESS_FILE" ]]; then
        # documents 배열이 있는 경우: 모든 문서가 completed인지 확인
        HAS_DOCUMENTS=$(jq 'has("documents")' "$PROGRESS_FILE" 2>/dev/null || echo "false")
        if [[ "$HAS_DOCUMENTS" = "true" ]]; then
          DOC_COUNT=$(jq '.documents | length' "$PROGRESS_FILE" 2>/dev/null || echo "0")
          if [[ "$DOC_COUNT" -eq 0 ]]; then
            VERIFICATION_PASSED="false"
            FAILURE_REASONS="${FAILURE_REASONS}$PROGRESS_FILE: documents array is empty. "
          else
            # status=="split"인 부모 문서는 완료 대상에서 제외 (자식 문서 완료가 커버) —
            # 단, split 제외 후 0개면 미완료 취급 (전부 split-부모인 비정상 상태 방어)
            ALL_COMPLETED=$(jq '[.documents[] | select(.status != "split")] | (length > 0) and all(.status == "completed")' "$PROGRESS_FILE" 2>/dev/null || echo "false")
            if [[ "$ALL_COMPLETED" != "true" ]]; then
              VERIFICATION_PASSED="false"
              FAILURE_REASONS="${FAILURE_REASONS}$PROGRESS_FILE: not all documents completed. "
            fi
          fi
        fi

        # steps 배열이 있는 경우: 모든 단계가 completed인지 확인
        HAS_STEPS=$(jq 'has("steps")' "$PROGRESS_FILE" 2>/dev/null || echo "false")
        if [[ "$HAS_STEPS" = "true" ]]; then
          STEP_COUNT=$(jq '.steps | length' "$PROGRESS_FILE" 2>/dev/null || echo "0")
          if [[ "$STEP_COUNT" -eq 0 ]]; then
            VERIFICATION_PASSED="false"
            FAILURE_REASONS="${FAILURE_REASONS}$PROGRESS_FILE: steps array is empty. "
          else
            ALL_STEPS_COMPLETED=$(jq '[.steps[].status] | all(. == "completed")' "$PROGRESS_FILE" 2>/dev/null || echo "false")
            if [[ "$ALL_STEPS_COMPLETED" != "true" ]]; then
              VERIFICATION_PASSED="false"
              FAILURE_REASONS="${FAILURE_REASONS}$PROGRESS_FILE: not all steps completed. "
            fi
          fi
        fi

        # dod 필드가 있는 경우: 비어있지 않고 모든 항목이 checked인지 확인
        HAS_DOD=$(jq 'has("dod")' "$PROGRESS_FILE" 2>/dev/null || echo "false")
        if [[ "$HAS_DOD" = "true" ]]; then
          DOD_COUNT=$(jq '.dod | to_entries | length' "$PROGRESS_FILE" 2>/dev/null || echo "0")
          if [[ "$DOD_COUNT" -gt 0 ]]; then
            ALL_DOD_CHECKED=$(jq '[.dod | to_entries[].value.checked] | all(. == true)' "$PROGRESS_FILE" 2>/dev/null || echo "false")
            if [[ "$ALL_DOD_CHECKED" != "true" ]]; then
              VERIFICATION_PASSED="false"
              FAILURE_REASONS="${FAILURE_REASONS}$PROGRESS_FILE: DoD checklist not all checked. "
            fi
          else
            VERIFICATION_PASSED="false"
            FAILURE_REASONS="${FAILURE_REASONS}$PROGRESS_FILE: DoD is empty (no completion criteria defined). "
          fi
        fi

        # fail-closed: progress 파일에 documents/steps/dod 중 하나도 없으면 검증 실패
        if [[ "$HAS_DOCUMENTS" != "true" ]] && [[ "$HAS_STEPS" != "true" ]] && [[ "$HAS_DOD" != "true" ]]; then
          VERIFICATION_PASSED="false"
          FAILURE_REASONS="${FAILURE_REASONS}$PROGRESS_FILE: no documents, steps, or dod found (empty progress). "
        fi
      fi
    done

    # 워크플로우 판별 (파일명 기반) — 아래 검사들의 스코핑에 사용
    WF_FULL_AUTO="false"
    WF_PLAN_DOCS_FULL="false"
    WF_IMPLEMENT="false"
    DOCS_ONLY="false"
    _docs_only_all="true"
    _wf_count=0
    for _wf_pf in "${PROGRESS_FILES_TO_CHECK[@]+"${PROGRESS_FILES_TO_CHECK[@]}"}"; do
      _wf_count=$((_wf_count + 1))
      case "$_wf_pf" in
        .claude-full-auto*progress*.json)      WF_FULL_AUTO="true"; _docs_only_all="false" ;;
        .claude-plan-docs-full*progress*.json) WF_PLAN_DOCS_FULL="true" ;;
        .claude-progress.json)                 WF_IMPLEMENT="true"; _docs_only_all="false" ;;  # implement-docs-auto
        .claude-plan-progress.json)            : ;;  # plan-docs-auto (문서 전용)
        .claude-doc-check-progress.json)       : ;;  # check-docs (문서 전용)
        *)                                     _docs_only_all="false" ;;
      esac
    done
    # 문서 전용 워크플로우만 실행 중이면 빌드/레이어 게이트를 요구하지 않는다
    # (기획 전용 런에는 빌드 대상 코드가 없음 — 대신 기획 게이트 키를 아래에서 요구)
    if [[ "$_docs_only_all" == "true" ]] && [[ "$_wf_count" -gt 0 ]]; then
      DOCS_ONLY="true"
    fi

    # 2. .claude-verification.json 검증 (필수)
    if [[ ! -f ".claude-verification.json" ]]; then
      VERIFICATION_PASSED="false"
      FAILURE_REASONS="${FAILURE_REASONS}.claude-verification.json not found (quality gate evidence required). "
    elif [[ -f ".claude-verification.json" ]]; then
      # exitCode 기반 게이트 (build/typeCheck/lint/test): exitCode == 0
      # 문서 전용 워크플로우(plan-docs-*, doc-check)는 빌드 대상이 없으므로 이 검사를 면제
      if [[ "$DOCS_ONLY" != "true" ]]; then
      ALL_EXITCODES_OK=$(jq '
        [to_entries[] | select(.value | type == "object" and has("exitCode") and .exitCode != null) | .value.exitCode]
        | if length == 0 then false
          else all(. == 0)
          end
      ' .claude-verification.json 2>/dev/null || echo "false")

      if [[ "$ALL_EXITCODES_OK" != "true" ]]; then
        VERIFICATION_PASSED="false"
        FAILURE_REASONS="${FAILURE_REASONS}.claude-verification.json: exitCode-based gates not all 0. "
      fi
      fi

      # result 기반 게이트 (secretScan/artifactCheck/designPolish 등): result != "fail"
      # (smokeCheck는 아래에서 soft_fail도 불합격으로 별도 검사 — H3)
      ALL_RESULTS_OK=$(jq '
        [to_entries[] | select(.value | type == "object" and has("result") and .result != null) | .value.result]
        | if length == 0 then true
          else all(. == "pass" or . == "skip" or . == "soft_fail" or . == "warn")
          end
      ' .claude-verification.json 2>/dev/null || echo "false")

      # H3: smokeCheck는 soft_fail도 불합격 (orchestration-rules.md: 서버 미기동 = 완주 불가)
      # 키가 없거나 skip(라이브러리/CLI 프로젝트)이면 통과 유지. 다른 게이트의 soft_fail 허용은 유지.
      SMOKE_RESULT=$(jq -r '.smokeCheck.result // "missing"' .claude-verification.json 2>/dev/null || echo "missing")
      if [[ "$SMOKE_RESULT" == "soft_fail" ]] || [[ "$SMOKE_RESULT" == "fail" ]]; then
        VERIFICATION_PASSED="false"
        FAILURE_REASONS="${FAILURE_REASONS}.claude-verification.json: smokeCheck=${SMOKE_RESULT} (soft_fail is a failure — server must start; fix and re-run 'shared-gate.sh smoke-check' or 'runtime-gate'). "
      fi

      # fail-closed: verification.json에 exitCode 기반 게이트가 하나도 없으면 검증 불충분
      # (문서 전용 워크플로우는 면제 — 기획 게이트 키가 아래 스코프 검증에서 요구됨)
      if [[ "$DOCS_ONLY" != "true" ]] && [[ "${ALL_EXITCODES_OK:-false}" = "false" ]]; then
        HAS_ANY_GATE=$(jq '[to_entries[] | select(.value | type == "object" and has("exitCode"))] | length' .claude-verification.json 2>/dev/null || echo "0")
        if [[ "$HAS_ANY_GATE" = "0" ]]; then
          FAILURE_REASONS="${FAILURE_REASONS}.claude-verification.json: no quality gate entries found (empty verification). "
        fi
      fi

      # qualityDimensions 필수 검사 (문서 전용 워크플로우는 면제 — Phase 4 검증 대상 코드 없음)
      QD_EXISTS=$(jq 'has("qualityDimensions")' .claude-verification.json 2>/dev/null || echo "false")
      if [[ "$DOCS_ONLY" == "true" ]]; then
        : # 면제
      elif [[ "$QD_EXISTS" != "true" ]]; then
        VERIFICATION_PASSED="false"
        FAILURE_REASONS="${FAILURE_REASONS}.claude-verification.json: qualityDimensions missing (Phase 4 verification required). "
      else
        # layerCoverage 하드 게이트: 필수 존재 + result=pass|skip 필요
        # (skip = projectScope 미정의 프로젝트 — 'shared-gate.sh layer-coverage'가 유일한 기록자)
        LC_RESULT=$(jq -r '.qualityDimensions.layerCoverage.result // "missing"' .claude-verification.json 2>/dev/null || echo "missing")
        if [[ "$LC_RESULT" != "pass" ]] && [[ "$LC_RESULT" != "skip" ]]; then
          VERIFICATION_PASSED="false"
          FAILURE_REASONS="${FAILURE_REASONS}.claude-verification.json: layerCoverage=${LC_RESULT} (must be pass or skip — run 'shared-gate.sh layer-coverage'). "
        fi

        # 나머지 차원은 소프트 — fail 시 경고만 (차단 안 함)
        QD_SOFT_FAIL=$(jq -r '
          [.qualityDimensions | to_entries[]
           | select(.key != "layerCoverage")
           | select(.value | type == "object" and has("result") and .result == "fail")
           | .key] | join(", ")
        ' .claude-verification.json 2>/dev/null || echo "")
        if [[ -n "$QD_SOFT_FAIL" ]]; then
          echo "WARNING: soft quality dimensions failed: ${QD_SOFT_FAIL} (not blocking)"
        fi
      fi

      # 필수 게이트 검증: test가 실행되었는지 확인 (SKIP이면 DoD와 일관성 검사)
      TEST_EXIT=$(jq '.test.exitCode // "missing"' .claude-verification.json 2>/dev/null || echo "missing")
      if [[ "$TEST_EXIT" = "null" ]] || [[ "$TEST_EXIT" = "missing" ]]; then
        # test가 SKIP된 경우: 모든 progress 파일의 dod.test_pass.checked를 검사
        for _pf in "${VERIFIED_PROGRESS_FILES[@]:-}"; do
          [[ -z "$_pf" ]] || [[ ! -f "$_pf" ]] && continue
          _test_dod=$(jq '.dod.test_pass.checked // false' "$_pf" 2>/dev/null || echo "false")
          if [[ "$_test_dod" = "true" ]]; then
            VERIFICATION_PASSED="false"
            FAILURE_REASONS="${FAILURE_REASONS}test was skipped but ${_pf}: dod.test_pass is checked=true (inconsistency). "
          fi
        done
      fi

      if [[ "$ALL_RESULTS_OK" != "true" ]]; then
        VERIFICATION_PASSED="false"
        FAILURE_REASONS="${FAILURE_REASONS}.claude-verification.json: result-based gates have failures (fail). "
      fi

      # exit4 doc-split fail-closed: record-error가 SPLIT_REQUIRED(exit 4)로 pendingSplit을
      # 기록했는데 아직 doc-split도 L4 전이도 하지 않은 채 완주하려는 경우 차단.
      # (doc-split record와 레벨 전이는 pendingSplit을 삭제하므로, 잔존 = 분할 요구 무시)
      for _pf in "${VERIFIED_PROGRESS_FILES[@]:-}"; do
        [[ -z "$_pf" ]] || [[ ! -f "$_pf" ]] && continue
        _pending_doc=$(jq -r '.errorHistory.pendingSplit.doc // ""' "$_pf" 2>/dev/null || echo "")
        if [[ -n "$_pending_doc" ]]; then
          VERIFICATION_PASSED="false"
          FAILURE_REASONS="${FAILURE_REASONS}${_pf}: 미해결 문서 분할 요구(pendingSplit='${_pending_doc}') — 'shared-gate.sh doc-split record --parent ${_pending_doc} --children <a.md,b.md,...>'로 분할하거나 record-error로 L4(범위 축소)까지 진행하라. "
        fi
      done

      # ─── 결정 기록 · handoff 갱신 fail-closed (v4.20.0) ───
      # "이유 없는 결정은 잘못된 결정이다" — 매 iteration은 (1) handoff를 자기 iteration으로
      # 갱신하고 (2) 결정 로그에 최소 1건(결정 또는 --none)을 남겨야 완주할 수 있다.
      # 하위호환: progress에 decisionLog.enabled가 있을 때만 강제 (v4.20.0 이전 파일은 경고 1줄).
      _DECISION_LOG_ENABLED="false"
      for _pf in "${VERIFIED_PROGRESS_FILES[@]:-}"; do
        [[ -z "$_pf" ]] || [[ ! -f "$_pf" ]] && continue
        _dl_flag=$(jq -r '.decisionLog.enabled // false' "$_pf" 2>/dev/null || echo "false")
        [[ "$_dl_flag" == "true" ]] && _DECISION_LOG_ENABLED="true"
      done

      _CUR_ITER="${ITERATION:-0}"
      [[ "$_CUR_ITER" =~ ^[0-9]+$ ]] || _CUR_ITER=0

      # 현재 실행 식별자 — init이 progress에 발급한 runId. 결정 기록은 iteration만이 아니라
      # runId까지 일치해야 이번 실행의 기록으로 인정한다. 그렇지 않으면 이전 실행이 남긴
      # .claude/acl-decisions.jsonl 레코드가 같은 iteration 번호만으로 이번 검사를 통과시킨다.
      # runId가 없는 progress(v4.20 이하)는 iteration만 보는 하위호환 경로로 떨어진다.
      _CUR_RUN_ID=""
      for _pf in "${VERIFIED_PROGRESS_FILES[@]:-}"; do
        [[ -z "$_pf" ]] || [[ ! -f "$_pf" ]] && continue
        _rid=$(jq -r '.runId // empty' "$_pf" 2>/dev/null || echo "")
        [[ -n "$_rid" ]] && { _CUR_RUN_ID="$_rid"; break; }
      done

      if [[ "$_DECISION_LOG_ENABLED" != "true" ]]; then
        echo "Auto Complete Loop: NOTE - progress에 decisionLog.enabled가 없어 결정 기록 검사를 건너뜁니다 (v4.20.0 이전 스키마). 'shared-gate.sh init'으로 새로 만든 progress에는 자동 포함됩니다."
      else
        # (a) handoff 갱신 확인 — 방금 끝난 iteration이 handoff에 반영되어 있어야 한다
        for _pf in "${VERIFIED_PROGRESS_FILES[@]:-}"; do
          [[ -z "$_pf" ]] || [[ ! -f "$_pf" ]] && continue
          _last_it=$(jq -r '.handoff.lastIteration // "null"' "$_pf" 2>/dev/null || echo "null")
          if [[ "$_last_it" != "$_CUR_ITER" ]]; then
            VERIFICATION_PASSED="false"
            FAILURE_REASONS="${FAILURE_REASONS}${_pf}: handoff.lastIteration=${_last_it} (이번 iteration=${_CUR_ITER}) — 이번 iteration의 handoff를 갱신하지 않았다. 'shared-gate.sh handoff-update --progress-file ${_pf} --next-steps \"<다음 단계>\"'를 실행하라. "
          fi
        done

        # (b) 결정 기록 확인 — 이번 iteration에 kind=decision 또는 kind=none이 최소 1건
        _dec_for_iter=0
        if [[ -f ".claude/acl-decisions.jsonl" ]]; then
          _dec_for_iter=$(jq -s --argjson it "$_CUR_ITER" --arg run "$_CUR_RUN_ID" '[.[] | select(.iteration == $it and (.kind == "decision" or .kind == "none")) | select($run == "" or (.runId // "") == $run)] | length' .claude/acl-decisions.jsonl 2>/dev/null || echo 0)
        fi
        [[ "$_dec_for_iter" =~ ^[0-9]+$ ]] || _dec_for_iter=0
        if [[ "$_dec_for_iter" -eq 0 ]]; then
          VERIFICATION_PASSED="false"
          FAILURE_REASONS="${FAILURE_REASONS}iteration ${_CUR_ITER}${_CUR_RUN_ID:+ (run ${_CUR_RUN_ID})}의 결정 기록 없음(.claude/acl-decisions.jsonl) — 이번 iteration에서 내린 결정을 'shared-gate.sh record-decision --what \"<결정>\" --why \"<이유>\"'로 남기거나, 정말 결정이 없었다면 'shared-gate.sh record-decision --none --why \"<왜 결정이 없었는지>\"'를 실행하라. "
        fi
      fi

      # ─── 워크플로우 스코프 게이트 검증 (fail-closed: 키 부재 = 게이트 미실행 = 미검증) ───
      # progress 파일명으로 워크플로우를 판별해 해당 워크플로우가 요구하는
      # verification.json 게이트 결과 키를 검사한다. standalone 워크플로우(review 등)에는
      # 신규 요구를 추가하지 않는다 (과차단 방지).

      # _require_vgate <key> <허용 result 목록(공백 구분)> <해결 명령>
      # 키 부재("missing") 포함, 허용 목록 밖이면 차단 사유 추가.
      _require_vgate() {
        local _key="$1" _allowed="$2" _remedy="$3"
        local _res _detail
        _res=$(jq -r --arg k "$_key" '.[$k].result // "missing"' .claude-verification.json 2>/dev/null || echo "missing")
        case " $_allowed " in
          *" $_res "*) return 0 ;;
        esac
        # 수치 상세 (critical/remaining/criticalOpen/highOpen 등) 첨부
        _detail=$(jq -r --arg k "$_key" '
          .[$k] // {}
          | [ (if has("critical") then "critical=\(.critical)" else empty end),
              (if has("remaining") then "remaining=\(.remaining)" else empty end),
              (if has("criticalOpen") then "criticalOpen=\(.criticalOpen)" else empty end),
              (if has("highOpen") then "highOpen=\(.highOpen)" else empty end),
              (if has("blocking") then "blocking=\(.blocking)" else empty end) ]
          | join(", ")
        ' .claude-verification.json 2>/dev/null || echo "")
        [[ -n "$_detail" ]] && _detail=" (${_detail})"
        VERIFICATION_PASSED="false"
        FAILURE_REASONS="${FAILURE_REASONS}.claude-verification.json: ${_key}=${_res}${_detail} — need ${_allowed// /|}; run '${_remedy}'. "
      }

      # assumption 일괄 확인(pm-planning Step 0-0.6) 결과 요구.
      # 키 부재 = 단계 통째 스킵 → 차단. decisionLog.enabled가 없는 구버전 progress는 면제.
      _require_assumption_review() {
        [[ "$_DECISION_LOG_ENABLED" == "true" ]] || return 0
        local _ar _ok="false"
        for _pf in "${VERIFIED_PROGRESS_FILES[@]:-}"; do
          [[ -z "$_pf" ]] || [[ ! -f "$_pf" ]] && continue
          _ar=$(jq -r '.assumptionReview.status // "missing"' "$_pf" 2>/dev/null || echo "missing")
          case "$_ar" in confirmed|none|escalated) _ok="true" ;; esac
        done
        if [[ "$_ok" != "true" ]]; then
          VERIFICATION_PASSED="false"
          FAILURE_REASONS="${FAILURE_REASONS}assumptionReview 미기록 — 모델이 채택한 safe assumption을 착수 전에 사용자에게 일괄 확인받는 단계(pm-planning Step 0-0.6)를 건너뛰었다. 확인 후 'shared-gate.sh assumption-review --status confirmed|none|escalated --count <N>'을 실행하라. "
        fi
      }

      # (WF_FULL_AUTO / WF_PLAN_DOCS_FULL은 위 워크플로우 판별에서 계산됨)

      # unlock 토큰 잔존 차단 (full-auto · plan-docs-full 공통): acceptance-unlock 으로 동결을 풀고
      # 재동결하지 않은 상태로 완주하면 "동결된 인수 테스트"가 사실상 자유 편집 상태로 남는다.
      # 재동결(acceptance-freeze --approved-by-user)이 토큰을 소비하므로, 토큰이 남아 있다 =
      # 재동결하지 않았다. plan-docs-full 은 acceptanceFreeze=pass 를 요구하지만 그 기록은 unlock
      # 이전 동결의 흔적일 수 있으므로 토큰 검사를 워크플로우 분기 밖에서 공통 적용한다.
      if [[ "$WF_FULL_AUTO" == "true" || "$WF_PLAN_DOCS_FULL" == "true" ]] && [[ -f ".claude/acceptance-unlock.json" ]]; then
        _ur=$(jq -r '.reason // ""' .claude/acceptance-unlock.json 2>/dev/null || echo "")
        VERIFICATION_PASSED="false"
        FAILURE_REASONS="${FAILURE_REASONS}acceptance unlock 토큰 잔존(.claude/acceptance-unlock.json${_ur:+, 사유: $_ur}) — 동결 해제 후 재동결하지 않았다. SPEC/인수 테스트 수정을 끝냈으면 'shared-gate.sh acceptance-freeze --approved-by-user'로 재동결(토큰 소비)한 뒤 'shared-gate.sh acceptance-gate'를 다시 통과시켜라. "
      fi

      if [[ "$WF_FULL_AUTO" == "true" ]]; then
        # full-auto: 기획 게이트(pass) + live/layer/일관성(pass|skip) + 코드리뷰 finding(pass)
        # 착수 전 명확화(ambiguity-score)를 하드로: pass(4차원 충족) 또는 escalated(max-rounds
        # 도달→[NEEDS-CLARIFICATION] 이관, clarificationGate가 최종 차단)만 허용. 키 부재=인터뷰
        # 통째 스킵 → 차단(G1 봉쇄). 자기신고 고득점은 specCompleteness가 파일 기반으로 backstop.
        _require_vgate "ambiguityScore"     "pass escalated" "shared-gate.sh ambiguity-score --goal <g> --sc <s> --constraints <c> --context <x> --round 1"
        _require_assumption_review
        _require_vgate "specCompleteness"   "pass"      "shared-gate.sh spec-completeness"
        # provenance: skip 허용 (--start-phase로 Phase 1을 건너뛴 pre-4.7 문서 하위호환)
        _require_vgate "provenanceGate"     "pass skip" "shared-gate.sh provenance-gate"
        _require_vgate "clarificationGate"  "pass"      "shared-gate.sh clarification-gate"
        _require_vgate "docCompleteness"    "pass"      "shared-gate.sh doc-completeness"
        _require_vgate "liveTesting"        "pass skip" "shared-gate.sh live-testing-gate"
        _require_vgate "codeReviewFindings" "pass"      "shared-gate.sh code-review-findings"
        # 리뷰 승격: 트리거 없으면 skip, 트리거 발동 시 승격 리뷰 증거(pass) 필수
        _require_vgate "reviewEscalation"   "pass skip" "shared-gate.sh review-escalation-check"
        _require_vgate "docCodeCheck"       "pass skip" "shared-gate.sh doc-code-check"
        _require_vgate "serviceTestCheck"   "pass skip" "shared-gate.sh service-test-check"
        # 인수 테스트 게이트: skip 불허 — full-auto는 SPEC 기반이므로 Phase 1이 반드시 tests/acceptance/를 생성
        _require_vgate "acceptanceTests"    "pass"      "shared-gate.sh acceptance-gate"
        # layerCoverage(qualityDimensions 하위)는 위의 기존 하드 게이트가 pass|skip을 이미 강제
        # specToTests는 plan-docs-full 전용 (full-auto에서는 요구하지 않음)
      fi

      if [[ "$WF_IMPLEMENT" == "true" ]]; then
        # implement-docs-auto: dod.code_review_pass의 유일한 기록자는 code-review-findings 게이트다.
        # 게이트를 한 번도 돌리지 않고 DoD만 checked로 세워 완주하는 경로를 fail-closed로 막는다
        # (progress 파일은 훅이 경고만 하고 쓰기를 막지 않으므로 DoD 자체는 위조 가능하다).
        _require_vgate "codeReviewFindings" "pass" "shared-gate.sh code-review-findings --round-kind <fix|verify|rerecord> --progress-file .claude-progress.json"
      fi

      if [[ "$WF_PLAN_DOCS_FULL" == "true" ]]; then
        # plan-docs-full: 기획 게이트 모두 pass (provenance 포함 — 신규 기획은 마커 필수)
        # 순수 기획 워크플로우 → 착수 전 명확화는 항상 수행되어야 함 (pass|escalated 강제)
        _require_vgate "ambiguityScore"    "pass escalated" "shared-gate.sh ambiguity-score --goal <g> --sc <s> --constraints <c> --context <x> --round 1"
        _require_assumption_review
        _require_vgate "specCompleteness"  "pass" "shared-gate.sh spec-completeness"
        _require_vgate "provenanceGate"    "pass" "shared-gate.sh provenance-gate"
        _require_vgate "clarificationGate" "pass" "shared-gate.sh clarification-gate"
        _require_vgate "docCompleteness"   "pass" "shared-gate.sh doc-completeness"
        _require_vgate "specToTests"       "pass" "shared-gate.sh spec-to-tests"
        # 인수 테스트 동결: 기획 산출물에 동결된 인수 테스트가 반드시 포함되어야 함
        _require_vgate "acceptanceFreeze"  "pass" "shared-gate.sh acceptance-freeze"
      fi
    fi

    # 검증 결과에 따른 분기
    if [[ "$VERIFICATION_PASSED" = "true" ]]; then
      echo "Auto Complete Loop: Promise verified. All conditions met."

      # A3: 세션 학습 추출 — progress 파일 삭제 전에 핵심 결정/패턴을 LESSON 포맷으로 저장
      for pf in ${VERIFIED_PROGRESS_FILES[@]+"${VERIFIED_PROGRESS_FILES[@]}"}; do
        if [[ -f "$pf" ]]; then
          # handoff 유무로 게이팅하지 않는다 — 범위 축소는 handoff 밖(phases.phase_2)에 있다.
          _has_extractable=$(jq 'has("handoff") or has("phases") or has("scopeReductions")' "$pf" 2>/dev/null || echo "false")
          if [[ "$_has_extractable" == "true" ]]; then
            # 최근 5건만, 건마다 80자까지 싣는다. 이 교훈은 다음 세션 시작마다 주입된다.
            # 결정 전문은 진행 파일과 acl-decisions.jsonl에 그대로 남는다.
            _key_decisions=$(jq -r '
              [.handoff.keyDecisions // [] | .[]? | tostring
               | if length > 80 then .[0:80] + "…" else . end]
              | .[-5:] | if length > 0 then join("; ") else empty end
            ' "$pf" 2>/dev/null || true)
            # 범위 축소는 handoff가 아니라 phases.phase_2.scopeReductions(또는 최상위)에 있고,
            # 항목은 문자열이 아니라 {feature, original, reduced, reason, ticket} 객체다.
            _scope_reductions=$(jq -r '
              [ (((.phases.phase_2.scopeReductions // []) + (.scopeReductions // [])) | .[]?)
                | if type == "object"
                  then ((.feature // .original // "unknown")
                        + (if (.reduced // "") != "" then " → " + .reduced else "" end)
                        + (if (.reason // "") != "" then " (" + .reason + ")" else "" end)
                        + (if (.ticket // "") != "" then " [" + .ticket + "]" else "" end))
                  else tostring end ]
              | if length > 0 then "Scope reductions: " + join("; ") else empty end
            ' "$pf" 2>/dev/null || true)
            # handoff.warnings는 handoff-update가 쓰는 단일 문자열이다 (배열 아님).
            _warnings=$(jq -r '
              (.handoff.warnings // "")
              | (if type == "array" then (map(tostring) | join("; ")) else tostring end)
              | if . != "" and . != "null" then "Warnings: " + . else empty end
            ' "$pf" 2>/dev/null || true)

            if [[ -n "$_key_decisions" ]] || [[ -n "$_scope_reductions" ]] || [[ -n "$_warnings" ]]; then
              _summary=""
              [[ -n "$_key_decisions" ]] && _summary="Decisions: ${_key_decisions}"
              [[ -n "$_scope_reductions" ]] && _summary="${_summary:+${_summary} | }${_scope_reductions}"
              [[ -n "$_warnings" ]] && _summary="${_summary:+${_summary} | }${_warnings}"
              # 다음 실행 조건: 경고가 있으면 경고 반영을, 없으면 결정 유지를 명령형으로
              if [[ -n "$_warnings" ]]; then
                _next_cond="이전 완주(${pf})의 경고를 먼저 확인·반영하라: ${_warnings#Warnings: }"
              else
                _next_cond="이전 완주(${pf})의 결정을 전제로 진행하라: ${_key_decisions:-${_scope_reductions#Scope reductions: }}"
              fi
              append_lesson "completion" "${pf} 워크플로우 완주" "$_summary" "$_next_cond" || true
            fi
          fi
        fi
      done

      log_event "loop.exit" '{"reason":"success"}' || true
      rm -f "$RALPH_STATE_FILE" ".claude/ralph-loop-failure-history.local"
      # 검증 완료된 progress/verification 파일 정리: 삭제 대신 아카이브 (오판 시 복구 가능)
      ARCHIVE_DIR="${ARCHIVE_ROOT}/$(date -u '+%Y%m%dT%H%M%SZ')"
      for pf in ${VERIFIED_PROGRESS_FILES[@]+"${VERIFIED_PROGRESS_FILES[@]}"}; do
        archive_or_remove "$pf" "$ARCHIVE_DIR"
      done
      archive_or_remove ".claude-verification.json" "$ARCHIVE_DIR"
      archive_or_remove ".claude/acl-events.jsonl" "$ARCHIVE_DIR"
      # 결정 로그도 실행 단위로 마감한다 — 남겨 두면 다음 실행이 시작 시점부터
      # "이번 iteration 결정 있음"을 옛 기록으로 충족해 버린다 (runId 검사와 이중 방어).
      archive_or_remove ".claude/acl-decisions.jsonl" "$ARCHIVE_DIR"
      # 오래된 아카이브 정리 (7일 초과 디렉토리 삭제)
      if [[ -d "$ARCHIVE_ROOT" ]]; then
        find "$ARCHIVE_ROOT" -mindepth 1 -maxdepth 1 -type d -mtime +7 -exec rm -rf {} + 2>/dev/null || true
      fi
      exit 0
    else
      echo "Auto Complete Loop: Promise detected but verification failed: ${FAILURE_REASONS}Continuing loop..."

      # 무한 루프 감지: 실패 서명 패턴 3종 (3-strike / OSCILLATION / DIMINISHING_RETURNS)
      FAILURE_HISTORY_FILE=".claude/ralph-loop-failure-history.local"

      # 실패 사유 정규화: CR·숫자 제거 + 공백 압축 — 카운트 등 가변 텍스트로
      # 서명이 매번 달라지는 것을 방지 (record-error msgNormalized 선례)
      NORMALIZED_REASONS=$(printf '%s' "$FAILURE_REASONS" | tr -d '\r' | tr -d '0-9' | tr -s ' ' 2>/dev/null || true)

      # 크로스 플랫폼 해시 (md5sum → md5 → sha256sum → cksum 폴백)
      hash_string() {
        if command -v md5sum &>/dev/null; then
          printf '%s' "$1" | md5sum | cut -d' ' -f1
        elif command -v md5 &>/dev/null; then
          printf '%s' "$1" | md5
        elif command -v sha256sum &>/dev/null; then
          printf '%s' "$1" | sha256sum | cut -d' ' -f1
        else
          printf '%s' "$1" | cksum | cut -d' ' -f1
        fi
      }
      CURRENT_FAILURE_HASH=$(hash_string "$NORMALIZED_REASONS")

      # 이번 iteration의 실패 게이트명 추출 (라인 포맷: hash<TAB>gates — 구 포맷(해시만)과 하위호환)
      _cur_gates=$(printf '%s' "$FAILURE_REASONS" | grep -oE '[A-Za-z]+=(missing|fail|soft_fail)' | cut -d= -f1 | sort -u | paste -sd ',' - 2>/dev/null || true)
      printf '%s\t%s\n' "$CURRENT_FAILURE_HASH" "${_cur_gates:-}" >> "$FAILURE_HISTORY_FILE"
      log_event "loop.verify_failed" "$(jq -cn --argjson it "$ITERATION" --arg g "${_cur_gates:-}" \
        '{iteration: $it, gates: $g}' 2>/dev/null || echo '{}')" || true

      # 최근 6개 서명 로드 (성공/탈출 시 파일이 클리어되므로 엔트리 수 = 연속 실패 검증 수)
      # 탭 없는 구 포맷(pre-4.7) 라인은 감지에서 제외 — 구 해시는 비정규화 텍스트 기반이라
      # 신 해시와 절대 일치하지 않아, 남겨두면 업그레이드 직후 가짜 DIMINISHING_RETURNS만 유발한다
      _H=()
      _G=()
      while IFS= read -r _hl; do
        [[ "$_hl" == *$'\t'* ]] || continue
        _H+=("${_hl%%$'\t'*}")
        _G+=("${_hl#*$'\t'}")
      done < <(tail -n 6 "$FAILURE_HISTORY_FILE" 2>/dev/null || true)
      _n=${#_H[@]}

      # 게이트 CSV 부분집합 판정 헬퍼 ($1 ⊆ $2 이면 0)
      _is_subset() {
        local _t _rest="$1"
        while [[ -n "$_rest" ]]; do
          _t="${_rest%%,*}"
          [[ "$_rest" == *,* ]] && _rest="${_rest#*,}" || _rest=""
          [[ -z "$_t" ]] && continue
          [[ ",$2," == *",$_t,"* ]] || return 1
        done
        return 0
      }

      # 패턴 판정 (구체적 우선: 3-strike → OSCILLATION → DIMINISHING_RETURNS)
      # - 3-strike: 동일 서명 3회 "연속" (기존 구현은 파일 전체 누적 카운트였음 — 연속으로 교정.
      #   누적성 정체는 아래 DIMINISHING_RETURNS가 흡수한다)
      # - OSCILLATION: 최근 4개가 A→B→A→B 교대 (한쪽을 고치면 다른 쪽이 깨지는 진동)
      # - DIMINISHING_RETURNS: 6회 연속 실패 + 최근 6개 중 상이 서명 ≥3 (수렴 없는 산발 실패)
      STUCK_PATTERN=""
      if [[ $_n -ge 3 ]] \
         && [[ "${_H[$_n-1]}" == "${_H[$_n-2]}" ]] \
         && [[ "${_H[$_n-2]}" == "${_H[$_n-3]}" ]]; then
        STUCK_PATTERN="3strike"
      elif [[ $_n -ge 4 ]] \
         && [[ "${_H[$_n-1]}" == "${_H[$_n-3]}" ]] \
         && [[ "${_H[$_n-2]}" == "${_H[$_n-4]}" ]] \
         && [[ "${_H[$_n-1]}" != "${_H[$_n-2]}" ]]; then
        STUCK_PATTERN="oscillation"
      elif [[ $_n -ge 6 ]]; then
        _distinct=$(printf '%s\n' ${_H[@]+"${_H[@]}"} | sort -u | wc -l | tr -d ' ' || true)
        if [[ "$_distinct" =~ ^[0-9]+$ ]] && [[ $_distinct -ge 3 ]]; then
          # 수렴 예외: 실패 게이트 집합이 단조 축소 중이면(각 iteration의 게이트 집합이
          # 직전의 부분집합 + 총 개수 순감소) "iteration마다 게이트를 하나씩 해결하며
          # 수렴 중"인 정상 진행이다 — 서명은 매번 달라지지만 DR로 죽이면 안 된다.
          # 게이트명이 비어 있는 라인이 하나라도 있으면 판정 불가 → DR 발동(보수적).
          _converging="true"
          _first_gates_cnt=-1
          _last_gates_cnt=-1
          for ((_gi = 0; _gi < _n; _gi++)); do
            _g="${_G[$_gi]}"
            if [[ -z "$_g" ]]; then
              _converging="false"
              break
            fi
            _gcnt=$(printf '%s' "$_g" | awk -F',' '{print NF}')
            [[ "$_first_gates_cnt" -lt 0 ]] && _first_gates_cnt=$_gcnt
            _last_gates_cnt=$_gcnt
            if [[ $_gi -gt 0 ]] && ! _is_subset "$_g" "${_G[$_gi-1]}"; then
              _converging="false"
              break
            fi
          done
          if [[ "$_converging" == "true" ]] && [[ $_last_gates_cnt -lt $_first_gates_cnt ]]; then
            echo "Auto Complete Loop: NOTE - 6 consecutive failures but failing-gate set is monotonically shrinking (${_first_gates_cnt} -> ${_last_gates_cnt}) — converging, loop continues."
          else
            STUCK_PATTERN="diminishing_returns"
          fi
        fi
      fi

      if [[ -n "$STUCK_PATTERN" ]]; then
        # 공통: 실패 게이트명 + 해결 명령을 기계적으로 구성 (session-start.sh가 다음 세션에 주입)
        _remedies=$(printf '%s' "$FAILURE_REASONS" | grep -o "run '[^']*'" | sed "s/^run '//; s/'\$//" | sort -u | paste -sd ';' - 2>/dev/null | sed 's/;/; /g' || true)
        _gate_names="${_cur_gates:-unknown}"

        case "$STUCK_PATTERN" in
          3strike)
            echo "Auto Complete Loop: WARNING - Same failure repeated 3 times. Breaking loop due to unresolvable verification failures."
            if [[ -n "${_remedies:-}" ]]; then
              _next_cond="완주 선언 전에 실패 게이트(${_gate_names})를 먼저 해결하라 — 실행: ${_remedies}"
            else
              _next_cond="완주 선언 전에 다음 실패 사유를 먼저 해결하라: ${FAILURE_REASONS}"
            fi
            _situation="Ralph Loop 완주 검증에서 동일 실패 3회 연속 반복 → 강제 탈출"
            _lesson_source="stop-hook-3strike"
            ;;
          oscillation)
            echo "Auto Complete Loop: WARNING - OSCILLATION detected (two failure states alternating A-B-A-B). Breaking loop."
            # 진동하는 두 상태의 게이트명 (최근 2라인의 gates 필드 합집합)
            _osc_gates=$(tail -n 2 "$FAILURE_HISTORY_FILE" 2>/dev/null | cut -f2 -s | tr ',' '\n' | sort -u | grep -v '^$' | paste -sd ',' - 2>/dev/null || true)
            _next_cond="두 실패 상태가 교대로 반복(OSCILLATION) — 한쪽을 고치면 다른 쪽이 깨진다. 관련 게이트(${_osc_gates:-$_gate_names})를 동시에 만족하는 단일 변경을 설계하라"
            _situation="Ralph Loop 완주 검증에서 두 실패 서명이 A-B-A-B 교대 → 강제 탈출"
            _lesson_source="stop-hook-oscillation"
            ;;
          diminishing_returns)
            echo "Auto Complete Loop: WARNING - DIMINISHING_RETURNS detected (6 consecutive failed verifications, ${_distinct} distinct failure signatures). Breaking loop."
            _next_cond="6회 연속 검증 실패에 상이한 실패가 ${_distinct}종 — 개별 수정이 수렴하지 않는다(DIMINISHING_RETURNS). 공통 원인을 먼저 찾고 접근을 전환하라 (L3 다른 접근법/roundtable 고려)"
            _situation="Ralph Loop 완주 검증 6회 연속 실패, 상이 서명 ${_distinct}종 → 강제 탈출"
            _lesson_source="stop-hook-diminishing-returns"
            ;;
        esac

        echo "Auto Complete Loop: Unresolved issues: ${FAILURE_REASONS}"
        echo "Auto Complete Loop: Progress files preserved for manual inspection."
        append_lesson "$_lesson_source" "$_situation" "${FAILURE_REASONS}" "${_next_cond}" || true
        log_event "loop.exit" "$(jq -cn --arg r "$STUCK_PATTERN" --arg g "$_gate_names" \
          '{reason: $r, gates: $g}' 2>/dev/null || echo '{}')" || true
        rm -f "$RALPH_STATE_FILE" "$FAILURE_HISTORY_FILE"
        # exit 0 to stop the loop, but progress files are NOT deleted (unlike success path)
        exit 0
      fi
      # 아래의 루프 계속 로직으로 진행
    fi
  fi
fi

# 루프 계속: iteration 증가 + 프롬프트 재전달
NEXT_ITERATION=$((ITERATION + 1))

# 프롬프트 텍스트 추출 (두 번째 --- 이후)
PROMPT_TEXT=$(awk '/^---$/{i++; next} i>=2' "$RALPH_STATE_FILE")

# 4.31.0 전의 init은 진행 파일을 통째로 읽으라는 두 줄을 루프 파일에 썼다.
# 그 프롬프트가 반복마다 그대로 다시 들어가, 결정이 쌓인 100KB 넘는 파일을 매번 읽게 했다.
# 루프 파일은 stop-hook 전용 상태라 고치지 않는다. 다시 넣을 때만 새 안내로 바꾼다.
# 새 안내는 scripts/gates/init.sh 의 루프 템플릿과 같은 문장이다.
_legacy_read2='특히 `handoff` 필드를 먼저 읽어 이전 iteration의 맥락을 복구하세요.'
if [[ -n "$PROGRESS_FILE_FROM_FRONTMATTER" && "$PROMPT_TEXT" == *"$_legacy_read2"* ]]; then
  _pf_q=$PROGRESS_FILE_FROM_FRONTMATTER
  _legacy_read="\`${_pf_q}\`을 읽고 상태를 확인하세요."$'\n'"${_legacy_read2}"
  _keyed_read="\`${_pf_q}\`은 통째로 Read하지 마세요. 결정과 오류 이력이 쌓이면 100KB를 넘습니다."$'\n'
  _keyed_read+="상태와 직전 iteration의 맥락은 키를 지정해 읽으세요."$'\n'
  _keyed_read+="  jq '{status, currentPhase, handoff: (.handoff // {} | del(.keyDecisions))}' ${_pf_q}"$'\n'
  _keyed_read+="  jq '[(.steps // [])[], (.documents // [])[] | {name, status}]' ${_pf_q}"
  PROMPT_TEXT=${PROMPT_TEXT/"$_legacy_read"/"$_keyed_read"}
fi

# ─── iteration 종료 리마인더 (v4.20.0, 비차단) ───
# 방금 끝난 iteration의 handoff가 갱신되지 않았으면 다음 프롬프트에 안내를 덧붙인다.
# 완주 시점에는 위 검증 블록이 fail-closed로 차단하므로, 여기서는 조기 안내만 한다
# (여기서 차단하면 루프가 진행되지 않아 무한 block이 된다).
# v4.31.0: 결정 기록은 매 iteration 독촉하지 않는다. 실제로 내린 결정만 기록하고,
# 완주 iteration의 결정 기록은 위 검증 블록이 본다. 매 stop마다 결정 로그 전체를 읽던 jq도 함께 뺐다.
_reminder_pf=""
if [[ -n "${PROGRESS_FILE_FROM_FRONTMATTER:-}" ]] && [[ -f "$PROGRESS_FILE_FROM_FRONTMATTER" ]]; then
  _reminder_pf="$PROGRESS_FILE_FROM_FRONTMATTER"
fi
# 모델에게 보이는 명령에는 실제 경로를 쓴다. 모델의 Bash 도구에는 CLAUDE_PLUGIN_ROOT가 없다.
# 문자 그대로 ${CLAUDE_PLUGIN_ROOT}를 넘기면 명령이 /scripts/shared-gate.sh를 찾다가 실패한다.
_SG_PATH="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." 2>/dev/null && pwd)/scripts/shared-gate.sh"
if [[ -n "$_reminder_pf" ]]; then
  _rm_enabled=$(jq -r '.decisionLog.enabled // false' "$_reminder_pf" 2>/dev/null || echo "false")
  if [[ "$_rm_enabled" == "true" ]]; then
    _rm_notes=""
    _rm_last=$(jq -r '.handoff.lastIteration // "null"' "$_reminder_pf" 2>/dev/null || echo "null")
    if [[ "$_rm_last" != "$ITERATION" ]]; then
      _rm_notes="${_rm_notes}"$'\n'"- handoff 미갱신: bash \"${_SG_PATH}\" handoff-update --progress-file ${_reminder_pf} --next-steps \"<다음 단계 한 줄>\" (--completed를 생략하면 커밋 제목으로 채운다)"
    fi
    if [[ -n "$_rm_notes" ]]; then
      PROMPT_TEXT="${PROMPT_TEXT}"$'\n\n'"⚠️ 직전 iteration(${ITERATION}) 마감 누락 — 완주 검증에서 차단되는 항목이다. 지금 처리하라:${_rm_notes}"
    fi
  fi
fi

# ─── 컨텍스트 사용률 리마인더 (v4.24.0, 비차단) ───
# 계측 블록(위)이 임계 이상으로 판정하면 다음 프롬프트에 마감 안내를 덧붙인다.
# 차단하지 않는다: 여기서 block 하면 루프가 진행되지 않는다. 컴팩션 자체는 Claude Code 가 자동 수행한다.
if [[ "$CONTEXT_USED_TOKENS" -gt 0 ]] && [[ "$CONTEXT_PCT" -ge "$CONTEXT_THRESHOLD" ]]; then
  _ctx_note="📉 컨텍스트 사용률 ${CONTEXT_PCT}% (임계 ${CONTEXT_THRESHOLD}%, 사용 ${CONTEXT_USED_TOKENS} / 창 ${CONTEXT_WINDOW}, 창 출처: ${CONTEXT_WINDOW_SOURCE}). 자동 컴팩션이 임박했다. 모델은 /compact 를 직접 실행할 수 없으므로 컴팩션 전에 마감을 끝내라:"
  _ctx_note="${_ctx_note}"$'\n'"- 지금 진행 중인 논리 단위(문서 1개·US 1개·게이트 1회)만 마무리하고, 새 대규모 단계를 시작하지 말 것"
  _ctx_note="${_ctx_note}"$'\n'"- handoff-update --next-steps \"<다음 단계>\" 를 지금 실행할 것. 실제로 내린 결정이 있으면 record-decision 도 (PreCompact 훅은 progress 파일을 읽어 요약을 만든다)"
  _ctx_note="${_ctx_note}"$'\n'"- 응답 끝에 사용자에게 /compact 실행을 권고하는 한 줄을 남길 것"
  if [[ "$CONTEXT_WINDOW_SOURCE" == "default" ]]; then
    _ctx_note="${_ctx_note}"$'\n'"- (창 크기 미측정 — 200K 로 가정했다. 1M 모델이면 statusline 브리지를 켜라: bash \"${_SG_PATH}\" statusline-setup --apply)"
  fi
  PROMPT_TEXT="${PROMPT_TEXT}"$'\n\n'"${_ctx_note}"
fi

# iteration 업데이트
# fail-open 방지 (M1): set -euo pipefail 하에서 mktemp/sed/mv 중 하나라도 실패하면
# 스크립트가 중단되어 block이 emit되지 않고 Stop이 허용(검증 미완료인데 완료)된다.
# 실패해도 반드시 block-continue JSON을 emit하고 exit 0 하도록 가드한다.
# 루프 프롬프트는 표준 입력으로 넘긴다. --arg로 넘기면 140KB 안팎의 프롬프트가
# 인자 길이 한도(Windows 약 32KB, Linux 단일 인자 128KB)에 걸려 jq가 실행되지 못한다.
# 그러면 block JSON이 나가지 않아 Stop이 허용되고 루프가 말없이 끝난다.
# systemMessage는 고정 문구와 짧은 값으로만 만들어 --arg로 넘겨도 된다.
_emit_block() {
  printf '%s' "$PROMPT_TEXT" | jq -Rs --arg msg "$1" '{"decision": "block", "reason": ., "systemMessage": $msg}'
}
_emit_continue_and_exit() {
  _emit_block "Auto Complete Loop: iteration 파일 업데이트 실패 — 검증 미완료이므로 루프를 계속합니다 (Stop 차단)."
  exit 0
}
# 대상과 같은 디렉토리에 temp 생성 (크로스-볼륨 mv 비원자성도 방지)
TEMP_FILE=$(mktemp "${RALPH_STATE_FILE}.XXXXXX" 2>/dev/null) || _emit_continue_and_exit
TEMP_FILES+=("$TEMP_FILE")
sed "s/^iteration: .*/iteration: $NEXT_ITERATION/" "$RALPH_STATE_FILE" > "$TEMP_FILE" 2>/dev/null || _emit_continue_and_exit
mv "$TEMP_FILE" "$RALPH_STATE_FILE" 2>/dev/null || _emit_continue_and_exit

# JSON 출력으로 stop 차단 및 프롬프트 되돌림
SYSTEM_MSG="Auto Complete Loop iteration $NEXT_ITERATION | $(date '+%H:%M:%S')"
if [[ -n "${FAILURE_REASONS:-}" ]]; then
  SYSTEM_MSG="${SYSTEM_MSG} | Verification failed: ${FAILURE_REASONS}"
fi

# 수동 탈출 안내 — 반드시 systemMessage(사용자용)에만 넣는다.
# PROMPT_TEXT(모델 재주입 프롬프트)에 넣으면 모델에게 "막히면 파일을 지워라"고
# 지시하는 셈이 되어 최종 락 우회를 유발한다 (실전 검증에서 실측된 사고).
SYSTEM_MSG="${SYSTEM_MSG} | (사용자 안내) 루프 강제 종료: .claude/ralph-loop.local.md 삭제"

_emit_block "$SYSTEM_MSG"
