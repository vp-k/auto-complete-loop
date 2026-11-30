#!/usr/bin/env bash
# PostToolUse:Edit|Write - 디버그 코드 경고
# 편집/생성된 파일에 console.log, debugger, print 등 디버그 코드가 있으면 경고
#
# 입력: stdin JSON { "tool_input": { "file_path": "..." } }
# 출력: 경고 메시지 (있을 경우)

set -euo pipefail

# ─── 워크플로우 활성 게이팅 ───
# 플러그인 워크플로우 활성 시(.claude-*progress*.json 존재)에만 경고.
# 비플러그인 프로젝트에서는 침묵 (오탐/노이즈 방지). 이때 stdin 을 비우고 빠진다 (파이프 writer 의 EPIPE 방지).
_ACTIVE=0
for _pf in .claude-*progress*.json; do
  if [ -f "$_pf" ]; then
    _ACTIVE=1
    break
  fi
done
if [ "$_ACTIVE" -ne 1 ]; then
  cat >/dev/null 2>&1 || true
  exit 0
fi

# 훅 입력: stdin 우선, 비어 있으면 CLAUDE_HOOK_INPUT 폴백
# jq 가 stdin 을 직접 읽는다. cat 으로 받아 echo | jq 로 넘기면 프로그램 하나와 fork 둘이 더 든다.
# -e 를 주면 jq 는 읽은 JSON 값이 없을 때 4 로 끝난다. 그때만 폴백한다. 파싱 실패는 빈 경로로 본다.
_in_rc=0
FILE_PATH=$(jq -er '.tool_input.file_path // ""' 2>/dev/null) || _in_rc=$?
if [ "$_in_rc" -eq 4 ] && [ -n "${CLAUDE_HOOK_INPUT:-}" ]; then
  _in_rc=0
  FILE_PATH=$(jq -er '.tool_input.file_path // ""' <<<"$CLAUDE_HOOK_INPUT" 2>/dev/null) || _in_rc=$?
fi
[ "$_in_rc" -eq 0 ] || FILE_PATH=""

# 파일이 없거나 바이너리면 스킵
if [ -z "$FILE_PATH" ] || [ ! -f "$FILE_PATH" ]; then
  exit 0
fi

# 테스트/설정 파일은 스킵
case "$FILE_PATH" in
  *.test.*|*.spec.*|*__tests__/*|*_test.go|*_test.py|*.config.*|*.json|*.md|*.sh|*.yml|*.yaml)
    exit 0
    ;;
esac

# 디버그 코드 패턴 검색
# 확장자 판정은 case 로 한다 (확장자마다 echo | grep 을 띄우지 않는다). 대소문자 구분은 예전 grep 과 같다.
WARNINGS=""
FOUND=""
case "$FILE_PATH" in
  *.js|*.ts|*.jsx|*.tsx)  # JavaScript/TypeScript
    FOUND=$(grep -n 'console\.\(log\|debug\|warn\|error\|info\)\|debugger' "$FILE_PATH" 2>/dev/null || true) ;;
  *.py)  # Python
    FOUND=$(grep -n 'print(\|breakpoint()\|pdb\.set_trace\|import pdb' "$FILE_PATH" 2>/dev/null || true) ;;
  *.dart)  # Dart/Flutter
    FOUND=$(grep -n 'print(\|debugPrint(\|debugger(' "$FILE_PATH" 2>/dev/null || true) ;;
  *.go)  # Go
    FOUND=$(grep -n 'fmt\.Print\|log\.Print' "$FILE_PATH" 2>/dev/null || true) ;;
  *.rs)  # Rust
    FOUND=$(grep -n 'dbg!\|println!\|eprintln!' "$FILE_PATH" 2>/dev/null || true) ;;
esac
if [ -n "$FOUND" ]; then
  WARNINGS="⚠️ 디버그 코드 발견 (${FILE_PATH}):\n${FOUND}"
fi

if [ -n "$WARNINGS" ]; then
  echo -e "$WARNINGS"
  echo "→ 의도적인 로깅이 아니라면 커밋 전에 제거하세요."
fi
