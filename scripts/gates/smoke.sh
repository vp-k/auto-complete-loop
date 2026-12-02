# gates/smoke.sh — 서버 기동 검증, 통합 스모크, 기능 흐름 검증

# ─── _verify_spec_endpoints <port> [label] ───
# SPEC.md의 GET 엔드포인트를 curl로 검증한다 (이미 기동된 서버 대상).
# smoke-check와 runtime-gate가 공유하는 내부 함수.
# 결과는 전역 변수로 반환: ENDPOINT_TOTAL / ENDPOINT_PASS / ENDPOINT_FAIL / ENDPOINT_RESULTS(JSON 배열)
ENDPOINT_TOTAL=0
ENDPOINT_PASS=0
ENDPOINT_FAIL=0
ENDPOINT_RESULTS="[]"
_verify_spec_endpoints() {
  local port="$1" label="${2:-endpoint-check}"
  ENDPOINT_TOTAL=0; ENDPOINT_PASS=0; ENDPOINT_FAIL=0; ENDPOINT_RESULTS="[]"

  # SPEC.md 또는 기획 문서에서 API 엔드포인트 추출
  local spec_file=""
  for candidate in "SPEC.md" "docs/SPEC.md" "docs/api-spec.md" "spec.md"; do
    if [[ -f "$candidate" ]]; then
      spec_file="$candidate"
      break
    fi
  done
  [[ -z "$spec_file" ]] && return 0

  echo "[$label] Verifying API endpoints from $spec_file..."

  # SPEC.md에서 GET 엔드포인트만 추출 (POST/PUT/PATCH/DELETE는 부작용 위험으로 제외)
  # 부정 케이스 트랩 방지: "GET /api/x/999 → 404" 같은 에러 시나리오 예시 줄의 엔드포인트를
  # 검증 대상으로 삼으면 정상 구현이 FAIL로 오판된다. 추출된 엔드포인트와 같은 줄에
  # 4xx/에러/invalid/unknown/않(다)/실패 류 문구가 있으면 검증 대상에서 제외한다.
  local negative_case_re='4[0-9][0-9]|5[0-9][0-9]|error|invalid|unknown|not found|fail|에러|오류|실패|않|안 됨|안됨|없는|존재하지'
  local endpoints
  endpoints=$(grep -E 'GET\s+/[a-zA-Z0-9/_:{}.-]+' "$spec_file" 2>/dev/null \
    | { grep -ivE "$negative_case_re" || true; } \
    | grep -oE 'GET\s+/[a-zA-Z0-9/_:{}.-]+' \
    | sort -u | head -20 || true)

  if [[ -z "$endpoints" ]]; then
    echo "[$label] WARNING: No GET endpoints found in $spec_file — endpoint verification skipped"
    echo "[$label] (mutating endpoints POST/PUT/PATCH/DELETE are excluded to avoid side effects)"
    return 0
  fi

  while IFS= read -r line; do
    local method path
    method=$(echo "$line" | awk '{print $1}')
    path=$(echo "$line" | awk '{print $2}')

    # 경로 파라미터 치환 ({id} → 1, {:id} → 1)
    path=$(echo "$path" | sed -E 's/\{[^}]+\}/1/g; s/:([a-zA-Z_]+)/1/g')

    ENDPOINT_TOTAL=$((ENDPOINT_TOTAL + 1))

    # 단일 curl로 body + status code 동시 수집
    local http_code resp_tmp
    resp_tmp=$(mktemp)
    http_code=$(curl -s -w "%{http_code}" --max-time 5 -o "$resp_tmp" "http://localhost:${port}${path}" 2>/dev/null || echo "000")

    # 2xx/3xx = PASS. 400/401/403/422도 PASS — 엔드포인트가 존재하며 인증/입력 검증이
    # 동작한다는 증거 (인증 요구 API를 FAIL로 오판하던 트랩 해소).
    # 404/405/5xx/000(무응답)만 FAIL.
    if [[ "$http_code" =~ ^(2[0-9]{2}|3[0-9]{2}|400|401|403|422)$ ]]; then
      # 응답 body 필드 검증 (2xx 응답만 — 빈 객체/빈 배열 탐지)
      local body_check="ok"
      if [[ "$http_code" =~ ^2 ]]; then
        local resp_type resp_len
        resp_type=$(jq -r 'type' "$resp_tmp" 2>/dev/null || echo "unknown")
        if [[ "$resp_type" == "object" ]]; then
          resp_len=$(jq 'keys | length' "$resp_tmp" 2>/dev/null || echo "0")
          [[ "$resp_len" == "0" ]] && body_check="empty_object"
        elif [[ "$resp_type" == "array" ]]; then
          resp_len=$(jq 'length' "$resp_tmp" 2>/dev/null || echo "0")
          [[ "$resp_len" == "0" ]] && body_check="empty_array"
        fi
      fi
      rm -f "$resp_tmp"

      if [[ "$body_check" == "empty_object" ]]; then
        echo "  [WARN] GET $path → HTTP $http_code but response is empty object {}"
        ENDPOINT_PASS=$((ENDPOINT_PASS + 1))
        ENDPOINT_RESULTS=$(echo "$ENDPOINT_RESULTS" | jq --arg m "$method" --arg p "$path" --arg c "$http_code" '. + [{"method": $m, "path": $p, "status": ($c | tonumber), "result": "warn", "detail": "empty_object"}]')
      elif [[ "$body_check" == "empty_array" ]]; then
        echo "  [WARN] GET $path → HTTP $http_code response is empty array [] (may be no data)"
        ENDPOINT_PASS=$((ENDPOINT_PASS + 1))
        ENDPOINT_RESULTS=$(echo "$ENDPOINT_RESULTS" | jq --arg m "$method" --arg p "$path" --arg c "$http_code" '. + [{"method": $m, "path": $p, "status": ($c | tonumber), "result": "warn", "detail": "empty_array"}]')
      else
        echo "  [PASS] GET $path → HTTP $http_code"
        ENDPOINT_PASS=$((ENDPOINT_PASS + 1))
        ENDPOINT_RESULTS=$(echo "$ENDPOINT_RESULTS" | jq --arg m "$method" --arg p "$path" --arg c "$http_code" '. + [{"method": $m, "path": $p, "status": ($c | tonumber), "result": "pass"}]')
      fi
    else
      rm -f "$resp_tmp"
      echo "  [FAIL] GET $path → HTTP $http_code"
      ENDPOINT_FAIL=$((ENDPOINT_FAIL + 1))
      ENDPOINT_RESULTS=$(echo "$ENDPOINT_RESULTS" | jq --arg m "$method" --arg p "$path" --arg c "$http_code" '. + [{"method": $m, "path": $p, "status": ($c | tonumber), "result": "fail"}]')
    fi
  done <<< "$endpoints"

  # empty_object/empty_array 경고 수 집계
  local endpoint_warn
  endpoint_warn=$(echo "$ENDPOINT_RESULTS" | jq '[.[] | select(.result == "warn")] | length' 2>/dev/null || echo "0")
  echo "[$label] Endpoints: $ENDPOINT_PASS/$ENDPOINT_TOTAL passed ($ENDPOINT_FAIL failed, $endpoint_warn warnings)"
  if [[ "$endpoint_warn" -gt 0 ]] && [[ "$endpoint_warn" -eq "$ENDPOINT_PASS" ]] && [[ "$ENDPOINT_FAIL" -eq 0 ]]; then
    echo "[$label] WARNING: ALL endpoints returned empty responses — likely stub implementation"
  fi
  return 0
}

