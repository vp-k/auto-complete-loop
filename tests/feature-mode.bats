#!/usr/bin/env bats
# feature-mode.bats — 기능 단위 기획(planningMode=feature, v4.31.0) 계약 고정
#
# 새 실행은 기획 단계에서 PRD, 인수 테스트, SPEC만 쓰고 기능 문서는 Phase 2에서 기능마다 쓴다.
# 기능 문서는 그 기능을 구현하기 전에 feature-spec-freeze로 동결한다.
# 여기서 고정하는 계약:
#   (1) init full-auto는 planningMode=feature, --start-phase 2 이상은 docs(기존 흐름)
#   (2) feature-spec-freeze: manifest 필요, docs/features/*.md만, 줄 수 상한, 더러운 작업 트리 거부,
#       같은 해시는 그대로 통과, 다른 해시는 승인 재동결로만
#   (3) 동결된 기능 문서는 protect-files-guard가 막고, unlock 중에는 허용
#   (4) acceptance-gate가 기능 문서 해시를 대조하고, feature 모드에서는 완료 기능의 동결을 요구
#   (5) 승인 재동결이 기능 문서 해시를 다시 계산해 보존
#   (6) planningMode가 없는 기존 progress는 결과가 바뀌지 않는다
#   (7) handoff-update는 --completed가 없으면 git 커밋 제목으로 채운다
#   (8) recover는 feature 모드의 다음 기능에 대해 기능 문서 동결을 먼저 안내한다
#   (9) 모드는 manifest에 동결되고, 무승인 재동결은 기능 문서 항목을 바꾸거나 빼지 않으며,
#       가드는 . 과 .. 이 섞인 경로도 막는다. 진행 중 실행의 --start-phase 2는 feature를 유지한다

load test_helper

PLUGIN_ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)"
GUARD_HOOK="$PLUGIN_ROOT/hooks/protect-files-guard.sh"

PF=".claude-full-auto-progress.json"
MANIFEST="tests/acceptance/.manifest.json"
FSPEC="docs/features/auth.md"

_git() { git -c user.email=t@example.invalid -c user.name=t -c core.autocrlf=false "$@"; }

setup() {
  setup_temp_dir
  _git init -q .
  printf '{}\n' > .claude-plan-progress.json
  mkdir -p tests/acceptance .claude docs/features
  cat > tests/acceptance/run.sh <<'EOF'
#!/bin/sh
echo "ACCEPTANCE_RESULT: total=1 passed=1 failed=0"
exit 0
EOF
  printf '# t1\n' > tests/acceptance/t1.sh
  printf '## Success Criteria\n- SC-1: 기준\n' > SPEC.md
  run_gate acceptance-freeze --progress-file .claude-plan-progress.json >/dev/null
  printf '# auth\n## 모듈 구성\n- a\n' > "$FSPEC"
  _git add -A && _git commit -qm "chore: plan"
}
teardown() { teardown_temp_dir; }

_phase2_progress() {  # $1 = planningMode 값 (빈 문자열이면 필드 없음), $2 = 기능 문서 상태
  jq -n --arg m "$1" --arg st "${2:-pending}" '
    {currentPhase:"phase_2", steps:[{name:"phase_0",status:"completed"},{name:"phase_2",status:"in_progress"}],
     phases:{phase_2:{status:"in_progress", documents:[{name:"features/auth.md", status:$st}]}}}
    + (if $m == "" then {} else {planningMode:$m} end)' > "$PF"
}

guard() {
  local out
  out=$(jq -n --arg p "$1" '{tool_input:{file_path:$p}}' | bash "$GUARD_HOOK" 2>/dev/null || true)
  if printf '%s' "$out" | grep -q '"decision": *"block"'; then echo "BLOCK"
  elif printf '%s' "$out" | grep -q 'systemMessage'; then echo "WARN"
  else echo "PASS"; fi
}

# ─── (1) 모드 플래그 ───

@test "init full-auto: planningMode=feature" {
  rm -f "$PF"
  run_gate init --template full-auto "t" "req" --progress-file "$PF" >/dev/null
  [ "$(jq -r '.planningMode' "$PF" | tr -d '\r')" = "feature" ]
}

@test "skip-phases 2: 기존 문서로 시작하므로 planningMode=docs" {
  rm -f "$PF"
  run_gate init --template full-auto "t" "req" --progress-file "$PF" >/dev/null
  run_gate skip-phases 2 --progress-file "$PF" >/dev/null
  [ "$(jq -r '.planningMode' "$PF" | tr -d '\r')" = "docs" ]
}

