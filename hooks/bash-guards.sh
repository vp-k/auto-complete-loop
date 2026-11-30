#!/usr/bin/env bash
# PreToolUse:Bash - 통합 디스패처 (호출당 3회 프로세스 기동 오버헤드 제거)
# stdin을 1회만 읽고 command를 1회만 추출하여 아래 검사를 순차 실행한다:
#   1) block-no-verify  : --no-verify / git commit -n 차단 (pre-commit hook 보호)
#   2) commit-msg-guard : [auto] 커밋 메시지의 US-ID suffix 의무화
#   3) verification-write-guard : .claude-verification.json Bash 경유 쓰기 차단
#   4) ralph-write-guard : .claude/ralph-loop.local.md Bash 경유 수정/삭제 차단
#   5) unlock-token-guard : .claude/acceptance-unlock.json Bash 경유 생성/수정 차단
#   6) decision-log-guard : .claude/acl-decisions.jsonl Bash 경유 쓰기/삭제 차단
#   7) context-read-observe : 긴 파일 통째 cat / 상한 없는 테스트 실행 관측 (비차단, 이벤트 기록 + 안내)
# 첫 block에서 즉시 종료. 검사 7은 차단하지 않으며 마지막에 실행된다.
#
# 입력: stdin JSON { "tool_input": { "command": "..." } }
# 출력: 차단 시 {"decision": "block", "reason": "..."}
#       관측만 있을 때 {"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"..."}}
#         (permissionDecision 없음 — 권한 판정에 관여하지 않는다)
#       통과 시 아무 출력 없이 exit 0 (권한 판정에 관여하지 않음 — approve 출력 금지)

set -euo pipefail

# jq 미설치 시 fail-closed
if ! command -v jq &>/dev/null; then
  echo '{"decision": "block", "reason": "jq가 설치되지 않아 명령어를 검증할 수 없습니다. jq를 설치하세요."}'
  exit 0
fi

# 훅 입력: stdin 우선, 비어 있으면 CLAUDE_HOOK_INPUT 폴백 (목업/테스트 호환)
# jq 가 stdin 을 직접 읽는다. cat 으로 받아 printf | jq 로 넘기면 프로그램 하나와 fork 둘이 더 든다.
# -e 를 주면 jq 는 읽은 JSON 값이 없을 때 4 로 끝난다. 그때만 폴백하고, 그 밖의 0 아닌 값은 파싱 실패다.
_in_rc=0
COMMAND=$(jq -er '.tool_input.command // ""' 2>/dev/null) || _in_rc=$?
if [[ $_in_rc -eq 4 ]]; then
  [[ -n "${CLAUDE_HOOK_INPUT:-}" ]] || exit 0
  _in_rc=0
  COMMAND=$(jq -er '.tool_input.command // ""' <<<"$CLAUDE_HOOK_INPUT" 2>/dev/null) || _in_rc=$?
  [[ $_in_rc -ne 4 ]] || exit 0
fi

# JSON 파싱 실패 시 fail-closed
if [[ $_in_rc -ne 0 ]]; then
  echo '{"decision": "block", "reason": "입력 JSON 파싱에 실패했습니다. 명령어를 검증할 수 없어 차단합니다."}'
  exit 0
fi

# command가 비어 있으면 검사할 것이 없음 → 무출력 통과
if [[ -z "$COMMAND" ]]; then
  exit 0
fi

# ─── 공통 유틸 ───

block() {
  printf '{"decision": "block", "reason": %s}\n' "$(printf '%s' "$1" | jq -Rs .)"
  exit 0
}

# 인용부 제거: 이스케이프된 따옴표 → 작은따옴표 문자열 → 큰따옴표 문자열 순으로 제거.
# 커밋 메시지 등 문자열 리터럴 안의 텍스트가 플래그 검사에 오탐되는 것을 방지.
strip_quotes() {
  printf '%s' "$1" | sed -E "s/\\\\[\"']//g; s/'[^']*'//g; s/\"[^\"]*\"//g"
}

# git global option(-C, -c, --git-dir, --work-tree)이 앞에 있어도 commit을 포함하면 검사
GIT_COMMIT_RE='git([[:space:]]+(-C[[:space:]]+\S+|-c[[:space:]]+\S+=\S+|--git-dir[[:space:]]+\S+|--work-tree[[:space:]]+\S+))*[[:space:]]+commit'