cmd_smoke_check() {
  local port="3000"
  local timeout
  timeout=$(config_get '.smoke.timeout' '15')
  local max_retries
  max_retries=$(config_get '.smoke.maxRetries' '1')
  local backoff
  backoff=$(config_get '.smoke.backoffSeconds' '5')
  local strict=false

  # 플래그 파싱 (위치 무관)
  local args=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --strict) strict=true; shift ;;
      --max-retries) max_retries="${2:?--max-retries requires a number}"; shift 2 ;;
      --backoff) backoff="${2:?--backoff requires seconds}"; shift 2 ;;
      --timeout) timeout="${2:?--timeout requires seconds}"; shift 2 ;;
      *) args+=("$1"); shift ;;
    esac
  done
  port="${args[0]:-$port}"
  timeout="${args[1]:-$timeout}"

  # 입력 검증: port/timeout은 반드시 정수 + 범위 검증
  if ! [[ "$port" =~ ^[0-9]+$ ]]; then
    die "smoke-check: port must be a positive integer, got '$port'"
  fi
  if [[ "$port" -lt 1 || "$port" -gt 65535 ]]; then
    die "smoke-check: port must be 1-65535, got '$port'"
  fi
  if ! [[ "$timeout" =~ ^[0-9]+$ ]]; then
    die "smoke-check: timeout must be a positive integer, got '$timeout'"
  fi
  if [[ "$timeout" -lt 1 ]]; then
    die "smoke-check: timeout must be >= 1, got '$timeout'"
  fi

  # 입력 검증: max_retries/backoff
  if ! [[ "$max_retries" =~ ^[0-9]+$ ]]; then
    die "smoke-check: max_retries must be a non-negative integer, got '$max_retries'"
  fi
  if ! [[ "$backoff" =~ ^[0-9]+$ ]]; then
    die "smoke-check: backoff must be a non-negative integer, got '$backoff'"
  fi

  local strict_label=""
  [[ "$strict" == "true" ]] && strict_label=" [STRICT]"
  echo "=== Smoke Check (port: $port, timeout: ${timeout}s, retries: $max_retries, backoff: ${backoff}s)${strict_label} ==="
  require_jq

  # ─── smoke 스크립트 우선 실행 (tests/api-smoke.sh 등 존재 시) ───
  local smoke_script=""
  for sf in tests/api-smoke.sh tests/smoke-test.sh tests/ui-smoke.sh tests/lib-smoke.sh; do
    if [[ -f "$sf" ]]; then
      smoke_script="$sf"
      break
    fi
  done

  if [[ -n "$smoke_script" ]]; then
    echo "[smoke-check] Found smoke script: $smoke_script — running with retries"
    [[ ! -x "$smoke_script" ]] && chmod +x "$smoke_script" 2>/dev/null || true

    local smoke_output smoke_exit attempts_made=0
    local attempt=1
    while [[ $attempt -le $((max_retries + 1)) ]]; do
      if [[ $attempt -gt 1 ]]; then
        echo "[smoke-check] Retry $((attempt - 1))/$max_retries (backoff: ${backoff}s)..."
        sleep "$backoff"
      fi

      attempts_made=$attempt
      smoke_output=$(bash "$smoke_script" 2>&1) && smoke_exit=0 || smoke_exit=$?

      if [[ $smoke_exit -eq 0 ]]; then
        break
      fi
      attempt=$((attempt + 1))
    done

    echo "$smoke_output"

    local ts
    ts=$(timestamp)
    if [[ $smoke_exit -eq 0 ]]; then
      echo "[smoke-check] Smoke script PASS (attempt $attempts_made)"
      if [[ -f "$VERIFICATION_FILE" ]]; then
        jq_inplace "$VERIFICATION_FILE" --arg ts "$ts" --arg sf "$smoke_script" \
          '.smokeCheck = {"timestamp": $ts, "result": "pass", "method": "smoke-script", "script": $sf}'
      fi
      append_gate_history "smoke-check" "pass" "{\"method\":\"smoke-script\",\"script\":\"$smoke_script\",\"attempts\":$attempts_made}"
      echo "=== SMOKE CHECK: PASS (via $smoke_script) ==="
      return 0
    else
      echo "[smoke-check] Smoke script FAIL after $max_retries retries (exit $smoke_exit)"
      if [[ -f "$VERIFICATION_FILE" ]]; then
        jq_inplace "$VERIFICATION_FILE" --arg ts "$ts" --arg sf "$smoke_script" --argjson ec "$smoke_exit" \
          '.smokeCheck = {"timestamp": $ts, "result": "fail", "method": "smoke-script", "script": $sf, "exitCode": $ec}'
      fi
      append_gate_history "smoke-check" "fail" "{\"method\":\"smoke-script\",\"script\":\"$smoke_script\",\"exitCode\":$smoke_exit,\"attempts\":$attempts_made}"
      if [[ "$strict" == "true" ]]; then
        echo "=== SMOKE CHECK: FAIL (strict mode) ==="
        return 1
      else
        echo "=== SMOKE CHECK: SOFT_FAIL (falling through to server check) ==="
      fi
    fi
  fi

  # smoke 스크립트 실패 상태 보존 (fallback 판정에 사용)
  local smoke_script_failed=false
  if [[ -n "$smoke_script" ]] && [[ "${smoke_exit:-1}" -ne 0 ]]; then
    smoke_script_failed=true
  fi

  # ─── 기존 서버 기동 + 헬스체크 (smoke 스크립트 없거나 실패 시 fallback) ───

  # 서버 시작 명령어 감지
  local start_cmd
  start_cmd=$(_detect_start_cmd)

  if [[ -z "$start_cmd" ]]; then
    # smoke 스크립트가 실패한 상태에서 서버도 없으면 → SOFT_FAIL (실패를 SKIP으로 숨기지 않음)
    if [[ "$smoke_script_failed" == "true" ]]; then
      echo "[smoke-check] SOFT_FAIL (smoke script failed + no start script to fallback)"
      echo "=== SMOKE CHECK: SOFT_FAIL ==="
      append_gate_history "smoke-check" "fail" '{"reason":"smoke script failed, no server fallback"}'
      return 1
    fi
    echo "[smoke-check] SKIP (no start/dev script detected — library or serverless project)"
    local ts
    ts=$(timestamp)
    if [[ -f "$VERIFICATION_FILE" ]]; then
      jq_inplace "$VERIFICATION_FILE" \
        --arg ts "$ts" \
        '.smokeCheck = {"timestamp": $ts, "result": "skip", "reason": "no start script"}'
    else
      jq -n --arg ts "$ts" \
        '{"smokeCheck": {"timestamp": $ts, "result": "skip", "reason": "no start script"}}' | write_json_atomic "$VERIFICATION_FILE"
    fi
    echo "=== SMOKE CHECK: SKIP ==="
    append_gate_history "smoke-check" "skip" '{"reason":"no start script"}'
    return 0
  fi

  echo "[smoke-check] Starting server: $start_cmd"

  # 서버 시작 + 응답 대기 (공통 헬퍼 사용)
  local success=false
  if _start_and_wait_server "$start_cmd" "$port" "$timeout" "smoke-check"; then
    success=true
  fi

  # ─── 엔드포인트 검증 (서버 기동 성공 시) — _verify_spec_endpoints 재사용 ───
  local endpoint_total=0 endpoint_pass=0 endpoint_fail=0 endpoint_results="[]"

  if [[ "$success" == "true" ]]; then
    _verify_spec_endpoints "$port" "smoke-check"
    endpoint_total=$ENDPOINT_TOTAL
    endpoint_pass=$ENDPOINT_PASS
    endpoint_fail=$ENDPOINT_FAIL
    endpoint_results=$ENDPOINT_RESULTS
  fi

  # 결과 판정
  local ts result
  ts=$(timestamp)
  if [[ "$success" == "true" ]] && [[ "$endpoint_fail" -eq 0 ]]; then
    result="pass"
    echo "[smoke-check] PASS"
  elif [[ "$success" == "true" ]] && [[ "$endpoint_fail" -gt 0 ]]; then
    result="soft_fail"
    echo "[smoke-check] SOFT_FAIL ($endpoint_fail endpoint(s) returned 5xx)"
  else
    result="soft_fail"
    echo "[smoke-check] SOFT_FAIL (server did not respond within ${timeout}s)"
    echo "Server log (last 5 lines):"
    tail -5 "$SERVER_LOG" 2>/dev/null || true
  fi

  # --strict 모드: soft_fail → fail 승격
  if [[ "$strict" == "true" ]] && [[ "$result" == "soft_fail" ]]; then
    result="fail"
    echo "[smoke-check] STRICT MODE: soft_fail upgraded to FAIL"
  fi

  _cleanup_server
  trap - EXIT INT TERM

  # 결과 기록 (엔드포인트 검증 결과 포함)
  local endpoint_json
  endpoint_json=$(jq -n \
    --argjson total "$endpoint_total" \
    --argjson pass "$endpoint_pass" \
    --argjson fail "$endpoint_fail" \
    --argjson details "$endpoint_results" \
    '{"total": $total, "pass": $pass, "fail": $fail, "details": $details}')

  if [[ -f "$VERIFICATION_FILE" ]]; then
    jq_inplace "$VERIFICATION_FILE" \
      --arg ts "$ts" --arg cmd "$start_cmd" --argjson port "$port" --arg result "$result" \
      --argjson strict "$strict" --argjson endpoints "$endpoint_json" \
      '.smokeCheck = {"timestamp": $ts, "command": $cmd, "port": $port, "result": $result, "strict": $strict, "endpoints": $endpoints}'
  else
    jq -n --arg ts "$ts" --arg cmd "$start_cmd" --argjson port "$port" --arg result "$result" \
      --argjson strict "$strict" --argjson endpoints "$endpoint_json" \
      '{"smokeCheck": {"timestamp": $ts, "command": $cmd, "port": $port, "result": $result, "strict": $strict, "endpoints": $endpoints}}' | write_json_atomic "$VERIFICATION_FILE"
  fi

  local result_uc
  str_upper result_uc "$result"
  echo "=== SMOKE CHECK: ${result_uc} ==="
  if [[ "$result" == "soft_fail" ]] || [[ "$result" == "fail" ]]; then
    append_gate_history "smoke-check" "fail" "{\"result\":\"$result\",\"port\":$port,\"endpoint_fail\":$endpoint_fail}"
    return 1
  fi
  append_gate_history "smoke-check" "pass" "{\"port\":$port,\"endpoint_pass\":$endpoint_pass,\"endpoint_total\":$endpoint_total}"
  return 0
}