@test "skip-phases 1: 기획 문서를 새로 쓰므로 planningMode=feature 유지" {
  rm -f "$PF"
  run_gate init --template full-auto "t" "req" --progress-file "$PF" >/dev/null
  run_gate skip-phases 1 --progress-file "$PF" >/dev/null
  [ "$(jq -r '.planningMode' "$PF" | tr -d '\r')" = "feature" ]
}

# ─── (2) feature-spec-freeze ───

@test "feature-spec-freeze: 해시를 manifest.featureSpecs에 기록" {
  run run_gate feature-spec-freeze --file "$FSPEC"
  [ "$status" -eq 0 ]
  local h; h=$(jq -r --arg k "$FSPEC" '.featureSpecs[$k].hash // ""' "$MANIFEST" | tr -d '\r')
  [ -n "$h" ]
  [ "$(jq -r '.specFile.path' "$MANIFEST" | tr -d '\r')" = "SPEC.md" ]
}

@test "feature-spec-freeze: 같은 내용이면 다시 불러도 통과" {
  run_gate feature-spec-freeze --file "$FSPEC" >/dev/null
  run run_gate feature-spec-freeze --file "$FSPEC"
  [ "$status" -eq 0 ]
}

@test "feature-spec-freeze: 동결 뒤 내용이 바뀌면 거부하고 해시를 유지" {
  run_gate feature-spec-freeze --file "$FSPEC" >/dev/null
  local before; before=$(jq -r --arg k "$FSPEC" '.featureSpecs[$k].hash' "$MANIFEST")
  _git add -A && _git commit -qm "chore: freeze"
  printf -- '- 바뀐 줄\n' >> "$FSPEC"
  _git add -A && _git commit -qm "docs: edit"
  run run_gate feature-spec-freeze --file "$FSPEC"
  [ "$status" -ne 0 ]
  [[ "$output" == *"acceptance-unlock"* ]]
  [ "$(jq -r --arg k "$FSPEC" '.featureSpecs[$k].hash' "$MANIFEST")" = "$before" ]
}

@test "feature-spec-freeze: manifest가 없으면 거부" {
  rm -f "$MANIFEST"
  run run_gate feature-spec-freeze --file "$FSPEC"
  [ "$status" -ne 0 ]
}

@test "feature-spec-freeze: docs/features 밖의 파일은 거부" {
  printf '# x\n' > docs/other.md
  _git add -A && _git commit -qm "x"
  run run_gate feature-spec-freeze --file docs/other.md
  [ "$status" -ne 0 ]
}

@test "feature-spec-freeze: 줄 수 상한을 넘으면 거부" {
  seq 1 300 | sed 's/^/- /' >> "$FSPEC"
  _git add -A && _git commit -qm "big"
  run run_gate feature-spec-freeze --file "$FSPEC"
  [ "$status" -ne 0 ]
  [[ "$output" == *"250"* ]]
  [ "$(jq -r '.featureSpecs // {} | length' "$MANIFEST" | tr -d '\r')" = "0" ]
}

@test "feature-spec-freeze: 대상 밖에 커밋 안 된 변경이 있으면 거부" {
  printf 'x\n' > src.js
  run run_gate feature-spec-freeze --file "$FSPEC"
  [ "$status" -ne 0 ]
  [[ "$output" == *"src.js"* ]]
}

@test "feature-spec-freeze: 대상 문서와 .claude 파일만 바뀐 상태는 허용" {
  printf -- '- 추가\n' >> "$FSPEC"
  printf '{}\n' > .claude-full-auto-progress.json
  printf '{}\n' > .claude/x.json
  run run_gate feature-spec-freeze --file "$FSPEC"
  [ "$status" -eq 0 ]
}

# ─── (3) 가드 ───

@test "guard: 동결된 기능 문서 편집 차단 (상대, 역슬래시 절대, 대소문자 차이)" {
  run_gate feature-spec-freeze --file "$FSPEC" >/dev/null
  [ "$(guard "$FSPEC")" = "BLOCK" ]
  [ "$(guard 'E:\proj\docs\features\auth.md')" = "BLOCK" ]
  [ "$(guard '/e/proj/Docs/Features/AUTH.md')" = "BLOCK" ]
}

@test "guard: 동결 전 기능 문서와 다른 기능 문서는 통과" {
  [ "$(guard "$FSPEC")" = "PASS" ]
  run_gate feature-spec-freeze --file "$FSPEC" >/dev/null
  [ "$(guard docs/features/billing.md)" = "PASS" ]
}

@test "guard: unlock 중에는 동결된 기능 문서 편집 허용" {
  run_gate feature-spec-freeze --file "$FSPEC" >/dev/null
  run_gate acceptance-unlock --approved-by-user --reason "기능 범위 변경" >/dev/null
  [ "$(guard "$FSPEC")" = "WARN" ]
}

