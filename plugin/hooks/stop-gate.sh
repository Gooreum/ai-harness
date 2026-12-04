#!/usr/bin/env bash
# Stop 훅: 에이전트가 응답을 마치려 할 때 지금 단계를 확인하고 다음 단계로 넘긴다. 작업이 끝나기 전에는 멈추지 못한다.
#
# 발표 슬라이드 14: Stop 훅이 state.json을 보고, 완료 단계가 아니면 멈추지 못하게 막는다.
# 발표 슬라이드 29·30·88: 다음 단계로 넘어가려 하면 훅이 run을 돌린다. 통과하면 넘어가고, 실패하면 못 넘어간다.
# 단계는 이 훅만 넘긴다. 에이전트는 task.json의 단계를 고치지 않는다(guard-state.sh가 막는다).
#   발표는 AI가 단계를 고쳐 적었지만, Bash로 고치면 훅이 돌지 않아 검사를 건너뛸 수 있었다.
#   ai-bouncer(hooks/stop.sh)처럼 훅이 단계를 쓴다(ADR 0027).
#   - 검증 단계면 고른 검사의 run을 프로젝트 루트에서 돌린다. 하나라도 실패하면 이유를 주고 막는다. 단계는 그대로다.
#   - 어느 단계든 checks.json에 stages.<단계>.run이 있으면 돌리고, 실패하면 막는다(ai-bouncer stages.<단계>.run, ADR 0030).
#   - plan 단계는 승인된 계획(plan.approved)이 계획 글(plan.md)과 같아야 넘긴다. 아니면 막지 않고 승인을 기다리며 끝내게 둔다(ADR 0031).
#   - 통과했거나 run이 없는 단계면 task.json의 stage를 다음 단계로 쓰고, 다음 단계 지시를 주며 막는다.
#   - 마지막 단계(finish)면 커밋·push를 확인하고(ADR 0028), 마쳤으면 stage를 done으로 쓰고 끝내게 둔다.
# 발표가 다루지 않는 부분은 ai-bouncer(hooks/stop.sh)를 따른다.
#   - 작업 주인 세션만 본다(.harness/state/task.owner). 다른 세션은 그냥 끝난다.
#   - 직전과 같은 이유로 다시 막히려는데 그 사이 도구를 하나도 쓰지 않았으면 끝내게 둔다.
#     막아 봐야 같은 답만 되풀이한다(ai-bouncer에서 도구 없는 반복 54건, 최대 939회 관찰).
#   - 같은 단계에서 연속으로 10번(HARNESS_MAX_CONTINUE) 막았으면 더 막지 않고 사용자에게 넘기게 한다.
# ai-bouncer와 다른 점(ADR 0013): 백그라운드 서브에이전트가 돌고 있으면 막지도 넘기지도 않는다.
#
# - 입력은 stdin JSON만 읽는다 (session_id, cwd, stop_hook_active, background_tasks).
# - 막을 때는 이유를 stderr로 내고 2로 끝난다(슬라이드 25).
# - 판단할 수 없으면(상태 파일 없음, JSON 오류, 주인 없음, 모르는 모드·단계) 막지 않는다.
set -uo pipefail

input="$(cat)"
command -v jq >/dev/null 2>&1 || exit 0

session="$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null)" || exit 0
dir="$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)" || exit 0
reentry="$(printf '%s' "$input" | jq -r '.stop_hook_active // false' 2>/dev/null)"
[ -n "$session" ] && [ -n "$dir" ] || exit 0
root=""
while [ -n "$dir" ] && [ "$dir" != "/" ]; do
  if [ -f "$dir/.harness/project.json" ]; then
    root="$dir"
    break
  fi
  dir="$(dirname "$dir")"
done
[ -n "$root" ] || exit 0
state_dir="$root/.harness/state"
state="$state_dir/task.json"
[ -f "$state" ] || exit 0
[ "$(cat "$state_dir/task.owner" 2>/dev/null)" = "$session" ] || exit 0

stage="$(jq -r '.stage // empty' "$state" 2>/dev/null)" || exit 0
gate="$state_dir/stop-gate.json"
case "$stage" in
  "" | done)
    rm -f "$gate"
    exit 0
    ;;