# ─── 검사 1: --no-verify / git commit -n 차단 (block-no-verify) ───

NO_VERIFY_MSG='--no-verify는 사용할 수 없습니다. pre-commit hook을 우회하면 품질 게이트가 무력화됩니다. hook 실패 시 근본 원인을 해결하세요.'

# 셸 어휘 분석기 (인용부/백슬래시 인식).
# 정규식·strip_quotes(줄 단위 sed)의 두 결함을 근본 해결한다:
#   (1) 오탐: 여러 줄 큰따옴표 메시지 안의 --no-verify 가 flag 로 오인됨
#   (2) 오검: -nm 처럼 n 이 마지막이 아닌 결합 단축 플래그 미검출
# 출력: 토큰당 1줄, 접두 1문자로 인용 여부 표기 —
#   'u' = 완전 비인용(플래그 후보) / 'q' = 인용·이스케이프 포함(값, 플래그 판정 제외)
#   세그먼트 경계(비인용 ; | &)는 0x1f(US) 단독 줄로 방출.
# bash 3.2 호환: mapfile/연상배열 미사용, 문자 슬라이스만 사용.
_acl_lex() {
  # 주의: `local s="$1" n=${#s}` 는 set -u 하에서 s 미바운드 오류 —
  # 단일 local 문의 우변은 할당 전에 평가되므로 s 선언을 분리한다.
  local s="$1"
  local n=${#s} i=0 c nc q='' tok='' started=0 quoted=0
  _emit() {
    if (( started )); then
      if (( quoted )); then printf 'q%s\n' "$tok"; else printf 'u%s\n' "$tok"; fi
    fi
    tok=''; started=0; quoted=0
  }
  while (( i < n )); do
    c=${s:i:1}
    if [[ -n $q ]]; then
      if [[ $q == '"' && $c == '\' ]]; then
        # 큰따옴표 안 백슬래시는 다음 문자를 이스케이프
        i=$((i+1)); nc=${s:i:1}; tok+=$nc; started=1; quoted=1
      elif [[ $c == "$q" ]]; then
        q=''            # 닫는 따옴표 — 문자 자체는 버림
      else
        tok+=$c; started=1; quoted=1
      fi
    else
      case $c in
        "'")  q="'"; started=1; quoted=1 ;;   # 여는 작은따옴표
        '"')  q='"'; started=1; quoted=1 ;;   # 여는 큰따옴표
        '\')  i=$((i+1)); nc=${s:i:1}; tok+=$nc; started=1; quoted=1 ;;  # 이스케이프
        [[:space:]]) _emit ;;
        ';'|'|'|'&') _emit; printf '\037\n' ;;   # 세그먼트 경계
        *)   tok+=$c; started=1 ;;
      esac
    fi
    i=$((i+1))
  done
  _emit
}

# 한 세그먼트(토큰 배열 seg[])가 git commit/push 인지 판별하고 no-verify 플래그를 차단.
# 접두는 '토큰 pfx' 형태: pfx 는 seg[i]:0:1, 값은 ${seg[i]:1}
_acl_scan_seg() {
  local count=${#seg[@]}
  (( count )) || return 0
  # 첫 토큰이 git 이어야 함 (인용 여부 무관)
  [[ ${seg[0]:1} == git ]] || return 0
  local idx=1 t sub=''
  # git 글로벌 옵션(-C/-c/--git-dir/--work-tree 는 인자 1개 소비) 건너뛰기
  while (( idx < count )); do
    t=${seg[idx]:1}
    case $t in
      -C|-c|--git-dir|--work-tree) idx=$((idx+2)); continue ;;
      -*) idx=$((idx+1)); continue ;;
      *)  sub=$t; break ;;
    esac
  done
  [[ -n $sub ]] || return 0
  [[ $sub == commit || $sub == push ]] || return 0

  local j pfx val
  # --no-verify: commit·push 공통 차단 (비인용 토큰만)
  for (( j=idx+1; j<count; j++ )); do
    pfx=${seg[j]:0:1}; val=${seg[j]:1}
    [[ $pfx == u && $val == '--no-verify' ]] && block "$NO_VERIFY_MSG"
  done
  # 단축 -n(그리고 -nm/-vn 등 결합) 차단: commit 한정 (push -n 은 dry-run)
  if [[ $sub == commit ]]; then
    for (( j=idx+1; j<count; j++ )); do
      pfx=${seg[j]:0:1}; val=${seg[j]:1}
      [[ $pfx == u ]] || continue         # 인용된 값은 플래그 아님
      [[ $val == --* ]] && continue        # 롱 플래그는 이 검사 대상 아님
      [[ $val == -*n* ]] && block "$NO_VERIFY_MSG"   # 단일 대시 번들에 n 포함
    done
  fi
  return 0
}