# ─── (4) acceptance-gate ───

@test "gate: 동결 뒤 바뀐 기능 문서는 FAIL" {
  _phase2_progress feature completed
  run_gate feature-spec-freeze --file "$FSPEC" >/dev/null
  printf -- '- 몰래 바꾼 줄\n' >> "$FSPEC"
  run run_gate acceptance-gate --progress-file "$PF"
  [ "$status" -ne 0 ]
  [[ "$output" == *"$FSPEC"* ]]
}

@test "gate: feature 모드에서 완료 기능의 문서가 동결되지 않았으면 FAIL" {
  _phase2_progress feature completed
  run run_gate acceptance-gate --progress-file "$PF"
  [ "$status" -ne 0 ]
  [[ "$output" == *"feature-spec-freeze"* ]]
}

@test "gate: feature 모드에서 완료 기능이 동결돼 있으면 PASS" {
  _phase2_progress feature completed
  run_gate feature-spec-freeze --file "$FSPEC" >/dev/null
  run run_gate acceptance-gate --progress-file "$PF"
  [ "$status" -eq 0 ]
}

# ─── (5) 승인 재동결 ───

@test "acceptance-freeze 승인 재동결: 기능 문서 항목을 보존하고 해시를 다시 계산" {
  _phase2_progress feature completed
  run_gate feature-spec-freeze --file "$FSPEC" >/dev/null
  local before; before=$(jq -r --arg k "$FSPEC" '.featureSpecs[$k].hash' "$MANIFEST")
  run_gate acceptance-unlock --approved-by-user --reason "기능 범위 변경" >/dev/null
  printf -- '- 승인된 변경\n' >> "$FSPEC"
  run run_gate acceptance-freeze --approved-by-user --progress-file "$PF"
  [ "$status" -eq 0 ]
  local after; after=$(jq -r --arg k "$FSPEC" '.featureSpecs[$k].hash // ""' "$MANIFEST")
  [ -n "$after" ]
  [ "$after" != "$before" ]
  run run_gate acceptance-gate --progress-file "$PF"
  [ "$status" -eq 0 ]
}

# ─── (6) 기존 progress ───

@test "legacy: planningMode가 없으면 기능 문서 동결을 요구하지 않는다" {
  _phase2_progress "" completed
  run run_gate acceptance-gate --progress-file "$PF"
  [ "$status" -eq 0 ]
  [ "$(guard "$FSPEC")" = "PASS" ]
}

# ─── (7) handoff 자동 채움 ───

@test "handoff-update: --completed가 없으면 직전 기록 이후 커밋 제목으로 채운다" {
  _phase2_progress feature pending
  run_gate handoff-update --next-steps "다음" --progress-file "$PF" >/dev/null
  printf 'a\n' > a.txt; _git add a.txt; _git commit -qm "feat: 로그인 API"
  printf 'b\n' > b.txt; _git add b.txt; _git commit -qm "fix: 토큰 만료"
  run_gate handoff-update --next-steps "다음" --progress-file "$PF" >/dev/null
  local c; c=$(jq -r '.handoff.completedInThisIteration' "$PF")
  [[ "$c" == *"feat: 로그인 API"* ]]
  [[ "$c" == *"fix: 토큰 만료"* ]]
  [[ "$c" != *"chore: plan"* ]]
}

@test "handoff-update: --completed를 주면 그 값을 쓴다" {
  _phase2_progress feature pending
  run_gate handoff-update --next-steps "다음" --progress-file "$PF" >/dev/null
  printf 'a\n' > a.txt; _git add a.txt; _git commit -qm "feat: x"
  run_gate handoff-update --next-steps "다음" --completed "직접 쓴 요약" --progress-file "$PF" >/dev/null
  [ "$(jq -r '.handoff.completedInThisIteration' "$PF" | tr -d '\r')" = "직접 쓴 요약" ]
}

# ─── (8) recover ───

@test "recover: feature 모드의 다음 기능은 기능 문서 동결을 먼저 안내" {
  _phase2_progress feature pending
  run run_gate recover --progress-file "$PF"
  [ "$status" -eq 0 ]
  [[ "$output" == *"feature-spec-freeze"* ]]
  [[ "$output" == *"docs/features/auth.md"* ]]
}

@test "recover: 기존 progress는 기능 문서 안내가 없다" {
  _phase2_progress "" pending
  run run_gate recover --progress-file "$PF"
  [ "$status" -eq 0 ]
  [[ "$output" != *"feature-spec-freeze"* ]]
}

