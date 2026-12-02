#!/usr/bin/env bash
# SessionStart - Ralph Loop 자동 복구
# 세션 시작 시 progress 파일이 있으면 recover 정보를 컨텍스트에 주입
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
PLUGIN_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SHARED_GATE="${PLUGIN_ROOT}/scripts/shared-gate.sh"

# 주입 컨텍스트 상한 (코드포인트 기준).
# Claude Code는 훅의 additionalContext가 10,000자를 넘으면 본문을 파일로 빼고 앞 2,000자만 보여 준다.
# 그러면 뒤에 붙는 보고 규칙이 통째로 빠지므로, 여유를 두고 이 값 안으로 맞춘다.
SESSION_CTX_CAP=9500
# 과거 교훈 블록 상한. 최근 교훈을 남기고 앞을 자른다.
LESSONS_CAP=2500

# shared-gate.sh 존재 확인
if [[ ! -f "$SHARED_GATE" ]]; then
  exit 0
fi

# 고아 temp 정리 — atomic write 중간 산물은 절대 재개 정보가 아님, 삭제해도 무손실.
# 글롭은 **이 플러그인이 실제로 만드는 이름만** 매치한다. 과거의 `.claude-*.tmp`는
# 타 도구의 임시 파일까지 지웠다.
#   - scripts/lib/utils.sh write_json_atomic / jq_inplace: mktemp "${file}.XXXXXX"
#     → .claude-<name>-progress.json.<6자> / .claude-verification.json.<6자>
#   - 구버전이 남긴 `.tmp` 접미사 잔재
# 제외: `${file}.corrupt.<ts>` (self-heal 백업 — 진단 증거이므로 보존),
#       `${file}.lock.d` (디렉토리 — [[ -f ]]로 자연 배제)
for _orphan in \
  .claude-*-progress.json.tmp .claude-progress.json.tmp .claude-verification.json.tmp \
  .claude-*-progress.json.?????? .claude-progress.json.?????? .claude-verification.json.??????
do
  if [[ -f "$_orphan" ]]; then
    rm -f "$_orphan"
  fi
done

