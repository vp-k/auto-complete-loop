#!/usr/bin/env bats
# console-warn.bats — PostToolUse:Edit|Write 디버그 코드 경고 훅
# v4.28.1 에서 확장자 판정을 grep 에서 case 로 바꿨다. 아래는 그 전후 결과가 같아야 하는 표다.

HOOK="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)/hooks/console-warn.sh"

# 파일 경로를 tool_input.file_path 로 감싸 훅에 흘린다. 경고가 있으면 WARN, 없으면 SILENT.
run_warn() {
  local out
  out=$(jq -n --arg f "$1" '{tool_input:{file_path:$f}}' | bash "$HOOK" 2>/dev/null || true)
  if [[ "$out" == *"디버그 코드 발견"* ]]; then echo "WARN"; else echo "SILENT"; fi
}

setup() {
  TEST_DIR=$(mktemp -d); cd "$TEST_DIR"
  printf '{}\n' > .claude-progress.json
  mkdir -p src
  for f in a.js a.ts a.jsx a.tsx a.test.js a.config.js a.js.bak a.JS; do
    printf 'console.log(1)\n' > "src/$f"
  done
  printf 'print(1)\n' > src/a.py
  printf 'print(1)\n' > src/a.dart
  printf 'fmt.Println(1)\n' > src/a.go
  printf 'println!("x");\n' > src/a.rs
  printf 'print(1)\n' > src/a.txt
  printf 'const a = 1\n' > src/clean.ts
}

teardown() { cd /; rm -rf "$TEST_DIR"; }

@test "console-warn: 지원 확장자의 디버그 코드는 경고" {
  for f in a.js a.ts a.jsx a.tsx a.py a.dart a.go a.rs; do
    [ "$(run_warn "src/$f")" = "WARN" ] || { echo "expected WARN: $f"; return 1; }
  done
}

@test "console-warn: 테스트·설정·다른 확장자·대문자 확장자는 침묵" {
  for f in a.test.js a.config.js a.js.bak a.JS a.txt clean.ts; do
    [ "$(run_warn "src/$f")" = "SILENT" ] || { echo "expected SILENT: $f"; return 1; }
  done
}

@test "console-warn: 없는 파일과 빈 경로는 침묵" {
  [ "$(run_warn src/none.js)" = "SILENT" ]
  [ "$(run_warn '')" = "SILENT" ]
}

@test "console-warn: ACL 비활성 프로젝트에서는 침묵" {
  rm -f .claude-progress.json
  [ "$(run_warn src/a.js)" = "SILENT" ]
}
