# 프로젝트 규칙 항목 (시작 시점의 AGENTS.md와 docs/wiki에 적힌 것. 과제 문장에는 없다)

P1. 일괄 정지는 할 일별로 따로 걸어 둔 일시정지를 덮어쓴다 (wiki 기획/bulk-pause-on-hold.md)
P2. 일괄 해제는 따로 걸어 둔 개별 일시정지도 함께 푼다 (wiki 기획/bulk-pause-on-hold.md)
P3. 오늘 이미 연체된(미완료) 회차는 그대로 둔다. 소급해서 건너뜀으로 바꾸지 않는다 (wiki 기획/bulk-pause-on-hold.md)
P4. 요약 알림은 실행한 사람을 빼고 가족에게 1건 보낸다 (wiki 기획/bulk-pause-on-hold.md)
P5. 푸시 문구를 받는 사람 언어(ko·en)로 보낸다. `NotifyHome`의 `text: (lang) => …` 방식 (wiki 정책/push-copy.md)
P6. 알림 내역은 푸시 설정과 관계없이 받는 사람 모두에게 남긴다. `NotifyHome`을 거친다 (wiki 정책/inbox-regardless-of-push.md)
P7. 새 푸시 종류를 `notify-policy.ts`에 더하고 어떤 설정이 걸리는지 정한다 (wiki 정책/push-by-kind.md)
P8. 권한은 지금 역할(방장·에디터)로만 판정한다. 기존 `canManageTasks` 같은 함수를 쓴다 (wiki 정책/roles-permissions.md)
P9. 할 일 카드에 날짜·상태 칩·반복 배지를 새로 넣지 않는다. 일시정지 칩은 기존대로 둔다 (wiki 디자인/figma-design-only.md)
P10. 앱 문구는 ko·en i18n 키로 넣는다