# ─── Lesson 주입: 기억은 저장이 아니라 다음 실행 조건 ───
# stop-hook.sh(3-strike/완주)와 errors.sh(에스컬레이션)가 기록한 LESSON 중
# 최근 5개(tail 기준)를 세션 시작 컨텍스트로 주입한다.
# learnings 파일이 없거나 LESSON 항목이 없으면 아무 것도 추가하지 않음 (기존 동작 그대로).
LEARNINGS_FILE=".claude/acl-learnings.local.md"
LESSONS_SECTION=""
if [[ -f "$LEARNINGS_FILE" ]] && grep -q '^## LESSON |' "$LEARNINGS_FILE" 2>/dev/null; then
  # LESSON 블록(헤더 + '- ' 라인)만 수집, 최근 5개만 유지
  # (파일이 커도 tail 5개만 주입 — 파일 자체는 사용자 자산이므로 정리하지 않음)
  LESSONS_BLOCK=$(awk '
    /^## LESSON \|/ { inles=1; n++; buf[n]=$0; next }
    /^## /          { inles=0; next }
    inles && /^- /  { buf[n]=buf[n] "\n" $0 }
    END {
      if (n == 0) exit
      start = (n > 5) ? n - 4 : 1
      for (i = start; i <= n; i++) { print buf[i]; if (i < n) print "" }
    }
  ' "$LEARNINGS_FILE" 2>/dev/null || true)
  # 교훈 하나는 칸마다 500자까지라 5개면 7,000자를 넘을 수 있다. 최근 쪽을 남기고 앞을 자른다.
  # ${#}는 로캘에 따라 바이트를 센다. 바이트 수가 상한 이하면 글자 수도 이하이므로 그때는 jq를 띄우지 않는다.
  if (( ${#LESSONS_BLOCK} > LESSONS_CAP )) && command -v jq &>/dev/null; then
    LESSONS_BLOCK=$(printf '%s' "$LESSONS_BLOCK" | jq -Rrs --argjson cap "$LESSONS_CAP" \
      'if length > $cap then "…(앞 \(length - $cap)자 생략)\n" + .[-$cap:] else . end' 2>/dev/null \
      || printf '%s' "$LESSONS_BLOCK")
    # Windows의 jq는 줄 끝을 CRLF로 쓴다. 주입 직전의 jq -Rs가 입력의 CRLF를 LF로 읽어 지금은 CR이 남지 않는다.
    # 그 읽기 동작에 기대지 않으려고 여기서도 지운다. 프로세스를 띄우지 않는 치환이다.
    LESSONS_BLOCK=${LESSONS_BLOCK//$'\r'/}
  fi
  if [[ -n "$LESSONS_BLOCK" ]]; then
    LESSONS_SECTION=$(printf '## 과거 실수 — 다음 실행 조건 (acl-learnings)\n이전 세션에서 기록된 교훈. 같은 실수를 반복하지 마라:\n%s\n전체는 .claude/acl-learnings.local.md 참조.' "$LESSONS_BLOCK")
  fi
fi

# ─── 글쓰기 규칙 주입 (rules/report-writing-rules.md 단일 출처) ───
# 사용자 CLAUDE.md는 PC마다 다르다. 플러그인이 설치된 모든 환경에 같은 규칙을 주려고
# 세션 시작마다 규칙 파일 본문을 그대로 주입한다. 파일이 없으면 주입하지 않는다.
REPORT_RULES_FILE="${PLUGIN_ROOT}/rules/report-writing-rules.md"
REPORT_RULES_SECTION=""
if [[ -f "$REPORT_RULES_FILE" ]]; then
  REPORT_RULES_SECTION=$(printf '[Report Rules] 아래 글쓰기 규칙을 따른다. 어디에 적용하는지는 첫 절에 있다. 단일 출처는 rules/report-writing-rules.md다.\n\n%s' \
    "$(cat "$REPORT_RULES_FILE")")
fi

# SessionStart 컨텍스트 단일 출력 함수 — 본문에 보고 규칙을 항상 덧붙인다.
# jq가 없으면 JSON을 안전하게 만들 수 없으므로 출력하지 않는다 (훅은 exit 0 유지).
#
# 본문은 인자가 아니라 표준 입력으로 넘긴다. 예전에는 --arg로 넘겼는데, 결정이 쌓여 본문이
# 인자 길이 한도(Windows 약 32KB)를 넘자 jq가 실행되지 못해 훅이 JSON을 하나도 내지 못했다.
# 그러면 복구 정보와 보고 규칙이 컴팩션 뒤에 통째로 빠진다.
# 합계는 SESSION_CTX_CAP 안으로 맞춘다. 보고 규칙은 늘 온전히 남기고 본문 뒤쪽부터 자른다.
# 본문 순서가 복구 요약, 행동 지시, 교훈이므로 잘려도 교훈부터 빠진다.
# 보고 규칙은 플러그인 파일이라 크기가 정해져 있어 --arg로 넘겨도 된다.
emit_session_context() {
  local _body="${1:-}"
  [[ -n "$_body" || -n "$REPORT_RULES_SECTION" ]] || return 0
  command -v jq &>/dev/null || return 0
  printf '%s' "$_body" | jq -Rs --arg rules "$REPORT_RULES_SECTION" --argjson cap "$SESSION_CTX_CAP" '
    . as $body
    | ([$cap - ($rules | length) - 2, 0] | max) as $room
    | (if ($body | length) > $room
       then ([$room - 60, 0] | max) as $keep
            | $body[0:$keep] + "\n…(컨텍스트 상한으로 뒤 \(($body | length) - $keep)자 생략)"
       else $body end) as $b
    | ([$b, $rules] | map(select(. != "")) | join("\n\n")) as $ctx
    | { "hookSpecificOutput": { "hookEventName": "SessionStart", "additionalContext": $ctx } }'
}

# ─── 교차 실행 반복 감지 (acl-events.jsonl 소비) ───
# acl-learnings/LESSON과 달리 events는 성공 시에도 유지(append-only)되므로,
# stop-hook의 stuck-pattern(성공 시 failure-history가 초기화되어 교차 실행을 놓침)이
# 못 보는 "여러 실행에 걸친 반복 실패"를 여기서 집계해 다음 세션에 경고로 주입한다.
# 관측 데이터 → 실행 조건 전환: 근본 원인 제거 없이 같은 접근을 반복하지 못하게 한다.
ACL_EVENTS_FILE=".claude/acl-events.jsonl"
CROSSRUN_SECTION=""
if command -v jq &>/dev/null && [[ -f "$ACL_EVENTS_FILE" ]]; then
  # -rs 슬럽: 한 줄이라도 깨지면 전체 실패 → 2>/dev/null||true 로 관측 전용 폴백(무주입)
  CROSSRUN_LINES=$(jq -rs '
    (if length > 200 then .[-200:] else . end) as $ev
    | ( [ $ev[] | select(.event=="error.recorded") | .type // empty ]
        | group_by(.) | map({t:.[0], n:length}) | map(select(.n>=3)) ) as $errs
    | ( [ $ev[] | select(.event=="gate.ambiguity.mismatch") ] | length ) as $mm
    | ( [ $ev[] | select(.event=="escalation.level" and ((.to=="L4") or (.to=="L5"))) ] | length ) as $esc
    | ( [ $ev[] | select(.event=="context.read.large") ] ) as $reads
    | ( $reads | length ) as $rl
    | ( $reads | map(.file | if type=="string" then (gsub("\\\\"; "/") | split("/") | last) else "?" end) | group_by(.) | map({f:.[0], n:length}) | sort_by(-.n) | .[0:3] | map("\(.f)×\(.n)") | join(", ") ) as $rtop
    | ( [ $ev[] | select(.event=="context.run.uncapped") ] | length ) as $ru
    | ( [ $errs[] | "반복 오류 [\(.t)] ×\(.n)회 — 근본 원인 미제거 신호" ]
        + (if $mm>0 then ["명확성 세탁(ambiguity mismatch) ×\($mm)회 — 인터뷰 신고가 문서에 미반영"] else [] end)
        + (if $esc>0 then ["심층 에스컬레이션(L4/L5) ×\($esc)회 — 과거 접근이 반복 실패"] else [] end)
        + (if $rl>=3 then ["긴 파일 통째 읽기 ×\($rl)회 (\($rtop)) — 컨텍스트를 채워 compact 를 부른 원인. 문서는 shared-gate.sh doc-section <US-ID|제목>, 상태 JSON 은 status, 로그는 grep 으로 실패 줄만 읽는다"] else [] end)
        + (if $ru>=3 then ["상한 없는 테스트 실행 ×\($ru)회 — 출력 전체가 컨텍스트에 실렸다. shared-gate.sh run-capped -- <명령> 으로 실행한다"] else [] end)
      ) | .[]
  ' "$ACL_EVENTS_FILE" 2>/dev/null || true)
  if [[ -n "$CROSSRUN_LINES" ]]; then
    CROSSRUN_SECTION=$(printf '## 교차 실행 반복 경고 (acl-events)\n여러 실행에 걸쳐 반복된 신호다. 같은 접근을 반복하기 전에 근본 원인을 먼저 제거하라:\n%s' \
      "$(printf '%s\n' "$CROSSRUN_LINES" | sed 's/^/- /')")
  fi
fi

# 결정 로그 요약 (관측 전용 1줄) — 이 세션이 "왜 그렇게 되어 있는지"를 모른 채 재결정하는 것을 막는다.
ACL_DECISIONS_FILE=".claude/acl-decisions.jsonl"
DECISIONS_SECTION=""
# 현재 실행 식별자 — progress 탐지는 아래에서 하므로 여기서는 파일명 패턴으로 직접 찾는다.
# runId가 다른(=이전 실행) 결정을 이번 세션의 전제로 주입하지 않기 위한 필터.
ACL_RUN_ID=""
if command -v jq &>/dev/null; then
  # progress 파일이 여러 개면 glob 첫 매치(=이름순)가 아니라 **가장 최근에 갱신된** 것을 쓴다.
  # (예: .claude-full-auto-progress.json이 남아 있는데 지금 도는 것은 .claude-progress.json인 경우
  #  이름순 선택은 옛 실행의 runId를 집어 결정 로그 필터가 이번 실행 기록을 통째로 감춘다.)
  _acl_newest_pf=""
  _acl_newest_mt=-1
  for _acl_pf in .claude-*progress*.json; do
    [[ -f "$_acl_pf" ]] || continue
    # stat은 GNU(-c)/BSD(-f) 두 형식만 지원 — 둘 다 없으면 0으로 두고 순서대로 폴백한다.
    _acl_mt=$(stat -c %Y "$_acl_pf" 2>/dev/null || stat -f %m "$_acl_pf" 2>/dev/null || echo 0)
    [[ "$_acl_mt" =~ ^[0-9]+$ ]] || _acl_mt=0
    if (( _acl_mt > _acl_newest_mt )); then
      _acl_newest_mt=$_acl_mt
      _acl_newest_pf="$_acl_pf"
    fi
  done
  # 최신 파일에 runId가 없으면(구 스키마) 나머지에서 순서대로 찾는다.
  for _acl_pf in "$_acl_newest_pf" .claude-*progress*.json; do
    [[ -n "$_acl_pf" ]] && [[ -f "$_acl_pf" ]] || continue
    ACL_RUN_ID=$(jq -r '.runId // empty' "$_acl_pf" 2>/dev/null || echo "")
    [[ -n "$ACL_RUN_ID" ]] && break
  done
  unset _acl_newest_pf _acl_newest_mt _acl_mt
fi
if command -v jq &>/dev/null && [[ -f "$ACL_DECISIONS_FILE" ]]; then
  DECISIONS_LINE=$(jq -rn --arg run "$ACL_RUN_ID" '
    ([inputs] | map(select($run == "" or (.runId // "") == $run))) as $d
    | if ($d | length) == 0 then empty
      else ($d[-1]) as $last
        | def cap($n): tostring | if length > $n then .[0:$n] + "…" else . end;
          "최근 결정 \($d | length)건, 마지막: \($last.id) \($last.what | cap(200)) — \($last.why | cap(200))"
      end
  ' "$ACL_DECISIONS_FILE" 2>/dev/null || true)
  if [[ -n "$DECISIONS_LINE" ]]; then
    DECISIONS_SECTION=$(printf '## 결정 기록 (acl-decisions)\n- %s\n- 최근 조회: bash "%s" record-decision --list --last 20' "$DECISIONS_LINE" "$SHARED_GATE")
  fi
fi

# 세 메모리 섹션 병합 — 다운스트림 주입 지점은 LESSONS_SECTION만 참조하므로 여기에 합친다
if [[ -n "$DECISIONS_SECTION" ]]; then
  if [[ -n "$LESSONS_SECTION" ]]; then
    LESSONS_SECTION=$(printf '%s\n\n%s' "$LESSONS_SECTION" "$DECISIONS_SECTION")
  else
    LESSONS_SECTION="$DECISIONS_SECTION"
  fi
fi
if [[ -n "$CROSSRUN_SECTION" ]]; then
  if [[ -n "$LESSONS_SECTION" ]]; then
    LESSONS_SECTION=$(printf '%s\n\n%s' "$LESSONS_SECTION" "$CROSSRUN_SECTION")
  else
    LESSONS_SECTION="$CROSSRUN_SECTION"
  fi
fi

# 우리 progress 스키마인지 판별 (타 도구의 .claude-*progress*.json 오탐 방지)
# 실제 템플릿(scripts/gates/init.sh)은 schemaVersion/dod/handoff/documents 중
# 최소 하나를 항상 포함한다. 아니면 우리 파일이 아님 → 건드리지 않는다.
is_our_progress_file() {
  local _f="$1" _ours
  command -v jq &>/dev/null || return 1
  _ours=$(jq 'has("schemaVersion") or has("dod") or has("handoff") or has("documents")' "$_f" 2>/dev/null || echo "false")
  [[ "$_ours" == "true" ]]
}

# progress 파일 탐지 — scripts/lib/progress.sh의 detect_progress_file을 단일 출처로 사용
PROGRESS_FILE=""
if [[ -f "${PLUGIN_ROOT}/scripts/lib/progress.sh" ]]; then
  # shellcheck source=../scripts/lib/progress.sh
  source "${PLUGIN_ROOT}/scripts/lib/progress.sh"
  PROGRESS_FILE=$(detect_progress_file || true)
fi

# 탐지된 파일이 우리 스키마가 아니면 복구 대상에서 제외 (타 도구 파일 오탐 방지)
if [[ -n "$PROGRESS_FILE" ]] && [[ -f "$PROGRESS_FILE" ]] && ! is_our_progress_file "$PROGRESS_FILE"; then
  PROGRESS_FILE=""
fi

# progress 파일 없으면 복구 불필요 — 단, 프로젝트 컨텍스트 주입 (A5)
if [[ -z "$PROGRESS_FILE" ]]; then
  CONTEXT_HINTS=""
  [[ -f ".claude/acl-learnings.local.md" ]] && CONTEXT_HINTS="${CONTEXT_HINTS}\n- .claude/acl-learnings.local.md (이전 워크플로우 학습 내역)"
  [[ -f "overview.md" ]] && CONTEXT_HINTS="${CONTEXT_HINTS}\n- overview.md (프로젝트 정의 문서)"
  for _spec in SPEC.md docs/SPEC.md; do
    [[ -f "$_spec" ]] && { CONTEXT_HINTS="${CONTEXT_HINTS}\n- ${_spec} (기술 사양)"; break; }
  done

  # 출력 조건: 문서 힌트가 있거나(기존), LESSON/교차 실행 경고가 있으면(신규) 주입.
  # 후자 단독 케이스: overview/SPEC/learnings 없이 events만 남은 fresh 세션에서도
  # 교차 실행 반복 경고를 반드시 전달해야 하므로 CONTEXT_HINTS 없이도 emit 한다.
  CTX_MSG=""
  if [[ -n "$CONTEXT_HINTS" ]]; then
    CTX_MSG=$(printf '[Project Context] 이전 작업 컨텍스트가 감지되었습니다. 참고할 문서:%b' "$CONTEXT_HINTS")
  fi
  if [[ -n "$LESSONS_SECTION" ]]; then
    if [[ -n "$CTX_MSG" ]]; then
      CTX_MSG=$(printf '%s\n\n%s' "$CTX_MSG" "$LESSONS_SECTION")
    else
      CTX_MSG="$LESSONS_SECTION"
    fi
  fi
  # 문서 힌트·LESSON이 없어도 보고 규칙은 항상 주입된다.
  emit_session_context "$CTX_MSG"
  exit 0
fi

# jq 필요
if ! command -v jq &>/dev/null; then
  exit 0
fi

# completed 상태 progress 파일 일괄 정리 (glob 기반 — 신규/구 파일명 모두 커버)
# .claude-*-progress.json: 하이픈 포함 형식 (.claude-full-auto-progress.json 등)
# .claude-progress.json:  하이픈 없는 단독 형식 (glob *-가 빈 문자열 매치 못 하므로 별도 명시)
# 동시에 active(in_progress) 존재 여부 추적 → verification.json 보존 판단
HAS_ACTIVE=0
for f in .claude-*-progress.json .claude-progress.json; do
  [[ -f "$f" ]] || continue
  # 타 도구가 만든 동명 패턴 파일은 삭제/정리 대상이 아님 — 스키마 검증 후 아니면 skip
  if ! is_our_progress_file "$f"; then
    continue
  fi
  _status=$(jq -r '.status // "unknown"' "$f" 2>/dev/null || echo "unknown")
  case "$_status" in
    completed) rm -f "$f" ;;
    in_progress) HAS_ACTIVE=1 ;;
    *) echo "WARN: $f has unrecognized status='$_status' — leaving in place for manual inspection" >&2 ;;
  esac
done

# 첫 매치였던 PROGRESS_FILE도 위 루프에서 처리되었으므로 다시 상태 확인
if [[ ! -f "$PROGRESS_FILE" ]]; then
  # PROGRESS_FILE이 completed로 정리되었음
  if [[ "$HAS_ACTIVE" -eq 0 ]]; then
    rm -f ".claude-verification.json"
  fi
  # 복구할 진행 건은 없지만 LESSON이 있으면 실행 조건으로 주입 (+ 보고 규칙)
  emit_session_context "$LESSONS_SECTION"
  exit 0
fi

# recover 실행하여 컨텍스트 수집
RECOVER_STDERR=$(mktemp 2>/dev/null || echo "/tmp/acl-recover-$$")
RECOVER_OUTPUT=$(bash "$SHARED_GATE" recover --progress-file "$PROGRESS_FILE" 2>"$RECOVER_STDERR" || true)
if [[ -s "$RECOVER_STDERR" ]]; then
  RECOVER_OUTPUT="${RECOVER_OUTPUT}"$'\n'"[recover warning] $(head -3 "$RECOVER_STDERR" | cut -c1-300)"
fi
rm -f "$RECOVER_STDERR"

if [[ -z "$RECOVER_OUTPUT" ]]; then
  emit_session_context ""
  exit 0
fi

# Ralph Loop 상태 파일 확인
HAS_RALPH=false
[[ -f ".claude/ralph-loop.local.md" ]] && HAS_RALPH=true

# 모든 동적 값을 jq로 안전하게 JSON 생성
RALPH_RAW=""
if [[ "$HAS_RALPH" == "true" ]]; then
  # RALPH_INFO는 \\n prefix가 포함된 문자열이므로 실제 개행으로 변환
  RALPH_RAW=$(printf '\n[Ralph Loop] iteration=%s/%s, promise=%s' \
    "$(sed -n 's/^iteration: *\([0-9]*\)/\1/p' ".claude/ralph-loop.local.md" 2>/dev/null || echo "?")" \
    "$(sed -n 's/^max_iterations: *\([0-9]*\)/\1/p' ".claude/ralph-loop.local.md" 2>/dev/null || echo "?")" \
    "$(sed -n 's/^completion_promise: *"\(.*\)"/\1/p' ".claude/ralph-loop.local.md" 2>/dev/null || echo "?")")
fi

# 진행 파일 전체를 Read하라고 지시하지 않는다. 결정이 쌓인 진행 파일은 100KB를 넘어서
# 컴팩션마다 통째로 다시 읽으면 컨텍스트를 곧바로 다시 채운다. 위 요약이 재개에 필요한 값을 담는다.
ACTION_LINE=$(printf '\n\n[Action] 위 Next Steps부터 이어서 진행한다. 진행 파일 %s 전체를 Read하지 않는다.\n- 더 필요한 값은 키를 지정해 읽는다: jq %s %s\n- 이전 결정: bash "%s" record-decision --list --last 20' \
  "$PROGRESS_FILE" "'.handoff.warnings'" "$PROGRESS_FILE" "$SHARED_GATE")

FULL_CONTEXT=$(printf '[Auto-Recovery] 진행 중인 작업이 감지되었습니다. 아래 요약의 Next Steps를 따르세요.\n\n%s%s%s' \
  "$RECOVER_OUTPUT" "$RALPH_RAW" "$ACTION_LINE")

# 최근 LESSON을 복구 컨텍스트에 병합 (기존 JSON 출력 구조는 그대로 — 문자열에만 병합)
if [[ -n "$LESSONS_SECTION" ]]; then
  FULL_CONTEXT=$(printf '%s\n\n%s' "$FULL_CONTEXT" "$LESSONS_SECTION")
fi

# jq로 안전하게 JSON 생성 (모든 특수문자 자동 이스케이프) + 보고 규칙 덧붙임
emit_session_context "$FULL_CONTEXT"
