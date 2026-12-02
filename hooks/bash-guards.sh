#!/usr/bin/env bash
# PreToolUse:Bash - 통합 디스패처 (호출당 3회 프로세스 기동 오버헤드 제거)
# stdin을 1회만 읽고 command를 1회만 추출하여 아래 검사를 순차 실행한다:
#   1) block-no-verify  : git commit/push 의 --no-verify(줄임 포함), commit -n, -c core.hooksPath 차단
#   2) commit-msg-guard : [auto] 커밋 메시지(-m, --message, -F - 의 heredoc)의 US-ID suffix 의무화
#      검사 1, 2 는 셸 어휘 분석기 하나로 판정한다 (check_git)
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

# Windows 의 jq 는 여러 줄 명령을 CRLF 로 넘긴다. 셸이 보는 줄바꿈으로 한 번만 맞춘다
COMMAND=${COMMAND//$'\r\n'/$'\n'}
_NL=$'\n'
_BSNL="\\$_NL"
# 백슬래시 줄 잇기를 지운 사본. 검사 3~6 의 정규식은 줄 단위라, 잇지 않으면 나뉜 명령과 파일 이름을 놓친다
JOINED=${COMMAND//"$_BSNL"/}
# 검사 1~6 은 바이트 단위로 다룬다 (속도, 한글 메시지의 길이 계산). 검사 7 앞에서 되돌린다
_ACL_LC_SET=${LC_ALL+x}
_ACL_LC=${LC_ALL-}
LC_ALL=C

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

# ─── 검사 1, 2: git commit/push 의 hook 우회와 [auto] 메시지 (셸 어휘 분석) ───
# 셸이 실제로 실행할 낱말로 판정한다. 정규식과 줄 단위 sed 로는 아래를 함께 맞출 수 없었다.
#   - 줄바꿈은 명령 경계다. heredoc 본문은 데이터다.
#   - 셸은 따옴표를 벗긴다. "--no-verify" 도 플래그다. 값인지는 위치로만 정한다. -m 다음 낱말은 값이다.
#   - 백슬래시 줄 잇기, $( ), 백틱, ( ), 변수 대입, 예약어, 감싸는 명령(env, sudo, time 등) 뒤의 git 도 본다.
#   - bash -c 의 문자열, eval 의 인자, 셸에 넘긴 heredoc 은 다시 분석한다.
#   - $'…' 의 이스케이프는 bash 로 푼다. 연산자 글자 사이의 줄 잇기도 셸처럼 지운다.
#   - 명령 자리 낱말이 실행 때 정해지면("$GIT", $(which git)) git 이나 셸로 보고 뒤 인자를 검사한다.
# 사전 필터 _acl_may 는 분석기가 막을 수 없는 명령만 건너뛴다. 근거는 그 함수 위 설명에 있다.
# 보지 못하는 것: 변수 값, alias, 스크립트 파일, git config 로 바꾼 설정, 인자 낱말 안의 명령 치환(com$()mit).
#   목록은 CHANGELOG 4.29.3 에 있다.
# 성능: 아래에서 LC_ALL=C 로 바이트 단위로 다룬다. 특수 문자 사이를 한 번에 잘라 내고 글자 단위로 돌지 않는다.
#       주 루프는 남은 원문을 _ACL_WIN 길이만큼만 잘라 본다. 남은 원문 전체를 매번 복사하면 긴 명령에서 시간이 제곱으로 는다.

NO_VERIFY_MSG='--no-verify는 사용할 수 없습니다. pre-commit hook을 우회하면 품질 게이트가 무력화됩니다. hook 실패 시 근본 원인을 해결하세요.'
HOOKSPATH_MSG='core.hooksPath를 바꿔 commit/push 하면 저장소 hook이 돌지 않습니다. pre-commit hook을 우회하면 품질 게이트가 무력화됩니다. -c core.hooksPath / --config-env 없이 실행하고, hook 실패 시 근본 원인을 해결하세요.'
COMPLEX_MSG='명령 안에 다시 분석할 문자열(bash -c, eval, 확장 안의 $( ))이 너무 많아 검증할 수 없습니다. 명령을 나눠 실행하세요.'
AUTO_MSG='[auto] 커밋 메시지에 User Story ID suffix가 누락되었습니다. 형식: `[auto] <내용> [US-F-###]` 또는 `[auto] <내용> [US-B-###]`. 여러 US 관련 시 쉼표 구분: [US-F-001,US-B-002]. 면제 대상(스캐폴딩/인프라/최종 검증/폴리싱/Directive 등)이면 해당 키워드를 메시지에 포함하세요.'

_ACL_QCAP=16
# 주 루프가 한 번에 보는 원문 길이. 매 단계 남은 원문 전체를 복사하면 긴 명령에서 비용이 제곱으로 는다
_ACL_WIN=512
_ACL_AUTO_RE='\[[Aa][Uu][Tt][Oo]\]'
_ACL_USID_RE='US-[FB]-[0-9]+'
_ACL_EXEMPT_RE='스캐폴딩|scaffolding|infrastructure|E2E 프레임워크|E2E framework|최종 검증|폴리싱|polishing|Directive:|Rejected:|Consensus:|Scope-risk:'
_ACL_ASSIGN_RE='^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?='
_ACL_FD_RE='^([0-9]+|\{[A-Za-z_][A-Za-z0-9_]*\})$'
# 낱말을 끊는 문자. 비인용 / 큰따옴표 안 / heredoc 본문(확장만) 순서
_ACL_STOP_U="[[:space:]'\"\\\\\`\$;|&()<>#]"
_ACL_STOP_D="[\"\\\\\`\$]"
_ACL_STOP_H="[\\\\\`\$]"
_ACL_ANSI="[\\\\']"
_ACL_PAREN='[()]'
_ACL_BRACE='[{}]'
_TAB=$'\t'

# 분석 결과 (분석할 때마다 비운다)
#   W_TXT 따옴표를 벗긴 낱말, W_FL 표시, W_B / W_E 원문 위치
#   표시: q 인용 포함, d 실행 때 값이 정해짐, r 리다이렉트 대상, h heredoc 구분자, H here-string, x 데이터
#   S_W 세그먼트별 낱말 번호, S_HD 세그먼트별 heredoc 본문, S_HS 세그먼트별 here-string
L_SRC=''; NW=0; L_SEGN=0
W_TXT=(); W_FL=(); W_B=(); W_E=(); S_W=(); S_HD=(); S_HS=()
Q_TXT=(); Q_MODE=(); QN=0; _ACL_MSG_BAD=0

# 낱말 하나를 내보낸다. 아래 _acl_* 보조 함수는 _acl_lex 의 지역 변수를 동적 범위로 쓴다.
_acl_emit() {
  (( ws )) || return 0
  local fl=$wf
  if (( pr )); then fl+=r; pr=0
  elif (( ph )); then
    fl+=h
    hd_d[nh]=$word; hd_s[nh]=$((ph - 1)); hd_g[nh]=$sg; hd_q[nh]=0
    case $wf in *q*) hd_q[nh]=1 ;; esac
    nh=$((nh + 1)); ph=0
  elif (( phs )); then fl+=H; S_HS[sg]+=$word$'\n'; phs=0
  fi
  W_TXT[NW]=$word; W_FL[NW]=$fl; W_B[NW]=$wb; W_E[NW]=$i
  S_W[sg]+="$NW "
  NW=$((NW + 1))
  word=''; ws=0; wf=''
  return 0
}

_acl_seg() { L_SEGN=$((L_SEGN + 1)); sg=$L_SEGN; pr=0; ph=0; phs=0; }

# 틀(frame): ( 부분 셸 P, <( >( Q, $( S, 큰따옴표 안 $( T, 백틱 B, 큰따옴표 안 백틱 C
_acl_push() {
  F_K[fd]=$1; F_W[fd]=$word; F_WS[fd]=$ws; F_WF[fd]=$wf; F_WB[fd]=$wb; F_SG[fd]=$sg; F_DQ[fd]=$dq
  F_PR[fd]=$pr; F_PH[fd]=$ph; F_PHS[fd]=$phs
  fd=$((fd + 1))
  word=''; ws=0; wf=''; dq=0; pr=0; ph=0; phs=0
  L_SEGN=$((L_SEGN + 1)); sg=$L_SEGN
  return 0
}

_acl_pop() {
  _acl_emit
  fd=$((fd - 1))
  word=${F_W[fd]}; ws=${F_WS[fd]}; wf=${F_WF[fd]}; wb=${F_WB[fd]}; sg=${F_SG[fd]}; dq=${F_DQ[fd]}
  pr=${F_PR[fd]}; ph=${F_PH[fd]}; phs=${F_PHS[fd]}
  if [[ ${F_K[fd]} == P ]]; then
    # 부분 셸이 끝나면 새 명령이다: f() { git …; } 의 { 뒤도 명령 자리로 본다
    L_SEGN=$((L_SEGN + 1)); sg=$L_SEGN
  else
    word+='$()'; wf+=d
  fi
  return 0
}

# 사전 필터. 분석기가 막을 수 있는 문자열이면 0 을 돌려준다. bash 내장 비교만 쓰고 프로세스를 띄우지 않는다.
# 분석기는 하위 명령이 정확히 commit 이나 push 인 git 만 막는다. 이 낱말이 만들어질 수 없으면 건너뛴다.
#   - 분석기는 낱말을 만들 때 원문에서 ' " \ $ 줄바꿈만 뺀다. <<- 본문은 줄 앞 탭도 뺀다.
#   - 다시 분석하는 문자열도 바깥 원문에서 이 글자만 빠진 것이다. eval 은 낱말을 빈칸으로 이으므로 글자가 새로 붙지 않는다.
#   - 그래서 이 여섯 글자를 모두 빼도 commit 과 push 가 없으면 분석기도 막지 않는다.
#   - 예외는 $'…' 의 이스케이프다. 어느 겹의 $' 든 원문에서는 $ 와 ' 사이에 위 여섯 글자만 있다.
#     " \ 줄바꿈 탭을 빼면 그 사이에는 $ 와 ' 만 남는다. $ 로 시작해 ' 로 끝나는 이런 글자열에는 늘 $' 가 있다.
#     그래서 이 네 글자를 뺀 뒤 $' 가 있고 원문에 \ 가 있으면 분석기로 넘긴다.
_acl_may() {
  case $1 in *[Cc][Oo][Mm][Mm][Ii][Tt]*|*[Pp][Uu][Ss][Hh]*) return 0 ;; esac
  case $1 in *[\'\"\\\$$'\n\t']*) ;; *) return 1 ;; esac
  local f=$1 e=0
  case $1 in *\$*) case $1 in *\'*) case $1 in *\\*) e=1 ;; esac ;; esac ;; esac
  if (( e )); then
    _acl_del "$f" $'"\\\n\t'; f=$_AD
    case $f in *\$\'*) return 0 ;; esac
    _acl_del "$f" "'\$"; f=$_AD
  else
    _acl_del "$f" $'\'"\\$\n\t'; f=$_AD
  fi
  case $f in *[Cc][Oo][Mm][Mm][Ii][Tt]*|*[Pp][Uu][Ss][Hh]*) return 0 ;; esac
  return 1
}

