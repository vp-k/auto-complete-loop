#!/usr/bin/env bats
# memory-hooks.bats — 결정 로그의 컨텍스트 주입 (pre-compact / session-start)

load test_helper

PRE_COMPACT="$SCRIPT_DIR/../hooks/pre-compact.sh"
SESSION_START="$SCRIPT_DIR/../hooks/session-start.sh"

setup() { setup_temp_dir; }
teardown() { teardown_temp_dir; }

# progress 파일이 있으면 그 runId를 레코드에 박는다 (record-decision과 같은 형상).
# 주입 훅은 이번 run의 결정만 보여주므로, runId가 다르면 의도적으로 걸러진다.
_seed_decisions() {
  mkdir -p .claude
  local i rid="" pf
  for pf in .claude-*progress*.json; do
    [[ -f "$pf" ]] || continue
    rid=$(jq -r '.runId // empty' "$pf" 2>/dev/null || echo "")
    [[ -n "$rid" ]] && break
  done
  for i in 1 2 3 4 5 6; do
    printf '{"id":"D-000%s","ts":"t","phase":"","iteration":1,"kind":"decision","runId":"%s","what":"결정 %s","why":"사유 %s","alternatives":[],"reversible":"yes","scope":"planning","source":"adr"}\n' "$i" "$rid" "$i" "$i"
  done > .claude/acl-decisions.jsonl
}

# ─── pre-compact ───

@test "pre-compact: 최근 결정 5건을 요약 보존 지시와 함께 출력한다" {
  run_gate init --template full-auto "test" "req"
  _seed_decisions
  run bash "$PRE_COMPACT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Recent Decisions (최근 5건"* ]]
  [[ "$output" == *"요약에 반드시 보존할 것"* ]]
  # 6건 중 마지막 5건만 (D-0001은 잘려나간다)
  [[ "$output" == *"D-0006"* ]]
  [[ "$output" == *"D-0002"* ]]
  [[ "$output" != *"D-0001 "* ]]
  # 컴팩션 뒤 복구는 결정 로그 전체가 아니라 최근 목록 명령으로 안내한다 (v4.31.0)
  [[ "$output" == *"record-decision --list --last 20"* ]]
}

@test "pre-compact: 결정 로그가 없으면 섹션을 출력하지 않고 정상 종료" {
  run_gate init --template full-auto "test" "req"
  run bash "$PRE_COMPACT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"Recent Decisions"* ]]
}

@test "pre-compact: 손상된 결정 로그에도 죽지 않는다" {
  run_gate init --template full-auto "test" "req"
  mkdir -p .claude
  printf 'not json\n' > .claude/acl-decisions.jsonl
  run bash "$PRE_COMPACT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PreCompact 컨텍스트 요약"* ]]
}

# ─── session-start ───

@test "session-start: 최근 결정 건수와 마지막 결정을 관찰 라인으로 주입한다" {
  _seed_decisions
  run bash "$SESSION_START"
  [ "$status" -eq 0 ]
  ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext')
  [[ "$ctx" == *"최근 결정 6건"* ]]
  [[ "$ctx" == *"D-0006"* ]]
  [[ "$ctx" == *"record-decision --list"* ]]
}

@test "session-start: 결정 로그가 없으면 결정 라인을 주입하지 않는다" {
  run bash "$SESSION_START"
  [ "$status" -eq 0 ]
  ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext // ""')
  [[ "$ctx" != *"최근 결정"* ]]
}

@test "session-start: 손상된 결정 로그에도 죽지 않는다" {
  mkdir -p .claude
  printf 'not json\n' > .claude/acl-decisions.jsonl
  run bash "$SESSION_START"
  [ "$status" -eq 0 ]
}

# ─── 실행 격리(runId): 이전 run의 결정은 주입되지 않는다 ───

@test "pre-compact: 이전 run의 결정은 주입하지 않는다" {
  run_gate init --template full-auto "test" "req"
  _seed_decisions
  # progress의 runId를 새 값으로 바꾸면 = 새 run이 시작된 상태
  jq '.runId = "run-20260101T000000Z-cafebabe"' .claude-full-auto-progress.json > t \
    && mv t .claude-full-auto-progress.json
  run bash "$PRE_COMPACT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"D-0006"* ]]
  [[ "$output" != *"Recent Decisions"* ]]
}

@test "session-start: 이전 run의 결정은 건수에 잡히지 않는다" {
  run_gate init --template full-auto "test" "req"
  _seed_decisions
  jq '.runId = "run-20260101T000000Z-cafebabe"' .claude-full-auto-progress.json > t \
    && mv t .claude-full-auto-progress.json
  run bash "$SESSION_START"
  [ "$status" -eq 0 ]
  ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext // ""')
  [[ "$ctx" != *"최근 결정"* ]]
}

@test "pre-compact: 뒤집힌 결정에는 표시를 붙여 요약이 옛 결정을 이어받지 않게 한다" {
  run_gate init --template full-auto "test" "req"
  run_gate record-decision --progress-file .claude-full-auto-progress.json \
    --what "캐시를 Redis로 결정" --why "세션 스토어 없이 수평 확장해야 한다는 전제에서 고른 선택"
  run_gate record-decision --progress-file .claude-full-auto-progress.json \
    --what "캐시를 인메모리 LRU로 변경" --why "단일 인스턴스 배포로 확정되어 외부 의존을 없앤다" \
    --supersedes D-0001
  run bash "$PRE_COMPACT"
  [ "$status" -eq 0 ]
  local summary="$output"
  printf '%s\n' "$summary" | grep -qE '^  - D-0001 \[superseded by D-0002\] '
  printf '%s\n' "$summary" | grep -qE '^  - D-0002 \(supersedes D-0001\) '
  # 요약을 읽는 모델에게 표시의 뜻을 알려준다
  [[ "$summary" == *"superseded by"*"이어받지 말 것"* ]]
}
