#!/usr/bin/env bats
# context-cap.bats — 컴팩션 뒤 복구 주입이 커진 진행 파일에서도 살아남는지 (v4.31.0)
#
# 배경: 결정이 쌓여 handoff가 100KB를 넘자 session-start가 그 내용을 jq 인자로 넘기다
#       인자 길이 한도(Windows 약 32KB, Linux 단일 인자 128KB)에 걸려 JSON을 하나도 내지 못했다.
#       그러면 복구 정보와 보고 규칙이 컴팩션 뒤에 통째로 빠진다.
#       Claude Code는 additionalContext가 10,000자를 넘으면 파일로 빼고 앞 2,000자만 보여 준다.
# 그래서 시험은 플랫폼과 무관하게 구조로 확인한다: 유효한 JSON, 상한 안의 길이, 꼭 남아야 할 부분.

load test_helper

SS_HOOK="$SCRIPT_DIR/../hooks/session-start.sh"
PC_HOOK="$SCRIPT_DIR/../hooks/pre-compact.sh"
STOP_HOOK="$SCRIPT_DIR/../hooks/stop-hook.sh"
CTX_CAP=9500

setup() { setup_temp_dir; }
teardown() { teardown_temp_dir; }

# 실제 실행 규모를 흉내 낸 진행 파일: 결정 127건(약 115KB), 긴 handoff 필드, phase_2 진행 중.
_big_progress() {
  local f="${1:-.claude-full-auto-progress.json}"
  mkdir -p .claude
  jq -n '
    ("가나다라마바사아자차카타파하 " * 20) as $t
    | {schemaVersion: 7, status: "in_progress", runId: "run-x", projectName: "fx",
       currentPhase: "phase_2",
       steps: [ {name:"phase_0",status:"completed"}, {name:"phase_1",status:"completed"},
                {name:"phase_2",status:"in_progress"}, {name:"phase_3",status:"pending"} ],
       phases: {phase_2: {status:"in_progress", currentDocument:"ledger.md",
         documents: [ {name:"ledger.md",status:"in_progress",acceptanceCriteria:[]} ]}},
       dod: {build:{checked:true}, tests:{checked:false}},
       handoff: {lastIteration: 145, currentPhase: "phase_2",
         completedInThisIteration: ("완료 " + ($t * 2)),
         nextSteps: ("NEXT-MARK " + ($t * 3)),
         warnings: ("경고 " + $t),
         currentApproach: ("접근 " + $t),
         keyDecisions: [ range(1;128) | "D-\(. + 10000 | tostring | .[1:]): 결정 \(.) — \($t)" ] } }
  ' > "$f"
}