# $1 에서 $2 의 글자를 모두 뺀 결과를 _AD 에 둔다.
# ${s//[…]/} 대신 IFS 로 쪼개 다시 잇는다. 치환은 맞는 글자가 많으면 시간이 제곱으로 는다
_acl_del() {
  local -a p=(); local o=$IFS
  IFS=$2
  case $- in *f*) p=($1) ;; *) set -f; p=($1); set +f ;; esac
  IFS=$o
  _AD=''
  # 빈 배열도 set -u 아래 bash 3.2에서 오류 없이 펼친다.
  printf -v _AD '%s' ${p[@]+"${p[@]}"}
  return 0
}

# 다시 분석할 문자열을 큐에 넣는다. 분석기가 막을 수 없는 문자열은 넣지 않는다.
# $1 문자열, $2 모드 (0 명령, 2 확장만 보는 데이터)
_acl_qcmd() {
  _acl_may "$1" || return 0
  Q_TXT[QN]=$1; Q_MODE[QN]=${2:-0}; QN=$((QN + 1))
  return 0
}
_acl_qexp() { case $1 in *'$('*|*'`'*) _acl_qcmd "$1" 2 ;; esac; return 0; }

# 산술 (( … )) 의 끝을 찾는다. $1 내용 시작. 찾으면 AE = 닫는 )) 다음 위치
_acl_arith() {
  local j=$1 dep=0 r ch
  while (( j < n )); do
    r=${src:j}; ch=${r%%$_ACL_PAREN*}
    [[ $ch != "$r" ]] || return 1
    j=$((j + ${#ch}))
    if [[ ${src:j:1} == '(' ]]; then dep=$((dep + 1))
    elif (( dep )); then dep=$((dep - 1))
    else
      [[ ${src:j+1:1} == ')' ]] || return 1
      AE=$((j + 2)); return 0
    fi
    j=$((j + 1))
  done
  return 1
}

# ${ … } 의 끝. $1 내용 시작. AE = 닫는 } 다음 위치 (닫히지 않으면 끝 너머)
_acl_brace() {
  local j=$1 dep=0 r ch
  while (( j < n )); do
    r=${src:j}; ch=${r%%$_ACL_BRACE*}
    [[ $ch != "$r" ]] || break
    j=$((j + ${#ch}))
    if [[ ${src:j:1} == '{' ]]; then dep=$((dep + 1))
    elif (( dep )); then dep=$((dep - 1))
    else AE=$((j + 1)); return 0
    fi
    j=$((j + 1))
  done
  AE=$((n + 1))
  return 0
}

# $'…' 의 끝. $1 내용 시작. AC = 내용 원문, AE = 닫는 ' 다음 위치
_acl_ansic() {
  local j=$1 r ch
  AC=''
  while (( j < n )); do
    r=${src:j}; ch=${r%%$_ACL_ANSI*}
    AC+=$ch; j=$((j + ${#ch}))
    (( j < n )) || break
    if [[ ${src:j:1} == "'" ]]; then AE=$((j + 1)); return 0; fi
    AC+=${src:j:2}; j=$((j + 2))
  done
  AE=$((n + 1))
  return 0
}

_acl_dollar() {
  # 셸은 $ 와 다음 글자 사이의 줄 잇기도 지운다. g$\<NL>'i't 는 g$'i't 다.
  # 아래 위치는 모두 i 기준이라 i 를 옮겨도 그대로 맞다
  while [[ ${src:i+1:2} == "$_BSNL" ]]; do i=$((i + 2)); done
  local c2=${src:i+1:1} t
  case $c2 in
    '(')
      if [[ ${src:i+2:1} == '(' ]] && _acl_arith $((i + 3)); then
        # 산술 확장은 데이터다. 안에 $( 나 백틱이 있으면 확장으로 다시 본다
        _acl_qexp "${src:i+3:AE-i-5}"
        word+='$(())'; wf+=d; i=$AE
      else
        if (( dq )); then _acl_push T; else _acl_push S; fi
        i=$((i + 2))
      fi ;;
    '{')
      _acl_brace $((i + 2))
      _acl_qexp "${src:i+2:AE-i-3}"
      word+='${}'; wf+=d; i=$AE ;;
    "'")
      if (( dq )); then word+='$'; i=$((i + 1))
      else
        # $'…' 는 백슬래시 이스케이프를 풀어야 값이 나온다. g$'\x69't 는 git 이다.
        # 닫는 ' 가 있고, \X 짝을 지우면 ' 와 \ 가 남지 않을 때만 bash 로 푼다.
        # 그러면 eval 이 읽는 것은 $'…' 글자열 하나뿐이다. 확장도 명령도 끼어들 수 없다. 아니면 값을 모른다고 본다
        _acl_ansic $((i + 2))
        case $AC in *'\'*)
          t=${AC//\\?/}
          if (( AE <= n )) && [[ $t != *[\'\\]* ]]; then eval "AC=\$'$AC'"; else wf+=d; fi ;;
        esac
        word+=$AC; wf+=q; i=$AE
      fi ;;
    '"')
      # $"…" 는 "…" 와 같다. 큰따옴표 안에서는 글자 그대로
      if (( dq )); then word+='$'; fi
      i=$((i + 1)) ;;
    [A-Za-z_0-9@*#?\!\$-]) word+='$'; wf+=d; i=$((i + 1)) ;;
    *) word+='$'; i=$((i + 1)) ;;
  esac
  return 0
}

_acl_redir() {
  # 셸은 연산자 글자 사이의 줄 잇기도 지운다. 2>\<NL>&1 은 2>&1 이고 <\<NL>< 는 heredoc 이다.
  # 그래서 둘째, 셋째 글자는 줄 잇기를 건너뛴 위치 j2, j3 에서 읽는다
  local c=${src:i:1} j2=$((i + 1)) j3 c2 c3
  while [[ ${src:j2:2} == "$_BSNL" ]]; do j2=$((j2 + 2)); done
  c2=${src:j2:1}; j3=$((j2 + 1))
  while [[ ${src:j3:2} == "$_BSNL" ]]; do j3=$((j3 + 2)); done
  c3=${src:j3:1}
  # 바로 앞에 붙은 2 나 {fd} 는 파일 서술자다. 낱말이 아니다
  if (( ws )) && [[ $wf != *q* && $word =~ $_ACL_FD_RE ]]; then
    word=''; ws=0; wf=''
  else
    _acl_emit
  fi
  if [[ $c == '<' ]]; then
    case $c2 in
      '<')
        if [[ $c3 == '<' ]]; then phs=1; i=$((j3 + 1))
        elif [[ $c3 == '-' ]]; then ph=2; i=$((j3 + 1))
        else ph=1; i=$((j2 + 1)); fi ;;
      '(') ws=1; wb=$i; _acl_push Q; i=$((j2 + 1)) ;;
      '>'|'&') pr=1; i=$((j2 + 1)) ;;
      *) pr=1; i=$((i + 1)) ;;
    esac
  else
    case $c2 in
      '(') ws=1; wb=$i; _acl_push Q; i=$((j2 + 1)) ;;
      '>'|'|'|'&') pr=1; i=$((j2 + 1)) ;;
      *) pr=1; i=$((i + 1)) ;;
    esac
  fi
  return 0
}

# 비인용 줄바꿈: 걸린 heredoc 본문을 읽어 데이터로 둔다.
# 끝 구분자가 없으면 셸은 남은 글 전체를 본문으로 읽는다. 분석기도 그것을 본문으로 넘긴다.
# 다만 구분자를 셸과 다르게 읽었을 수 있으므로 남은 글을 건너뛰지 않고 명령으로도 읽는다
_acl_nl() {
  i=$((i + 1))
  local h=0 d body pre tmp line t r adv found
  while (( h < nh )); do
    d=${hd_d[h]}
    if (( hd_s[h] )); then
      # <<- 는 줄 앞 탭을 떼고 비교한다
      body=''; r=${src:i}; adv=0; found=0
      while :; do
        line=${r%%"$_NL"*}
        t=$line
        while [[ $t == "$_TAB"* ]]; do t=${t#"$_TAB"}; done
        if [[ $t == "$d" ]]; then found=1; adv=$((adv + ${#line} + 1)); break; fi
        body+=$t$'\n'
        [[ $line != "$r" ]] || break
        adv=$((adv + ${#line} + 1)); r=${r:${#line}+1}
      done
    else
      tmp=$_NL${src:i}$_NL
      pre=${tmp%%"$_NL$d$_NL"*}
      found=1
      if [[ $pre == "$tmp" ]]; then found=0; body=${src:i}$'\n'
      else body=${pre:1}; adv=$((${#pre} + ${#d} + 1)); fi
    fi
    S_HD[hd_g[h]]+=$body$'\n'
    # 구분자를 인용하지 않은 본문은 셸이 $( ) 와 백틱을 실행한다
    if (( ! hd_q[h] )); then _acl_qexp "$body"; fi
    (( found )) || break
    i=$((i + adv))
    if (( i > n )); then i=$n; fi
    h=$((h + 1))
  done
  nh=0
  _acl_seg
  return 0
}

# $1 원문, $2 모드 (0 명령, 2 확장만 보는 데이터: 인용 안 한 heredoc 본문, ${ }, $(( )) 의 내용)
_acl_lex() {
  local src=$1
  local mode=$2 n=${#src} i=0 j c c2 rest chunk
  local word='' ws=0 wf='' wb=0 dq=0 sg=0 pr=0 ph=0 phs=0 nh=0 fd=0
  local -a hd_d=() hd_s=() hd_g=() hd_q=()
  local -a F_K=() F_W=() F_WS=() F_WF=() F_WB=() F_SG=() F_DQ=() F_PR=() F_PH=() F_PHS=()
  L_SRC=$src; NW=0; L_SEGN=0
  W_TXT=(); W_FL=(); W_B=(); W_E=(); S_W=(); S_HD=(); S_HS=()
  if [[ $mode == 2 ]]; then dq=2; ws=1; wf=x; fi
  while (( i < n )); do
    rest=${src:i:_ACL_WIN}
    if (( dq )); then
      if (( dq == 1 )); then chunk=${rest%%$_ACL_STOP_D*}; else chunk=${rest%%$_ACL_STOP_H*}; fi
      if [[ -n $chunk ]]; then word+=$chunk; i=$((i + ${#chunk})); continue; fi
      c=${rest:0:1}
      case $c in
        '"') dq=0; i=$((i + 1)) ;;
        '\')
          c2=${rest:1:1}
          case $c2 in
            "$_NL") i=$((i + 2)) ;;
            '$'|'`'|'\') word+=$c2; i=$((i + 2)) ;;
            '"') if (( dq == 1 )); then word+='"'; i=$((i + 2)); else word+='\'; i=$((i + 1)); fi ;;
            *) word+='\'; i=$((i + 1)) ;;
          esac ;;
        '`') _acl_push C; i=$((i + 1)) ;;
        '$') _acl_dollar ;;
      esac
      continue
    fi
    chunk=${rest%%$_ACL_STOP_U*}
    if [[ -n $chunk ]]; then
      (( ws )) || { ws=1; wb=$i; }
      word+=$chunk; i=$((i + ${#chunk})); continue
    fi
    c=${rest:0:1}
    case $c in
      "$_NL") _acl_emit; _acl_nl ;;
      [[:space:]]) _acl_emit; i=$((i + 1)) ;;
      "'")
        (( ws )) || { ws=1; wb=$i; }
        wf+=q; c2=${rest:1}; chunk=${c2%%\'*}
        # 창 안에서 닫는 따옴표를 못 찾았고 창 뒤에 원문이 남았으면 원문에서 다시 찾는다
        if [[ $chunk == "$c2" ]] && (( i + ${#rest} < n )); then c2=${src:i+1}; chunk=${c2%%\'*}; fi
        word+=$chunk
        if [[ $chunk == "$c2" ]]; then i=$n; else i=$((i + ${#chunk} + 2)); fi ;;
      '"') (( ws )) || { ws=1; wb=$i; }; wf+=q; dq=1; i=$((i + 1)) ;;
      '\')
        c2=${rest:1:1}
        if [[ $c2 == "$_NL" ]]; then i=$((i + 2))
        else (( ws )) || { ws=1; wb=$i; }; wf+=q; word+=$c2; i=$((i + 2)); fi ;;
      '`')
        if (( fd )) && [[ ${F_K[fd-1]} == [BC] ]]; then _acl_pop
        else (( ws )) || { ws=1; wb=$i; }; _acl_push B; fi
        i=$((i + 1)) ;;
      '$') (( ws )) || { ws=1; wb=$i; }; _acl_dollar ;;
      ';'|'|') _acl_emit; _acl_seg; i=$((i + 1)) ;;
      '&')
        # &> 와 &>> 도 글자 사이의 줄 잇기를 건너뛰어 읽는다
        j=$((i + 1))
        while [[ ${src:j:2} == "$_BSNL" ]]; do j=$((j + 2)); done
        if [[ ${src:j:1} == '>' ]]; then
          _acl_emit
          i=$((j + 1))
          while [[ ${src:i:2} == "$_BSNL" ]]; do i=$((i + 2)); done
          if [[ ${src:i:1} == '>' ]]; then i=$((i + 1)); fi
          pr=1
        else _acl_emit; _acl_seg; i=$((i + 1)); fi ;;
      '(')
        if (( ! ws )) && [[ ${rest:1:1} == '(' ]] && _acl_arith $((i + 2)); then
          # (( 산술 )) 명령은 데이터다
          _acl_qexp "${src:i+2:AE-i-4}"
          i=$AE
        else
          _acl_emit; _acl_push P; i=$((i + 1))
        fi ;;
      ')')
        if (( fd )) && [[ ${F_K[fd-1]} == [PQST] ]]; then _acl_pop
        else _acl_emit; _acl_seg; fi
        i=$((i + 1)) ;;
      '<'|'>') _acl_redir ;;
      '#')
        if (( ws )); then word+='#'; i=$((i + 1))
        else
          chunk=${rest%%"$_NL"*}
          if [[ $chunk == "$rest" ]] && (( i + ${#rest} < n )); then rest=${src:i}; chunk=${rest%%"$_NL"*}; fi
          i=$((i + ${#chunk}))
        fi ;;
    esac
  done
  while (( fd )); do _acl_pop; done
  _acl_emit
  return 0
}

# 명령 이름: 경로와 .exe 를 뗀다 (C:\…\git.exe, /usr/bin/git)
_acl_name() {
  _AN=${1##*[/\\]}
  case $_AN in *.[Ee][Xx][Ee]) _AN=${_AN%.*} ;; esac
  return 0
}

_acl_hp() {
  case $1 in [Cc][Oo][Rr][Ee].[Hh][Oo][Oo][Kk][Ss][Pp][Aa][Tt][Hh]) return 0 ;; esac
  return 1
}

# 다음 인자 낱말 (리다이렉트 대상과 heredoc 구분자는 인자가 아니다). v, vraw, j 를 바꾼다
_acl_next() {
  local w2
  while (( j < cnt )); do
    w2=${lst[j]}; j=$((j + 1))
    case ${W_FL[w2]} in *[rhH]*) continue ;; esac
    v=${W_TXT[w2]}; vraw=${L_SRC:W_B[w2]:W_E[w2]-W_B[w2]}
    return 0
  done
  return 1
}

# commit 의 값 받는 긴 옵션. 줄임은 git 2.49 기준으로 한 옵션만 가리키는 길이부터 인정한다.
# git 이 모호하다고 거부하는 줄임은 실행되지 않으므로 값으로 보지 않아도 된다.
_acl_clong() {
  local e
  for e in message:3 file:5 author:4 date:4 reedit-message:5 reuse-message:5 fixup:5 squash:4 trailer:4 template:4 cleanup:3 pathspec-from-file:13; do
    if (( ${#1} >= ${e#*:} )) && [[ --${e%%:*} == "$1"* ]]; then _CL=${e%%:*}; return 0; fi
  done
  return 1
}

_acl_msg() {
  [[ $1 =~ $_ACL_AUTO_RE ]] || return 0
  local ex=0
  shopt -s nocasematch
  if [[ $1 =~ $_ACL_EXEMPT_RE ]]; then ex=1; fi
  shopt -u nocasematch
  (( ! ex )) || return 0
  [[ ! $1 =~ $_ACL_USID_RE ]] || return 0
  _ACL_MSG_BAD=1
  return 0
}

# git 낱말 다음부터. $1 위치, $2 세그먼트
_acl_git() {
  local k=$1 g=$2 w t key sub='' hp=0
  while (( k < cnt )); do
    w=${lst[k]}; t=${W_TXT[w]}
    case ${W_FL[w]} in *[rhH]*) k=$((k + 1)); continue ;; esac
    case $t in
      -c|--config-env)
        k=$((k + 1))
        if (( k < cnt )); then key=${W_TXT[lst[k]]}; key=${key%%=*}; if _acl_hp "$key"; then hp=1; fi; fi ;;
      --config-env=*) key=${t#*=}; key=${key%%=*}; if _acl_hp "$key"; then hp=1; fi ;;
      -C|--git-dir|--work-tree|--namespace|--attr-source) k=$((k + 1)) ;;
      -*) ;;
      *) sub=$t; break ;;
    esac
    k=$((k + 1))
  done
  [[ $sub == commit || $sub == push ]] || return 0
  if (( hp )); then block "$HOOKSPATH_MSG"; fi

  local j=$((k + 1)) eo=0 name b ch v vraw msg='' stdin=0
  while (( j < cnt )); do
    w=${lst[j]}; t=${W_TXT[w]}; j=$((j + 1))
    case ${W_FL[w]} in *[rhH]*) continue ;; esac
    (( ! eo )) || continue
    case $t in
      --) eo=1 ;;
      --*)
        name=${t%%=*}
        # git 은 긴 옵션의 줄임을 받는다: --no-veri 도 --no-verify 다. --no-verify-tls 는 다른 옵션이다
        if (( ${#name} >= 6 )) && [[ --no-verify == "$name"* ]]; then block "$NO_VERIFY_MSG"; fi
        [[ $sub == commit ]] || continue
        _acl_clong "$name" || continue
        if [[ $t == *=* ]]; then v=${t#*=}; vraw=${L_SRC:W_B[w]:W_E[w]-W_B[w]}
        else _acl_next || continue; fi
        case $_CL in
          message) msg+=$vraw$'\n' ;;
          file) if [[ $v == - || $v == /dev/stdin ]]; then stdin=1; fi ;;
        esac ;;
      -?*)
        # push 의 -n 은 dry-run 이다. 단축 묶음은 commit 만 본다
        [[ $sub == commit ]] || continue
        b=${t:1}
        while [[ -n $b ]]; do
          ch=${b:0:1}; b=${b:1}
          case $ch in
            n) block "$NO_VERIFY_MSG" ;;
            m|F|C|c|t)
              # 값은 묶음의 나머지, 없으면 다음 낱말이다. -m --no-verify 의 --no-verify 는 메시지다
              if [[ -n $b ]]; then v=$b; vraw=${L_SRC:W_B[w]:W_E[w]-W_B[w]}
              else _acl_next || break; fi
              if [[ $ch == m ]]; then msg+=$vraw$'\n'; fi
              if [[ $ch == F && ( $v == - || $v == /dev/stdin ) ]]; then stdin=1; fi
              break ;;
            S|u) break ;;
          esac
        done ;;
    esac
  done

  if [[ $sub == commit ]]; then
    if (( stdin )); then
      # -F - 는 heredoc, here-string 을 메시지로 읽는다. 둘 다 없으면 파이프다. 명령 전체로 판정한다
      if [[ -n ${S_HD[g]-}${S_HS[g]-} ]]; then msg+=${S_HD[g]-}${S_HS[g]-}; else msg+=$L_SRC; fi
    fi
    if [[ -n $msg ]]; then _acl_msg "$msg"; fi
  fi
  return 0
}

# 셸 낱말 다음부터. -c 가 있으면 그 문자열을, 없으면 셸에 넘긴 heredoc 과 here-string 을 다시 분석한다
_acl_shell() {
  local k=$1 g=$2 w t c=0 skip=0
  while (( k < cnt )); do
    w=${lst[k]}; t=${W_TXT[w]}; k=$((k + 1))
    case ${W_FL[w]} in *[rhH]*) continue ;; esac
    if (( skip )); then skip=0; continue; fi
    case $t in
      -o|+o|-O|+O|--rcfile|--init-file) skip=1 ;;
      --*) ;;
      -*c*) c=1 ;;
      [-+]*) ;;
      *)
        if (( c )); then _acl_qcmd "$t"; return 0; fi
        # -c 가 없으면 이 낱말은 스크립트 파일이다. 셸은 / 가 없는 이름을 PATH 에서도 찾는다.
        # git 이 스크립트(래퍼, 버전 관리 도구의 shim)면 bash git commit -n 이 그대로 실행된다
        _acl_name "$t"
        case $_AN in [Gg][Ii][Tt]) _acl_git "$k" "$g" ;; esac
        return 0 ;;
    esac
  done
  if (( ! c )); then
    if [[ -n ${S_HD[g]-} ]]; then _acl_qcmd "${S_HD[g]}"; fi
    if [[ -n ${S_HS[g]-} ]]; then _acl_qcmd "${S_HS[g]}"; fi
  fi
  return 0
}