# ─── (9) 모드와 해시를 모델이 바꿀 수 없게 ───

@test "skip-phases 2: 진행 중인 feature 실행은 기능 문서 목록이 있으면 feature를 유지" {
  rm -f "$PF"
  run_gate init --template full-auto "t" "req" --progress-file "$PF" >/dev/null
  jq '.phases.phase_2.documents = [{name:"features/auth.md", status:"pending"}]' "$PF" > "$PF.tmp" && mv "$PF.tmp" "$PF"
  run_gate skip-phases 2 --progress-file "$PF" >/dev/null
  [ "$(jq -r '.planningMode' "$PF" | tr -d '\r')" = "feature" ]
}

@test "acceptance-freeze: 동결 때의 planningMode를 manifest에 남긴다" {
  jq -n '{planningMode:"feature", steps:[{name:"phase_2",status:"pending"}], phases:{phase_2:{status:"pending"}}}' > "$PF"
  run run_gate acceptance-freeze --progress-file "$PF"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.planningMode // ""' "$MANIFEST" | tr -d '\r')" = "feature" ]
}

@test "gate: progress의 planningMode를 docs로 바꿔도 manifest의 feature 모드로 검사" {
  jq -n '{planningMode:"feature", steps:[{name:"phase_2",status:"pending"}], phases:{phase_2:{status:"pending"}}}' > "$PF"
  run_gate acceptance-freeze --progress-file "$PF" >/dev/null
  _phase2_progress docs completed
  run run_gate acceptance-gate --progress-file "$PF"
  [ "$status" -ne 0 ]
  [[ "$output" == *"feature-spec-freeze"* ]]
}

@test "acceptance-freeze 무승인 재동결: 바뀐 기능 문서의 해시는 그대로 두고 gate가 막는다" {
  run_gate feature-spec-freeze --file "$FSPEC" >/dev/null
  local before; before=$(jq -r --arg k "$FSPEC" '.featureSpecs[$k].hash' "$MANIFEST")
  printf -- '- 승인 없이 바꾼 줄\n' >> "$FSPEC"
  run run_gate acceptance-freeze --progress-file .claude-plan-progress.json
  [ "$status" -eq 0 ]
  [ "$(jq -r --arg k "$FSPEC" '.featureSpecs[$k].hash' "$MANIFEST")" = "$before" ]
  _phase2_progress feature completed
  run run_gate acceptance-gate --progress-file "$PF"
  [ "$status" -ne 0 ]
  [[ "$output" == *"$FSPEC"* ]]
}

@test "guard: 경로에 . 과 .. 과 겹친 / 가 섞여도 동결된 기능 문서 편집 차단" {
  run_gate feature-spec-freeze --file "$FSPEC" >/dev/null
  [ "$(guard 'docs/./features/auth.md')" = "BLOCK" ]
  [ "$(guard 'docs//features/auth.md')" = "BLOCK" ]
  [ "$(guard 'docs/features/../features/auth.md')" = "BLOCK" ]
  [ "$(guard 'E:\proj\docs\tmp\..\features\.\auth.md')" = "BLOCK" ]
}

@test "acceptance-freeze 무승인 재동결: 동결된 기능 문서를 지워도 항목을 남겨 gate가 막는다" {
  run_gate feature-spec-freeze --file "$FSPEC" >/dev/null
  local before; before=$(jq -r --arg k "$FSPEC" '.featureSpecs[$k].hash' "$MANIFEST")
  rm -f "$FSPEC"
  run run_gate acceptance-freeze --progress-file .claude-plan-progress.json
  [ "$status" -eq 0 ]
  [ "$(jq -r --arg k "$FSPEC" '.featureSpecs[$k].hash // ""' "$MANIFEST" | tr -d '\r')" = "$before" ]
  _phase2_progress feature completed
  run run_gate acceptance-gate --progress-file "$PF"
  [ "$status" -ne 0 ]
  [[ "$output" == *"$FSPEC"* ]]
}

@test "gate: manifest가 docs여도 progress가 feature면 기능 문서 동결을 요구" {
  jq -n '{planningMode:"docs", steps:[{name:"phase_2",status:"pending"}], phases:{phase_2:{status:"pending"}}}' > "$PF"
  run_gate acceptance-freeze --progress-file "$PF" >/dev/null
  [ "$(jq -r '.planningMode // ""' "$MANIFEST" | tr -d '\r')" = "docs" ]
  _phase2_progress feature completed
  run run_gate acceptance-gate --progress-file "$PF"
  [ "$status" -ne 0 ]
  [[ "$output" == *"feature-spec-freeze"* ]]
}