# 컨텍스트 문자열 길이는 jq length(코드포인트)로 잰다. 한글 1자 = 1.
_ctx_len() { printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext | length'; }
_ctx() { printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext'; }

# ─── session-start ───

@test "session-start: 결정 127건짜리 진행 파일에서도 유효한 JSON을 내고 상한 안에 든다" {
  _big_progress
  run bash "$SS_HOOK"
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.hookSpecificOutput.additionalContext | type == "string"' >/dev/null
  local n; n=$(_ctx_len)
  [ "$n" -le "$CTX_CAP" ]
  local ctx; ctx=$(_ctx)
  [[ "$ctx" == *"[Auto-Recovery]"* ]]
  [[ "$ctx" == *"NEXT-MARK"* ]]
  [[ "$ctx" == *"[Report Rules]"* ]]
  # 진행 파일 전체를 Read하라고 지시하지 않는다 (100KB가 넘는 파일을 컴팩션마다 다시 읽게 된다)
  [[ "$ctx" != *"Read .claude-full-auto-progress.json"* ]]
  # Windows의 jq는 줄 끝을 CRLF로 쓴다. 주입 본문에 CR이 섞이지 않는다.
  printf '%s' "$output" | jq -e '.hookSpecificOutput.additionalContext | test("\\r") | not' >/dev/null
}

@test "session-start: 교훈이 아주 커도 보고 규칙 끝부분까지 잘리지 않는다" {
  _big_progress
  {
    printf '## LESSON | completion | big\n'
    for i in $(seq 1 400); do printf -- '- 결정 %d 가나다라마바사아자차카타파하 가나다라마바사아자차카타파하\n' "$i"; done
  } > .claude/acl-learnings.local.md
  run bash "$SS_HOOK"
  [ "$status" -eq 0 ]
  local n; n=$(_ctx_len)
  [ "$n" -le "$CTX_CAP" ]
  local ctx last
  ctx=$(_ctx)
  last=$(grep -v '^[[:space:]]*$' "$SCRIPT_DIR/../rules/report-writing-rules.md" | tail -n 1)
  [[ "$ctx" == *"$last"* ]]
  printf '%s' "$output" | jq -e '.hookSpecificOutput.additionalContext | test("\\r") | not' >/dev/null
}

# ─── recover ───

@test "recover: 결정이 127건이어도 최근 5건과 전체 건수만 보인다" {
  _big_progress
  run run_gate recover --progress-file .claude-full-auto-progress.json
  [ "$status" -eq 0 ]
  [[ "$output" == *"D-0127"* ]]
  [[ "$output" == *"D-0123"* ]]
  [[ "$output" != *"D-0122:"* ]]
  [[ "$output" != *"D-0001:"* ]]
  [[ "$output" == *"127"* ]]
  [[ "$output" == *"record-decision --list"* ]]
  local n; n=$(printf '%s' "$output" | jq -Rs 'length')
  [ "$n" -le 6000 ]
}

@test "recover: 긴 handoff 필드는 글자 단위로 잘려 한글이 깨지지 않는다" {
  _big_progress
  run run_gate recover --progress-file .claude-full-auto-progress.json
  [ "$status" -eq 0 ]
  [[ "$output" == *"생략"* ]]
  # 잘못 자른 멀티바이트는 jq가 U+FFFD로 바꾼다. 하나도 없어야 한다.
  local bad; bad=$(printf '%s' "$output" | jq -Rr . | grep -c $'\xef\xbf\xbd' || true)
  [ "$bad" -eq 0 ]
}

@test "recover: 큰 진행 파일에서 jq를 세 번 넘게 띄우지 않는다" {
  _big_progress
  local real_jq; real_jq=$(command -v jq)
  mkdir -p shim
  printf '#!/usr/bin/env bash\necho x >> "%s/jq-calls.log"\nexec "%s" "$@"\n' "$TEST_DIR" "$real_jq" > shim/jq
  chmod +x shim/jq
  run env PATH="$TEST_DIR/shim:$PATH" bash "$SCRIPT_DIR/shared-gate.sh" recover --progress-file .claude-full-auto-progress.json
  [ "$status" -eq 0 ]
  local calls; calls=$(wc -l < jq-calls.log | tr -d ' ')
  echo "jq calls: $calls"
  [ "$calls" -le 3 ]
}

# ─── pre-compact ───

@test "pre-compact: 긴 handoff 필드도 상한 안에서 출력하고 큰 파일 통째 읽기를 지시하지 않는다" {
  _big_progress
  jq '.handoff.nextSteps = ("NEXT-MARK " + ("가나다라마바사 " * 2500))' .claude-full-auto-progress.json > p.tmp
  mv p.tmp .claude-full-auto-progress.json
  run bash "$PC_HOOK"
  [ "$status" -eq 0 ]
  [[ "$output" == *"NEXT-MARK"* ]]
  local n; n=$(printf '%s' "$output" | jq -Rs 'length')
  [ "$n" -le 4000 ]
  [[ "$output" != *"acl-decisions.jsonl을 먼저 읽어"* ]]
}

# ─── stop-hook: 출력 실패는 곧 루프 종료(fail-open)다 ───

@test "stop-hook: 140KB 루프 프롬프트에서도 block JSON을 낸다" {
  mkdir -p .claude
  {
    printf -- '---\niteration: 1\nmax_iterations: 50\ncompletion_promise: PLAN_COMPLETE\nprogress_file: .claude-plan-progress.json\n---\n\n'
    for i in $(seq 1 2600); do printf '요구사항 %d 가나다라마바사아자차카타파하\n' "$i"; done
  } > .claude/ralph-loop.local.md
  [ "$(wc -c < .claude/ralph-loop.local.md)" -gt 140000 ]
  printf '%s\n' '{"schemaVersion":8,"documents":[{"name":"d1","status":"in_progress"}],"handoff":{"lastIteration":1,"nextSteps":"n"}}' > .claude-plan-progress.json
  printf '%s\n' '{"role":"assistant","message":{"content":[{"type":"text","text":"진행 중"}]}}' > transcript.jsonl
  printf '{"transcript_path":"%s/transcript.jsonl"}' "$TEST_DIR" > hook-input.json
  run bash -c "cd '$TEST_DIR' && bash '$STOP_HOOK' < hook-input.json 2>err.log"
  cat err.log
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.decision == "block" and (.reason | test("요구사항 2600"))' >/dev/null
}

# 루프 파일의 프롬프트는 init 때 한 번 써지고 반복마다 그대로 다시 주입된다.
# 4.31.0 전에 만든 루프 파일은 진행 파일을 통째로 읽으라는 두 줄을 계속 싣는다.
# stop-hook이 그 파일을 고치지 않고, 다시 주입할 때만 새 안내로 바꾼다.
@test "stop-hook: 예전 루프 파일의 진행 파일 통째 읽기 지시를 재주입 때 바꾼다" {
  mkdir -p .claude
  {
    printf -- '---\niteration: 1\nmax_iterations: 50\ncompletion_promise: PLAN_COMPLETE\nprogress_file: .claude-plan-progress.json\n---\n\n'
    printf '이전 작업을 이어서 진행합니다.\n'
    printf '`.claude-plan-progress.json`을 읽고 상태를 확인하세요.\n'
    printf '특히 `handoff` 필드를 먼저 읽어 이전 iteration의 맥락을 복구하세요.\n\n'
    printf '1. completed 단계는 건너뛰세요\n'
  } > .claude/ralph-loop.local.md
  local before; before=$(cat .claude/ralph-loop.local.md)
  printf '%s\n' '{"schemaVersion":8,"documents":[{"name":"d1","status":"in_progress"}],"handoff":{"lastIteration":1,"nextSteps":"n"}}' > .claude-plan-progress.json
  printf '%s\n' '{"role":"assistant","message":{"content":[{"type":"text","text":"진행 중"}]}}' > transcript.jsonl
  printf '{"transcript_path":"%s/transcript.jsonl"}' "$TEST_DIR" > hook-input.json
  run bash -c "cd '$TEST_DIR' && bash '$STOP_HOOK' < hook-input.json 2>err.log"
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.decision == "block"' >/dev/null
  printf '%s' "$output" | jq -e '.reason | test("을 읽고 상태를 확인하세요") | not' >/dev/null
  printf '%s' "$output" | jq -e '.reason | test("통째로 Read하지 마세요")' >/dev/null
  printf '%s' "$output" | jq -e '.reason | test("completed 단계는 건너뛰세요")' >/dev/null
  # 루프 파일 본문은 그대로다. iteration 줄만 stop-hook이 올린다.
  local after; after=$(cat .claude/ralph-loop.local.md)
  [[ "$after" == *'`.claude-plan-progress.json`을 읽고 상태를 확인하세요.'* ]]
  [[ "${before#*---*---}" == "${after#*---*---}" ]]
}

@test "stop-hook: 루프 밖 종료 경고도 140KB nextSteps에서 block JSON을 낸다" {
  jq -n '{schemaVersion:8, status:"in_progress", currentPhase:"phase_2",
          handoff:{nextSteps: ("NEXT-MARK " + ("가나다라마바사아자차카타파하 " * 10000))}}' > .claude-full-auto-progress.json
  printf '{"transcript_path":"%s/none.jsonl"}' "$TEST_DIR" > hook-input.json
  run bash -c "cd '$TEST_DIR' && bash '$STOP_HOOK' < hook-input.json 2>err.log"
  cat err.log
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.decision == "block" and (.reason | test("NEXT-MARK"))' >/dev/null
  local n; n=$(printf '%s' "$output" | jq -r '.reason | length')
  [ "$n" -le 3000 ]
}

@test "stop-hook: 완주 교훈은 결정을 최근 몇 건만 담아 다음 세션 주입이 커지지 않는다" {
  mkdir -p .claude
  cat > .claude/ralph-loop.local.md <<'EOF'
---
iteration: 1
max_iterations: 50
completion_promise: PLAN_COMPLETE
progress_file: .claude-plan-progress.json
---

작업 프롬프트 본문
EOF
  printf '%s\n' '{"role":"assistant","message":{"content":[{"type":"text","text":"완료 <promise>PLAN_COMPLETE</promise>"}]}}' > transcript.jsonl
  printf '{"transcript_path":"%s/transcript.jsonl"}' "$TEST_DIR" > hook-input.json
  jq -n '("가나다라마바사아자차카타파하 " * 20) as $t
    | {schemaVersion:8, documents:[{name:"d1",status:"completed"}],
       dod:{k:{checked:true,evidence:"e"}},
       handoff:{lastIteration:1, nextSteps:"n", warnings:"",
                keyDecisions:[ range(1;128) | "D-\(. + 10000 | tostring | .[1:]): 결정 \(.) — \($t)" ]}}' > .claude-plan-progress.json
  printf '%s\n' '{}' > .claude-verification.json
  run bash -c "cd '$TEST_DIR' && bash '$STOP_HOOK' < hook-input.json"
  [[ "$output" == *"Promise verified"* ]]
  [ -f .claude/acl-learnings.local.md ]
  grep -q "D-0127" .claude/acl-learnings.local.md
  run grep -q "D-0001:" .claude/acl-learnings.local.md
  [ "$status" -ne 0 ]
  local n; n=$(jq -Rs 'length' .claude/acl-learnings.local.md)
  [ "$n" -le 3000 ]
  # Windows의 jq는 줄 끝을 CRLF로 쓴다. 교훈 칸 끝에 CR이 붙으면 다음 세션 주입과 중복 검사가 어긋난다.
  # Git Bash에서 run grep -q 로 CR을 찾으면 CR이 있어도 상태가 1이었다. 원인은 확인하지 못했다.
  # 그래서 셸 안에서 비교한다.
  local body; body=$(< .claude/acl-learnings.local.md)
  [[ "$body" != *$'\r'* ]]
}

# ─── 인자 길이 한도: record-error ───
# 오류 메시지는 jq 인자로 두 번 넘어간다. Windows 명령줄은 약 32K자에서 끊긴다.
# 넘으면 jq가 뜨지 못해 errorHistory가 그대로 남고, 같은 오류가 반복돼도 카운터가 오르지 않는다.
@test "record-error: 아주 긴 메시지도 기록하고 같은 오류면 카운터를 올린다" {
  run_gate init --template full-auto "test" "req"
  local big
  printf -v big '%*s' 20000 ''
  big="빌드 실패 ${big// /가}"
  run run_gate record-error --file src/a.ts --type build --msg "$big" --progress-file .claude-full-auto-progress.json
  [ "$status" -eq 0 ]
  run run_gate record-error --file src/a.ts --type build --msg "$big" --progress-file .claude-full-auto-progress.json
  [ "$status" -eq 0 ]
  [ "$(jq '.errorHistory.currentError.count' .claude-full-auto-progress.json)" = "2" ]
  # 저장 값은 글자 단위로 잘리고 앞부분은 그대로 남는다
  local len
  len=$(jq '.errorHistory.currentError.message | length' .claude-full-auto-progress.json)
  [ "$len" -le 2100 ]
  [[ "$(jq -r '.errorHistory.currentError.message' .claude-full-auto-progress.json)" == "빌드 실패 가가"* ]]
}

# 같은 오류 판별 값은 앞 100자다. 예전에는 100바이트에서 잘라 한글 글자를 갈랐고,
# 저장된 값과 다음 기록의 값이 늘 달라 카운터가 1에 머물렀다. 플랫폼과 무관한 버그다.
@test "record-error: 한글 34자가 넘는 같은 오류가 반복되면 카운터를 올린다" {
  run_gate init --template full-auto "test" "req"
  # 앞 14바이트 뒤에 3바이트 글자가 이어져 100바이트 경계가 글자 중간에 온다
  local m="빌드 실패 가가가가가가가가가가가가가가가가가가가가가가가가가가가가가가가가가가가가가가가가"
  run_gate record-error --file src/a.ts --type build --msg "$m" --progress-file .claude-full-auto-progress.json
  run_gate record-error --file src/a.ts --type build --msg "$m" --progress-file .claude-full-auto-progress.json
  [ "$(jq '.errorHistory.currentError.count' .claude-full-auto-progress.json)" = "2" ]
}

# Windows의 jq는 줄 끝을 CRLF로 쓴다. 저장한 판별 값을 다시 읽으면 줄마다 CR이 붙는다.
# 새로 만든 값과 개수가 달라지면 같은 오류가 반복돼도 카운터가 1에 머문다.
@test "record-error: 여러 줄 오류가 반복되면 카운터를 올린다" {
  run_gate init --template full-auto "test" "req"
  local m=$'Build failed\nsrc/a.ts: error TS2322\nType string is not assignable'
  run_gate record-error --file src/a.ts --type build --msg "$m" --progress-file .claude-full-auto-progress.json
  run_gate record-error --file src/a.ts --type build --msg "$m" --progress-file .claude-full-auto-progress.json
  [ "$(jq '.errorHistory.currentError.count' .claude-full-auto-progress.json)" = "2" ]
  # 저장 값에 CR이 들어가지 않는다
  jq -e '.errorHistory.currentError.msgNormalized | test("\\r") | not' .claude-full-auto-progress.json >/dev/null
  # 세 번째 반복에서 L0 예산 3회를 다 써서 L1로 올라간다. 종료 코드 1이 그 신호다.
  run run_gate record-error --file src/a.ts --type build --msg "$m" --progress-file .claude-full-auto-progress.json
  [ "$status" -eq 1 ]
  [ "$(jq -r '.errorHistory.escalationLevel' .claude-full-auto-progress.json)" = "L1" ]
}

# ─── 모델에게 보이는 명령의 경로 ───
# 모델의 Bash 도구에는 CLAUDE_PLUGIN_ROOT가 없다. 문자 그대로 넘기면 명령이 경로를 찾지 못한다.
_assert_real_gate_path() {
  local text="$1" p
  [[ "$text" != *'${CLAUDE_PLUGIN_ROOT}'* ]]
  p=$(printf '%s' "$text" | grep -o 'bash "[^"]*shared-gate\.sh"' | head -1 | sed 's/^bash "//; s/"$//')
  [ -n "$p" ]
  [ -f "$p" ]
}

@test "session-start: 결정 조회 명령은 실제 shared-gate.sh 경로를 쓴다" {
  run_gate init --template full-auto "test" "req"
  local rid; rid=$(jq -r '.runId' .claude-full-auto-progress.json)
  mkdir -p .claude
  printf '{"id":"D-0001","iteration":1,"kind":"decision","runId":"%s","what":"w","why":"y"}\n' "$rid" > .claude/acl-decisions.jsonl
  run bash "$SS_HOOK"
  [ "$status" -eq 0 ]
  _assert_real_gate_path "$(_ctx)"
}

@test "stop-hook: 마감 누락 안내 명령은 실제 shared-gate.sh 경로를 쓴다" {
  mkdir -p .claude
  cat > .claude/ralph-loop.local.md <<'EOR'
---
iteration: 2
max_iterations: 50
completion_promise: PLAN_COMPLETE
progress_file: .claude-plan-progress.json
---

작업 프롬프트 본문
EOR
  printf '%s\n' '{"schemaVersion":8,"decisionLog":{"enabled":true},"documents":[{"name":"d1","status":"in_progress"}],"handoff":{"lastIteration":0,"nextSteps":"n"}}' > .claude-plan-progress.json
  printf '%s\n' '{"role":"assistant","message":{"content":[{"type":"text","text":"진행 중"}]}}' > transcript.jsonl
  printf '{"transcript_path":"%s/transcript.jsonl"}' "$TEST_DIR" > hook-input.json
  run bash -c "cd '$TEST_DIR' && bash '$STOP_HOOK' < hook-input.json"
  [ "$status" -eq 0 ]
  local reason; reason=$(printf '%s' "$output" | jq -r '.reason')
  [[ "$reason" == *"마감 누락"* ]]
  _assert_real_gate_path "$reason"
}