esac
# 서브에이전트가 돌고 있으면 기다리는 중이다. 막지도 넘기지도 않는다(ADR 0013).
# 서브에이전트가 끝나면 그 알림으로 턴이 다시 열리고, 그때 다시 본다.
# 셸·모니터는 끝나지 않을 수 있어서 넣지 않는다.
waiting="$(printf '%s' "$input" | jq '[.background_tasks[]? | select(.type == "subagent")] | length' 2>/dev/null)"
[ "${waiting:-0}" -gt 0 ] 2>/dev/null && exit 0
# 사용자가 중단(ESC)한 직후의 응답이면 막지도 넘기지도 않는다(ADR 0036).
# 사용자가 멈춰 세우고 묻는 중인데 단계를 넘기고 커밋을 지시하면 안 된다(PetCycle 2026-12-05).
# 대화 기록(transcript_path)에서 사람이 보낸 마지막 두 메시지를 보고, 그 앞 것이 중단 표시면 이 턴은 중단 직후다.
# 사용자가 다음 말을 보내면 그 턴부터는 평소대로 본다.
transcript="$(printf '%s' "$input" | jq -r '.transcript_path // empty' 2>/dev/null)"
if [ -n "$transcript" ] && [ -f "$transcript" ]; then
  last2="$(tail -n 3000 "$transcript" 2>/dev/null | jq -r '
    select(.type == "user" and .isMeta != true) | .message.content
    | if type == "string" then .
      elif type == "array" and (any(.[]; .type == "tool_result") | not) then [.[] | select(.type == "text") | .text] | join("")
      else empty end
    | gsub("\n"; " ")' 2>/dev/null | tail -n 2)"
  case "$last2" in
    "[Request interrupted by user"*)
      jq -nc --arg at "$(date -u +%FT%TZ)" --arg s "$(jq -r '.stage // ""' "$state" 2>/dev/null)" \
        '{at: $at, event: "pause", stage: $s, why: "사용자 중단 직후라 넘기지 않음"}' >> "$state_dir/task.history" 2>/dev/null
      exit 0
      ;;
  esac
fi

