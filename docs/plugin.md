# 플러그인

`plugin/`은 Claude Code 플러그인 `harness`다. 여러 프로젝트에 공통으로 적용할 훅, 서브에이전트, 스킬을 담는다.
이 저장소 루트의 `.claude-plugin/marketplace.json` 덕분에 저장소 자체가 마켓플레이스(`ai-harness`) 역할을 한다.

## 구성

```
.claude-plugin/marketplace.json     마켓플레이스 정의. 플러그인 위치는 ./plugin
plugin/
├── .claude-plugin/plugin.json      플러그인 정보(이름 harness, 버전)
├── agents/
│   └── reviewer.md             읽기 전용 리뷰 서브에이전트 (harness:reviewer)
├── .mcp.json                       MCP 서버 등록: harness-network
├── mcp/
│   └── network.py                  가짜 응답 서버 (MCP + HTTP, python3)
├── skills/
│   └── task/SKILL.md               작업 시작: 모드·검사를 사용자에게 묻고 상태 파일을 만든다 (harness:task)
└── hooks/
    ├── hooks.json                  훅 등록: 세션 시작 때 session-start.sh, 모든 도구 전 tool-count.sh, 편집·Bash 전 protect-generated.sh·guard-state.sh, Bash 전 check-guard.sh, ExitPlanMode 전 plan-gate.sh, ExitPlanMode 승인 후 plan-approved.sh, 편집 후 stage-context.sh, Read·SubagentHandback 후와 서브에이전트가 끝날 때 review-record.sh, Read·Bash 후 wiki-use.sh, 끝낼 때 stop-gate.sh
    ├── session-start.sh            세션을 열 때 작업 시작 방법이나 진행 중인 작업을 알려 준다
    ├── protect-generated.sh        생성 파일(project.json의 generated) 편집 차단
    ├── guard-state.sh              에이전트가 작업 상태 파일로 단계를 넘기지 못하게 막는다(시작·이어서 하기·취소만 허용, Bash 쓰기 차단)
    ├── check-guard.sh              고르지 않은 검사의 명령을 막는다. 고른 검사도 검증 단계 전에는 막는다
    ├── stop-gate.sh                응답을 마치려 할 때 그 단계의 확인을 돌리고, 통과하면 다음 단계로 넘긴다. 확인은 검증 단계의 고른 검사 run과 stages.<단계>.run이다. done 전에는 끝내지 못한다
    ├── plan-gate.sh                ExitPlanMode 직전에 계획 글을 저장하고 stages.plan.run을 돌린다. 실패하면 승인 창을 띄우지 않는다
    ├── plan-approved.sh            ExitPlanMode가 승인되면 계획 글을 승인된 계획(plan.approved)으로 남긴다
    ├── stage-text.sh               단계 지시 글을 낸다. stages.<단계>.prompt_file(경로 하나나 배열)을 읽어 붙인다 (stage-context.sh·stop-gate.sh가 같이 쓴다)
    ├── stage-text.jq               단계 지시 글 (stage-text.sh가 쓴다)
    ├── tool-count.sh               작업 주인 세션의 도구 호출 수를 센다 (stop-gate.sh의 반복 방지용)
    ├── stage-context.sh            작업을 시작하거나 이어서 할 때 그 단계의 지시를 넣는다
    ├── review-record.sh            reviewer가 연 파일과 보고서의 차단 수로 리뷰 결과 파일을 남긴다
    └── wiki-use.sh                 에이전트가 위키를 검색하고 연 것을 세션별로 남긴다 (scripts/harness/wiki stats가 센다)
```

## 훅: session-start.sh

코드를 고치기 전에 task 스킬로 작업을 시작하게 한다. ai-bouncer `hooks/session-start.sh`를 따른다.

- SessionStart(시작·재개·/clear·압축 뒤)에서 cwd의 프로젝트(`.harness/project.json`)를 찾는다.
- 작업이 없거나 done이면 "코드를 고치는 작업은 파일을 고치기 전에 task 스킬로 시작한다. done으로 닫은 뒤 이어서 고치는 것도 새 작업이다"를 넣는다.
- 진행 중인 작업이 있으면 제목·모드·단계를 알려 주고, 다른 수정은 사용자에게 먼저 묻게 한다.
- 편집을 막지는 않는다. ai-bouncer도 작업이 없으면 훅이 아무것도 강제하지 않고, 이 안내와 스킬 설명("파일을 건드리기 전 반드시 먼저 호출")으로 스킬을 부르게 한다.