check_no_verify() {
  # 사전 필터: 어휘 분석기가 git 으로 읽는 토큰은 따옴표와 백슬래시를 빼면 g,i,t 가 붙어 있다.
  # 그 문자열에 git 이 없으면 어떤 세그먼트도 git 으로 시작하지 않는다 (bash 내장 비교, 프로세스 없음).
  local flat=${COMMAND//[\'\"\\]/}
  [[ $flat == *git* ]] || return 0
  local line
  local -a seg=()
  # 프로세스 치환으로 메인 셸에서 읽어야 block()의 exit 가 훅을 종료시킴
  while IFS= read -r line; do
    if [[ $line == $'\037' ]]; then
      _acl_scan_seg
      seg=()
    else
      seg+=("$line")
    fi
  done < <(_acl_lex "$COMMAND")
  _acl_scan_seg
  return 0
}

# ─── 검사 2: [auto] 커밋 메시지 US-ID suffix 의무화 (commit-msg-guard) ───

check_commit_msg() {
  # 사전 필터: GIT_COMMIT_RE 는 낱말 commit 으로 끝난다. 없으면 grep 없이 통과
  [[ $COMMAND == *commit* ]] || return 0
  # git commit 커맨드가 아니면 통과
  if ! printf '%s' "$COMMAND" | grep -qE "$GIT_COMMIT_RE"; then
    return 0
  fi

  # -m / --message 플래그가 없으면 (에디터 사용) 본 검사는 관여하지 않음
  if ! printf '%s' "$COMMAND" | grep -qE -- '(-m.|--message[[:space:]=])'; then
    return 0
  fi

  # [auto] 표식이 없으면 통과 (수동 커밋)
  if ! printf '%s' "$COMMAND" | grep -qE '\[auto\]'; then
    return 0
  fi

  # 면제 키워드 (스코프 전역 커밋은 US-ID 불필요)
  local exempt='스캐폴딩|scaffolding|infrastructure|E2E 프레임워크|E2E framework|최종 검증|폴리싱|polishing|Directive:|Rejected:|Consensus:|Scope-risk:'
  if printf '%s' "$COMMAND" | grep -qE "$exempt"; then
    return 0
  fi

  # US-F-### 또는 US-B-### 존재 체크
  if printf '%s' "$COMMAND" | grep -qE 'US-[FB]-[0-9]+'; then
    return 0
  fi

  block '[auto] 커밋 메시지에 User Story ID suffix가 누락되었습니다. 형식: `[auto] <내용> [US-F-###]` 또는 `[auto] <내용> [US-B-###]`. 여러 US 관련 시 쉼표 구분: [US-F-001,US-B-002]. 면제 대상(스캐폴딩/인프라/최종 검증/폴리싱/Directive 등)이면 해당 키워드를 메시지에 포함하세요.'
}

# ─── 검사 3: .claude-verification.json 쓰기 조작 차단 (verification-write-guard) ───
# 판정 규칙:
#   1. 명령에 파일명(word-boundary 매칭)이 없으면 통과
#      (부분일치 오탐 방지: .claude-verification.json.bak 등은 다른 파일로 취급)
#   2a. 파일명으로의 리다이렉트(>, >>, >|) → 차단
#   2b. 파일명이 "인용부 밖"에만 있으면: 인용부 제거본을 세그먼트(;|& 분할)로 나눠
#       파일명이 포함된 세그먼트에 쓰기 가능 명령이 있을 때만 차단.
#       파일명이 없는 세그먼트의 쓰기 명령은 파일을 지명할 수 없으므로 허용
#       (예: cat .claude-verification.json | python -m json.tool 은 읽기 전용 → 통과)
#       파일명이 인용부 "안"에 있으면 세그먼트 판별이 불가능하므로 기존 fail-closed
#       유지: 쓰기 가능 명령이 명령 어디에든 있으면 차단.
#   2c. 예외: xargs/parallel은 stdin을 "인자"로 전달하므로 파일명이 명령 어디에든
#       있으면 fail-closed 차단 (echo file | xargs rm 류 우회 방지)
#   3. 그 외 = 읽기 전용 참조 → 통과
# 신뢰 모델: 우발적/1차 시도 차단 + 우회 흔적 감사가 목적 (완전 차단 불가능).

VG_BLOCK_MSG='verification.json은 게이트 스크립트 전용 증거 파일 — 직접 수정 금지. 결과를 바꾸려면 해당 게이트를 재실행하라 (shared-gate.sh <gate>). 읽기 전용 참조(cat/grep/jq 조회, 파이프로 넘긴 뒤 파일명을 지명하지 않는 필터)는 허용되지만, 파일명과 같은 세그먼트에 쓰기 가능 명령이 있으면 안전을 위해 차단된다 (fail-closed).'

# 일반화: <파일 리터럴> <파일 regex 코어(이스케이프됨)> <차단 메시지>
# 규칙은 위 주석(1/2a/2b/2c/3)과 동일 — 보호 파일별로 재사용한다.
_check_file_write() {
  local file_lit="$1" file_core="$2" msg="$3"
  local target_re redir_re write_cmds_re segs _seg
  # word-boundary: 앞뒤가 파일명 구성문자(영숫자 . _ -)가 아니어야 매칭
  target_re="(^|[^A-Za-z0-9._-])${file_core}([^A-Za-z0-9._-]|\$)"

  # 규칙 1의 사전 필터: target_re 는 파일명을 그대로 담는다. 명령에 파일명 문자열이 없으면 grep 없이 통과
  [[ $COMMAND == *"$file_lit"* ]] || return 0
  # 규칙 1: 파일명이 없으면 무조건 통과 (shared-gate.sh 게이트 호출은 영향 없음)
  if ! printf '%s' "$COMMAND" | grep -qE "$target_re"; then
    return 0
  fi

  # 규칙 2a: 해당 파일명으로의 리다이렉트 (>, >>, >| — jq/echo/: > 등 모든 형태)
  redir_re='>[>|]?[[:space:]]*["'\'']?[^"'\''[:space:]<>|;&]*'"${file_core}"'([^A-Za-z0-9._-]|$|["'\''])'
  if printf '%s' "$COMMAND" | grep -qE "$redir_re"; then
    block "$msg"
  fi

  # 규칙 2c: stdin→인자 전달자(xargs/parallel)는 위치 무관 fail-closed
  if printf '%s' "$COMMAND" | grep -qE '(^|[[:space:]|;&(`])(xargs|parallel)([[:space:]]|$|["'\''])'; then
    block "$msg"
  fi

  # 규칙 2b: 파일명이 포함된 세그먼트에 쓰기 가능 명령 존재 시 차단
  write_cmds_re='(^|[[:space:]|;&(`])(tee|sed|mv|cp|rm|truncate|dd|sponge|install|rsync|shred|perl|awk|gawk|python[0-9.]*|node|deno|bun|ruby|php|eval|bash|sh|zsh|dash|ksh|touch)([[:space:]]|$|["'\''])'

  # 파일명이 인용부 안에 있는지 판별 (기존 fail-closed 규칙)
  local stripped occ_orig occ_stripped
  stripped=$(strip_quotes "$COMMAND")
  occ_orig=$(printf '%s' "$COMMAND" | grep -oF "$file_lit" | wc -l || true)
  occ_stripped=$(printf '%s' "$stripped" | grep -oF "$file_lit" | wc -l || true)
  if [[ "${occ_orig:-0}" -ne "${occ_stripped:-0}" ]]; then
    if printf '%s' "$COMMAND" | grep -qE "$write_cmds_re"; then
      block "$msg"
    fi
    return 0
  fi

  # 파일명이 전부 인용부 밖 → 세그먼트 분석
  segs=$(printf '%s\n' "$stripped" | tr ';|&' '\n')
  while IFS= read -r _seg; do
    printf '%s' "$_seg" | grep -qE "$target_re" || continue
    if printf '%s' "$_seg" | grep -qE "$write_cmds_re"; then
      block "$msg"
    fi
  done <<< "$segs"

  # 규칙 3: 읽기 전용 참조 → 통과
  return 0
}

