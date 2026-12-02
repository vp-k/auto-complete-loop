#!/usr/bin/env bats
# portability.bats — macOS 기본 환경에서 깨지는 곳을 막는다
#
# macOS 기본 /bin/bash는 3.2다. 기본 명령에는 timeout이 없다.
# 개발 PC는 Windows의 bash 5라서 이런 차이가 테스트에 드러나지 않는다.
# 그래서 timeout이 없는 PATH를 직접 만들고, bash 3.2에 없는 문법은 정적으로 찾는다.

load test_helper

PLUGIN="$SCRIPT_DIR/.."

setup() { setup_temp_dir; }
teardown() { teardown_temp_dir; }

# timeout과 gtimeout이 없는 PATH를 만든다.
# 테스트와 게이트가 쓰는 명령만 감싸는 스크립트로 둔다.
# 디렉터리를 그대로 PATH에 넣지 않는다. 그 안에 timeout이 같이 있다.
# Windows system32에는 이름만 같은 timeout.exe가 있다. 그 디렉터리도 넣지 않는다.
# 여기에 없는 명령을 쓰면 127로 실패한다. 그때 목록에 더한다.
_no_timeout_path() {
  local out="$BATS_FILE_TMPDIR/no-timeout-bin" c p
  if [[ ! -d $out ]]; then
    mkdir -p "$out"
    for c in bash sh jq grep sed awk sleep cat mkdir mv rm cp date dirname basename tr tail head wc sort mktemp env find xargs cut ls touch chmod; do
      p=$(type -P "$c") || continue
      printf '#!/bin/sh\nexec "%s" "$@"\n' "$p" > "$out/$c"
    done
    chmod +x "$out"/*
  fi
  printf '%s' "$out"
}

# 만든 PATH에 정말 timeout이 없는지 본다. 있으면 아래 테스트는 아무것도 증명하지 못한다.
_assert_no_timeout() {
  run "$BASH" -c 'PATH=$1; type -P timeout gtimeout' _ "$1"
  [ -z "$output" ]
}

# 시간 제한 헬퍼를 timeout 없는 PATH에서 부른다. $1 이후는 bash -c 본문에 넘긴다.
_rwt_fallback() {
  local nt body="$1"
  nt=$(_no_timeout_path)
  _assert_no_timeout "$nt"
  run "$BASH" -c 'PATH=$1; . "$2/lib/utils.sh"; '"$body" _ "$nt" "$SCRIPT_DIR"
}

# ─── timeout 없는 환경 ───

@test "docker-build-check: timeout 명령이 없어도 빌드를 돌린다" {
  local nt stub="$TEST_DIR/stub-bin"
  nt=$(_no_timeout_path)
  _assert_no_timeout "$nt"
  mkdir -p "$stub"
  # 빌드가 성공하면 게이트는 docker 출력을 찍지 않는다. 그래서 받은 인자를 파일에 남긴다.
  printf '#!/bin/sh\necho "$*" > "%s/docker-args"\nexit 0\n' "$TEST_DIR" > "$stub/docker"
  chmod +x "$stub/docker"
  printf 'FROM alpine\n' > Dockerfile
  printf '.env\n' > .dockerignore
  # 게이트 모듈만 읽어 함수를 부른다. bash 버전 검사와 무관하게 timeout 의존만 본다.
  run "$BASH" -c 'PATH=$1; for m in lib/utils.sh lib/progress.sh gates/build.sh; do . "$2/$m"; done; cmd_docker_build_check' \
    _ "$stub:$nt" "$SCRIPT_DIR"
  [ "$status" -eq 0 ]
  [[ "$(cat "$TEST_DIR/docker-args")" == "build -f Dockerfile"* ]]
  [[ "$output" == *"DOCKER BUILD CHECK: PASS"* ]]
}

@test "run_with_timeout: timeout이 없으면 명령의 종료 코드를 그대로 돌려준다" {
  _rwt_fallback 'run_with_timeout 5 sh -c "exit 3"'
  [ "$status" -eq 3 ]
}

@test "run_with_timeout: timeout이 없어도 시간을 넘기면 124로 끝낸다" {
  _rwt_fallback 's=$SECONDS; run_with_timeout 1 sleep 10; rc=$?; echo "rc=$rc took=$((SECONDS - s))"'
  [[ "$output" == *"rc=124"* ]]
  # 부하로 늦어질 여유를 크게 둔다. 10초를 다 기다렸는지만 가른다.
  local took=${output##*took=}
  [ "$took" -lt 8 ]
}

@test "run_with_timeout: timeout이 없어도 \$( ) 안에서 감시 시간을 기다리지 않는다" {
  _rwt_fallback 's=$SECONDS; out=$(run_with_timeout 30 echo hi); echo "out=$out took=$((SECONDS - s))"'
  [[ "$output" == *"out=hi"* ]]
  local took=${output##*took=}
  [ "$took" -lt 20 ]
}

@test "run_with_timeout: timeout이 없어도 호출한 쪽이 연 디스크립터로 감시 시간을 기다리게 하지 않는다" {
  # 감시자의 sleep이 남으면 물려받은 디스크립터를 쥔다. 그러면 그 디스크립터를 읽는 쪽이 sleep을 기다린다.
  # bats도 같은 이유로 테스트가 끝난 뒤 남은 sleep을 기다렸다. bats는 3번 디스크립터를 쓴다.
  # 경합이라 한 번으로는 드러나지 않을 수 있어 세 번 돌린다.
  _rwt_fallback 's=$SECONDS; for i in 1 2 3; do x=$(exec 5>&1; run_with_timeout 8 true >/dev/null); done; echo "took=$((SECONDS - s))"'
  local took=${output##*took=}
  [ "$took" -lt 6 ]
}

@test "run_with_timeout: timeout이 없어도 명령에 stdin을 넘긴다" {
  # &로 띄운 명령은 stdin이 /dev/null로 바뀐다. 그러면 stdin을 읽는 훅 검사가 늘 통과한다.
  _rwt_fallback 'printf "hello\n" | run_with_timeout 5 cat'
  [ "$status" -eq 0 ]
  [ "$output" = "hello" ]
}

@test "run_with_timeout: 이 PC의 timeout으로도 같은 종료 코드를 낸다" {
  run run_with_timeout 1 sleep 10
  [ "$status" -eq 124 ]
  run run_with_timeout 5 sh -c 'exit 3'
  [ "$status" -eq 3 ]
}

# ─── bash 3.2 문법 ───

@test "bash 3.2: 스크립트와 훅에 bash 4 전용 문법이 없다" {
  # 연관 배열, 대소문자 바꾸는 확장, mapfile은 bash 3.2에 없다.
  # bash 버전을 보고 eval로 고르는 줄은 3.2에서 실행되지 않으므로 뺀다.
  local hits
  hits=$(grep -nE 'local -A|declare -A|typeset -A|(^|[^A-Za-z_])(mapfile|readarray)([^A-Za-z_]|$)|\$\{[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?(\^\^?|,,?)\}' \
    "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/*/*.sh "$PLUGIN"/hooks/*.sh \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' | grep -vE "eval '" || true)
  [ -z "$hits" ] || { printf '%s\n' "$hits"; false; }
}

@test "bash 3.2: 훅은 빈 배열을 set -u 아래에서 그대로 펼치지 않는다" {
  # bash 4.4 미만은 빈 배열의 "\${a[@]}"를 unbound variable 오류로 본다.
  # 훅에는 bash 버전 검사가 없어 macOS에서 3.2로 돈다. 훅이 읽는 lib 파일도 같다.
  # \${a[@]+"\${a[@]}"} 꼴은 빈 배열이면 아무것도 펼치지 않으므로 허용한다.
  local f out hits=""
  for f in "$PLUGIN"/hooks/*.sh "$PLUGIN"/scripts/lib/utils.sh "$PLUGIN"/scripts/lib/progress.sh; do
    out=$(sed -E 's/\$\{[A-Za-z_][A-Za-z0-9_]*\[[@*]\]\+"\$\{[A-Za-z_][A-Za-z0-9_]*\[[@*]\]\}"\}//g' "$f" \
      | grep -nE '\$\{[A-Za-z_][A-Za-z0-9_]*\[[@*]\]\}' | grep -vE '^[0-9]+:[[:space:]]*#' \
      | sed "s|^|${f##*/}:|" || true)
    [[ -z $out ]] || hits+="$out"$'\n'
  done
  [ -z "$hits" ] || { printf '%s\n' "$hits"; false; }
}