## 훅: protect-generated.sh

자동 생성 파일을 에이전트가 직접 고치지 못하게 막는다. 무엇이 생성 파일인지는 프로젝트가 정한다. 훅은 플랫폼·생성기를 모른다([ADR 0024](decisions/0024-no-platform.md)).

- PreToolUse(Edit·Write·MultiEdit·NotebookEdit)에서 고칠 파일이 `.harness/project.json`의 `generated` 글롭에 맞으면 막는다. 예: Expo prebuild의 `ios/*`·`android/*`, Tuist·XcodeGen이 만든 `*.xcodeproj/*`·`*.xcworkspace/*`·`Derived/*`, codegen 결과.
- 글롭은 프로젝트 루트 기준이고 `*`는 `/`도 넘는다(bash `case` 글롭).
- 막을 때는 어느 글롭에 걸렸는지와 "생성하는 쪽(설정·스키마·원본)을 고치고 다시 생성하라"는 안내를 이유로 낸다. 이유는 stderr로 내고 2로 끝난다. `guard-state.sh`·`plan-gate.sh`와 같은 방식이다(발표 슬라이드 25). 0.21.0까지는 종료 코드 0과 JSON `permissionDecision: "deny"`로 막았다. 동작은 같고 방식만 맞췄다.
- `generated`는 setup에서 사용자에게 물어 정한다. 예전 iOS 묶음을 넘겨받은 Tuist·XcodeGen 프로젝트는 sync가 프로젝트 파일 글롭을 적어 준다.
- 생성물은 아니지만 손으로 고치면 깨지기 쉬운 파일(예: `project.pbxproj`)은 이 훅이 아니라 권한 규칙 `Edit(**/*.pbxproj)`로 막는다. setup에서 사용자가 고르면 `.claude/settings.json`의 deny에 들어간다.
- 파일이 속한 프로젝트는 `.harness/project.json`이 있는 가장 가까운 상위 디렉터리다.
- 판단할 수 없으면 막지 않는다. 설정 파일이 없거나 입력이 깨진 경우다.
- 왜 훅과 권한 규칙을 나눴는지는 [ADR 0004](decisions/0004-enforcement.md)에 있다.

## 훅: stage-context.sh와 스킬: task

작업 흐름(plan/simple 모드, 사람이 고른 검사)을 만든다. 동작과 설정 형식은 [checks.md](checks.md)에 있다.

- PostToolUse(Edit·Write·MultiEdit)에서 고친 파일이 `<프로젝트>/.harness/state/task.json`일 때만 동작한다. 프로젝트는 `.harness/project.json`이 있어야 한다.
- 에이전트가 이 파일을 쓰는 것은 작업을 시작할 때, 이어서 할 때(같은 내용으로 다시 저장), 취소할 때뿐이다. 그 뒤 단계 지시는 `stop-gate.sh`가 단계를 넘길 때 준다. 지시 글은 `stage-text.jq` 한 곳에 있고, `stage-text.sh`가 `stages.<단계>.prompt_file`의 내용을 읽어 함께 넣는다([ADR 0027](decisions/0027-stop-advances-stage.md), [ADR 0030](decisions/0030-plan-check.md)).
- 지금 단계의 지시를 `.harness/checks.json`에서 꺼내 `additionalContext`로 넣고 0으로 끝난다. 막지 않는다.
- `task` 스킬은 모드와 검사를 사용자에게 묻고 상태 파일을 만든다. 모드와 검사를 AI가 대신 고르지 않는다.
- jq가 없으면 모든 훅이 아무것도 하지 않는다. 이 훅만 jq 없이 상태 파일 경로를 찾아, 훅이 꺼져 있다고 고정 문구로 알린다([ADR 0018](decisions/0018-core-and-packs.md)). doctor도 jq가 없으면 문제로 친다.

## 훅: guard-state.sh

에이전트가 작업 상태 파일로 단계를 넘기지 못하게 한다. 단계는 `stop-gate.sh`만 넘긴다(ai-bouncer `hooks/stop.sh`, [ADR 0027](decisions/0027-stop-advances-stage.md)).