# eval 은 인자를 빈칸 하나로 잇는다. 끝에는 빈칸을 붙이지 않는다.
# 끝 빈칸이 붙으면 마지막 줄의 heredoc 구분자가 EOF 가 아니라 "EOF " 가 되어 본문을 잘못 나눈다
_acl_eval() {
  local k=$1 s='' w sep=''
  while (( k < cnt )); do
    w=${lst[k]}; k=$((k + 1))
    case ${W_FL[w]} in *[rhH]*) continue ;; esac
    s+=$sep${W_TXT[w]}; sep=' '
  done
  if [[ -n $s ]]; then _acl_qcmd "$s"; fi
  return 0
}

# 세그먼트 하나의 명령 자리를 찾는다. 대입, 예약어, 감싸는 명령을 건너뛴다
_acl_scan_seg() {
  local g=$1 cnt=${#lst[@]} k=0 w t wrap=0
  while (( k < cnt )); do
    w=${lst[k]}; t=${W_TXT[w]}
    case ${W_FL[w]} in *[rhHx]*) k=$((k + 1)); continue ;; esac
    if (( ! wrap )); then
      if [[ $t =~ $_ACL_ASSIGN_RE ]]; then k=$((k + 1)); continue; fi
      case $t in
        '!'|'{'|'}'|if|then|elif|else|do|while|until|fi|done|esac) k=$((k + 1)); continue ;;
        function) k=$((k + 2)); continue ;;
      esac
    fi
    # 명령 자리의 낱말이 실행 때 정해진다: "$GIT", $(which git), g$()it.
    # 값을 모르므로 git 이나 셸로 보고 뒤 인자를 검사한다. 값이 비면 셸은 다음 낱말을 명령으로 쓴다 ($EMPTY git …).
    # 그래서 감싸는 명령처럼 뒤에서 git, 셸, eval 을 계속 찾는다.
    # 이 낱말 자체를 eval 로는 보지 않는다. 인자마다 다시 분석해야 해 긴 스크립트가 분석 횟수 상한에 걸린다
    case ${W_FL[w]} in
      *d*) _acl_git $((k + 1)) "$g"; _acl_shell $((k + 1)) "$g"; wrap=1; k=$((k + 1)); continue ;;
    esac
    _acl_name "$t"
    case $_AN in
      [Gg][Ii][Tt]) _acl_git $((k + 1)) "$g"; return 0 ;;
      [Bb][Aa][Ss][Hh]|[Ss][Hh]|[Zz][Ss][Hh]|[Dd][Aa][Ss][Hh]|[Kk][Ss][Hh]) _acl_shell $((k + 1)) "$g"; return 0 ;;
      eval) _acl_eval $((k + 1)); return 0 ;;
      # 감싸는 명령은 옵션을 해석하지 않는다. 뒤에서 처음 나오는 git, 셸, eval 을 명령으로 본다
      command|builtin|exec|env|nohup|nice|ionice|timeout|xargs|parallel|sudo|doas|winpty|stdbuf|time|setsid|taskset|chrt|unbuffer) wrap=1 ;;
      *) (( wrap )) || return 0 ;;
    esac
    k=$((k + 1))
  done
  return 0
}