# ─── integration-smoke: 프론트-백엔드 API 통합 스모크 ───

# projectScope 적용성 판정 (integration-smoke/runtime-gate 공유)
# 반환: 0=적용(FE+BE), 1=fail(progress/scope 미정 — fail-closed), 2=skip(FE+BE 아님)
_integration_scope_applicable() {
  local label="${1:-integration-smoke}"
  if [[ -z "$PROGRESS_FILE" ]] || [[ ! -f "$PROGRESS_FILE" ]]; then
    echo "[$label] FAIL (progress file not found — cannot determine projectScope)"
    return 1
  fi

  local has_frontend has_backend
  # 주의: jq의 `//`는 false를 falsy로 취급하므로 has() 기반으로 읽는다 (hasFrontend/hasBackend=false가 "null"로 오판되는 버그 방지)
  has_frontend=$(jq -r '.phases.phase_0.outputs.projectScope | if type == "object" and has("hasFrontend") then (.hasFrontend | tostring) else "null" end' "$PROGRESS_FILE" 2>/dev/null || echo "null")
  has_backend=$(jq -r '.phases.phase_0.outputs.projectScope | if type == "object" and has("hasBackend") then (.hasBackend | tostring) else "null" end' "$PROGRESS_FILE" 2>/dev/null || echo "null")

  if [[ "$has_frontend" == "null" ]] || [[ "$has_backend" == "null" ]]; then
    echo "[$label] FAIL (projectScope not defined — run Phase 0 first)"
    return 1
  fi

  if [[ "$has_frontend" != "true" ]] || [[ "$has_backend" != "true" ]]; then
    echo "[$label] SKIP (requires hasFrontend=true AND hasBackend=true)"
    return 2
  fi
  return 0
}

