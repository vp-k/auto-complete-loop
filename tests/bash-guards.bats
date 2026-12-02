#!/usr/bin/env bats
# bash-guards.bats — 통합 Bash 가드 중 check_git(셸 어휘 분석기 기반) 검증
# 회귀 고정: (1) 여러 줄 큰따옴표 메시지 안의 --no-verify 오탐 금지
#            (2) -nm 등 n 이 마지막이 아닌 결합 단축 플래그 오검 금지

HOOK="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)/hooks/bash-guards.sh"

# command 문자열을 tool_input.command 으로 감싼 JSON 을 훅에 stdin 으로 흘려
# block 여부를 반환 (BLOCK / PASS)
run_guard() {
  local cmd="$1" json out
  json=$(jq -n --arg c "$cmd" '{tool_input:{command:$c}}')
  out=$(printf '%s' "$json" | bash "$HOOK" 2>/dev/null || true)
  if printf '%s' "$out" | grep -q '"decision": "block"'; then
    echo "BLOCK"
  else
    echo "PASS"
  fi
}

# ─── True positives: 반드시 BLOCK ───

@test "no-verify: git commit --no-verify 차단" {
  [ "$(run_guard 'git commit --no-verify -m x')" = "BLOCK" ]
}

@test "no-verify: git commit -n 차단" {
  [ "$(run_guard 'git commit -n -m x')" = "BLOCK" ]
}

@test "no-verify: git commit -nm 결합 단축(n 이 마지막 아님) 차단 [오검 회귀]" {
  [ "$(run_guard 'git commit -nm "msg"')" = "BLOCK" ]
}

@test "no-verify: git commit -vn 결합 단축 차단" {
  [ "$(run_guard 'git commit -vn -m x')" = "BLOCK" ]
}

@test "no-verify: git push --no-verify 차단" {
  [ "$(run_guard 'git push --no-verify origin main')" = "BLOCK" ]
}

@test "no-verify: git -C <path> commit --no-verify (글로벌 옵션 선행) 차단" {
  [ "$(run_guard 'git -C /repo commit --no-verify -m x')" = "BLOCK" ]
}

@test "no-verify: git -c k=v commit --no-verify (글로벌 -c 인자 소비) 차단" {
  [ "$(run_guard 'git -c user.name=x commit --no-verify')" = "BLOCK" ]
}

@test "no-verify: git commit --amend -n 차단" {
  [ "$(run_guard 'git commit --amend -n')" = "BLOCK" ]
}

# ─── False-positive guards: 반드시 PASS ───

@test "no-verify: 단일 줄 메시지 안의 --no-verify 는 통과 [오탐 회귀]" {
  [ "$(run_guard 'git commit -m "docs: explain --no-verify flag"')" = "PASS" ]
}

@test "no-verify: 여러 줄 큰따옴표 메시지 안의 --no-verify 는 통과 [오탐 회귀]" {
  local msg
  msg=$(printf 'git commit -m "line1\n- foo --no-verify bar\nend"')
  [ "$(run_guard "$msg")" = "PASS" ]
}

@test "no-verify: git commit -am (n 없음) 통과" {
  [ "$(run_guard 'git commit -am "msg"')" = "PASS" ]
}

@test "no-verify: git push -n (dry-run) 통과" {
  [ "$(run_guard 'git push -n origin main')" = "PASS" ]
}

@test "no-verify: 선행 grep -n 후 정상 commit 통과 (세그먼트 분리)" {
  [ "$(run_guard 'grep -n foo file; git commit -m x')" = "PASS" ]
}

@test "no-verify: git 이 아닌 명령의 --no-verify 통과" {
  [ "$(run_guard 'some-tool --no-verify')" = "PASS" ]
}

@test "no-verify: --no-verify-tls 같은 더 긴 플래그 통과" {
  [ "$(run_guard 'git push --no-verify-tls')" = "PASS" ]
}

@test "no-verify: 일반 commit 통과" {
  [ "$(run_guard 'git commit -m "normal message"')" = "PASS" ]
}

# ─── 검사 5: acceptance unlock 토큰 보호 (승인 위조 방지) ───

