#!/usr/bin/env bash
# PreToolUse 훅(Bash): 사용자가 고르지 않은 검사를 에이전트가 직접 실행하지 못하게 한다.
#
# 발표 슬라이드 30: 검사는 사람이 작업마다 고르고, 고른 검사만 들어간다.
# 지시만으로는 지키지 않았다. PetCycle(2026-12-05)에서 검사를 하나도 고르지 않았는데
# 에이전트가 구현 단계에서 타입 검사와 전체 테스트를 여러 번 돌리고, 실패하자 테스트 단언을 고치기 시작했다(ADR 0036).
#   - 고르지 않은 검사의 명령은 늘 막는다.
#   - 고른 검사의 명령도 검증 단계(verify) 전에는 막는다. 구현 단계 지시("검사는 다음 단계에서 한다")와 같다.
#   - 막을 명령은 checks.json 각 검사의 prompt에 적힌 `record <이름> "<명령>"`에서 꺼낸다.
#     하네스는 명령을 모른다(ADR 0024). 명령마다 앞의 환경 변수·cd·npx를 빼고 단어 세 개까지를 쓴다.
#     예: "TZ=Asia/Seoul npx jest --findRelatedTests ..." → "jest", "cd server && npm run typecheck" → "npm run typecheck".
#   - 고른 검사와 같은 명령을 쓰는 다른 검사는 막지 않는다.
#
# - 입력은 stdin JSON만 읽는다 (session_id, cwd, tool_input.command).
# - 막을 때는 이유를 stderr로 내고 2로 끝난다(슬라이드 25).
# - 진행 중인 작업이 없거나, 작업 주인 세션이 아니거나, checks.json을 못 읽으면 막지 않는다.
set -uo pipefail

input="$(cat)"
command -v jq >/dev/null 2>&1 || exit 0

session="$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null)" || exit 0
dir="$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)" || exit 0
cmd="$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null)" || exit 0
[ -n "$dir" ] && [ -n "$cmd" ] || exit 0
while [ -n "$dir" ] && [ "$dir" != "/" ] && [ ! -f "$dir/.harness/project.json" ]; do dir="$(dirname "$dir")"; done
[ -f "$dir/.harness/project.json" ] || exit 0
state_dir="$dir/.harness/state"
[ -f "$state_dir/task.json" ] || exit 0
[ "$(cat "$state_dir/task.owner" 2>/dev/null)" = "$session" ] || exit 0
checks="$(cat "$dir/.harness/checks.json" 2>/dev/null)" || exit 0
case "$(jq -r '.stage // ""' "$state_dir/task.json" 2>/dev/null)" in "" | done) exit 0 ;; esac

hit="$(jq -r --argjson c "$checks" --arg cmd "$cmd" '
  def words:
    sub("^\\s+"; "") | sub("^([A-Za-z_][A-Za-z0-9_]*=\\S*\\s+)+"; "")
    | [splits("\\s+")] | map(select(length > 0))
    | if (.[0] // "") | test("^(npx|bunx|bash|sh|exec|env)$") then .[1:] else . end
    | reduce .[0:3][] as $w ({w: [], stop: false};
        if .stop or ($w | test("^[-<\"'"'"'$`(]")) then .stop = true else .w += [$w | sub("^\\./"; "")] end)
    | .w;
  def keys:
    [(.prompt // "") | scan("record\\s+\\S+\\s+\"([^\"]+)\"")[0]
     | splits("&&|\\|\\||;|\\|") | select(test("^\\s*cd\\s") | not) | words | select(length > 0)];
  def pattern:
    map(gsub("(?<x>[.^$*+?()\\[\\]{}|\\\\])"; "\\\(.x)")) | join("\\s+")
    | "(^|[\\s;&|(/\"'"'"'])" + . + "($|[\\s;&|)\"'"'"'])";
  .stage as $stage
  | (.checks // []) as $picked
  | (if $stage == "verify" or $stage == "finish" then $picked else [] end) as $allowed
  | ($c.checks // []) as $all
  | [$all[] | select(.name as $n | $allowed | index($n)) | keys[]] as $ok
  | first($all[] | . as $k | select(.name as $n | $allowed | index($n) | not)
      | keys[] | select(. as $w | $ok | index([$w]) | not)
      | select(pattern as $p | $cmd | test($p))
      | "\($k.name)\t\(if ($picked | index($k.name)) then "picked" else "unpicked" end)\t\(join(" "))") // empty
' "$state_dir/task.json" 2>/dev/null)" || exit 0
[ -n "$hit" ] || exit 0

name="$(printf '%s' "$hit" | cut -f1)"
kind="$(printf '%s' "$hit" | cut -f2)"
word="$(printf '%s' "$hit" | cut -f3)"
if [ "$kind" = picked ]; then
  {
    echo "[하네스] \"$word\"는 검사 \"$name\"의 명령입니다. 고른 검사는 검증 단계에서 하네스 지시대로 돌립니다. 명령은 실행되지 않았습니다."
    echo "지금 단계의 일을 마치면 응답을 마치세요. 하네스가 다음 단계로 넘기며 검사를 지시합니다."
  } >&2
  why="고른 검사($name)를 검증 단계 전에 실행하려 함"
else
  {
    echo "[하네스] \"$word\"는 검사 \"$name\"의 명령입니다. 사용자가 이번 작업에서 고르지 않은 검사라 실행하지 않습니다. 명령은 실행되지 않았습니다."
    echo "검사를 대신 돌리거나 다른 방법으로 우회하지 마세요. 이 검사가 꼭 필요하다고 보면 이유를 사용자에게 말하고 응답을 마치세요."
  } >&2
  why="고르지 않은 검사($name)를 실행하려 함"
fi
jq -nc --arg at "$(date -u +%FT%TZ)" --arg why "$why" '{at: $at, event: "guard", tool: "Bash", why: $why}' \
  >> "$state_dir/task.history" 2>/dev/null
exit 2