# integration-smoke의 정적 검사 3종 (.env API URL / FE 호출 패턴 / 백엔드 CORS)
# 서버 기동과 무관한 검사만 수행. 결과는 전역 변수: IS_TOTAL / IS_PASS / IS_FAIL
IS_TOTAL=0
IS_PASS=0
IS_FAIL=0
_integration_static_checks() {
  IS_TOTAL=0; IS_PASS=0; IS_FAIL=0

  # 1. .env.example에 API URL 관련 환경 변수 존재 확인
  IS_TOTAL=$((IS_TOTAL + 1))
  if [[ -f ".env.example" ]]; then
    if grep -qiE "(API_URL|BASE_URL|BACKEND_URL|SERVER_URL|NEXT_PUBLIC_API|VITE_API)" ".env.example" 2>/dev/null; then
      echo "  [PASS] .env.example contains API URL variable"
      IS_PASS=$((IS_PASS + 1))
    else
      echo "  [FAIL] .env.example exists but no API URL variable (API_URL, BASE_URL, etc.)"
      IS_FAIL=$((IS_FAIL + 1))
    fi
  else
    echo "  [FAIL] .env.example not found"
    IS_FAIL=$((IS_FAIL + 1))
  fi

  # 2. 프론트엔드 코드에서 API 호출 패턴 존재 확인
  IS_TOTAL=$((IS_TOTAL + 1))
  local api_call_found=false
  local fe_dirs=("src" "app" "pages" "components" "client")
  for d in "${fe_dirs[@]}"; do
    if [[ -d "$d" ]]; then
      if grep -rqlE "(fetch\(|axios\.|api\.|useQuery|useMutation|trpc\.|\.get\(|\.post\()" "$d" \
        --include="*.ts" --include="*.tsx" --include="*.js" --include="*.jsx" --include="*.vue" --include="*.svelte" 2>/dev/null; then
        api_call_found=true
        break
      fi
    fi
  done

  if [[ "$api_call_found" == "true" ]]; then
    echo "  [PASS] Frontend API call patterns found"
    IS_PASS=$((IS_PASS + 1))
  else
    echo "  [FAIL] No API call patterns found in frontend code"
    IS_FAIL=$((IS_FAIL + 1))
  fi

  # 3. CORS 설정 확인 (백엔드)
  IS_TOTAL=$((IS_TOTAL + 1))
  local cors_found=false
  local be_dirs=("src" "server" "lib" "app")
  for d in "${be_dirs[@]}"; do
    if [[ -d "$d" ]]; then
      if grep -rqlE "(cors|CORS|Access-Control-Allow-Origin|@CrossOrigin)" "$d" \
        --include="*.ts" --include="*.js" --include="*.py" --include="*.go" --include="*.java" 2>/dev/null; then
        cors_found=true
        break
      fi
    fi
  done

  if [[ "$cors_found" == "true" ]]; then
    echo "  [PASS] CORS configuration found in backend"
    IS_PASS=$((IS_PASS + 1))
  else
    echo "  [FAIL] No CORS configuration found in backend code"
    IS_FAIL=$((IS_FAIL + 1))
  fi
}