@test "unlock-token: echo 리다이렉트로 토큰 생성 차단" {
  [ "$(run_guard 'echo "{\"reason\":\"x\"}" > .claude/acceptance-unlock.json')" = "BLOCK" ]
}

@test "unlock-token: jq -n 리다이렉트로 토큰 생성 차단" {
  [ "$(run_guard "jq -n '{reason:\"x\"}' > .claude/acceptance-unlock.json")" = "BLOCK" ]
}

@test "unlock-token: rm 으로 토큰 삭제 차단 (소비는 acceptance-freeze 만)" {
  [ "$(run_guard 'rm -f .claude/acceptance-unlock.json')" = "BLOCK" ]
}

@test "unlock-token: cat 읽기는 통과" {
  [ "$(run_guard 'cat .claude/acceptance-unlock.json')" = "PASS" ]
}

@test "unlock-token: jq 조회는 통과" {
  [ "$(run_guard "jq -r .reason .claude/acceptance-unlock.json")" = "PASS" ]
}

@test "unlock-token: shared-gate.sh acceptance-unlock 호출은 통과 (파일명 미지명)" {
  [ "$(run_guard 'bash scripts/shared-gate.sh acceptance-unlock --approved-by-user --reason "AC-B-001 오탈자"')" = "PASS" ]
}

# ─── 검사 6: 결정 로그 보호 (이유 없는 결정 세탁 방지) ───

@test "decision-log: echo >> 로 로그에 한 줄 붙이기 차단" {
  [ "$(run_guard 'echo "{\"iteration\":3,\"kind\":\"none\"}" >> .claude/acl-decisions.jsonl')" = "BLOCK" ]
}

@test "decision-log: jq -c 리다이렉트로 로그 생성 차단" {
  [ "$(run_guard "jq -cn '{iteration:3,kind:\"decision\"}' > .claude/acl-decisions.jsonl")" = "BLOCK" ]
}

@test "decision-log: sed -i 로 iteration 값 고치기 차단" {
  [ "$(run_guard "sed -i 's/\"iteration\":2/\"iteration\":3/' .claude/acl-decisions.jsonl")" = "BLOCK" ]
}

@test "decision-log: rm 으로 로그 삭제 차단 (append-only)" {
  [ "$(run_guard 'rm -f .claude/acl-decisions.jsonl')" = "BLOCK" ]
}

@test "decision-log: cat / jq 읽기는 통과" {
  [ "$(run_guard 'cat .claude/acl-decisions.jsonl')" = "PASS" ]
  [ "$(run_guard "jq -s 'length' .claude/acl-decisions.jsonl")" = "PASS" ]
}

@test "decision-log: shared-gate.sh record-decision 호출은 통과 (파일명 미지명)" {
  [ "$(run_guard 'bash scripts/shared-gate.sh record-decision --what "JWT 확정" --why "세션 스토어 없이 수평 확장해야 한다"')" = "PASS" ]
}

# ─── 검사 7: 컨텍스트 채움 관측 (비차단) — v4.25.0 ───
# 반환: OBSERVE(additionalContext 안내 있음) / PASS(무출력) / BLOCK

run_observe() {
  local cmd="$1" json out
  json=$(jq -n --arg c "$cmd" '{tool_input:{command:$c}}')
  out=$(printf '%s' "$json" | bash "$HOOK" 2>/dev/null || true)
  if printf '%s' "$out" | grep -q '"decision": "block"'; then echo "BLOCK"
  elif printf '%s' "$out" | grep -q 'additionalContext'; then
    printf '%s' "$out" | grep -q 'permissionDecision' && { echo "PERMISSION_LEAK"; return; }
    echo "OBSERVE"
  else echo "PASS"; fi
}

setup_ctx() {
  CTX_DIR=$(mktemp -d); cd "$CTX_DIR"
  mkdir -p .claude
  printf -- '---\niteration: 3\n---\n' > .claude/ralph-loop.local.md
  seq 1 400 > big.log
  seq 1 400 | sed 's/^/# H /' > big.md
  seq 1 50 > small.md
}
teardown_ctx() { cd /; rm -rf "$CTX_DIR"; }

@test "ctx-observe: cat of >threshold file without filter → OBSERVE + context.read.large(tool=Bash, iteration)" {
  setup_ctx
  [ "$(run_observe 'cat big.log')" = "OBSERVE" ]
  ev=$(grep '"event":"context.read.large"' .claude/acl-events.jsonl | tail -1)
  [ "$(printf '%s' "$ev" | jq -r '.tool')" = "Bash" ]
  [ "$(printf '%s' "$ev" | jq -r '.file')" = "big.log" ]
  [ "$(printf '%s' "$ev" | jq -r '.lines')" = "400" ]
  [ "$(printf '%s' "$ev" | jq -r '.iteration')" = "3" ]
  teardown_ctx
}

@test "ctx-observe: cat piped to tail/grep/head → PASS (filtered)" {
  setup_ctx
  [ "$(run_observe 'cat big.log | tail -20')" = "PASS" ]
  [ "$(run_observe 'cat big.md | grep -n US-001')" = "PASS" ]
  [ "$(run_observe 'cat big.log | head -5')" = "PASS" ]
  [ ! -f .claude/acl-events.jsonl ] || [ "$(grep -c 'context.read.large' .claude/acl-events.jsonl)" -eq 0 ]
  teardown_ctx
}

@test "ctx-observe: cat of small file → PASS" {
  setup_ctx
  [ "$(run_observe 'cat small.md')" = "PASS" ]
  teardown_ctx
}

@test "ctx-observe: mixed args — only the large file is reported" {
  setup_ctx
  json=$(jq -n --arg c 'cat small.md big.md' '{tool_input:{command:$c}}')
  out=$(printf '%s' "$json" | bash "$HOOK")
  [[ "$out" == *"big.md(400줄)"* ]]
  [[ "$out" != *"small.md"* ]]
  teardown_ctx
}

@test "ctx-observe: bare test runner (npm test / pytest / bats / go test) → OBSERVE + context.run.uncapped" {
  setup_ctx
  [ "$(run_observe 'npm test')" = "OBSERVE" ]
  [ "$(run_observe 'pytest tests/')" = "OBSERVE" ]
  [ "$(run_observe 'bats tests/')" = "OBSERVE" ]
  [ "$(run_observe 'go test ./...')" = "OBSERVE" ]
  [ "$(grep -c '"event":"context.run.uncapped"' .claude/acl-events.jsonl)" -eq 4 ]
  teardown_ctx
}

@test "ctx-observe: test runner via shared-gate.sh / run-capped / tail / redirect → PASS" {
  setup_ctx
  [ "$(run_observe 'bash scripts/shared-gate.sh run-capped -- npm test')" = "PASS" ]
  [ "$(run_observe 'bash ${CLAUDE_PLUGIN_ROOT}/scripts/shared-gate.sh quality-gate')" = "PASS" ]
  [ "$(run_observe 'npm test 2>&1 | tail -30')" = "PASS" ]
  [ "$(run_observe 'bats tests/ > out.log 2>&1')" = "PASS" ]
  [ ! -f .claude/acl-events.jsonl ] || [ "$(grep -c 'context.run.uncapped' .claude/acl-events.jsonl)" -eq 0 ]
  teardown_ctx
}

@test "ctx-observe: unrelated commands and words containing runner names → PASS" {
  setup_ctx
  [ "$(run_observe 'git status')" = "PASS" ]
  [ "$(run_observe 'echo pytest-cov is installed')" = "PASS" ]
  [ "$(run_observe 'ls tests/')" = "PASS" ]
  teardown_ctx
}

@test "ctx-observe: ACL not active → PASS and no events file" {
  CTX_DIR=$(mktemp -d); cd "$CTX_DIR"; seq 1 400 > big.log
  [ "$(run_observe 'cat big.log')" = "PASS" ]
  [ "$(run_observe 'npm test')" = "PASS" ]
  [ ! -e .claude/acl-events.jsonl ]
  teardown_ctx
}

@test "ctx-observe: blocking checks still win over observation (no-verify + cat big)" {
  setup_ctx
  [ "$(run_observe 'cat big.log; git commit --no-verify -m x')" = "BLOCK" ]
  teardown_ctx
}

@test "ctx-observe: never emits permissionDecision" {
  setup_ctx
  [ "$(run_observe 'cat big.log; npm test')" = "OBSERVE" ]
  teardown_ctx
}

@test "ctx-observe: runner name inside a quoted string (commit message) → PASS [review M3]" {
  setup_ctx
  [ "$(run_observe 'git commit -m "fix: npm test 실패 수정"')" = "PASS" ]
  [ ! -f .claude/acl-events.jsonl ] || [ "$(grep -c 'context.run.uncapped' .claude/acl-events.jsonl)" -eq 0 ]
  teardown_ctx
}

@test "ctx-observe: cat > file <<EOF (write) is not counted as a read [review M4]" {
  setup_ctx
  [ "$(run_observe 'cat > big.md <<EOF
x
EOF')" = "PASS" ]
  [ "$(run_observe 'cat big.log > copy.log')" = "PASS" ]
  teardown_ctx
}

@test "ctx-observe: go test | tee → PASS (tee counts as a capture)" {
  setup_ctx
  [ "$(run_observe 'go test ./... 2>&1 | tee out.log')" = "PASS" ]
  teardown_ctx
}

# ─── v4.28.1 사전 필터 경계 사례 ───
# 각 검사는 grep 을 띄우기 전에 문자열 비교로 먼저 거른다.
# 아래는 그 필터가 건너뛰면 안 되는 입력이다. 필터를 넣기 전 원본에서도 같은 결과였다.

@test "prefilter: 따옴표나 백슬래시로 쪼갠 git 도 no-verify 차단" {
  [ "$(run_guard '"git" commit --no-verify -m x')" = "BLOCK" ]
  [ "$(run_guard "g'i't commit -n -m x")" = "BLOCK" ]
  [ "$(run_guard 'g\it commit -n -m x')" = "BLOCK" ]
}

@test "prefilter: [auto] 커밋에 US-ID 가 없으면 차단, 있으면 통과" {
  [ "$(run_guard "git commit -m '[auto] add login'")" = "BLOCK" ]
  [ "$(run_guard "git -C repo commit -m '[auto] add login'")" = "BLOCK" ]
  [ "$(run_guard "git commit -m '[auto] add login [US-F-001]'")" = "PASS" ]
  [ "$(run_guard "git commit -m 'add login'")" = "PASS" ]
}

@test "prefilter: 보호 파일 쓰기는 파일명을 따옴표로 감싸도 차단" {
  [ "$(run_guard 'echo {} > ".claude-verification.json"')" = "BLOCK" ]
  [ "$(run_guard "sed -i s/a/b/ '.claude/ralph-loop.local.md'")" = "BLOCK" ]
  [ "$(run_guard 'cat .claude-verification.json')" = "PASS" ]
}

@test "ctx-observe prefilter: 따옴표를 벗겨야 붙는 cat/test 도 관측" {
  setup_ctx
  [ "$(run_observe 'ca""t big.log')" = "OBSERVE" ]
  [ "$(run_observe "npm te''st")" = "OBSERVE" ]
  teardown_ctx
}

@test "ctx-observe prefilter: 관측 낱말이 없는 명령은 이벤트를 남기지 않음" {
  setup_ctx
  [ "$(run_observe 'ls -la')" = "PASS" ]
  [ "$(run_observe 'npm run build')" = "PASS" ]
  [ "$(run_observe 'echo "done"')" = "PASS" ]
  [ ! -f .claude/acl-events.jsonl ]
  teardown_ctx
}

# Windows 의 jq 는 줄 끝을 CRLF 로 쓴다. 여러 줄 명령이면 마지막 줄을 뺀 줄 끝에 CR 이 남는다.
# 예전에는 strip_quotes 의 sed 가 그 CR 을 지웠다. 따옴표 없는 명령은 sed 를 건너뛰므로 따로 지워야 한다.
@test "ctx-observe prefilter: 여러 줄 명령의 파일 인자도 관측" {
  setup_ctx
  run_observe $'cat big.log\nnpm test' >/dev/null
  grep -q '"event":"context.read.large"' .claude/acl-events.jsonl
  grep -q '"event":"context.run.uncapped"' .claude/acl-events.jsonl
  teardown_ctx
}

# ─── 입력 읽기: jq 가 stdin 을 직접 읽는다 (cat 없이) ───
# stdin 이 비면 CLAUDE_HOOK_INPUT 을 읽는다. 깨진 JSON 은 fail-closed 로 막는다.

@test "input: stdin 이 비면 CLAUDE_HOOK_INPUT 의 명령을 검사" {
  out=$(CLAUDE_HOOK_INPUT='{"tool_input":{"command":"git commit --no-verify -m x"}}' bash "$HOOK" </dev/null 2>/dev/null)
  printf '%s' "$out" | grep -q '"decision": "block"'
}

@test "input: stdin 이 있으면 CLAUDE_HOOK_INPUT 은 보지 않음" {
  out=$(printf '%s' '{"tool_input":{"command":"ls"}}' \
    | CLAUDE_HOOK_INPUT='{"tool_input":{"command":"git commit --no-verify -m x"}}' bash "$HOOK" 2>/dev/null)
  [ -z "$out" ]
}

@test "input: 깨진 JSON 은 차단, 빈 입력은 무출력 통과" {
  out=$(printf '%s' '{"tool_input":{"command":"ls"' | bash "$HOOK" 2>/dev/null)
  printf '%s' "$out" | grep -q '파싱에 실패'
  out=$(env -u CLAUDE_HOOK_INPUT bash "$HOOK" </dev/null 2>/dev/null)
  [ -z "$out" ]
}

# ─── v4.29.2 우회 틈과 오탐 ───
# 가드는 셸이 실제로 실행할 낱말로 판정한다. 줄바꿈은 명령 경계이고, heredoc 본문은 데이터다.
# 셸은 따옴표를 벗기므로 "--no-verify" 도 플래그다. 값인지는 위치로만 정한다.
# Windows 의 jq 는 여러 줄 명령을 CRLF 로 넘긴다. \r\n 쌍둥이는 리눅스와 macOS 에서도 그 경로를 돈다.

@test "v4.29.2 틈: 둘째 줄의 git commit -n 과 push --no-verify 차단 (LF, CRLF)" {
  [ "$(run_guard $'git status\ngit commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard $'git status\r\ngit commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard $'echo ok\ngit push --no-verify origin main')" = "BLOCK" ]
}

@test "v4.29.2 틈: 백슬래시 줄 잇기로 나눈 낱말 차단" {
  [ "$(run_guard $'git com\\\nmit -n -m x')" = "BLOCK" ]
  [ "$(run_guard $'git commit --no-\\\nverify -m x')" = "BLOCK" ]
  [ "$(run_guard $'git commit \\\r\n  -n -m x')" = "BLOCK" ]
  [ "$(run_guard $'git \\\n  commit \\\n  --no-verify -m x')" = "BLOCK" ]
}

@test "v4.29.2 틈: 이스케이프된 백슬래시 뒤 줄바꿈은 줄 잇기가 아니다" {
  [ "$(run_guard $'echo a \\\\\ngit commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard $'echo a \\\\\nrm -f .claude/ralph-loop.local.md')" = "BLOCK" ]
}

@test "v4.29.2 틈: 대문자 GIT 과 경로나 .exe 로 쓴 git 차단" {
  [ "$(run_guard 'GIT commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard 'Git commit --no-verify -m x')" = "BLOCK" ]
  [ "$(run_guard 'git.exe commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard 'GIT.EXE push --no-verify')" = "BLOCK" ]
  # Git Bash 는 jq.exe 에 넘기는 /usr/bin/... 인자를 Windows 경로로 바꾼다. 훅은 stdin 으로 받으므로 테스트에서만 변환을 끈다
  [ "$(MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' run_guard '/usr/bin/git commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard '"C:\Program Files\Git\cmd\git.exe" commit -n -m x')" = "BLOCK" ]
}

@test "v4.29.2 틈: 줄여 쓴 --no-verify 차단" {
  [ "$(run_guard 'git commit --no-veri -m x')" = "BLOCK" ]
  [ "$(run_guard 'git push --no-verif origin main')" = "BLOCK" ]
  [ "$(run_guard 'git push --no-verify-tls')" = "PASS" ]
}

@test "v4.29.2 틈: 따옴표로 감싼 플래그도 셸이 벗기므로 차단" {
  [ "$(run_guard 'git commit "--no-verify" -m x')" = "BLOCK" ]
  [ "$(run_guard "git commit '-n' -m x")" = "BLOCK" ]
  [ "$(run_guard 'git push origin main "--no-verify"')" = "BLOCK" ]
  [ "$(run_guard 'git commit -m "--no-verify"')" = "PASS" ]
}

@test "v4.29.2 틈: git -c core.hooksPath 로 훅 경로를 바꾼 commit, push 차단" {
  [ "$(run_guard 'git -c core.hooksPath=/dev/null commit -m x')" = "BLOCK" ]
  [ "$(run_guard 'git -c CORE.HOOKSPATH=x push origin main')" = "BLOCK" ]
  [ "$(run_guard 'git --config-env=core.hooksPath=H commit -m x')" = "BLOCK" ]
  [ "$(run_guard 'git --config-env core.hooksPath=H commit -m x')" = "BLOCK" ]
  [ "$(run_guard 'git -c core.hooksPath=x status')" = "PASS" ]
}

@test "v4.29.2 틈: 변수 대입, 부분 셸, 명령 치환 안의 git 차단" {
  [ "$(run_guard 'GIT_AUTHOR_NAME=x git commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard '(git commit -n -m x)')" = "BLOCK" ]
  [ "$(run_guard 'echo `git commit -n -m x`')" = "BLOCK" ]
  [ "$(run_guard 'echo "$(git commit -n -m x)"')" = "BLOCK" ]
  [ "$(run_guard 'out=$(git push --no-verify)')" = "BLOCK" ]
}

@test "v4.29.2 틈: 예약어와 감싸는 명령 뒤의 git 차단" {
  [ "$(run_guard 'if git commit -n -m x; then :; fi')" = "BLOCK" ]
  [ "$(run_guard '{ git commit -n -m x; }')" = "BLOCK" ]
  [ "$(run_guard '! git commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard 'time git commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard 'env -u FOO git commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard 'sudo -u root git push --no-verify')" = "BLOCK" ]
  [ "$(run_guard 'nice -n 5 git commit --no-verify -m x')" = "BLOCK" ]
}

@test "v4.29.2 틈: [AUTO] 대문자 표식과 GIT, git.exe 의 [auto] 커밋도 US-ID 검사" {
  [ "$(run_guard "git commit -m '[AUTO] add login'")" = "BLOCK" ]
  [ "$(run_guard "GIT commit -m '[auto] add login'")" = "BLOCK" ]
  [ "$(run_guard "git.exe commit -m '[auto] add login'")" = "BLOCK" ]
  [ "$(run_guard "git commit -m '[AUTO] add login [US-F-001]'")" = "PASS" ]
  [ "$(run_guard "git commit -m '[AUTO] Scaffolding'")" = "PASS" ]
}

@test "v4.29.2 틈: -F - heredoc 으로 준 [auto] 메시지도 US-ID 검사" {
  [ "$(run_guard $'git commit -F - <<\'EOF\'\n[auto] add login\nEOF')" = "BLOCK" ]
  [ "$(run_guard $'git commit -F - <<\'EOF\'\n[auto] add login [US-B-002]\nEOF')" = "PASS" ]
}

@test "v4.29.2 틈: 보호 파일 이름을 대문자로 써도 차단" {
  [ "$(run_guard 'rm -f .claude/RALPH-LOOP.local.md')" = "BLOCK" ]
  [ "$(run_guard 'echo {} > .CLAUDE-VERIFICATION.JSON')" = "BLOCK" ]
  [ "$(run_guard 'rm .claude/Acceptance-Unlock.json')" = "BLOCK" ]
  [ "$(run_guard 'echo x >> .claude/ACL-DECISIONS.JSONL')" = "BLOCK" ]
  [ "$(run_guard 'cat .claude/RALPH-LOOP.local.md')" = "PASS" ]
}

@test "v4.29.2 틈: 경로, .exe, 대문자, 백슬래시로 쓴 쓰기 명령 차단" {
  # Git Bash 는 jq.exe 에 넘기는 /usr/bin/... 인자를 Windows 경로로 바꾼다. 훅은 stdin 으로 받으므로 테스트에서만 변환을 끈다
  [ "$(MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' run_guard '/usr/bin/rm -f .claude/ralph-loop.local.md')" = "BLOCK" ]
  [ "$(run_guard 'rm.exe -f .claude/ralph-loop.local.md')" = "BLOCK" ]
  [ "$(run_guard 'RM -f .claude/ralph-loop.local.md')" = "BLOCK" ]
  [ "$(run_guard '\rm -f .claude/ralph-loop.local.md')" = "BLOCK" ]
}

@test "v4.29.2 틈: 줄 잇기로 나눈 쓰기 명령과 보호 파일 차단" {
  [ "$(run_guard $'rm -f \\\n  .claude/ralph-loop.local.md')" = "BLOCK" ]
  [ "$(run_guard $'sed -i s/a/b/ \\\n  .claude-verification.json')" = "BLOCK" ]
}

# 4.28.2 릴리스 커밋이 실제로 막힌 명령과 같은 모양이다. 본문 한 줄이 --no-verify 를 설명한다.
@test "v4.29.2 오탐: heredoc 커밋 메시지 본문의 --no-verify 는 통과 (LF, CRLF)" {
  local cmd
  cmd=$'cd /repo && git add a b 2>/dev/null && git diff --cached --stat && git commit -q -F - <<\'EOF\'\nperf: 훅 명령이 bash로 스크립트를 직접 부름\n\n세션 시작 주입, 보호 파일 차단, --no-verify 차단이 모두 동작했다.\n\nCo-Authored-By: Claude <noreply@anthropic.com>\nEOF\ngit log -1 --format=\'%h %s\' && git status --short && git push 2>&1 | tail -1'
  [ "$(run_guard "$cmd")" = "PASS" ]
  [ "$(run_guard "${cmd//$'\n'/$'\r\n'}")" = "PASS" ]
}

# 가장 흔한 커밋 모양이다. 본문 건너뛰기가 따옴표와 괄호 상태보다 앞서야 한다.
@test "v4.29.2 오탐: \$(cat <<'EOF') 본문의 따옴표, 괄호, 백틱, git 줄은 데이터" {
  local cmd
  cmd=$'git commit -m "$(cat <<\'EOF\'\nfix: don\'t break\na lone " quote ) and ` tick\ngit commit -n -m x\nEOF\n)"'
  [ "$(run_guard "$cmd")" = "PASS" ]
  [ "$(run_guard "$cmd"$'\ngit commit -n -m y')" = "BLOCK" ]
  [ "$(run_guard "$cmd"$'\ngit status')" = "PASS" ]
}

@test "v4.29.2 오탐: \$(cat <<'EOF') 로 준 [auto] 메시지는 본문의 US-ID 로 판정" {
  [ "$(run_guard $'git commit -m "$(cat <<\'EOF\'\n[auto] add login [US-F-001]\nEOF\n)"')" = "PASS" ]
  [ "$(run_guard $'git commit -m "$(cat <<\'EOF\'\n[auto] add login\nEOF\n)"')" = "BLOCK" ]
}

@test "v4.29.2 오탐: heredoc 본문의 git commit -n 은 데이터" {
  [ "$(run_guard $'cat > notes.md <<\'EOF\'\ngit commit -n -m x\nEOF')" = "PASS" ]
  [ "$(run_guard $'cat > notes.md <<-EOF\n\tgit push --no-verify\n\tEOF\ngit status')" = "PASS" ]
}

@test "v4.29.2 오탐: -m 값에 붙은 n 과 값 자리의 플래그 모양은 통과" {
  [ "$(run_guard 'git commit -minit')" = "PASS" ]
  [ "$(run_guard 'git commit -am "init"')" = "PASS" ]
  [ "$(run_guard 'git commit -m --no-verify')" = "PASS" ]
  [ "$(run_guard 'git commit -m x -- -n')" = "PASS" ]
  [ "$(run_guard 'git commit -S -n -m x')" = "BLOCK" ]
}

@test "v4.29.2 오탐: 여러 줄 메시지의 줄이 u- 로 시작해도 통과" {
  [ "$(run_guard $'git commit -m "fix:\nu-turn handling\nq-n note"')" = "PASS" ]
}

@test "v4.29.2 오탐: 산술 확장의 << 는 heredoc 이 아니다" {
  [ "$(run_guard 'echo $((1<<2)); git status')" = "PASS" ]
  [ "$(run_guard $'echo $((1<<2))\ngit commit -n -m x')" = "BLOCK" ]
}

# 사전 필터는 따옴표만 지웠다. $'…' 와 $"…" 의 $ 가 g, i, t 사이에 남아 분석기를 아예 건너뛰었다
@test "v4.29.3 틈: \$'…' 와 \$\"…\" 로 쪼갠 git 도 차단" {
  [ "$(run_guard "g\$'i't commit -n -m x")" = "BLOCK" ]
  [ "$(run_guard 'g$"i"t commit --no-verify -m x')" = "BLOCK" ]
  [ "$(run_guard "g\$''it push --no-verify")" = "BLOCK" ]
  [ "$(run_guard "gi\$'t' commit -n -m x")" = "BLOCK" ]
}

@test "v4.29.3 오탐: 큰따옴표 안의 \$' 는 글자 그대로라 통과" {
  [ "$(run_guard $'echo "g$\'i\'t commit -n"')" = "PASS" ]
}

# 명령 자리의 낱말이 실행 때 정해지면 분석기는 그 명령을 몰라 그냥 넘겼다
@test "v4.29.3 틈: 명령 자리의 낱말이 실행 때 정해져도 뒤의 git 인자를 본다" {
  [ "$(run_guard '"$GIT" commit --no-verify -m x')" = "BLOCK" ]
  [ "$(run_guard '$(which git) commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard 'g$()it commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard 'g``it commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard '"$SHELL" -c "git commit -n -m x"')" = "BLOCK" ]
  [ "$(run_guard 'sudo "$GIT" push --no-verify')" = "BLOCK" ]
}

@test "v4.29.3 틈: 값이 비는 낱말 뒤의 git 도 명령이다" {
  [ "$(run_guard '$(echo) git commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard '$EMPTY git commit -n -m x')" = "BLOCK" ]
}

@test "v4.29.3 오탐: 실행 때 정해지는 명령의 보통 쓰임은 통과" {
  [ "$(run_guard '"$PY" x.py')" = "PASS" ]
  [ "$(run_guard '$EDITOR notes.txt')" = "PASS" ]
  [ "$(run_guard '"$PY" -m pip install -U x')" = "PASS" ]
  [ "$(run_guard '"$PY" -c "print(1)"')" = "PASS" ]
  [ "$(run_guard '$(npm bin)/eslint --fix src')" = "PASS" ]
  [ "$(run_guard 'echo "$(date)" && git status')" = "PASS" ]
}

@test "v4.29.3 비용: 실행 때 정해지는 명령 뒤 인자에 git commit -n 을 적으면 막는다" {
  # 감싸는 명령(sudo, env 등)과 같은 규칙이다. 값이 빈 낱말 뒤의 git 을 놓치지 않으려고 받아들인 비용이다
  [ "$(run_guard '"$PY" tool.py git commit -n -m x')" = "BLOCK" ]
}

# $'…' 에 백슬래시가 있으면 값을 모른다고 보고 넘겼다
@test "v4.29.3 틈: \$'…' 이스케이프로 만든 git, 하위 명령, 플래그도 차단" {
  [ "$(run_guard "g\$'\\x69't commit -n -m x")" = "BLOCK" ]
  [ "$(run_guard "git commit \$'-\\x6e' -m x")" = "BLOCK" ]
  [ "$(run_guard "git com\$'\\x6d'it -n -m x")" = "BLOCK" ]
  [ "$(run_guard "git \$'\\x63ommit' --no-verify -m x")" = "BLOCK" ]
  [ "$(run_guard "bash -c \"g\\\$'i't commit -n -m x\"")" = "BLOCK" ]
}

@test "v4.29.3 틈: 겹마다 떨어진 \$ 와 ' 로 만든 \$'…' 도 필터가 넘긴다" {
  [ "$(run_guard "bash -c \"git com\\\$\"\"'\\x6d'it -n -m x\"")" = "BLOCK" ]
}

@test "v4.29.3 안전: \$'…' 를 풀 때 안의 글자를 실행하지 않는다" {
  cd "$BATS_TEST_TMPDIR"
  run_guard "echo \$'\\'\$(touch m1)\\''" >/dev/null
  run_guard "echo \$'a\\\\'\$(touch m2)'" >/dev/null
  run_guard "echo \$'\\x41\$(touch m3)" >/dev/null
  run_guard "git commit -m \$'\\x41\\\`touch m4\\\`'" >/dev/null
  [ ! -e m1 ]
  [ ! -e m2 ]
  [ ! -e m3 ]
  [ ! -e m4 ]
}

# 셸은 낱말을 읽기 전에 줄 잇기를 지운다. 분석기는 $ 와 연산자 바로 뒤 글자만 보고 판정했다
@test "v4.29.3 틈: 연산자 사이의 줄 잇기를 셸처럼 지운다" {
  [ "$(run_guard $'g$\\\n\'i\'t commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard $'g$\\\n{G} commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard $'g$\\\n(echo)it commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard $'git commit 2>\\\n&1 -n -m x')" = "BLOCK" ]
  [ "$(run_guard $'git commit &\\\n> /dev/null -n -m x')" = "BLOCK" ]
  [ "$(run_guard $'git commit >\\\n| out -n -m x')" = "BLOCK" ]
  [ "$(run_guard $'bash <\\\n<\\\n< \'git commit -n -m x\'')" = "BLOCK" ]
}

@test "v4.29.3 오탐: 줄 잇기로 나눈 << 도 heredoc 이라 본문은 데이터" {
  [ "$(run_guard $'cat <\\\n<EOF\ngit commit -n -m x\nEOF')" = "PASS" ]
}

@test "v4.29.3 회귀: 겹마다 떨어진 줄 잇기로 나눈 commit 도 필터가 넘긴다" {
  [ "$(run_guard $'bash -c \'git com\\\'"\n"\'mit -n -m x\'')" = "BLOCK" ]
  [ "$(run_guard $'bash -c \'git pu\\\'"\n"\'sh --no-verify\'')" = "BLOCK" ]
}

@test "v4.29.3 회귀: <<- 본문의 줄 앞 탭을 빼고 줄 잇기로 이은 commit 도 필터가 넘긴다" {
  # 구분자를 인용하면 bash 는 본문의 줄 잇기를 그대로 두고 줄 앞 탭만 뺀다. 본문을 읽는 bash 가 com 과 mit 을 잇는다
  [ "$(run_guard $'bash <<-\'EOF\'\n\tgit com\\\n\tmit -n -m x\nEOF')" = "BLOCK" ]
}

# 아래 세 틈은 무작위로 숨긴 명령을 실제 bash 로 돌려 찾았다
@test "v4.29.3 틈: eval 은 끝에 빈칸을 붙이지 않는다. 마지막 줄이 heredoc 구분자다" {
  [ "$(run_guard $'eval "bash <<-\'EOF\'\n\tgit com\\\\\n\tmit -n -m x\n\tEOF"')" = "BLOCK" ]
}

@test "v4.29.3 틈: 끝 구분자가 없는 heredoc 은 남은 글 전체가 본문이다" {
  [ "$(run_guard $'bash <<-\'EOF\'\n\tgit com\\\n\tmit -n -m x')" = "BLOCK" ]
}

@test "v4.29.3 틈: 셸은 스크립트 이름을 PATH 에서 찾는다. git 이 스크립트면 실행된다" {
  [ "$(run_guard 'bash git commit -n -m x')" = "BLOCK" ]
  [ "$(run_guard 'sh /usr/bin/git push --no-verify')" = "BLOCK" ]
}

@test "v4.29.3 오탐: 이름이 git 이 아닌 스크립트의 인자는 보지 않는다" {
  [ "$(run_guard 'bash ./scripts/push.sh')" = "PASS" ]
  [ "$(run_guard 'sh git-push.sh --no-verify')" = "PASS" ]
}