# ─── bash 3.2용으로 바꾼 코드가 동작을 바꾸지 않는다 ───

@test "str_upper: 변수에 대문자로 넣는다" {
  local v
  str_upper v "pass"
  [ "$v" = "PASS" ]
  str_upper v ""
  [ "$v" = "" ]
}

@test "external-service-check: SPEC의 결제 기능에 SDK가 없으면 FAIL" {
  printf '# SPEC\n결제 기능을 제공한다.\n' > SPEC.md
  mkdir -p src
  printf 'export const x = 1;\n' > src/index.ts
  run cmd_external_service_check
  [ "$status" -eq 1 ]
  [[ "$output" == *"[FAIL] payment"* ]]
  [[ "$output" == *"EXTERNAL SERVICE CHECK: FAIL"* ]]
}

@test "external-service-check: SPEC의 결제와 이메일에 SDK가 있으면 PASS" {
  printf '# SPEC\n결제 기능과 이메일 발송을 제공한다.\n' > SPEC.md
  mkdir -p src
  printf 'import Stripe from "stripe";\nimport nodemailer from "nodemailer";\n' > src/index.ts
  run cmd_external_service_check
  [ "$status" -eq 0 ]
  [[ "$output" == *"[PASS] payment"* ]]
  [[ "$output" == *"[PASS] email"* ]]
  [[ "$output" == *"Services: 2/2 verified"* ]]
  [[ "$output" == *"EXTERNAL SERVICE CHECK: PASS"* ]]
}