title="$(jq -r '.title // ""' "$state" 2>/dev/null)"
# 단계 기록(task.history): 넘김·차단·풀어 줌을 한 줄씩 남긴다. 마무리 보고의 "단계 기록" 표가 읽는다(ai-bouncer history).
history="$state_dir/task.history"
hist() { jq -nc --arg at "$(date -u +%FT%TZ)" --arg s "$stage" "$@" >> "$history" 2>/dev/null || true; }
runs='[]'
here="$(dirname "$0")"
flows="$(cat "$here/flows.json" 2>/dev/null)" || exit 0
# 이 모드의 단계 순서에서 지금 단계 다음(마지막이면 done). 모르는 모드·단계면 빈 값.
next="$(jq -r --argjson flows "$flows" '
  .stage as $s
  | ($flows[.mode] // null) as $f
  | if $f == null then empty
    else ($f | index($s)) as $i
      | if $i == null then empty elif $i + 1 < ($f | length) then $f[$i + 1] else "done" end
    end' "$state" 2>/dev/null)" || exit 0
[ -n "$next" ] || exit 0

# 같은 이유로 막기를 되풀이하지 않게 한다(ai-bouncer guarded_block과 같다).
guarded_block() {
  local reason="$1" key seq prev streak max
  # 숫자는 뺀다. 횟수·시각이 바뀌어도 같은 차단은 같은 차단이다(ai-bouncer와 같다).
  key="$stage:$(printf '%s' "$reason" | tr -d '0-9' | cksum | cut -d' ' -f1)"
  seq="$(cat "$state_dir/tool-seq" 2>/dev/null)"
  case "$seq" in '' | *[!0-9]*) seq=0 ;; esac
  prev="$(cat "$gate" 2>/dev/null)"
  jq -e . > /dev/null 2>&1 <<<"$prev" || prev='{}'
  if [ "$reentry" = "true" ] \
    && [ "$(jq -r '.key // ""' <<<"$prev")" = "$key" ] \
    && [ "$(jq -r '.seq // ""' <<<"$prev")" = "$seq" ]; then
    hist '{at: $at, event: "release", stage: $s, why: "도구 없이 같은 이유로 재진입"}'
    exit 0
  fi
  streak="$(jq -r --arg s "$stage" 'if .stage == $s then (.streak // 0) else 0 end' <<<"$prev")"
  max="${HARNESS_MAX_CONTINUE:-10}"
  if [ "$streak" -ge "$max" ] 2> /dev/null; then
    jq -n --arg k "$key" --arg q "$seq" --arg s "$stage" '{key: $k, seq: $q, stage: $s, streak: 0}' > "$gate"
    hist --argjson n "$max" '{at: $at, event: "handoff", stage: $s, why: "\($n)번 연속 차단"}'
    jq -n --arg c "$reason

${max}번 연속으로 $stage 단계를 벗어나지 못했다. 더 밀지 않고 사용자에게 넘긴다.
AskUserQuestion으로 물어라(도구가 없으면 글로 보여 주고 답을 기다린다):
  1. 계속 시도한다
  2. 접근을 바꾼다
  3. 작업을 취소한다 (task.json의 stage를 \"done\"으로, \"cancelled\": true를 더해 Write로 저장하고 이유를 보고한다)" \
      '{hookSpecificOutput: {hookEventName: "Stop", additionalContext: $c}}'
    exit 0
  fi
  jq -n --arg k "$key" --arg q "$seq" --arg s "$stage" --argjson n "$((streak + 1))" \
    '{key: $k, seq: $q, stage: $s, streak: $n}' > "$gate"
  hist --argjson r "$runs" --arg why "$(printf '%s' "$reason" | sed -n 1p)" '{at: $at, event: "blocked", stage: $s, why: $why} + (if ($r | length) > 0 then {runs: $r} else {} end)'
  printf '%s\n' "$reason" >&2
  exit 2
}

# run에 시간 제한을 둔다. 합계가 훅 timeout(hooks.json, 1800초)보다 짧아야 한다(ai-bouncer와 같은 1700초).
run_timeout() { # 초 명령...
  local secs="$1" pid waited=0
  shift
  "$@" &
  pid=$!
  while kill -0 "$pid" 2> /dev/null; do
    if [ "$waited" -ge "$((secs * 5))" ]; then
      pkill -TERM -P "$pid" 2> /dev/null
      kill -TERM "$pid" 2> /dev/null
      wait "$pid" 2> /dev/null
      return 124
    fi
    sleep 0.2
    waited=$((waited + 1))
  done
  wait "$pid"
}

checks="$root/.harness/checks.json"
jq -e . "$checks" > /dev/null 2>&1 || checks=""

# --- 1. 검사: 검증 단계면 고른 검사의 run을 돌린다 ----------------------------------------
# 검사 run과 단계 확인(stages.<단계>.run)이 예산 하나를 나눠 쓴다. 합계가 훅 timeout보다 짧아야 한다.
deadline=$(($(date +%s) + ${HARNESS_RUN_BUDGET:-1700}))
if [ "$stage" = verify ]; then
  names="$(jq -r '(.checks // [])[]' "$state" 2>/dev/null)" || names=""
  failures=""
  if [ -n "$names" ] && [ -z "$checks" ]; then
    failures="- .harness/checks.json이 없거나 JSON 형식이 아니라 고른 검사를 확인할 수 없다. 사용자에게 알린다"$'\n'
    names=""
  fi
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    # 고른 검사가 설정에 없으면(이름이 바뀌었거나 오타) run을 찾을 수 없다. 건너뛰면 검사 없이 통과로 보이므로 막는다.
    if ! jq -e --arg n "$name" 'any(.checks[]?; .name == $n)' "$checks" > /dev/null 2>&1; then
      failures="$failures- ${name}: .harness/checks.json에 없는 검사다. 고른 검사를 임의로 빼지 말고 사용자에게 알린다"$'\n'
      runs="$(jq -c --arg n "$name" '. + [{name: $n, missing: true}]' <<<"$runs")"
      continue
    fi
    run="$(jq -r --arg n "$name" '[.checks[]? | select(.name == $n)][0].run // empty' "$checks")"
    if [ -z "$run" ]; then
      runs="$(jq -c --arg n "$name" '. + [{name: $n, run: false}]' <<<"$runs")"
      continue
    fi
    # 예산을 다 써도 남은 run은 1초로라도 돌려 시간 초과로 보고한다. 건너뛰면 통과로 보인다.
    left=$((deadline - $(date +%s)))
    [ "$left" -gt 0 ] || left=1
    out="$(cd "$root" && run_timeout "$left" bash -c "$run" 2>&1)"
    rc=$?
    runs="$(jq -c --arg n "$name" --argjson rc "$rc" '. + [{name: $n, rc: $rc}]' <<<"$runs")"
    if [ "$rc" -ne 0 ]; then
      case "$rc" in
        124) why="시간이 초과됐다 (${HARNESS_RUN_BUDGET:-1700}초). run은 결과 파일만 보게 하고, 검사 자체는 prompt대로 먼저 실행한다" ;;
        127) why="명령을 찾을 수 없다. 경로·도구 설치를 확인한다" ;;
        *) why="실패했다" ;;
      esac
      failures="$failures- ${name}: run \`$run\`이 $why (종료 코드 $rc)"$'\n'
      [ -z "$out" ] || failures="$failures$(printf '%s\n' "$out" | sed -n '1,10p' | sed 's/^/    /')"$'\n'
    fi
  done <<< "$names"
  if [ -n "$failures" ]; then
    guarded_block "[하네스] 검사를 통과하지 못해 다음 단계로 넘어갈 수 없습니다. 작업 \"$title\"은 아직 verify 단계입니다.
