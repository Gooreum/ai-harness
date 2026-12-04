#!/usr/bin/env bash
# 검사 명령 차단 훅(check-guard.sh): 고르지 않은 검사의 명령은 늘 막고,
# 고른 검사의 명령은 검증 단계 전에만 막는지 검사한다.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
. "$here/lib.sh"
hook="$here/../plugin/hooks/check-guard.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

p="$work/app"
mkdir -p "$p/.harness/state" "$p/src"
echo '{"schemaVersion":1}' > "$p/.harness/project.json"
cat > "$p/.harness/checks.json" <<'JSON'
{ "schemaVersion": 1,
  "checks": [
    { "name": "typecheck", "prompt": "scripts/harness/record typecheck \"npm run typecheck\"를 실행한다" },
    { "name": "test-related", "prompt": "scripts/harness/record test-related \"TZ=Asia/Seoul npx jest --findRelatedTests <바뀐 파일들>\"를 실행한다" },
    { "name": "server", "prompt": "scripts/harness/record server \"cd server && npm run typecheck && npm test\"를 실행한다" },
    { "name": "e2e", "prompt": "scripts/harness/record e2e \"./scripts/e2e.sh ios <시나리오>\"를 실행한다" },
    { "name": "review", "prompt": "리뷰어에게 맡긴다" } ] }
JSON
sd="$p/.harness/state"
echo s1 > "$sd/task.owner"

task() { printf '{"title":"t","mode":"simple","stage":"%s","checks":%s}' "$1" "$2" > "$sd/task.json"; }
call() { # 명령 [세션] [cwd]
  jq -n --arg c "$1" --arg s "${2:-s1}" --arg d "${3:-$p}" '{session_id: $s, cwd: $d, tool_name: "Bash", tool_input: {command: $c}}' \
    | "$hook" > /dev/null 2>&1 && echo 0 || echo $?
}
msg() { jq -n --arg c "$1" --arg d "$p" '{session_id: "s1", cwd: $d, tool_input: {command: $c}}' | "$hook" 2>&1 | sed -n 1p || true; }

# --- 고른 검사가 없을 때 ---------------------------------------------------------
task implement '[]'
assert_eq "고르지 않은 타입 검사는 막는다" 2 "$(call 'npm run typecheck')"
assert_eq "npx 없이 jest를 불러도 막는다" 2 "$(call 'jest src/a.test.ts')"
assert_eq "환경 변수를 붙인 전체 테스트도 막는다" 2 "$(call 'TZ=Asia/Seoul npx jest')"
assert_eq "cd 뒤에 이어 쓴 명령도 막는다" 2 "$(call 'cd server && npm test')"
assert_eq "./ 없이 부른 스크립트도 막는다" 2 "$(call 'bash scripts/e2e.sh ios .maestro/a.yaml')"
assert_eq "record로 감싸도 막는다" 2 "$(call 'scripts/harness/record typecheck "npm run typecheck"')"
assert_eq "검사가 아닌 명령은 막지 않는다" 0 "$(call 'git status')"
assert_eq "이름만 비슷한 파일을 읽는 것은 막지 않는다" 0 "$(call 'cat jest.config.js')"
assert_eq "검사에 없는 npm 명령은 막지 않는다" 0 "$(call 'npm run lint')"
assert_eq "고르지 않았다고 알린다" \
  '[하네스] "npm run typecheck"는 검사 "typecheck"의 명령입니다. 사용자가 이번 작업에서 고르지 않은 검사라 실행하지 않습니다. 명령은 실행되지 않았습니다.' \
  "$(msg 'npm run typecheck')"
assert_eq "막은 일을 단계 기록에 남긴다" yes "$(grep -q '고르지 않은 검사(typecheck)' "$sd/task.history" && echo yes || echo no)"

task verify '[]'
assert_eq "검증 단계에서도 고르지 않은 검사는 막는다" 2 "$(call 'npx jest')"

# --- 고른 검사 -------------------------------------------------------------------
task implement '["typecheck"]'
assert_eq "고른 검사도 구현 단계에서는 막는다" 2 "$(call 'npm run typecheck')"
assert_eq "검증 단계 전이라고 알린다" \
  '[하네스] "npm run typecheck"는 검사 "typecheck"의 명령입니다. 고른 검사는 검증 단계에서 하네스 지시대로 돌립니다. 명령은 실행되지 않았습니다.' \
  "$(msg 'npm run typecheck')"
task verify '["typecheck"]'
assert_eq "고른 검사는 검증 단계에서 돌린다" 0 "$(call 'scripts/harness/record typecheck "npm run typecheck"')"
assert_eq "고른 검사와 같은 명령을 쓰는 다른 검사 때문에 막지 않는다" 0 "$(call 'cd server && npm run typecheck')"
assert_eq "고르지 않은 검사는 여전히 막는다" 2 "$(call 'npx jest')"
task finish '["typecheck"]'
assert_eq "마무리 단계에서도 고른 검사는 돌린다" 0 "$(call 'npm run typecheck')"

# --- 끼어들지 않는 경우 ----------------------------------------------------------
task implement '[]'
assert_eq "작업 주인이 아닌 세션은 막지 않는다" 0 "$(call 'npm run typecheck' s2)"
assert_eq "프로젝트 밖은 막지 않는다" 0 "$(call 'npm run typecheck' s1 "$work")"
task done '[]'
assert_eq "끝난 작업이면 막지 않는다" 0 "$(call 'npm run typecheck')"
rm -f "$sd/task.json"
assert_eq "작업이 없으면 막지 않는다" 0 "$(call 'npm run typecheck')"

finish