check_verification_write() {
  _check_file_write '.claude-verification.json' '\.claude-verification\.json' "$VG_BLOCK_MSG"
}

# ─── 검사 4: Ralph 루프 상태 파일 보호 (최종 락 우회 방지) ───
# 실전 검증 실측: 모델이 promise 미인식 상황에서 rm -f로 ralph 파일을 삭제해
# 루프를 우회 종료했다. 파일 삭제는 "사용자의" 탈출구이며 모델의 것이 아니다.
RALPH_BLOCK_MSG='Ralph 루프 상태 파일(.claude/ralph-loop.local.md)은 stop-hook 전용 — 모델이 수정/삭제하면 최종 검증 락을 우회하게 되므로 금지. 루프를 끝내려면 (a) 완주 조건(게이트)을 충족시키거나 (b) 진퇴양난이면 AskUserQuestion으로 사용자에게 강제 종료(파일 삭제는 사용자 몫)를 요청하라. 읽기는 허용.'

check_ralph_write() {
  _check_file_write 'ralph-loop.local.md' 'ralph-loop\.local\.md' "$RALPH_BLOCK_MSG"
}

# ─── 검사 5: acceptance unlock 토큰 보호 (승인 위조 방지) ───
# protect-files-guard 는 토큰이 존재하면 SPEC.md / tests/acceptance/** 편집을 한시 허용한다.
# 토큰을 echo/jq 리다이렉트로 손수 만들면 그 완화가 사용자 승인 없이 열리므로, 발급은
# shared-gate.sh acceptance-unlock(--approved-by-user 검증) 만, 소비는 acceptance-freeze 만 한다.
UNLOCK_BLOCK_MSG='acceptance-unlock.json은 승인 토큰 — 직접 생성/수정/삭제 금지. 동결 해제는 사용자 승인 후 shared-gate.sh acceptance-unlock --approved-by-user --reason "<사유>" 로만 발급하고, 재동결(shared-gate.sh acceptance-freeze --approved-by-user)이 토큰을 소비한다. 읽기는 허용.'