_acl_scan() {
  local s=0
  local -a lst
  while (( s <= L_SEGN )); do
    if [[ -n ${S_W[s]-} ]]; then
      lst=(${S_W[s]})
      _acl_scan_seg "$s"
    fi
    s=$((s + 1))
  done
  return 0
}

check_git() {
  # 사전 필터는 _acl_may 에 있다. git 이름이 아니라 commit, push 로 거른다.
  # git 이름은 "$GIT" 나 g$()it 처럼 실행 때 정해질 수 있지만, 분석기가 막으려면 commit 이나 push 가 글자로 있어야 한다
  _acl_may "$COMMAND" || return 0
  Q_TXT=("$COMMAND"); Q_MODE=(0); QN=1; _ACL_MSG_BAD=0
  local qi=0
  while (( qi < QN )); do
    (( qi < _ACL_QCAP )) || block "$COMPLEX_MSG"
    _acl_lex "${Q_TXT[qi]}" "${Q_MODE[qi]}"
    _acl_scan
    qi=$((qi + 1))
  done
  # hook 우회 차단이 먼저다. 메시지 검사는 모든 분석을 마친 뒤에 막는다
  (( ! _ACL_MSG_BAD )) || block "$AUTO_MSG"
  return 0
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
# 소문자 사본. 보호 파일 이름이 보일 때만 한 번 만든다 (bash 3.2 는 ${x,,} 가 없어 tr 로 만든다)
CMD_LC=''
_acl_lower() {
  [[ -z $CMD_LC ]] || return 0
  if (( BASH_VERSINFO[0] >= 4 )); then
    eval 'CMD_LC=${JOINED,,}'
  else
    CMD_LC=$(printf '%s' "$JOINED" | LC_ALL=C tr '[:upper:]' '[:lower:]')
  fi
  return 0
}

_check_file_write() {
  local file_lit="$1" file_core="$2" msg="$3"
  local target_re redir_re write_cmds_re segs _seg hit=0 cmd
  # word-boundary: 앞뒤가 파일명 구성문자(영숫자 . _ -)가 아니어야 매칭
  target_re="(^|[^A-Za-z0-9._-])${file_core}([^A-Za-z0-9._-]|\$)"

  # 규칙 1의 사전 필터: target_re 는 파일명을 그대로 담는다. 명령에 파일명 문자열이 없으면 grep 없이 통과.
  # 대소문자는 가리지 않는다. Windows 와 macOS 의 기본 파일 시스템은 RALPH-LOOP.local.md 도 같은 파일로 연다.
  # 줄 잇기를 지운 사본으로 본다. rm -f \<줄바꿈> 파일 처럼 나눠 써도 한 줄로 판정한다.
  shopt -s nocasematch
  if [[ $JOINED == *"$file_lit"* ]]; then hit=1; fi
  shopt -u nocasematch
  (( hit )) || return 0
  # 이후 판정은 소문자 사본으로 한다. 보호 파일 이름과 쓰기 명령 이름(RM, Sed.exe)을 함께 맞춘다
  _acl_lower
  cmd=$CMD_LC
  # 규칙 1: 파일명이 없으면 무조건 통과 (shared-gate.sh 게이트 호출은 영향 없음)
  if ! printf '%s' "$cmd" | grep -qE "$target_re"; then
    return 0
  fi

  # 규칙 2a: 해당 파일명으로의 리다이렉트 (>, >>, >| — jq/echo/: > 등 모든 형태)
  redir_re='>[>|]?[[:space:]]*["'\'']?[^"'\''[:space:]<>|;&]*'"${file_core}"'([^A-Za-z0-9._-]|$|["'\''])'
  if printf '%s' "$cmd" | grep -qE "$redir_re"; then
    block "$msg"
  fi

  # 명령 이름 앞 경계: 경로(/usr/bin/rm, C:\…\rm.exe), 백슬래시(\rm), 따옴표도 이름의 시작으로 본다. 뒤에는 .exe 가 붙을 수 있다
  # 규칙 2c: stdin→인자 전달자(xargs/parallel)는 위치 무관 fail-closed
  if printf '%s' "$cmd" | grep -qE '(^|[[:space:]|;&(`/\\"'\''])(xargs|parallel)(\.exe)?([[:space:]]|$|["'\''])'; then
    block "$msg"
  fi

  # 규칙 2b: 파일명이 포함된 세그먼트에 쓰기 가능 명령 존재 시 차단
  write_cmds_re='(^|[[:space:]|;&(`/\\"'\''])(tee|sed|mv|cp|rm|truncate|dd|sponge|install|rsync|shred|perl|awk|gawk|python[0-9.]*|node|deno|bun|ruby|php|eval|bash|sh|zsh|dash|ksh|touch)(\.exe)?([[:space:]]|$|["'\''])'

  # 파일명이 인용부 안에 있는지 판별 (기존 fail-closed 규칙)
  local stripped occ_orig occ_stripped
  stripped=$(strip_quotes "$cmd")
  occ_orig=$(printf '%s' "$cmd" | grep -oF "$file_lit" | wc -l || true)
  occ_stripped=$(printf '%s' "$stripped" | grep -oF "$file_lit" | wc -l || true)
  if [[ "${occ_orig:-0}" -ne "${occ_stripped:-0}" ]]; then
    if printf '%s' "$cmd" | grep -qE "$write_cmds_re"; then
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
check_git
check_verification_write
check_ralph_write
check_unlock_token_write
check_decision_log_write
# 검사 7 의 출력 길이 자르기는 문자 단위였다. 원래 로캘로 되돌린다
if [[ -n $_ACL_LC_SET ]]; then LC_ALL=$_ACL_LC; else unset LC_ALL; fi
# 검사 7은 차단 검사 전부를 통과한 뒤에만 실행 (차단이 우선, 관측은 비차단)
check_context_read_observe

# 전 검사 통과 → 무출력 (권한 판정 유보; 검사 7 안내가 있으면 위에서 additionalContext 만 출력)
exit 0