# integrationSmoke 결과를 verification.json에 기록 (integration-smoke/runtime-gate 공유)
_record_integration_smoke() {
  local result="$1" total="$2" pass="$3" fail="$4"
  record_verification "integrationSmoke" \
    "$(jq -n --arg ts "$(timestamp)" --arg result "$result" \
        --argjson total "$total" --argjson pass "$pass" --argjson fail "$fail" \
        '{timestamp: $ts, result: $result, checks: {total: $total, pass: $pass, fail: $fail}}')"
}

cmd_integration_smoke() {
  echo "=== Integration Smoke ==="
  require_jq

  # projectScope 확인 (fail-closed: progress 없으면 FAIL)
  local scope_rc=0
  _integration_scope_applicable "integration-smoke" || scope_rc=$?
  if [[ $scope_rc -eq 1 ]]; then
    echo "=== INTEGRATION SMOKE: FAIL ==="
    return 1
  elif [[ $scope_rc -eq 2 ]]; then
    return 0
  fi

  # 정적 검사 3종 (공유 함수)
  _integration_static_checks
  local checks_total=$IS_TOTAL checks_pass=$IS_PASS checks_fail=$IS_FAIL

  # 4. 백엔드 서버 기동 확인 (개별 호출 시 자체 기동/종료 — runtime-gate는 공유 서버 사용)
  checks_total=$((checks_total + 1))
  local start_cmd
  start_cmd=$(_detect_start_cmd)
  if [[ -n "$start_cmd" ]]; then
    local port="${1:-3000}"
    if _start_and_wait_server "$start_cmd" "$port" 15 "integration-smoke"; then
      echo "  [PASS] Backend server started successfully"
      checks_pass=$((checks_pass + 1))
    else
      echo "  [FAIL] Backend server failed to start"
      checks_fail=$((checks_fail + 1))
    fi
    _cleanup_server
    trap - EXIT INT TERM
  else
    echo "  [FAIL] No start command detected for backend"
    checks_fail=$((checks_fail + 1))
  fi

  # 결과 기록
  local result
  if [[ "$checks_fail" -eq 0 ]]; then
    result="pass"
  else
    result="fail"
  fi
  _record_integration_smoke "$result" "$checks_total" "$checks_pass" "$checks_fail"

  echo "[integration-smoke] Checks: $checks_pass/$checks_total passed"
  local result_uc
  str_upper result_uc "$result"
  echo "=== INTEGRATION SMOKE: ${result_uc} ==="
  if [[ "$result" == "fail" ]]; then
    return 1
  fi
  return 0
}

# ─── functional-flow: 핵심 플로우 검증 (프로젝트 유형별) ───