${failures}실패한 검사의 prompt대로 다시 실행해 원인을 고치고, 통과한 뒤에 응답을 마치세요. 그때 다시 확인합니다."
  fi
fi

# --- 1-1. 단계 확인: stages.<단계>.run이 있으면 돌린다 (ADR 0030) -------------------------
# ai-bouncer의 stages.<단계>.run과 같다. 검사(checks)와 달리 사람이 고르지 않고, 그 단계를 지날 때마다 돈다.
# plan 단계면 plan-gate.sh가 ExitPlanMode 때 저장한 계획 글(.harness/state/plan.md)을 프로젝트의 명령이 본다.
if [ -n "$checks" ]; then
  srun="$(jq -r --arg s "$stage" '.stages[$s].run // empty' "$checks" 2> /dev/null)" || srun=""
  if [ -n "$srun" ]; then
    left=$((deadline - $(date +%s)))
    [ "$left" -gt 0 ] || left=1
    out="$(cd "$root" && run_timeout "$left" bash -c "$srun" 2>&1)"
    rc=$?
    runs="$(jq -c --arg n "stages.$stage.run" --argjson rc "$rc" '. + [{name: $n, rc: $rc}]' <<<"$runs")"
    if [ "$rc" -ne 0 ]; then
      hint="위 출력에서 무엇이 빠졌는지 보고 고친 뒤 응답을 마치세요. 그때 다시 확인합니다."
      [ "$stage" != plan ] || hint="계획을 고쳐 ExitPlanMode로 다시 승인받으세요. 하네스가 그때 계획 글을 .harness/state/plan.md에 저장하고 같은 명령으로 확인합니다."
      # ExitPlanMode를 했는데도 plan.md가 없으면 이 세션이 plan-gate.sh 등록 전에 시작된 것이다. 훅 목록은 세션을 시작할 때만 읽는다.
      [ "$stage" != plan ] || [ -f "$state_dir/plan.md" ] || hint="$hint
