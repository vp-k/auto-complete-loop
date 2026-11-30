#!/usr/bin/env bats
# hooks-json.bats — hooks.json 배선 검증 (v4.28.2)
#
# 훅 명령은 bash로 스크립트를 직접 부른다.
# run-hook.cmd를 거치면 호출마다 cmd.exe와 git이 더 뜬다.
# bash에 파일을 넘기므로 스크립트에 실행 권한이 없어도 돈다.

load test_helper

PLUGIN="$SCRIPT_DIR/.."

@test "hooks.json: 모든 훅 명령이 bash로 플러그인 안의 스크립트를 직접 부른다" {
  run jq -r '.hooks[][].hooks[].command' "$PLUGIN/hooks/hooks.json"
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  local cmd re='^bash "\$\{CLAUDE_PLUGIN_ROOT\}/hooks/([a-z-]+\.sh)"$'
  while IFS= read -r cmd; do
    cmd=${cmd%$'\r'}
    [[ "$cmd" =~ $re ]] || { echo "형식이 다름: $cmd"; return 1; }
    [ -f "$PLUGIN/hooks/${BASH_REMATCH[1]}" ] || { echo "스크립트 없음: $cmd"; return 1; }
  done <<<"$output"
}

@test "hooks.json: 등록된 스크립트는 bash 문법 검사를 통과한다" {
  local s
  for s in $(jq -r '.hooks[][].hooks[].command' "$PLUGIN/hooks/hooks.json" | grep -o 'hooks/[a-z-]*\.sh' | sort -u); do
    bash -n "$PLUGIN/$s" || { echo "문법 오류: $s"; return 1; }
  done
}
