# lib/utils.sh — 공통 유틸리티 함수

VERIFICATION_FILE=".claude-verification.json"
CONFIG_FILE=".claude-auto-config.json"

# ─── 설정 파일 로드 ───

# .claude-auto-config.json에서 값을 읽는다. 파일 없으면 기본값 반환.
# Usage: config_get <jq_path> <default_value>
config_get() {
  local path="$1" default="$2"
  if [[ -f "$CONFIG_FILE" ]]; then
    # 설정 파일 JSON 유효성 사전 검증
    if ! jq empty "$CONFIG_FILE" 2>/dev/null; then
      echo "WARNING: $CONFIG_FILE is not valid JSON — using default for $path" >&2
      echo "$default"
      return 0
    fi
    local val
    val=$(jq -r "$path // empty" "$CONFIG_FILE" 2>/dev/null || true)
    if [[ -n "$val" ]]; then
      echo "$val"
      return 0
    fi
  fi
  echo "$default"
}

# ─── 유틸리티 ───

die() { echo "ERROR: $*" >&2; exit 1; }

require_jq() {
  command -v jq >/dev/null 2>&1 || die "jq is required but not installed"
}

timestamp() { date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ"; }

# ─── macOS 기본 환경 호환 ───
# macOS 기본 bash는 3.2이고 기본 명령에 timeout이 없다.

# $2를 대문자로 바꿔 변수 $1에 넣는다. bash 3.2에는 ${x^^}가 없다.
# bash 4 이상은 내장 확장을 쓴다. 3.2에서만 tr 프로세스를 하나 띄운다.
# Usage: str_upper <var_name> <string>
str_upper() {
  if (( BASH_VERSINFO[0] >= 4 )); then
    eval "$1=\${2^^}"
  else
    printf -v "$1" '%s' "$(printf '%s' "$2" | LC_ALL=C tr '[:lower:]' '[:upper:]')"
  fi
}

# 명령을 시간 제한 안에서 돌린다. 시간을 넘기면 124를 돌려준다. GNU timeout과 같은 규약이다.
# timeout, gtimeout 순으로 찾고 둘 다 없으면 bash로 감시한다.
# 찾을 때는 type -P만 쓴다. 내장 명령이라 프로세스를 띄우지 않는다.
# Usage: run_with_timeout <seconds> <command> [args...]
run_with_timeout() {
  local secs="$1"
  shift
  if type -P timeout >/dev/null 2>&1; then
    timeout "$secs" "$@"
    return
  fi
  if type -P gtimeout >/dev/null 2>&1; then
    gtimeout "$secs" "$@"
    return
  fi
  _run_with_timeout_bash "$secs" "$@"
}

# timeout 명령이 없을 때 쓰는 감시 구현. 명령과 감시자를 각각 백그라운드로 띄운다.
# 명령이 먼저 끝나면 감시자를 바로 죽인다. 그래서 감시 시간을 다 기다리지 않는다.
_run_with_timeout_bash() {
  local secs="$1" cmd_pid wd_pid rc wd_rc
  shift
  # &로 띄운 명령은 stdin이 /dev/null로 바뀐다. 입력 리다이렉트를 적어 두면 바뀌지 않는다.
  "$@" <&0 &
  cmd_pid=$!
  # 감시자의 출력은 닫는다. 열어 두면 $( )가 감시자의 sleep이 끝날 때까지 기다린다.
  (
    # 명령이 바로 끝나면 sleep의 PID를 적기 전에 TERM이 온다. 그대로 두면 sleep이 남는다.
    # 그래서 sleep을 띄우는 동안 온 TERM은 표시만 하고, 트랩을 건 뒤에 표시를 본다.
    # sleep은 KILL로 죽인다. 막 띄운 sleep은 exec 전까지 이 트랩을 물려받아 TERM을 먹는다.
    # sleep은 정리할 것이 없는 타이머라 KILL로 끝내도 된다.
    # Windows의 bash는 exec 중인 자식에게 보낸 KILL을 잃기도 한다. 그러면 sleep이 끝까지 남는다.
    # 남은 sleep이 호출한 쪽의 파이프를 쥐면 $( )와 bats가 sleep을 기다린다.
    # 그래서 sleep에는 3번부터 9번 디스크립터를 닫아 넘긴다. 0, 1, 2는 위에서 이미 닫았다.
    _rwt_term=''
    trap '_rwt_term=1' TERM
    sleep "$secs" 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &
    _rwt_sleep=$!
    trap 'kill -KILL "$_rwt_sleep" 2>/dev/null; exit 0' TERM
    if [[ -n $_rwt_term ]]; then
      kill -KILL "$_rwt_sleep" 2>/dev/null
      exit 0
    fi
    wait "$_rwt_sleep"
    # 시간이 다 됐다. 이제는 부모가 보내는 TERM으로 124를 잃지 않게 무시한다.
    trap '' TERM
    kill -TERM "$cmd_pid" 2>/dev/null && exit 124
    exit 0
  ) </dev/null >/dev/null 2>&1 &
  wd_pid=$!
  wait "$cmd_pid" && rc=0 || rc=$?
  kill -TERM "$wd_pid" 2>/dev/null || true
  wait "$wd_pid" && wd_rc=0 || wd_rc=$?
  [[ $wd_rc -ne 124 ]] || return 124
  return "$rc"
}

# ─── verification.json 기록 헬퍼 ───
# 게이트 결과를 .claude-verification.json에 병합 기록한다 (stop-hook이 읽는 유일한 하드락 증거).
# 파일이 없으면 생성. jq가 없으면 경고 후 무시 (게이트 자체 exit code 의미는 유지).

# 최상위 키 기록
# Usage: record_verification <key> <json_object>
record_verification() {
  local key="$1" json="$2"
  if ! command -v jq >/dev/null 2>&1; then
    echo "WARNING: jq not found — cannot record '$key' to $VERIFICATION_FILE" >&2
    return 0
  fi
  if [[ -f "$VERIFICATION_FILE" ]]; then
    jq_inplace "$VERIFICATION_FILE" --arg k "$key" --argjson v "$json" '.[$k] = $v'
  else
    jq -n --arg k "$key" --argjson v "$json" '{($k): $v}' | write_json_atomic "$VERIFICATION_FILE"
  fi
}

# qualityDimensions 하위 키 기록 (stop-hook이 .qualityDimensions.<key>를 읽는 게이트용 — layerCoverage 등)
# Usage: record_verification_qd <key> <json_object>
record_verification_qd() {
  local key="$1" json="$2"
  if ! command -v jq >/dev/null 2>&1; then
    echo "WARNING: jq not found — cannot record 'qualityDimensions.$key' to $VERIFICATION_FILE" >&2
    return 0
  fi
  if [[ -f "$VERIFICATION_FILE" ]]; then
    jq_inplace "$VERIFICATION_FILE" --arg k "$key" --argjson v "$json" \
      '.qualityDimensions = ((.qualityDimensions // {}) + {($k): $v})'
  else
    jq -n --arg k "$key" --argjson v "$json" '{"qualityDimensions": {($k): $v}}' | write_json_atomic "$VERIFICATION_FILE"
  fi
}

# ─── 원자적 JSON 파일 쓰기 ───
# `jq -n ... > "$FILE"` 직접 리다이렉트는 jq 실패/중단 시 파일을 truncate로 파괴한다.
# tmp에 먼저 쓰고 유효성 검증 후 mv로 교체 — 실패 시 기존 파일 무손상.
# Usage: write_json_atomic <file> [json_string]   (json 인수 생략 시 stdin에서 읽음)
write_json_atomic() {
  local file="${1:?write_json_atomic: file argument required}"
  local json="${2:-}"
  local tmp
  # 대상과 같은 디렉토리에 temp 생성 (M5): 기본 mktemp은 $TMPDIR에 만들어
  # 크로스-볼륨(Windows/CI에서 흔함) mv가 비원자적 copy+unlink가 된다.
  tmp=$(mktemp "${file}.XXXXXX")
  if [[ -n "$json" ]]; then
    printf '%s\n' "$json" > "$tmp"
  else
    cat > "$tmp"
  fi
  if [[ ! -s "$tmp" ]]; then
    rm -f "$tmp"
    die "write_json_atomic: refusing to write empty content to $file"
  fi
  if ! jq empty "$tmp" 2>/dev/null; then
    rm -f "$tmp"
    die "write_json_atomic: refusing to write invalid JSON to $file"
  fi
  mv "$tmp" "$file"
}

# ─── 이벤트 로그 (append-only JSONL) ───
# .claude/acl-events.jsonl에 한 줄 JSON 이벤트를 기록한다. 순수 관측용 —
# 어떤 게이트의 pass/fail 판정도 이 파일을 읽지 않는다 (조작이 게이트에 무영향).
# 베스트에포트: jq 부재/쓰기 실패 시 조용히 무시, 호출자를 절대 실패시키지 않는다.
# Usage: log_event <type> [payload_json]   (type은 dot-notation: gate.result, error.recorded, ...)
EVENTS_FILE=".claude/acl-events.jsonl"
log_event() {
  local _le_type="${1:-}" _le_payload="${2:-{\}}" _le_line _le_n
  [[ -n "$_le_type" ]] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  mkdir -p .claude 2>/dev/null || return 0
  _le_line=$(jq -cn --arg t "$_le_type" --arg ts "$(timestamp)" --argjson p "$_le_payload" \
    '{ts: $ts, event: $t} + $p' 2>/dev/null) || return 0
  printf '%s\n' "$_le_line" >> "$EVENTS_FILE" 2>/dev/null || return 0
  # 크기 캡: 2000줄 초과 시 최근 1000줄만 유지 (amortized 절단)
  # BSD wc는 선행 공백을 붙이므로 tr로 제거 (macOS에서 캡이 무력화되는 것 방지)
  _le_n=$(wc -l < "$EVENTS_FILE" 2>/dev/null | tr -d ' ' || echo 0)
  if [[ "$_le_n" =~ ^[0-9]+$ ]] && [[ "$_le_n" -gt 2000 ]]; then
    tail -n 1000 "$EVENTS_FILE" > "$EVENTS_FILE.tmp" 2>/dev/null \
      && mv -f "$EVENTS_FILE.tmp" "$EVENTS_FILE" 2>/dev/null \
      || rm -f "$EVENTS_FILE.tmp" 2>/dev/null
  fi
  return 0
}

# 안전한 jq 인플레이스 업데이트 (temp 파일 자동 정리 + 무결성 검증 + self-heal + 베스트에포트 락)
jq_inplace() {
  local file="$1"; shift

  # ── 베스트에포트 스핀락 (mkdir 기반 — flock은 Git Bash에 없을 수 있음) ──
  # 같은 파일 대상 동시 업데이트로 인한 lost-update 완화. 최대 2초 대기 후 경고하고 진행.
  local _ji_lockdir="${file}.lock.d" _ji_locked=false _ji_i
  for ((_ji_i = 0; _ji_i < 20; _ji_i++)); do
    if mkdir "$_ji_lockdir" 2>/dev/null; then
      _ji_locked=true
      break
    fi
    sleep 0.1
  done
  if [[ "$_ji_locked" != "true" ]]; then
    echo "WARNING: jq_inplace: lock busy for $file (waited 2s) — proceeding without lock" >&2
  fi
  # 락 해제 헬퍼 (die 경로 포함 모든 종료 지점에서 호출)
  _ji_unlock() { [[ "$_ji_locked" == "true" ]] && rmdir "$_ji_lockdir" 2>/dev/null; return 0; }

  # ── self-heal: 대상 파일이 존재하는데 유효 JSON이 아니면(빈 파일 포함) 백업 후 {}로 초기화 ──
  # 무음 소실 방지: 이전에는 jq가 즉시 실패해 게이트 기록이 통째로 사라졌다.
  if [[ -f "$file" ]] && ! jq -e type "$file" >/dev/null 2>&1; then
    local _ji_backup
    _ji_backup="${file}.corrupt.$(date +%s 2>/dev/null || echo 0)"
    cp "$file" "$_ji_backup" 2>/dev/null || true
    echo "WARNING: jq_inplace: $file is not valid JSON — backed up to $_ji_backup and reset to {}" >&2
    printf '{}\n' > "$file"
  fi

  local tmp
  # 대상과 같은 디렉토리에 temp 생성 (M5): 크로스-볼륨 mv의 비원자성 방지 (같은 FS 리네임 보장)
  tmp=$(mktemp "${file}.XXXXXX")
  if jq "$@" "$file" > "$tmp"; then
    # 출력이 비어 있으면 die (mv 시 대상 파일이 빈 파일로 파괴되는 것 방지)
    if [[ ! -s "$tmp" ]]; then
      rm -f "$tmp"
      _ji_unlock
      die "jq produced empty output for $file"
    fi
    # 출력이 유효한 JSON인지 검증 (손상 방지)
    if ! jq empty "$tmp" 2>/dev/null; then
      rm -f "$tmp"
      _ji_unlock
      die "jq produced invalid JSON for $file"
    fi
    mv "$tmp" "$file"
    _ji_unlock
  else
    rm -f "$tmp"
    _ji_unlock
    die "jq update failed for $file"
  fi
}

# ─── ralph_current_iteration: Ralph 루프 frontmatter의 현재 iteration ───
# stop-hook 이 완주 검사 기준으로 삼는 값과 같은 출처(.claude/ralph-loop.local.md `iteration:`).
# record-decision / handoff-update 가 --iteration 을 생략했을 때 이 값을 쓴다 — 모델이 N 을
# 손으로 세다가 틀리면 완주가 차단되므로, 기본값은 추정이 아니라 훅과 같은 파일에서 읽는다.
# 파일이 없거나 정수가 아니면 빈 문자열.
ralph_current_iteration() {
  local it=""
  if [[ -f ".claude/ralph-loop.local.md" ]]; then
    it=$(grep -m1 '^iteration:' ".claude/ralph-loop.local.md" 2>/dev/null | sed 's/^iteration:[[:space:]]*//' | tr -d '\r' || true)
  fi
  [[ "$it" =~ ^[0-9]+$ ]] || it=""
  printf '%s' "$it"
}