.harness/state/plan.md가 없습니다. ExitPlanMode를 이미 호출했다면 이 세션이 하네스 갱신 전에 시작돼 계획을 저장하는 훅(plan-gate.sh)이 등록되지 않은 것입니다. 사용자에게 claude -c로 세션을 다시 열어 달라고 하고, 그 뒤 ExitPlanMode를 한 번 더 호출하세요. ExitPlanMode가 없는 세션(claude -p 등)이면 계획을 Write로 .harness/state/plan.md에 쓰세요."
      guarded_block "[하네스] $stage 단계의 확인(stages.$stage.run)을 통과하지 못해 다음 단계로 넘어갈 수 없습니다. 작업 \"$title\"은 아직 $stage 단계입니다.
- run \`$srun\`이 $(if [ "$rc" = 124 ]; then echo "제한 시간 ${HARNESS_RUN_BUDGET:-1700}초를 넘겼다. 검사 run과 이 단계 확인이 이 시간을 함께 쓴다"; else echo "실패했다"; fi). 종료 코드는 ${rc}다
$(printf '%s\n' "$out" | sed -n '1,10p' | sed 's/^/    /')
$hint"
    fi
  fi
fi

# --- 1-2. 계획 승인: 승인된 계획이 있어야 plan 단계를 넘긴다 (ADR 0031) ----------------------
# 발표·ai-bouncer는 승인을 지시로만 둔다. ExitPlanMode가 없는 세션(claude -p)에서는 승인 없이 implement로 넘어갔다.
# 승인된 계획(plan.approved)은 ExitPlanMode 승인(plan-approved.sh)이나 사용자의 scripts/harness/approve-plan만 쓴다.
# 계획 글(plan.md)과 내용이 같아야 승인으로 본다. 승인 뒤에 계획을 바꾸면 다시 승인받아야 한다.
if [ "$stage" = plan ]; then
  if [ ! -s "$state_dir/plan.md" ]; then
    guarded_block "[하네스] 계획이 없어 다음 단계로 넘어갈 수 없습니다. 작업 \"$title\"은 아직 plan 단계입니다.
- 계획을 세워 ExitPlanMode로 사용자 승인을 받는다. 하네스가 그때 계획 글을 .harness/state/plan.md에 저장한다.
- ExitPlanMode가 없는 세션(claude -p 등)이면 계획을 Write로 .harness/state/plan.md에 쓰고 응답을 마친다. 하네스가 사용자 승인을 기다린다."
  fi
  if ! cmp -s "$state_dir/plan.md" "$state_dir/plan.approved" 2> /dev/null; then
    # 승인을 기다린다. 막지 않고 끝내게 둔다(막아도 에이전트가 할 일이 없다). 단계는 plan 그대로다.
    # 같은 계획으로 여러 번 멈춰도 단계 기록에는 한 번만 남긴다.
    if ! cmp -s "$state_dir/plan.md" "$state_dir/plan.waiting" 2> /dev/null; then
      cp "$state_dir/plan.md" "$state_dir/plan.waiting" 2> /dev/null || true
      hist '{at: $at, event: "wait", stage: $s, why: "계획 승인 대기"}'
    fi
    rm -f "$gate"
    jq -n --arg t "$title" '{systemMessage: "[하네스] 작업 \"\($t)\"의 계획(.harness/state/plan.md)이 승인을 기다립니다. 승인하려면 scripts/harness/approve-plan을 실행하고 세션을 이어 가세요."}'
    exit 0
  fi
fi

# --- 1-3. 마무리: 커밋·push를 확인한다 (ADR 0028) -----------------------------------------
# ai-bouncer finalize는 커밋·push를 지시만 한다. 지시만으로는 빠뜨린다(발표 슬라이드 5)는 문제라 확인까지 한다.
# 시작 커밋(task.base)이 없거나 git 저장소가 아니면 확인하지 않는다.
base="$(cat "$state_dir/task.base" 2>/dev/null)"
if [ "$stage" = finish ] && [ -n "$base" ] && head="$(git -C "$root" rev-parse --verify -q HEAD 2>/dev/null)"; then
  problems=""
  # 시작할 때 없던 변경이 남았으면 커밋하지 않은 것이다. 시작 전부터 있던 WIP는 그대로 둬도 된다.
  left="$(git -C "$root" status --porcelain --untracked-files=all 2>/dev/null | cut -c4-)"
  if [ -n "$left" ] && [ -f "$state_dir/task.wip" ]; then
    left="$(printf '%s\n' "$left" | grep -vxF -f "$state_dir/task.wip" || true)"
  fi
  if [ -n "$left" ]; then
    problems="$problems- 커밋하지 않은 변경이 남았다:"$'\n'"$(printf '%s\n' "$left" | sed -n '1,10p' | sed 's/^/    /')"$'\n'
    runs="$(jq -c '. + [{name: "commit", rc: 1}]' <<<"$runs")"
  elif [ "$head" != "$base" ]; then
    runs="$(jq -c '. + [{name: "commit", rc: 0}]' <<<"$runs")"
  fi
  # 커밋이 있으면 기본 브랜치가 아닌 브랜치에 push까지 돼야 한다. 원격이 없으면 push는 보지 않는다.
  if [ "$head" != "$base" ] && [ -n "$(git -C "$root" remote 2>/dev/null)" ]; then
    branch="$(git -C "$root" symbolic-ref -q --short HEAD 2>/dev/null)"
    default="$(git -C "$root" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)"
    default="${default#origin/}"
    if [ -z "$branch" ]; then
      problems="$problems- 브랜치가 아닌 커밋(detached HEAD)에 있다. 브랜치를 만들어 커밋을 옮기고 push한다"$'\n'
    elif [ "$branch" = "$default" ] || { [ -z "$default" ] && case "$branch" in main | master | develop | development) true ;; *) false ;; esac; }; then
      problems="$problems- 기본 브랜치($branch)에 커밋했다. push하지 말고 사용자에게 알린다. 다음 작업부터는 커밋 전에 새 브랜치를 만든다"$'\n'
    elif ! git -C "$root" rev-parse -q --verify '@{u}' > /dev/null 2>&1; then
      problems="$problems- push하지 않았다. git push -u origin $branch"$'\n'
      runs="$(jq -c '. + [{name: "push", rc: 1}]' <<<"$runs")"
    elif [ "$(git -C "$root" rev-list --count '@{u}..HEAD' 2>/dev/null)" != 0 ]; then
      problems="$problems- push하지 않은 커밋이 있다. git push"$'\n'
      runs="$(jq -c '. + [{name: "push", rc: 1}]' <<<"$runs")"
    else
      runs="$(jq -c '. + [{name: "push", rc: 0}]' <<<"$runs")"
    fi
  fi
  if [ -n "$problems" ]; then
    guarded_block "[하네스] 커밋·push를 마치지 않아 작업을 닫을 수 없습니다. 작업 \"$title\"은 아직 finish 단계입니다.
${problems}이번 작업과 무관한 변경이면 커밋하지 않고 보고의 건의에 적은 뒤 사용자에게 알린다. 마친 뒤 응답을 마치세요. 그때 다시 확인합니다."
  fi
fi

# --- 2. 전이: 다음 단계를 쓴다 -----------------------------------------------------------
tmp="$state.tmp.$$"
if ! jq --arg n "$next" '.stage = $n' "$state" > "$tmp" 2> /dev/null || ! mv "$tmp" "$state"; then
  rm -f "$tmp"
  guarded_block "[하네스] 작업 \"$title\"을 다음 단계로 넘기지 못했습니다(.harness/state/task.json을 쓰지 못함). 사용자에게 알리세요."
fi
# 단계 지시 훅(stage-context.sh)이 새 작업인지 가릴 때 보는 값이다. 훅이 쓴 단계도 본 것으로 적는다.
printf '%s\n' "$next" > "$state_dir/task.seen" 2> /dev/null || true
hist --arg n "$next" --argjson r "$runs" '{at: $at, event: "advance", from: $s, to: $n} + (if ($r | length) > 0 then {runs: $r} else {} end)'
rm -f "$gate"

# 마지막 단계까지 마쳤다. 이제야 멈출 수 있다.
[ "$next" = done ] && exit 0

text="$("$here/stage-text.sh" "$state" "$checks" "$root" 2> /dev/null)" || text=""
printf '%s\n' "[하네스] $stage 단계를 마쳤습니다 → $next 단계로 넘어갑니다." "$text" >&2
exit 2
