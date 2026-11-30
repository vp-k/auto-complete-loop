#!/usr/bin/env bash
# PreToolUse:Write - 불필요 문서 파일 생성 차단
# CONTRIBUTING.md, LICENSE.md 등 요청하지 않은 문서 파일 생성을 차단
#
# 게이팅: 플러그인 워크플로우 활성 시(.claude-*progress*.json 존재)에만 동작.
# 비플러그인 프로젝트에서는 무출력 통과 (오탐 방지).
#
# 입력: stdin JSON { "tool_input": { "file_path": "..." } }
# 출력: 차단 시 {"decision": "block", "reason": "..."} / 통과 시 무출력 (approve 금지)

set -euo pipefail

# ─── 워크플로우 활성 게이팅 ───
# 비활성이면 stdin 을 비우고 빠진다 (파이프 writer 의 EPIPE 방지).
_ACTIVE=0
for _pf in .claude-*progress*.json; do
  if [[ -f "$_pf" ]]; then
    _ACTIVE=1
    break
  fi
done
if [[ "$_ACTIVE" -ne 1 ]]; then
  cat >/dev/null 2>&1 || true
  exit 0
fi

# 훅 입력: stdin 우선, 비어 있으면 CLAUDE_HOOK_INPUT 폴백
# jq 가 stdin 을 직접 읽는다. cat 으로 받아 printf | jq 로 넘기면 프로그램 하나와 fork 둘이 더 든다.
# -e 를 주면 jq 는 읽은 JSON 값이 없을 때 4 로 끝난다. 그때만 폴백한다. 파싱 실패는 빈 경로로 본다.
_in_rc=0
FILE_PATH=$(jq -er '.tool_input.file_path // ""' 2>/dev/null) || _in_rc=$?
if [[ $_in_rc -eq 4 && -n "${CLAUDE_HOOK_INPUT:-}" ]]; then
  _in_rc=0
  FILE_PATH=$(jq -er '.tool_input.file_path // ""' <<<"$CLAUDE_HOOK_INPUT" 2>/dev/null) || _in_rc=$?
fi
[[ $_in_rc -eq 0 ]] || FILE_PATH=""

# 파일명만 추출. 흔한 경로는 bash 안에서 잘라 basename 프로그램을 띄우지 않는다.
# 판정 조건은 protect-files-guard.sh 와 같다. 그 밖의 경로와 빈 경로는 basename 에 맡긴다.
_fp_rest=${FILE_PATH#[A-Za-z]:[\\/]}
if [[ $_fp_rest != *:* && $FILE_PATH == *[!\\/]* ]] \
  && [[ $FILE_PATH != *\\* || $OSTYPE == msys* || $OSTYPE == cygwin* ]]; then
  FILENAME=${FILE_PATH//\\//}
  while [[ $FILENAME == */ ]]; do FILENAME=${FILENAME%/}; done
  FILENAME=${FILENAME##*/}
else
  FILENAME=$(basename "$FILE_PATH")
fi

# 허용된 문서 파일 (프로젝트에서 의도적으로 사용하는 것들)
# README.md / CHANGELOG.md / RELEASE_NOTES.md 는 워크플로우 산출물이므로 허용한다:
#   - skills/pm-planning/SKILL.md 가 프로젝트 README.md 생성을 지시
#   - skills/verification/SKILL.md 가 CHANGELOG.md 또는 RELEASE_NOTES.md 생성을 지시
# 이 훅은 progress 파일이 있을 때(=워크플로우 활성)만 동작하므로, 이들을 차단하면
# 워크플로우가 자기 훅에 막힌다.
ALLOWED_DOCS="SPEC.md|SCOPE_REDUCTIONS.md|CLAUDE.md|SKILL.md|MEMORY.md|README.md|CHANGELOG.md|RELEASE_NOTES.md"

# 경고 대상: 일반적인 문서 파일 패턴 (ALLOWED_DOCS와 disjoint)
case "$FILENAME" in
  CONTRIBUTING.md|LICENSE.md|AUTHORS.md|HISTORY.md|TODO.md)
    echo "{\"decision\": \"block\", \"reason\": \"${FILENAME} 생성이 차단되었습니다. 명시적으로 요청된 경우에만 문서 파일을 생성하세요. 프로젝트에서 허용된 문서: ${ALLOWED_DOCS}\"}"
    exit 0
    ;;
esac

# 통과 → 무출력 (권한 판정 유보)
exit 0