cmd_functional_flow() {
  echo "=== Functional Flow Check ==="

  # 프로젝트 유형 판단
  local project_type="unknown"
  local has_frontend="false" has_backend="false"

  if [[ -n "$PROGRESS_FILE" ]] && [[ -f "$PROGRESS_FILE" ]]; then
    has_frontend=$(jq -r '.phases.phase_0.outputs.projectScope.hasFrontend // false' "$PROGRESS_FILE" 2>/dev/null || echo "false")
    has_backend=$(jq -r '.phases.phase_0.outputs.projectScope.hasBackend // false' "$PROGRESS_FILE" 2>/dev/null || echo "false")
  fi

  # 자동 감지 (progress 파일 없는 경우)
  if [[ "$has_frontend" == "false" ]] && [[ "$has_backend" == "false" ]]; then
    [[ -d "pages" ]] || [[ -d "app" ]] || [[ -d "components" ]] || [[ -d "client" ]] && has_frontend="true"
    [[ -d "server" ]] || [[ -d "routes" ]] || [[ -d "controllers" ]] || [[ -d "api" ]] && has_backend="true"
    # scripts.start 또는 scripts.dev가 있으면 실행 가능한 서버 (backend)
    [[ -f "package.json" ]] && jq -e '.scripts.start // .scripts.dev' package.json >/dev/null 2>&1 && has_backend="true"
  fi

  if [[ "$has_frontend" == "true" ]] && [[ "$has_backend" == "true" ]]; then
    project_type="fullstack"
  elif [[ "$has_backend" == "true" ]]; then
    project_type="api"
  elif [[ "$has_frontend" == "true" ]]; then
    project_type="frontend"
  elif [[ -f "package.json" ]] && jq -e '.bin' package.json >/dev/null 2>&1; then
    project_type="cli"
  elif [[ -f "package.json" ]] && jq -e '.exports // .main' package.json >/dev/null 2>&1; then
    project_type="library"
  fi

  echo "[FLOW] Detected project type: $project_type"

  local all_pass=true
  local flow_results=""
  local flows_executed=0

  # API smoke 스크립트 실행
  run_smoke_script() {
    local script="$1" label="$2"
    if [[ ! -f "$script" ]]; then
      echo "[FLOW] SKIP: $script not found"
      return 2
    fi
    if [[ ! -x "$script" ]]; then
      chmod +x "$script" 2>/dev/null || true
    fi

    echo "[FLOW] Running $label: $script"
    local output exit_code
    output=$(bash "$script" 2>&1) && exit_code=0 || exit_code=$?

    flows_executed=$((flows_executed + 1))
    if [[ $exit_code -eq 0 ]]; then
      echo "[FLOW] $label: PASS"
      flow_results="${flow_results}${label}: pass; "
    else
      echo "[FLOW] $label: FAIL (exit $exit_code)"
      echo "$output" | tail -10
      all_pass=false
      flow_results="${flow_results}${label}: fail; "
    fi
    return $exit_code
  }

  case "$project_type" in
    api|backend)
      run_smoke_script "tests/api-smoke.sh" "API Smoke" || true
      ;;
    frontend)
      if [[ -f "tests/ui-smoke.sh" ]]; then
        run_smoke_script "tests/ui-smoke.sh" "UI Smoke" || true
      elif [[ -f "tests/ui-smoke.spec.ts" ]] || [[ -f "tests/ui-smoke.spec.js" ]]; then
        echo "[FLOW] Running Playwright UI smoke..."
        local output exit_code
        output=$(npx playwright test tests/ui-smoke.spec.* --reporter=list 2>&1) && exit_code=0 || exit_code=$?
        flows_executed=$((flows_executed + 1))
        if [[ $exit_code -eq 0 ]]; then
          echo "[FLOW] UI Smoke: PASS"
          flow_results="UI Smoke: pass"
        else
          echo "[FLOW] UI Smoke: FAIL"
          echo "$output" | tail -10
          all_pass=false
          flow_results="UI Smoke: fail"
        fi
      else
        echo "[FLOW] SKIP: No UI smoke script found"
        append_gate_history "functional-flow" "skip" '{"reason":"no ui smoke script","type":"frontend"}'
        return 2
      fi
      ;;
    fullstack)
      run_smoke_script "tests/api-smoke.sh" "API Smoke" || true
      if [[ -f "tests/ui-smoke.sh" ]]; then
        run_smoke_script "tests/ui-smoke.sh" "UI Smoke" || true
      elif [[ -f "tests/ui-smoke.spec.ts" ]] || [[ -f "tests/ui-smoke.spec.js" ]]; then
        echo "[FLOW] Running Playwright UI smoke..."
        local output exit_code
        output=$(npx playwright test tests/ui-smoke.spec.* --reporter=list 2>&1) && exit_code=0 || exit_code=$?
        flows_executed=$((flows_executed + 1))
        if [[ $exit_code -eq 0 ]]; then
          echo "[FLOW] UI Smoke: PASS"
          flow_results="${flow_results}UI Smoke: pass; "
        else
          echo "[FLOW] UI Smoke: FAIL"
          echo "$output" | tail -10
          all_pass=false
          flow_results="${flow_results}UI Smoke: fail; "
        fi
      fi
      ;;
    library|cli)
      run_smoke_script "tests/lib-smoke.sh" "Lib Smoke" || true
      ;;
    *)
      echo "[FLOW] SKIP: Unknown project type, no smoke scripts to run"
      append_gate_history "functional-flow" "skip" '{"reason":"unknown project type"}'
      return 2
      ;;
  esac

  # flows_executed == 0 판정을 먼저 수행 (verification/DoD 기록보다 선행)
  if [[ $flows_executed -eq 0 ]]; then
    local details
    details=$(jq -n --arg pt "$project_type" '{"projectType":$pt,"flows":"none","result":"skip"}')
    # SKIP 시 DoD: 키를 새로 만들지 않는다 (자가 생성된 checked=false 키는 아무 게이트도
    # 다시 채우지 않아 소프트 데드락이 됐었다). 키가 이미 존재하는 경우에만
    # checked=true + "N/A" 증거로 기록 — 스모크 스크립트 부재는 비차단 사유다.
    if [[ -n "$PROGRESS_FILE" ]] && [[ -f "$PROGRESS_FILE" ]]; then
      jq_inplace "$PROGRESS_FILE" --arg ev "N/A: no smoke scripts (functional-flow skip at $(timestamp))" '
        if (((.dod // {}) | objects | has("functional_flow_pass")) // false)
        then .dod.functional_flow_pass = {checked: true, evidence: $ev}
        else . end'
    fi
    if [[ -f "$VERIFICATION_FILE" ]]; then
      jq_inplace "$VERIFICATION_FILE" --arg pt "$project_type" '.functionalFlow = {"result": "skip", "projectType": $pt, "details": "no smoke scripts"}'
    else
      jq -n --arg pt "$project_type" '{"functionalFlow": {"result": "skip", "projectType": $pt, "details": "no smoke scripts"}}' | write_json_atomic "$VERIFICATION_FILE"
    fi
    echo ""
    echo "[FLOW] SKIP: No smoke scripts found for project type '$project_type'"
    append_gate_history "functional-flow" "skip" "$details"
    return 2
  fi

  # verification.json + DoD 기록 (flows_executed > 0 확인 후)
  local result_str="pass"
  [[ "$all_pass" != "true" ]] && result_str="fail"

  if [[ -f "$VERIFICATION_FILE" ]]; then
    jq_inplace "$VERIFICATION_FILE" --arg r "$result_str" --arg fr "$flow_results" --arg pt "$project_type" '
      .functionalFlow = {"result": $r, "projectType": $pt, "details": $fr}
    '
  else
    jq -n --arg r "$result_str" --arg fr "$flow_results" --arg pt "$project_type" '
      {"functionalFlow": {"result": $r, "projectType": $pt, "details": $fr}}
    ' | write_json_atomic "$VERIFICATION_FILE"
  fi

  if [[ -n "$PROGRESS_FILE" ]] && [[ -f "$PROGRESS_FILE" ]]; then
    local has_dod
    has_dod=$(jq 'has("dod")' "$PROGRESS_FILE" 2>/dev/null || echo "false")
    if [[ "$has_dod" == "true" ]]; then
      jq_inplace "$PROGRESS_FILE" --arg r "$result_str" --arg fr "$flow_results" '
        .dod.functional_flow_pass //= {"checked":false,"evidence":null}
        | .dod.functional_flow_pass.checked = ($r == "pass")
        | .dod.functional_flow_pass.evidence = $fr
      '
    fi
  fi

  local details
  details=$(jq -n --arg pt "$project_type" --arg fr "$flow_results" --arg r "$result_str" '{"projectType":$pt,"flows":$fr,"result":$r}')

  if [[ "$all_pass" == "true" ]]; then
    echo ""
    echo "[FLOW] ALL FLOWS PASSED ($flows_executed flow(s) executed)"
    append_gate_history "functional-flow" "pass" "$details"
    return 0
  else
    echo ""
    echo "[FLOW] SOME FLOWS FAILED: $flow_results"
    append_gate_history "functional-flow" "fail" "$details"
    return 1
  fi
}

# ─── runtime-gate: 서버 1회 기동으로 smoke/integration/functional-flow 통합 실행 ───
# smoke-check / integration-smoke / functional-flow를 각각 호출하면 서버가 3회 기동된다.
# runtime-gate는 서버를 한 번만 기동해 세 검사를 순차 실행하고, 각 결과를
# 기존 verification 키(smokeCheck / integrationSmoke / functionalFlow)에 그대로 기록한 뒤
# 서버를 한 번만 종료한다. 기존 3개 서브커맨드는 하위 호환으로 유지된다.
# 내부 공유 함수: _verify_spec_endpoints / _integration_static_checks / _record_integration_smoke

cmd_runtime_gate() {
  local port="3000"
  local timeout
  timeout=$(config_get '.smoke.timeout' '15')
  local strict=false

  local args=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --strict) strict=true; shift ;;
      --timeout) timeout="${2:?--timeout requires seconds}"; shift 2 ;;
      *) args+=("$1"); shift ;;
    esac
  done
  port="${args[0]:-$port}"

  if ! [[ "$port" =~ ^[0-9]+$ ]] || [[ "$port" -lt 1 || "$port" -gt 65535 ]]; then
    die "runtime-gate: port must be 1-65535, got '$port'"
  fi
  if ! [[ "$timeout" =~ ^[0-9]+$ ]] || [[ "$timeout" -lt 1 ]]; then
    die "runtime-gate: timeout must be a positive integer, got '$timeout'"
  fi

  local strict_label=""
  [[ "$strict" == "true" ]] && strict_label=" [STRICT]"
  echo "=== Runtime Gate (port: $port, timeout: ${timeout}s, single server lifecycle)${strict_label} ==="
  require_jq

  local overall=0

  # ── 서버 1회 기동 ──
  local start_cmd server_up=false
  start_cmd=$(_detect_start_cmd)
  if [[ -n "$start_cmd" ]]; then
    echo "[runtime-gate] Starting server once: $start_cmd"
    if _start_and_wait_server "$start_cmd" "$port" "$timeout" "runtime-gate"; then
      server_up=true
    else
      echo "[runtime-gate] Server did not respond within ${timeout}s"
      echo "Server log (last 5 lines):"
      tail -5 "$SERVER_LOG" 2>/dev/null || true
    fi
  else
    echo "[runtime-gate] No start/dev script detected (library/CLI/serverless project)"
  fi

  # ── (1/3) SPEC 엔드포인트 스모크 → smokeCheck 기록 ──
  echo ""
  echo "[runtime-gate] (1/3) Endpoint smoke check"
  local smoke_result
  local endpoint_json='{"total":0,"pass":0,"fail":0,"details":[]}'
  if [[ -z "$start_cmd" ]]; then
    smoke_result="skip"
    echo "[runtime-gate] smokeCheck: SKIP (no start script)"
  elif [[ "$server_up" != "true" ]]; then
    smoke_result="soft_fail"
    echo "[runtime-gate] smokeCheck: SOFT_FAIL (server did not start)"
  else
    _verify_spec_endpoints "$port" "runtime-gate"
    endpoint_json=$(jq -n \
      --argjson total "$ENDPOINT_TOTAL" --argjson pass "$ENDPOINT_PASS" \
      --argjson fail "$ENDPOINT_FAIL" --argjson details "$ENDPOINT_RESULTS" \
      '{total: $total, pass: $pass, fail: $fail, details: $details}')
    if [[ "$ENDPOINT_FAIL" -gt 0 ]]; then
      smoke_result="soft_fail"
      echo "[runtime-gate] smokeCheck: SOFT_FAIL ($ENDPOINT_FAIL endpoint(s) failed)"
    else
      smoke_result="pass"
      echo "[runtime-gate] smokeCheck: PASS"
    fi
  fi
  if [[ "$strict" == "true" ]] && [[ "$smoke_result" == "soft_fail" ]]; then
    smoke_result="fail"
    echo "[runtime-gate] STRICT MODE: smokeCheck soft_fail upgraded to FAIL"
  fi
  record_verification "smokeCheck" \
    "$(jq -n --arg ts "$(timestamp)" --arg cmd "${start_cmd:-}" --argjson port "$port" \
        --arg result "$smoke_result" --argjson strict "$strict" --argjson endpoints "$endpoint_json" \
        '{timestamp: $ts, command: (if $cmd == "" then null else $cmd end), port: $port,
          result: $result, strict: $strict, method: "runtime-gate", endpoints: $endpoints}')"
  if [[ "$smoke_result" == "soft_fail" ]] || [[ "$smoke_result" == "fail" ]]; then
    append_gate_history "smoke-check" "fail" "{\"method\":\"runtime-gate\",\"result\":\"$smoke_result\"}"
    overall=1
  else
    append_gate_history "smoke-check" "$smoke_result" '{"method":"runtime-gate"}'
  fi

  # ── (2/3) FE↔BE 연동 검증 (정적 3종 + 공유 서버 연결 확인) → integrationSmoke 기록 ──
  echo ""
  echo "[runtime-gate] (2/3) FE-BE integration checks"
  local scope_rc=0
  _integration_scope_applicable "runtime-gate" || scope_rc=$?
  if [[ $scope_rc -eq 1 ]]; then
    overall=1
  elif [[ $scope_rc -eq 0 ]]; then
    _integration_static_checks
    local is_total=$IS_TOTAL is_pass=$IS_PASS is_fail=$IS_FAIL

    # 연결 검사: 별도 기동 없이 공유 서버 상태 재사용
    is_total=$((is_total + 1))
    if [[ "$server_up" == "true" ]]; then
      echo "  [PASS] Backend server is up (shared runtime-gate server)"
      is_pass=$((is_pass + 1))
    else
      echo "  [FAIL] Backend server not running"
      is_fail=$((is_fail + 1))
    fi

    local is_result="pass"
    [[ "$is_fail" -gt 0 ]] && is_result="fail"
    _record_integration_smoke "$is_result" "$is_total" "$is_pass" "$is_fail"
    local is_result_uc
    str_upper is_result_uc "$is_result"
    echo "[runtime-gate] integrationSmoke: ${is_result_uc} ($is_pass/$is_total)"
    [[ "$is_result" == "fail" ]] && overall=1
  fi
  # scope_rc=2 (skip)은 integration-smoke 단독 실행과 동일하게 기록 없이 통과

  # ── (3/3) 기능 플로우 스크립트 (공유 서버가 살아있는 동안 실행) → functionalFlow 기록 ──
  echo ""
  echo "[runtime-gate] (3/3) Functional flow scripts"
  local ff_rc=0
  cmd_functional_flow || ff_rc=$?
  if [[ $ff_rc -eq 1 ]]; then
    overall=1
  fi
  # ff_rc=2 (skip: 스크립트 없음)는 차단하지 않음

  # ── 서버 1회 종료 ──
  _cleanup_server
  trap - EXIT INT TERM

  echo ""
  if [[ $overall -eq 0 ]]; then
    echo "=== RUNTIME GATE: PASS ==="
  else
    echo "=== RUNTIME GATE: FAIL (see individual check results above) ==="
  fi
  return $overall
}