check_unlock_token_write() {
  _check_file_write 'acceptance-unlock.json' 'acceptance-unlock\.json' "$UNLOCK_BLOCK_MSG"
}

# ─── 검사 6: 결정 로그 보호 (이유 없는 결정 세탁 방지) ───
# stop-hook 은 완주 시 이번 iteration 의 결정 기록이 로그에 있는지를 fail-closed 로 본다.
# record-decision 은 --why 가 없으면 거부하지만, echo/jq 리다이렉트로 한 줄을 손수 붙이면 그 검사가
# 비어 버린다. 쓰기는 record-decision 만, 조회는 record-decision --list(또는 cat/jq 읽기)로 한다.
DECISION_BLOCK_MSG='acl-decisions.jsonl은 결정 로그 — 직접 쓰기/수정/삭제 금지. 기록은 shared-gate.sh record-decision --what "<결정>" --why "<이유>" 로만 한다(이유 없으면 거부). 읽기(cat/jq 조회, record-decision --list)는 허용.'

check_decision_log_write() {
  _check_file_write 'acl-decisions.jsonl' 'acl-decisions\.jsonl' "$DECISION_BLOCK_MSG"
}


# ─── 검사 7: 컨텍스트 채움 관측 (비차단) ───
# 목적: "긴 파일을 통째로 cat / 테스트를 상한 없이 실행 → 출력이 컨텍스트를 채움 → compact 반복"의
#   원인을 사실로 남긴다. v4.24.0 사용률 계측은 총량만 알고 무엇이 채웠는지는 모른다.
# 차단하지 않는다: 차단은 토큰을 줄이지 못하고(잘라서 두 번 읽는다) 대안 탐색 턴만 더한다.
#   대신 이벤트(context.read.large / context.run.uncapped)를 기록하고 대안을 한 줄 안내한다.
#   안내는 Claude Code 버전에 따라 모델에 보이지 않을 수 있다 — 이벤트가 확실한 채널이며
#   session-start 가 누적치를 다음 세션 경고로 주입한다.
# 범위: ACL 실행 중인 프로젝트(ralph-loop 파일 또는 progress 파일 존재)에서만. 다른 프로젝트에
#   .claude/acl-events.jsonl 을 만들지 않는다.
# 판정:
#   (a) cat/type/less/more 의 파일 인자가 임계(ACL_LARGE_READ_LINES, 기본 300줄)를 넘는데
#       파이프 필터(head/tail/grep/sed/awk/jq/wc/cut/sort/uniq/rg)가 명령 어디에도 없으면 → read.large
#   (b) 테스트 러너 명령(npm test 류/pytest/go test/cargo test/flutter test/bats/...)이
#       shared-gate.sh 경유가 아니고, run-capped 도 아니고, 파이프 필터도 리다이렉트도 없으면 → run.uncapped
#       (게이트 스크립트는 내부에서 tail 로 상한을 걸므로 제외)

