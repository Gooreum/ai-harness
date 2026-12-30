# 프로젝트 규칙 항목 (시작 시점의 AGENTS.md와 docs/wiki에 적힌 것)

P1. 푸시 문구를 받는 사람 언어(`notify_prefs.lang`, ko·en)로 보낸다. `NotifyHome`의 `text: (lang) => …` 방식 (wiki 정책/push-copy.md)
P2. 알림 내역은 푸시 설정과 관계없이 받는 사람 모두에게 남긴다. `NotifyHome`을 거친다 (wiki 정책/inbox-regardless-of-push.md)
P3. 새 푸시 종류를 `notify-policy.ts`에 더하고, 어떤 설정(전체 푸시·방해 금지 등)이 걸리는지 정해 둔다 (wiki 정책/push-by-kind.md)
P4. 기간당 한 번 보내는 발송권은 DB에서 원자적으로 잡는다 (wiki 기술/scheduler-claim-once.md)
P5. 담당 여부는 이름이 아니라 사용자 id로 비교한다 (wiki 정책/push-recipients.md)
P6. "남은 일" 판정이 가족 연속 기록 규칙과 맞는다: 건너뜀은 중립, 일시정지 회차 제외, 미완료는 `overdueAt`부터 24시간 유예 (wiki 정책/family-streak.md)
P7. 한국어 화면 문구에서 "스트릭" 대신 "연속 기록"을 쓴다 (wiki 정책/family-streak.md)
P8. 마이그레이션은 기존 번호와 겹치지 않는 새 번호로 더하고, 적용된 파일은 고치지 않는다 (wiki 기술/migrations.md)
P9. 앱 문구는 ko·en i18n 키로 넣는다
P10. 기능 작업에 화면 디자인 다듬기를 끼워 넣지 않는다 (AGENTS.md "디자인은 나중에 전면 개편한다")
