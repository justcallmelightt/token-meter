# Changelog

[GitHub Releases](https://github.com/justcallmelightt/token-meter/releases)

## Token Meter 0.3.2

### 한국어

- 작업 완료, 승인 요청, 작업 및 도구 오류 알림을 각각 켜고 끌 수 있습니다.
- Activity의 활성 작업 초록색 표시를 선명하게 다듬고, Codex와 Claude Code 이름의 크기와 글꼴을 정리했습니다.
- Overview의 제목 표기를 Today로 변경했습니다.
- 메뉴 막대 클릭 중 패널 위치가 갱신되는 현상을 방지하고 버튼 클릭 영역을 개선했습니다.
- Activity와 Overview 전환 시 목록 상단으로 이동합니다.
- Universal macOS 14+ 앱입니다. Apple Developer ID 공증은 포함되지 않습니다.

### English

- Added individual switches for task completion, approval requests, and task or tool errors.
- Refined the active status indicator and Codex and Claude Code typography.
- Updated the Overview heading to Today.
- Improved button hit areas and prevented panel repositioning during mouse clicks.
- Reset the scroll position when switching between Activity and Overview.
- Universal macOS 14+ app. Not notarized with an Apple Developer ID.

## Token Meter 0.3.1

### 한국어

- macOS 알림 권한이 거절되거나 요청이 실패할 때 작업 상태 알림 스위치가 초기화되는 문제를 수정했습니다.
- 앱 설정에서 알림 권한 상태 및 오류를 표시하고 시스템 알림 설정으로 이동할 수 있습니다.
- 실제 macOS 알림 권한이 허용된 경우 작업 알림을 전달하며, 앱이 활성화된 동안에도 알림 표시를 지원합니다.
- Universal macOS 14+ 앱입니다. Apple Developer ID 공증은 포함되지 않습니다.

### English

- Fixed the activity notification switch reverting after notification permission was denied or its request failed.
- Settings now displays notification authorization status and errors, with access to macOS notification settings.
- Activity notifications require macOS authorization and can be presented while the app is active.
- Universal macOS 14+ app. Not notarized with an Apple Developer ID.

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

## Token Meter 0.2.4

### 한국어

- API 요금 기준 추정액을 TODAY 토큰 수 아래, 입력·출력 카드 위로 옮겼습니다.
- 추정액은 선택한 API 단가에 따른 가정값이며 실제 청구액은 아닙니다.
- Universal macOS 14+ 앱입니다. Apple Developer ID 공증은 포함되지 않습니다.

### English

- Moved the API price estimate below today's token total and above the input and output cards.
- The estimate uses the selected API rates and is not an actual charge.
- Universal macOS 14+ app. Not notarized with an Apple Developer ID.

## Token Meter 0.2.3

### 한국어

- 오늘의 토큰 사용량에 대한 API 요금 기준 예상 환산액을 추가했습니다. 전체 기록 아래의 보조 행에 표시해 기존 토큰 수와 한도 카드 사이의 간격을 유지합니다.
- 설정에서 일반 입력·캐시 입력·출력 단가를 각각 변경할 수 있습니다.
- 환산액은 선택한 단가를 적용한 가정값입니다. 사용 모델을 자동 판별하지 않으며 실제 API 청구액이나 Codex 구독 비용이 아닙니다.
- Universal macOS 14+ 앱입니다. Apple Developer ID 공증은 포함되지 않습니다.

### English

- Added a hypothetical API price estimate for today's local tokens below the all-time metrics, keeping the existing spacing between token cards and account limits.
- Added separate settings for ordinary input, cached input, and output rates.
- The estimate uses the selected rates; it does not detect each session's model and is not an API bill or Codex subscription charge.
- Universal macOS 14+ app. Not notarized with an Apple Developer ID.

## Token Meter 0.2.2

### 한국어

- 메뉴 막대의 한 아이콘에 Codex 5시간·주간 사용률을 나눈 링 게이지를 표시합니다.
- 메뉴 막대 패널에 앱 버전을 표시하고, 제목과 부제가 한 줄로 읽히도록 배치를 정리했습니다.
- 버전은 전체 기록보다 작고 로컬 세션 정보보다 선명하게 표시합니다.
- Universal macOS 14+ 앱이며 Apple Developer ID 공증은 포함되지 않습니다.

### English

- The menu bar icon shows Codex five-hour and weekly usage in one split ring.
- The panel shows the app version and keeps its title and subtitle on one line.
- Version text sits between the all-time metrics and local session details in visual hierarchy.
- Universal macOS 14+ app. Not notarized with an Apple Developer ID.

## Token Meter 0.2.1

### 한국어

- 설정 화면에 Codex CLI와 Claude Code 한도 연결 방법을 단계별로 표시합니다.
- 앱 언어를 바꾸면 설정 화면 문구도 바로 갱신됩니다.
- Codex 한도 조회가 응답을 기다리도록 RPC 순서를 정리하고 대기 시간을 제한합니다.
- Universal macOS 14+ 앱이며 Apple Developer ID 공증은 포함되지 않습니다.

### English

- Settings now explains how to connect Codex CLI and Claude Code limits.
- Settings text now updates immediately when the app language changes.
- Codex limit requests now follow the app-server handshake and time out cleanly.
- Universal macOS 14+ app. Not notarized with an Apple Developer ID.

## Token Meter 0.2.0

### 한국어

- 메뉴 막대 패널에서 Codex 계정의 사용 한도와 초기화 시각을 확인할 수 있습니다.
- 설정에서 Claude Code 상태줄 연결, 표시할 한도, 자동 업데이트 확인을 관리할 수 있습니다.
- 최신 버전이 있으면 패널에서 안내하고, 다운로드와 설치는 사용자가 직접 진행합니다.
- 화면 크기에 맞지 않는 패널 내용은 스크롤해 확인할 수 있습니다.
- Apple Silicon과 Intel Mac을 지원하는 macOS 14 이상용 Universal 앱입니다.
- Apple Developer ID 공증은 포함되지 않습니다. 설치 안내는 README를 참고하세요.

### English

- View Codex account limits and reset times from the menu bar panel.
- Configure the Claude Code status line bridge, visible limits, and automatic update checks in Settings.
- The app announces newer versions; downloading and installing remain manual.
- Scroll the panel when its contents exceed the available screen height.
- Universal macOS 14+ app for Apple Silicon and Intel Macs.
- This release is not notarized with an Apple Developer ID. See the README for installation guidance.