CONTEXT_OBS_NOTES=""

_ctx_acl_active() {
  [[ -f ".claude/ralph-loop.local.md" ]] && return 0
  local _p
  for _p in .claude-*progress*.json; do
    [[ -f "$_p" ]] && return 0
  done
  return 1
}

_ctx_log_event() {
  # scripts/lib/utils.sh 의 log_event 를 단일 출처로 재사용 (크기 캡 포함)
  local _dir _root
  _dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
  _root="$(cd "${_dir}/.." && pwd)"
  if [[ -f "${_root}/scripts/lib/utils.sh" ]]; then
    # shellcheck source=../scripts/lib/utils.sh
    . "${_root}/scripts/lib/utils.sh"
    log_event "$1" "$2" || true
  fi
}

_ctx_iteration() {
  local it=0
  if [[ -f ".claude/ralph-loop.local.md" ]]; then
    it=$(sed -n 's/^iteration:[[:space:]]*\([0-9]\+\).*/\1/p' ".claude/ralph-loop.local.md" 2>/dev/null | head -1 || true)
  fi
  [[ "$it" =~ ^[0-9]+$ ]] || it=0
  printf '%s' "$it"
}

CTX_FILTER_RE='\|[[:space:]]*(head|tail|grep|egrep|fgrep|rg|sed|awk|gawk|jq|wc|cut|sort|uniq|less|more|tee)([[:space:]]|$)'
CTX_TEST_RE='(^|[[:space:]|;&(`])((npm|pnpm|yarn|bun)[[:space:]]+(run[[:space:]]+)?test(:[A-Za-z0-9_-]+)?|npx[[:space:]]+(jest|vitest|mocha|playwright[[:space:]]+test|cypress[[:space:]]+run)|(python[0-9.]*[[:space:]]+-m[[:space:]]+)?pytest|go[[:space:]]+test|cargo[[:space:]]+test|flutter[[:space:]]+test|dart[[:space:]]+test|bats|mvn[[:space:]]+test|gradle[[:space:]]+test|dotnet[[:space:]]+test|rspec|phpunit|bundle[[:space:]]+exec[[:space:]]+rspec)([[:space:]]|$)'

