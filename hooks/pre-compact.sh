#!/usr/bin/env bash
# PreCompact - 컴팩션 전 컨텍스트 요약 출력
# /compact 실행 직전에 progress 파일의 현재 상태를 stdout에 출력하여
# compact 요약에 포함되도록 함. 이를 통해 컴팩션 후 핵심 컨텍스트를 복구 가능.
# 주의: 이 훅은 progress 파일을 수정하지 않음. handoff 업데이트는 AI가 수동으로 수행해야 함.
#
# 출력: 컴팩션 요약에 포함될 텍스트

set -euo pipefail

# progress 파일 찾기 — scripts/lib/progress.sh의 detect_progress_file을 단일 출처로 사용
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
PLUGIN_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

PROGRESS_FILE=""
if [ -f "${PLUGIN_ROOT}/scripts/lib/progress.sh" ]; then
  # shellcheck source=../scripts/lib/progress.sh
  . "${PLUGIN_ROOT}/scripts/lib/progress.sh"
  PROGRESS_FILE=$(detect_progress_file || true)
fi

if [ -z "$PROGRESS_FILE" ]; then
  echo "PreCompact: progress 파일 없음 — 컨텍스트 출력 스킵"
  exit 0
fi

# jq 필요
if ! command -v jq &>/dev/null; then
  echo "PreCompact: jq 미설치 — 컨텍스트 출력 스킵"
  exit 0
fi

# 진행 파일에서 요약 줄을 jq 한 번으로 뽑는다. 첫 줄은 runId이고 출력하지 않는다.
# 예전에는 필드마다 jq를 따로 띄웠고 길이 상한도 없었다. 이 출력은 컴팩션 요약 지시문에
# 들어가므로, 긴 handoff 필드가 그대로 실리면 요약이 보존해야 할 다른 내용을 밀어낸다.
# 그래서 칸마다 글자 수 상한을 둔다. jq length는 코드포인트를 세므로 한글이 깨지지 않는다.
_pc_out=$(jq -r --arg pf "$PROGRESS_FILE" '
  def cap($n): if length > $n then .[0:$n] + " …(\(length - $n)자 생략)" else . end;
  def txt: if . == null then "" elif type == "array" then map(tostring) | join("; ") else tostring end;
  (if (.handoff | type) == "object" then .handoff else {} end) as $h
  | (.runId // "" | tostring),
    "=== PreCompact 컨텍스트 요약 ===",
    "Progress: \($pf)",
    ( (if (.currentPhase // "" | tostring) != "" then "Phase: \(.currentPhase)"
       elif (.currentRound // "" | tostring) != "" then "Round: \(.currentRound)"
       else "Active Step: \([.steps[]? | select(.status == "in_progress") | .label // .name] | first // "없음")" end)
      + " | Status: \(.status // "unknown")" ),
    "Next Steps: \($h.nextSteps | txt | if . == "" then "없음" else cap(1200) end)",
    "Current Approach: \($h.currentApproach | txt | if . == "" then "없음" else cap(600) end)",
    ( $h.warnings | txt | if . == "" or . == "null" or . == "없음" then empty else "Warnings: \(cap(600))" end )
' "$PROGRESS_FILE" 2>/dev/null) || _pc_out=""
# Windows의 jq는 줄 끝을 CRLF로 쓴다. 명령 치환은 마지막 줄의 CR만 지운다.
# 첫 줄 runId에 CR이 남으면 결정 필터가 한 건도 맞추지 못한다.
_pc_out=${_pc_out//$'\r'/}

CUR_RUN_ID=""
if [ -n "$_pc_out" ]; then
  CUR_RUN_ID="${_pc_out%%$'\n'*}"
  printf '%s\n' "${_pc_out#*$'\n'}"
else
  # 진행 파일이 손상돼 읽지 못해도 요약 머리와 위치는 남긴다.
  echo "=== PreCompact 컨텍스트 요약 ==="
  echo "Progress: ${PROGRESS_FILE}"
  echo "Status: unknown (진행 파일을 읽지 못함)"
fi

# 최근 결정 5건 (.claude/acl-decisions.jsonl — record-decision이 유일한 기록 경로).
# "왜 그렇게 했는가"는 컨텍스트 압축에서 가장 먼저 사라지면서 가장 비싸게 되돌려지므로
# 요약 지시문에 명시적으로 심는다.
# 현재 실행(runId)의 결정만 — 이전 실행의 결정을 이번 실행의 전제로 요약에 심으면
# 컴팩션 후 모델이 남의 결정을 자기 결정으로 이어받는다. runId가 없는 progress는 전체.
DECISIONS_LOG=".claude/acl-decisions.jsonl"
if [ -f "$DECISIONS_LOG" ]; then
  # 뒤집힘 표시(v4.26.0)는 최근 5건으로 자르기 전에 전체 로그에서 만든다.
  # 옛 결정만 남고 뒤집은 결정이 잘려도 옛 결정에 표시가 붙어야 요약이 죽은 결정을 이어받지 않는다.
  RECENT_DECISIONS=$(jq -rn --arg run "${CUR_RUN_ID:-}" '[inputs] as $all
    | ($all | map(select(.supersedes != null) | {key: .supersedes, value: .id}) | from_entries) as $sup
    | $all | map(select($run == "" or (.runId // "") == $run)) | .[-5:] | .[]
    | def cap($n): tostring | if length > $n then .[0:$n] + "…" else . end;
      "  - \(.id)\(if $sup[.id // ""] then " [superseded by \($sup[.id // ""])]" else "" end)\(if .supersedes then " (supersedes \(.supersedes))" else "" end) [\(.scope)] \(.what | cap(120)) — \(.why | cap(120))"' "$DECISIONS_LOG" 2>/dev/null || true)
  if [ -n "$RECENT_DECISIONS" ]; then
    echo "Recent Decisions (최근 5건, 이 목록은 요약에 반드시 보존할 것):"
    echo "$RECENT_DECISIONS"
    case "$RECENT_DECISIONS" in
      *"[superseded by "*)
        echo "  ※ [superseded by D-xxxx] 표시가 붙은 결정은 뒤집혔다. 표시를 지우지 말고 보존하되, 현재 결정으로 이어받지 말 것." ;;
    esac
  fi
fi

# 컴팩션 뒤에는 SessionStart 훅이 복구 요약을 다시 넣는다. 진행 파일이나 결정 로그 전체를
# 읽으라고 지시하지 않는다. 둘 다 실행이 길어지면 100KB를 넘어 컨텍스트를 곧바로 다시 채운다.
echo "=== 컴팩션 후에는 세션 시작 복구 요약의 Next Steps부터 이어서 진행한다. 진행 파일 전체를 Read하지 않는다. 더 필요한 값은 jq로 키를 지정해 읽는다. 이전 결정은 bash \"${PLUGIN_ROOT}/scripts/shared-gate.sh\" record-decision --list --last 20으로 본다 ==="
