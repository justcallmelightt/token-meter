## Token Meter 0.3.0

### 한국어

- Codex와 Claude Code의 로컬 입력·출력 토큰 사용량을 합산하고 제공자별 수치를 표시합니다.
- Overview 및 Activity 화면에서 최근 실행 작업, 프로젝트, 작업 제목, 최근 이벤트, 경과 시간과 작업별 토큰 사용량을 확인할 수 있습니다.
- 로컬 로그의 변경을 감시하며 종료된 작업을 별도로 표시합니다. 상태가 확인되지 않는 작업은 확인 불가로 표시합니다.
- 선택적인 수동 Hook 연결과 macOS 작업 알림 설정을 추가했습니다. 두 기능은 기본적으로 꺼져 있습니다.
- 메뉴 막대 패널의 첫 열기에서 초기 스캔 완료를 즉시 반영하고, 중복 갱신 대기를 제거했습니다.
- 실제 승인 요청과 알림 전달은 환경별 추가 검증이 필요합니다.
- Universal macOS 14+ 앱이며 Developer ID 공증은 포함되지 않습니다.

### English

- Combined local input and output token usage from Codex and Claude Code, with per-provider totals.
- Added Overview and Activity views for recent tasks, projects, titles, events, elapsed time, and task-level token usage.
- Watches local logs for changes and separates ended tasks. Unconfirmed states are explicitly marked.
- Added optional manual hook integration and macOS activity notification settings, both disabled by default.
- Fixed first-open loading by observing the initial scan directly and removing redundant refresh waits.
- Live approval and notification delivery require further environment-specific verification.
- Universal macOS 14+ app. Not notarized with a Developer ID.