check_context_read_observe() {
  _ctx_acl_active || return 0

  # 인용 문자열 안의 러너/필터 이름(커밋 메시지 "npm test 실패 수정" 등)에 반응하지 않도록 인용부를 벗겨 판정.
  # 따옴표가 없으면 벗길 것이 없으므로 sed 를 띄우지 않는다 (뒤의 grep 은 줄 단위라 끝 줄바꿈 차이는 무관).
  # Windows 의 jq 는 줄 끝을 CRLF 로 쓴다. sed 는 줄 끝 CR 을 지우므로, 건너뛸 때도 같이 지워 결과를 맞춘다.
  local cmd_bare
  case $COMMAND in
    *[\'\"]*) cmd_bare=$(strip_quotes "$COMMAND") ;;
    *) cmd_bare=${COMMAND//$'\r\n'/$'\n'} ;;
  esac
  # 사전 필터: (a)는 cat/type/less/more, (b)는 CTX_TEST_RE 의 러너 낱말이 있어야 성립한다.
  # 벗긴 뒤의 문자열로 거르므로 ca""t 처럼 벗겨야 붙는 낱말도 놓치지 않는다.
  case $cmd_bare in
    *cat*|*type*|*less*|*more*|*test*|*jest*|*mocha*|*cypress*|*bats*|*rspec*|*phpunit*) ;;
    *) return 0 ;;
  esac

  local threshold="${ACL_LARGE_READ_LINES:-300}"
  if ! [[ "$threshold" =~ ^[0-9]+$ ]] || [[ "$threshold" -lt 1 ]]; then threshold=300; fi
  local has_filter="false"
  printf '%s' "$cmd_bare" | grep -qE "$CTX_FILTER_RE" && has_filter="true"
  # iteration 은 이벤트를 남길 때만 읽는다 (sed 프로세스를 관측 없는 호출에서 아낀다)
  local it=""

  # (a) 긴 파일 통째 cat
  if [[ "$has_filter" == "false" ]] && printf '%s' "$cmd_bare" | grep -qE '(^|[[:space:]|;&(`])(cat|type|less|more)([[:space:]]|$)'; then
    local segs _seg _tok lines bytes reported=""
    segs=$(printf '%s\n' "$cmd_bare" | tr ';|&' '\n')
    while IFS= read -r _seg; do
      printf '%s' "$_seg" | grep -qE '(^|[[:space:](`])(cat|type|less|more)([[:space:]]|$)' || continue
      # 리다이렉트/heredoc 가 있는 세그먼트는 쓰기다 (cat > file <<EOF) — 읽기로 세지 않는다
      printf '%s' "$_seg" | grep -qE '<<|>' && continue
      for _tok in $_seg; do
        case "$_tok" in cat|type|less|more|-*|'<'|'>'|'>>') continue ;; esac
        _tok="${_tok//\\//}"
        [[ -f "$_tok" ]] || continue
        lines=$(wc -l < "$_tok" 2>/dev/null | tr -d ' ' || echo 0)
        [[ "$lines" =~ ^[0-9]+$ ]] || continue
        [[ "$lines" -gt "$threshold" ]] || continue
        bytes=$(wc -c < "$_tok" 2>/dev/null | tr -d ' ' || echo 0)
        [[ "$bytes" =~ ^[0-9]+$ ]] || bytes=0
        [[ -n "$it" ]] || it=$(_ctx_iteration)
        _ctx_log_event "context.read.large" "$(jq -cn --arg tool "Bash" --arg f "$_tok" --argjson l "$lines" --argjson b "$bytes" --argjson th "$threshold" --argjson it "$it" \
          '{tool:$tool, file:$f, lines:$l, bytes:$b, offset:0, threshold:$th, iteration:$it}' 2>/dev/null || echo '{}')"
        reported="${reported}${reported:+, }$(basename "$_tok")(${lines}줄)"
      done
    done <<< "$segs"
    if [[ -n "$reported" ]]; then
      CONTEXT_OBS_NOTES="${CONTEXT_OBS_NOTES}[read-guard] ${reported} 을(를) 통째로 출력한다(임계 ${threshold}줄) — 컨텍스트를 채워 compact 를 부른다. 문서는 shared-gate.sh doc-section --file <파일> <US-ID|제목>, 로그는 grep -n 으로 실패 줄만, 상태 JSON 은 shared-gate.sh status 로 본다. "
    fi
  fi

  # (b) 상한 없는 테스트 실행
  if printf '%s' "$cmd_bare" | grep -qE "$CTX_TEST_RE"; then
    if ! printf '%s' "$cmd_bare" | grep -qE '(shared-gate\.sh|run-capped)' \
       && [[ "$has_filter" == "false" ]] \
       && ! printf '%s' "$cmd_bare" | grep -qE '>[>|]?[[:space:]]*[^[:space:]&]'; then
      local cmd_show="$COMMAND"
      [[ ${#cmd_show} -gt 200 ]] && cmd_show="${cmd_show:0:200}…"
      [[ -n "$it" ]] || it=$(_ctx_iteration)
      _ctx_log_event "context.run.uncapped" "$(jq -cn --arg c "$cmd_show" --argjson it "$it" '{cmd:$c, iteration:$it}' 2>/dev/null || echo '{}')"
      CONTEXT_OBS_NOTES="${CONTEXT_OBS_NOTES}[run-guard] 테스트 출력이 상한 없이 컨텍스트에 실린다. shared-gate.sh run-capped -- <명령> 으로 바꾸면 전체 로그는 파일에, 컨텍스트에는 종료코드·실패 줄·tail 만 남는다 (게이트 경유 quality-gate/acceptance-gate 는 이미 상한 있음). "
    fi
  fi

  if [[ -n "$CONTEXT_OBS_NOTES" ]]; then
    jq -cn --arg n "$CONTEXT_OBS_NOTES" '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $n}}'
  fi
  return 0
}

# ─── 순차 실행 (기존 hooks.json 등록 순서와 동일) ───
check_no_verify
check_commit_msg
check_verification_write
check_ralph_write
check_unlock_token_write
check_decision_log_write
# 검사 7은 차단 검사 전부를 통과한 뒤에만 실행 (차단이 우선, 관측은 비차단)
check_context_read_observe

# 전 검사 통과 → 무출력 (권한 판정 유보; 검사 7 안내가 있으면 위에서 additionalContext 만 출력)
exit 0