- PreToolUse(Edit·Write·MultiEdit)에서 `.harness/state/task.json`을 고치려 할 때, 고친 뒤의 내용을 계산해 셋만 허용한다.
  - 새 작업 시작(상태 파일이 없었거나, 읽을 수 없었거나, 지난 작업이 done): 그 모드의 첫 단계로만 연다. 중간 단계로 열면 앞 단계 지시를 건너뛰고, 작업 밖에서 이미 커밋한 변경은 시작 커밋 앞에 있어 검사와 리뷰가 바뀐 파일 없이 통과한다(PetCycle #103).
  - 이어서 하기: 단계·모드를 그대로 두고 다시 저장한다. 고른 검사는 더할 수만 있다.
  - 취소: `"stage": "done"`과 `"cancelled": true`.
- 그 밖의 변경(단계·모드 바꾸기, 검사 빼기, JSON이 아닌 내용)은 이유를 stderr로 내고 2로 끝나 막는다.
- PreToolUse(Bash)에서 명령이 `.harness/state`의 `task.json`을 쓰거나 지우면(리다이렉션, `tee`, `cp`, `mv`, `rm`, `sed -i`, `python`, `node` 등) 막는다. 출력 버리기(`2>/dev/null`, `2>&1`)와 읽기는 막지 않는다. Bash로 쓰면 훅이 돌지 않아 단계를 건너뛸 수 있었다(IntervalTimer #8).
- 판단할 수 없으면(프로젝트가 아님, 단계 순서를 못 읽음) 막지 않는다.

## 훅: check-guard.sh

사용자가 고르지 않은 검사를 에이전트가 실행하지 못하게 한다([ADR 0036](decisions/0036-check-guard.md)). 발표에서는 고른 검사만 지시로 넣는다(슬라이드 30). PetCycle에서는 에이전트가 이 지시를 어기고 고르지 않은 검사를 돌렸다(2026-12-05).

- PreToolUse(Bash)에서 작업 주인 세션의 명령을 본다. 진행 중인 작업이 없거나, 주인이 아닌 세션이거나, `checks.json`을 못 읽으면 막지 않는다.
- 막을 명령은 `checks.json` 각 검사의 `prompt`에 적힌 `record <이름> "<명령>"`에서 꺼낸다. 명령을 `&&`·`;`·`|`로 나눈 뒤 `cd`는 버린다. 앞의 환경 변수와 `npx`·`bash`·`sh`도 빼고, 옵션(`-`)이나 자리표시(`<`)가 나오기 전의 단어를 세 개까지 쓴다. 예를 들어 `TZ=Asia/Seoul npx jest --findRelatedTests …`는 `jest`가 된다.
- 고르지 않은 검사의 명령은 늘 막는다. 고른 검사의 명령은 verify·finish 단계에서만 실행할 수 있다. 다른 검사가 고른 검사와 같은 명령을 쓰면 그 명령은 막지 않는다.
- 막을 때는 이유를 stderr로 내고 2로 끝난다. 막은 일은 `task.history`에 `guard`로 남긴다.
- `record`에 적히지 않은 명령(예: `checks.json`에 없는 `npx tsc`)은 모른다. 막지 않는다.

## 훅: stop-gate.sh

에이전트가 응답을 마치려 할 때 지금 단계를 확인하고 다음 단계로 넘긴다. 작업이 끝나기 전에는 멈추지 못한다(발표 슬라이드 14·29·88, [ADR 0012](decisions/0012-run-gate.md), [ADR 0027](decisions/0027-stop-advances-stage.md)).

- Stop에서 cwd의 프로젝트(`.harness/project.json`)를 찾고 `.harness/state/task.json`의 stage를 본다. 작업 주인 세션(`.harness/state/task.owner`, `stage-context.sh`가 적는다)만 본다.
- verify 단계면 고른 검사 중 `run`이 있는 것을 프로젝트 루트에서 실행한다. 하나라도 실패하면 이유를 stderr로 내고 2로 끝난다. 단계는 그대로다. run 합계는 1700초(`HARNESS_RUN_BUDGET`)까지이고 훅 timeout은 1800초다.
- 어느 단계든 `checks.json`에 `stages.<단계>.run`이 있으면 프로젝트 루트에서 돌린다. 실패하면 막고 단계는 그대로다. 사람이 고르는 검사와 달리 그 단계를 지날 때마다 돈다(ai-bouncer `stages.<단계>.run`, [ADR 0030](decisions/0030-plan-check.md)).
- 통과했거나 run이 없는 단계면 `stage`를 다음 단계로 쓰고 다음 단계 지시를 stderr로 주며 2로 끝난다. finish면 커밋·push를 확인한다. 시작 때(`.harness/state/task.wip`) 없던 변경이 남았거나, 커밋이 기본 브랜치에 있거나, push하지 않았으면 막는다. 마쳤으면 `done`으로 쓰고 끝내게 둔다(ADR 0028).
- plan 단계는 승인된 계획이 있어야 넘긴다([ADR 0031](decisions/0031-plan-approval.md)). 승인된 계획(`.harness/state/plan.approved`)이 계획 글(`plan.md`)과 내용이 같아야 한다.
  - 계획 글이 없으면 막는다. ExitPlanMode로 승인받거나, ExitPlanMode가 없는 세션이면 `plan.md`에 쓰라고 알린다.
  - 계획 글은 있는데 승인되지 않았으면 막지 않고 끝내게 둔다. 단계는 plan 그대로이고 `task.history`에 `wait`를 한 번 남긴다. 사용자에게는 `systemMessage`로 `scripts/harness/approve-plan`을 알린다. 막아도 에이전트가 할 일이 없어서다.
  - 대화형 세션은 ExitPlanMode 승인 창에서 승인하면 `plan-approved.sh`가 승인을 남긴다. 승인되면 응답을 마치고, 구현 지시를 받아 시작한다.
  - `claude -p`처럼 ExitPlanMode가 없는 세션은 사용자가 `scripts/harness/approve-plan`으로 승인하고 세션을 이어 간다(`claude -p --resume <세션>`). 다음 응답 끝에 구현 단계로 넘어간다.
- 반복 방지는 ai-bouncer를 따른다: 도구 없이 같은 이유로 재진입하면 끝내게 두고(`tool-count.sh`가 도구 수를 센다), 같은 단계에서 10번 연속이면 사용자에게 넘기게 한다. 상태는 `.harness/state/stop-gate.json`.
- 백그라운드 서브에이전트가 돌고 있으면(Stop 입력의 `background_tasks`에 `type: "subagent"`) 기다리는 중으로 보고 막지도 넘기지도 않는다. 끝나면 알림으로 턴이 다시 열리고 그때 다시 본다. 셸·모니터는 끝나지 않을 수 있어 넣지 않는다([ADR 0013](decisions/0013-stop-wait-subagent.md)).
- 사용자가 중단(ESC)한 직후의 응답이면 막지도 넘기지도 않고 `task.history`에 `pause`를 남긴다. 대화 기록(Stop 입력의 `transcript_path`)에서 사람이 보낸 마지막 두 메시지 가운데 앞의 것이 중단 표시(`[Request interrupted by user…]`)인지 본다. 사용자가 다음 말을 보내면 그 턴부터 평소대로 본다([ADR 0036](decisions/0036-check-guard.md)).
- 상태 파일이 없거나 깨졌을 때, 주인이 아닌 세션, 모르는 모드·단계는 막지 않는다.

## 훅: plan-gate.sh

계획을 사용자에게 승인받기 전에 프로젝트의 계획 확인을 돌린다([ADR 0030](decisions/0030-plan-check.md)).

- PreToolUse(ExitPlanMode)에서 작업 주인 세션이 plan 단계에 있을 때만 동작한다. 하네스 작업이 아닌 계획 모드는 막지 않는다.
- 입력의 계획 글(`tool_input.plan`, 없으면 `tool_input.planFilePath`의 파일)을 `.harness/state/plan.md`에 저장한다. Claude Code 2.1.330에서 두 값이 입력에 들어오는 것을 확인했다.
- `checks.json`에 `stages.plan.run`이 있으면 프로젝트 루트에서 돌린다. 실패하면 이유를 stderr로 내고 2로 끝난다. ExitPlanMode가 실행되지 않아 승인 창이 뜨지 않고, 이유가 에이전트에게 돌아간다. 결과는 `task.history`에 `plan-check`로 남는다.
- 하네스는 계획이 무엇을 담아야 하는지 모른다. 프로젝트가 적은 명령이 `plan.md`를 본다. 같은 명령을 Stop 훅도 plan 단계를 넘길 때 돌린다. 에이전트가 ExitPlanMode를 부르지 않고 응답을 마쳐도 확인이 빠지지 않는다.
- 새 작업을 시작하면 `stage-context.sh`가 지난 `plan.md`·`plan.approved`·`plan.waiting`을 지운다.

## 훅: plan-approved.sh

사용자가 ExitPlanMode 승인 창에서 승인한 계획을 승인된 계획으로 남긴다([ADR 0031](decisions/0031-plan-approval.md)).

- PostToolUse(ExitPlanMode)에서 작업 주인 세션이 plan 단계에 있을 때만 동작한다. PostToolUse는 도구가 실행됐을 때만 돈다. 사용자가 거부하면 돌지 않는다.
- `plan-gate.sh`가 저장한 `plan.md`를 `plan.approved`로 복사하고 `task.history`에 `approve`(`by: "ExitPlanMode"`)를 남긴다. 계획 글이 없으면 아무것도 하지 않는다. 그러면 Stop 훅이 승인을 기다린다.
- 승인 기록은 이 훅과 `scripts/harness/approve-plan`만 쓴다. `guard-state.sh`가 에이전트의 `plan.approved`·`plan.waiting` 쓰기와 `approve-plan` 실행을 막는다.
- Claude Code는 훅 목록을 세션을 시작할 때 한 번 읽는다. 하네스를 갱신하기 전에 시작한 세션에서는 `plan-gate.sh`가 돌지 않아 `plan.md`가 생기지 않는다. 이때 Stop 훅은 세션을 다시 시작한 뒤 ExitPlanMode를 한 번 더 호출하라고 알린다(PetCycle, 2026-11-23).

## 서브에이전트: reviewer

변경을 하네스 규칙에 비춰 검토하는 읽기 전용 리뷰어다(추론적 Validation). 플러그인 안에서는 `harness:reviewer`로 부른다.

- 리뷰어 지시문에는 플랫폼과 상관없는 공통 절차와 중점 항목만 있다. 플랫폼별 확인 항목과 편법 목록은 프로젝트 규칙(`.claude/rules/project/**/*.md`, 예: `review.md`)에 두고, 바뀐 파일을 열면 `paths`로 함께 들어온다. 리뷰어는 이 파일들을 Glob으로도 찾아 연다(ADR 0022, [ADR 0024](decisions/0024-no-platform.md)). 예전 iOS 묶음을 넘겨받은 프로젝트는 `.claude/rules/project/ios/review.md`가 동시성 격리, 의존 방향, 접근성, 경고를 덮는 속성을 본다.
- 열지 않아도 되는 파일: 바이너리(이미지·영상·글꼴·압축·`jar`·`aar`·`so`·`wasm`), lock 파일(`package-lock.json`, `yarn.lock`, `Podfile.lock`, `Package.resolved` 등), `.harness/project.json`의 `generated`에 적힌 생성 파일.

- 쓸 수 있는 도구는 Read·Grep·Glob·Bash뿐이다. Bash는 git의 읽기 명령에만 쓰도록 지시한다. 플러그인 서브에이전트에서는 `permissionMode`가 무시되기 때문에 도구 목록으로 제한한다.
- 검토 범위: 기본은 커밋하지 않은 변경이다. 요청하면 브랜치 전체(`git diff <기본 브랜치>...HEAD`)를 본다.
- 검토 순서
  1. `git diff HEAD`와 `git status --porcelain`으로 바뀐 파일을 찾는다.
  2. 바뀐 파일을 Read로 연다.
  3. 바뀐 함수·타입·화면·저장 키·이벤트를 쓰는 곳을 Grep으로 찾아 열고, 기존 동작 영향을 본다.
  4. 승인된 계획과 대조한다.
  5. 의심되는 부분을 확인하고 보고한다.
  바뀐 파일을 열면 그 파일에 맞는 `.claude/rules/` 규칙이 자동으로 함께 들어온다. 들어오지 않았을 때만 규칙 파일을 직접 연다.
- 중점 항목: 버그·로직 오류, 기존 동작 영향, 테스트 약화·검사 끄기 같은 편법, 의존·구조, 과설계. 프로젝트 규칙의 리뷰 항목이 더해진다
- 계획 대조: `.harness/state/plan.approved`가 있으면 리뷰어가 직접 연다. 계획에서 빠진 항목은 차단, 계획에 없는 변경은 권장이다. 계획을 실행하려면 함께 바뀌어야 하는 테스트·import·호출부는 적지 않는다. 위임 메시지에 사용자가 바꾼 계획이 있으면 그것도 대조한다. 파일이 없으면 건너뛴다([ADR 0034](decisions/0034-review-plan.md)).
  - 버그와 기존 영향은 ai-bouncer 기본 리뷰("버그·누락·불필요한 변경")와 계획 단계의 영향 범위(참조처를 실제로 검색해 표로 적기)를 따랐다. 처음에는 규칙 위반만 봐서, IntervalTimer #10에서 요약 화면 닫힘에 코드를 넣었는데도 기존 흐름 영향을 보지 않고 차단 0이 나왔다.
- 출력
  - 발견이 없으면 한 줄만 쓴다.
  - 발견이 있으면 `[차단|권장|참고] 경로:줄 — 문제`, 근거, 제안을 세 줄로 쓰고 마지막에 요약 줄을 붙인다.
  - 마지막에 세 줄을 더 적는다. 하네스는 이 세 줄을 판정에 쓰지 않는다.
    - `영향 받는 곳`: 참조처와 영향 받는 사용자 흐름. 없으면 무엇을 검색했는지 쓴다.
    - `계획 대조`: 확인한 계획 항목 수와 빠진 항목. 계획이 없으면 `계획 없음`이라고 쓴다.
    - `열어 본 파일·규칙`: 실제로 연 파일과 함께 들어온 규칙
  - 메인 에이전트는 "영향 받는 곳"으로 돌릴 기존 E2E 시나리오를 고른다.

## 훅: review-record.sh ([ADR 0016](decisions/0016-review-record.md))

리뷰어를 실제로 불렀는지, 바뀐 파일을 다 열었는지를 리뷰어의 말이 아니라 훅 입력으로 확인한다.

- PostToolUse(Read): 입력에 `agent_id`가 있고 `agent_type`이 `reviewer`(플러그인에서는 `harness:reviewer`)면 연 파일을 `.harness/state/review-<agent_id>.reads`에 적는다. 메인 세션과 다른 서브에이전트의 Read는 적지 않는다.
- PostToolUse(SubagentHandback): 백그라운드로 돈 리뷰어는 보고서를 이 도구로 넘긴다. 그 `message`를 `.harness/state/review-<agent_id>.report`에 둔다.
- SubagentStop: 그 리뷰어가 끝나면 `.harness/out/review.json`을 쓴다. 보고서는 `last_assistant_message`에서 읽고, 요약 줄이 없으면 위에서 둔 것을 쓴다.
  - `passed`: 바뀐 파일(`scripts/harness/passed`와 같은 기준, 지운 파일·이미지 같은 바이너리 제외)을 모두 열었고, 보고서의 `요약 · 차단 N`이 0이거나 `발견 없음`
  - `missing`(열지 않은 바뀐 파일), `blocking`(차단 수), `read`, `changed`, `summary`
- `checks.json`의 `review`에 `"run": "scripts/harness/passed review"`를 두면 검증 단계를 넘길 때 확인된다. 리뷰 뒤에 파일을 고치면 결과가 오래된 것이 되어 리뷰를 다시 맡겨야 한다.
- 이 훅이 증명하는 것은 "불렀고, 바뀐 파일을 열었고, 차단이 0이라고 보고했다"까지다. 리뷰를 잘했는지는 증명하지 않는다.
- 언제 쓰나: PR을 만들기 전, 또는 사용자가 리뷰를 요청할 때. 프로젝트 AGENTS.md의 관리 블록에 안내가 있다.

## 훅: wiki-use.sh ([ADR 0008](decisions/0008-wiki.md))

에이전트가 위키를 검색하고 연 것을 세션별로 남긴다. 발표 슬라이드 52에서 발표 팀은 검색, 열람, 반영 횟수를 쟀다. 이 훅은 그중 검색과 열람만 남긴다.

- PostToolUse(Bash): 명령에 `wiki search`가 있으면 출력(`tool_response.stdout`)에서 `종류	경로	제목` 줄의 경로를 걸린 기록으로 남긴다.
- PostToolUse(Read): `docs/wiki/` 아래 `.md`를 열면 루트 기준 경로를 남긴다. Bash의 `cat` 같은 것으로 연 것은 세지 않는다.
- 검색이나 열람 한 번을 JSON 한 줄로 `.harness/state/wiki-use.jsonl`에 덧붙인다(`t`, `session`, `event`(search·open), `query`·`hits` 또는 `path`, 서브에이전트면 `agent`).
- 막지 않는다. `scripts/harness/wiki stats`가 이 파일을 읽어, 결과가 있었는데 아무것도 열지 않은 검색을 센다.

## 프로젝트에서 켜기

이 저장소가 GitHub 마켓플레이스다. `scripts/init`·`sync`가 프로젝트의 `.claude/settings.json`에 다음을 넣는다.

```json
{
  "extraKnownMarketplaces": {
    "ai-harness": { "source": { "source": "github", "repo": "Gooreum/ai-harness" } }
  },
  "enabledPlugins": { "harness@ai-harness": true }
}
```

- 이 파일을 커밋하면 팀원이 프로젝트를 열고 폴더를 신뢰할 때 Claude Code가 마켓플레이스 추가와 플러그인 설치를 권한다. 직접 하려면 `claude plugin marketplace add Gooreum/ai-harness` 후 `claude plugin install harness@ai-harness --scope project`.
- 저장소 이름은 `plugin.json`의 `repository`에서 읽는다. 다른 포크로 배포하려면 그 값을 고치거나 `HARNESS_MARKETPLACE_REPO=<owner>/<repo>`를 준다.
- 하네스를 고치는 중에는 `scripts/sync --dev <프로젝트>`로 같은 이름의 마켓플레이스를 이 저장소 디렉터리로 덮어쓴다(`.claude/settings.local.json`). 디렉터리 마켓플레이스는 복사하지 않고 그 자리에서 읽어서, 고친 내용이 다음 세션부터 반영된다.

## 예전 이름에서 옮기기

0.10.0에서 이름을 바꿨다(ADR 0021). 플러그인 `ios-harness` → `harness`, 마켓플레이스 `ios-ai-harness` → `ai-harness`, 리뷰어 `ios-reviewer` → `reviewer`, 저장소 `Gooreum/ios-ai-harness` → `Gooreum/ai-harness`.

- `scripts/sync`가 `.claude/settings.json`·`settings.local.json`에서 예전 마켓플레이스와 플러그인 항목을 지우고 새 항목을 넣는다. 둘이 같이 켜지면 훅이 두 번 돈다.
- `.harness/checks.json`에 하네스가 추천한 리뷰 지시문(`ios-harness:ios-reviewer`)이 있으면 새 이름으로 바꾼다. 다른 검사는 건드리지 않는다.
- 이미 설치된 예전 플러그인은 sync가 지우지 않는다(Claude Code의 설치 기록은 사용자 것이다). 켜져 있으면 `scripts/harness/doctor`가 알리고, `claude plugin uninstall ios-harness@ios-ai-harness`로 지운다.
- 예전 주소(`Gooreum/ios-ai-harness`)는 GitHub이 새 주소로 넘겨 주므로, sync 전의 프로젝트도 계속 갱신을 받는다.

## 버전

- `plugin.json`의 `version` 하나가 하네스 버전이다. template(프로젝트 파일)과 plugin(훅·스킬)이 같은 설정 형식을 읽으므로 따로 세지 않는다.
- template이나 plugin을 바꿔 `main`에 머지할 때 버전을 올린다. 올리지 않으면 Claude Code가 플러그인 갱신을 알아채지 못한다.
- 프로젝트에는 sync가 설치한 버전을 `.harness/harness.json`에 남긴다. `scripts/harness/doctor`가 설치된 플러그인 버전과 비교한다.
- 팀원 쪽 갱신: `claude plugin marketplace update ai-harness && claude plugin update harness@ai-harness`

## 검증

```bash
claude plugin validate ./plugin   # 플러그인 정보
claude plugin validate .          # 마켓플레이스
bash tests/run.sh                 # 훅 판단 회귀 테스트 포함
```

## MCP: harness-network (가짜 응답 서버)

실제 서버로 만들기 어려운 응답(지연, 400·500, 빈 응답)을 실제 서버 대신 돌려준다(발표 슬라이드 85, [ADR 0017](decisions/0017-network-mock.md)).

- 한 프로세스가 두 일을 한다. AI의 MCP 도구 호출(stdio)을 받고, `127.0.0.1:<포트>`에서 앱 요청에 응답한다. 실제 서버로 넘기지 않는다.
- 앱은 `-HarnessNetworkBaseURL` 실행 인자를 받으면 `https://<호스트>/<경로>`를 `<주소>/<호스트>/<경로>`로 보낸다. 이 코드는 앱마다 직접 넣는다.
- 도구: `mock_set`(match·status·delay·body·headers), `mock_list`, `mock_clear`, `requests`(앱이 보낸 요청과 맞은 응답).
- 응답 고르기: 메서드가 맞고 주소가 `match`로 시작하는 것 중 가장 긴 것. 없으면 404와 "걸린 응답이 없다".
- 켠 프로젝트에서만 동작한다. `.harness/project.json`에 `e2e.network.port`가 없으면 도구를 내놓지 않고 HTTP 서버도 띄우지 않는다.
  - 실기기에서 쓰려면 `e2e.network.host`에 `"0.0.0.0"`을 적는다([ADR 0035](decisions/0035-network-mock-host.md)). 없거나 그 밖의 값이면 이 컴퓨터에서만 닿는 `127.0.0.1`에 연다.
  - 0.0.0.0이면 같은 네트워크의 다른 기기도 이 서버에 닿는다. 도구 결과마다 이 사실을 알리고, `baseURL`은 이 컴퓨터의 LAN 주소로 준다. `doctor`도 주의를 준다. 실기기 확인이 끝나면 host를 지운다.
  - `/__harness/root`는 이 컴퓨터에서 온 요청에만 프로젝트 경로를 준다.
- 프로젝트마다 독립이다.
  - 응답은 그 프로젝트의 `.harness/state/network.json`, 받은 요청은 `network-requests.ndjson`(최근 200개)에 둔다.
  - 포트는 프로젝트마다 다르게 준다.
  - 같은 폴더를 두 세션이 열면 뒤 세션은 포트를 못 잡지만, 앞 서버가 요청마다 파일을 읽어 같은 응답을 준다. 같은 폴더인지는 그 포트의 서버에 `/__harness/root`로 물어 확인한다.
  - 다른 폴더(같은 프로젝트의 다른 워크트리)가 그 포트를 쓰고 있으면 빈 포트로 띄우고 도구 결과에 알린다. 포트가 커밋되는 `project.json`에 있어 워크트리끼리 겹쳤다(ReadSharp 원본과 워크트리가 둘 다 18787).
  - 실제로 띄운 포트는 `.harness/state/network.port`에 남긴다. 앱을 띄우는 e2e 스크립트(예: 넘겨받은 iOS 프로젝트의 `scripts/ios/e2e`)는 `project.json`의 포트보다 이 파일을 먼저 읽는다.
- 프로젝트 고유의 MCP는 그 프로젝트가 직접 만든다. 하네스는 어느 프로젝트에나 쓰이는 이 서버만 담는다.
- 앱에 주소 넘기기: 주소를 바꾸는 앱 쪽 약속은 그 앱이 정한다. 하네스는 앱을 띄우지 않으므로, 프로젝트의 e2e 명령이 시나리오나 테스트에 주소를 넘긴다(Maestro `-e NETWORK_BASE_URL=…`, 웹은 Playwright `page.route`로 충분하면 이 서버를 쓰지 않는다).
  - Android 에뮬레이터에서는 Mac의 `127.0.0.1`이 `10.0.2.2`로 보인다. 또는 `adb reverse tcp:<포트> tcp:<포트>`로 에뮬레이터의 `127.0.0.1`을 Mac으로 잇는다.
  - Android 9 이상은 `http://` 평문 요청을 막는다. 디버그 빌드에만 `network_security_config`로 `127.0.0.1`·`10.0.2.2`를 허용한다.
  - 웹 앱에서 부르면 브라우저가 CORS를 확인하는데, 이 서버는 CORS 헤더를 주지 않는다. 필요해지면 그때 넣는다.
