import SwiftUI
import UserNotifications
import AppKit

@MainActor
private enum SettingsDefaults {
    static let shared = UserDefaults(suiteName: "com.lightframe.TokenMeter") ?? .standard
}

struct TokenMeterSettingsView: View {
    @Bindable var limits: LimitMonitor
    @AppStorage(LimitPreference.codex, store: SettingsDefaults.shared) private var showCodexLimits = true
    @AppStorage(LimitPreference.claude, store: SettingsDefaults.shared) private var showClaudeLimits = true
    @AppStorage(LimitPreference.claudeDesktop, store: SettingsDefaults.shared) private var readClaudeDesktop = false
    @AppStorage(LimitPreference.updates, store: SettingsDefaults.shared) private var checkForUpdates = true
    @AppStorage(AppLanguage.key, store: AppLanguage.defaults) private var selectedLanguage = ""
    @AppStorage(CostEstimate.inputKey, store: SettingsDefaults.shared) private var estimateInput = CostEstimate.defaultInput
    @AppStorage(CostEstimate.cachedKey, store: SettingsDefaults.shared) private var estimateCached = CostEstimate.defaultCached
    @AppStorage(CostEstimate.outputKey, store: SettingsDefaults.shared) private var estimateOutput = CostEstimate.defaultOutput
    @AppStorage(ActivityPreferences.notifications, store: SettingsDefaults.shared) private var activityNotifications = false
    @AppStorage(ActivityPreferences.completionNotifications, store: SettingsDefaults.shared) private var notifyCompletion = true
    @AppStorage(ActivityPreferences.approvalNotifications, store: SettingsDefaults.shared) private var notifyApproval = true
    @AppStorage(ActivityPreferences.errorNotifications, store: SettingsDefaults.shared) private var notifyErrors = true
    @AppStorage(ActivityPreferences.hooks, store: SettingsDefaults.shared) private var activityHooks = false
    @State private var activityAuthorization: UNAuthorizationStatus?
    @State private var activityPermissionError: String?
    @State private var requestingActivityPermission = false
    @State private var claudeError: String?
    @State private var showRemoveConfirmation = false

    private var isKorean: Bool {
        selectedLanguage.isEmpty
            ? (Locale.preferredLanguages.first?.hasPrefix("ko") ?? false)
            : selectedLanguage == "ko"
    }
    private var updateStatusLabel: String {
        guard limits.lastUpdateCheck != nil else {
            return isKorean ? "최신 공개 버전 확인" : "Check the latest published version"
        }
        return isKorean ? "최신 버전을 사용 중입니다" : "You're up to date"
    }

    var body: some View {
        Form {
            Section("Activity") {
                Toggle(isKorean ? "작업 상태 알림" : "Activity notifications", isOn: $activityNotifications)
                    .onChange(of: activityNotifications) { _, enabled in
                        if enabled { Task { await requestActivityAuthorization() } }
                    }
                if activityNotifications {
                    if requestingActivityPermission {
                        ProgressView(isKorean ? "알림 권한 확인 중" : "Checking notification permission")
                            .controlSize(.small)
                    } else {
                        Text(activityPermissionMessage)
                            .font(.caption)
                            .foregroundStyle(activityAuthorization == .authorized ? Color.secondary : Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        if activityAuthorization != .authorized {
                            HStack {
                                Button(isKorean ? "알림 설정 열기" : "Open notification settings") {
                                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }
                                Spacer()
                                Button(isKorean ? "다시 확인" : "Check again") {
                                    Task { await requestActivityAuthorization() }
                                }
                            }
                        }
                    }
                }
                Group {
                    Toggle(isKorean ? "작업 완료" : "Task completed", isOn: $notifyCompletion)
                    Toggle(isKorean ? "승인 요청" : "Approval requested", isOn: $notifyApproval)
                    Toggle(isKorean ? "작업 및 도구 오류" : "Task and tool errors", isOn: $notifyErrors)
                }
                .disabled(!activityNotifications)
                Toggle(isKorean ? "수동 연결 Hook 이벤트 수신" : "Receive manually configured hooks", isOn: $activityHooks)
                    .onChange(of: activityHooks) { _, _ in ActivityMonitor.shared.refresh() }
                Text(isKorean ? "Hook 연결은 선택 사항입니다. 앱은 제공자 설정을 변경하지 않습니다. 공식 Hook의 command에 아래 실행 명령을 직접 등록할 수 있습니다." : "Hooks are optional. The app does not change provider settings. Register the command below in your provider's official command hook configuration.")
                    .font(.caption).foregroundStyle(.secondary)
                if activityHooks {
                    let executable = Bundle.main.executablePath ?? ""
                    ForEach(["Codex", "Claude Code"], id: \.self) { provider in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(provider)
                            Text("'" + executable.replacingOccurrences(of: "'", with: "'\"'\"'") + "' --activity-hook '" + provider + "'")
                                .font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                    Text("PermissionRequest · PreToolUse · PostToolUse · Stop · Interrupt")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section(isKorean ? "API 요금 환산" : "API price estimate") {
                Text(isKorean
                     ? "오늘의 로컬 토큰에 아래 단가를 적용한 가정값입니다. 실제 모델 구성·API 청구액·Codex 구독 비용과 다를 수 있습니다."
                     : "A hypothetical value using today's local tokens and the rates below. It can differ from your actual models, API bill, and Codex subscription cost.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(isKorean ? "입력 / 100만" : "Input / 1M")
                    Spacer()
                    TextField("USD", value: $estimateInput, format: .number.precision(.fractionLength(0...4)))
                        .frame(width: 80).multilineTextAlignment(.trailing)
                }
                HStack {
                    Text(isKorean ? "캐시 입력 / 100만" : "Cached input / 1M")
                    Spacer()
                    TextField("USD", value: $estimateCached, format: .number.precision(.fractionLength(0...4)))
                        .frame(width: 80).multilineTextAlignment(.trailing)
                }
                HStack {
                    Text(isKorean ? "출력 / 100만" : "Output / 1M")
                    Spacer()
                    TextField("USD", value: $estimateOutput, format: .number.precision(.fractionLength(0...4)))
                        .frame(width: 80).multilineTextAlignment(.trailing)
                }
                Text(isKorean
                     ? "기본 단가: GPT-5.1-Codex의 공개 API 요금. 현재 사용 모델을 자동 판별하지 않습니다."
                     : "Default rates: published GPT-5.1-Codex API prices. The active model is not detected automatically.")
                    .font(.caption).foregroundStyle(.tertiary)
                Link(isKorean ? "공식 요금 확인" : "Check official pricing",
                     destination: URL(string: "https://developers.openai.com/api/docs/pricing")!)
                    .font(.caption)
            }

            Section(isKorean ? "업데이트" : "Updates") {
                Toggle(isKorean ? "새 버전 자동 확인" : "Check for updates automatically", isOn: $checkForUpdates)
                HStack {
                    if limits.isCheckingUpdates {
                        ProgressView().controlSize(.small)
                    } else if let release = limits.release {
                        Label(isKorean ? "새 버전 \(release.version)" : "Version \(release.version) is available", systemImage: "arrow.down.circle")
                        Spacer()
                        Button(isKorean ? "다운로드" : "Download") { limits.openRelease() }
                    } else {
                        Text(limits.updateMessage ?? updateStatusLabel)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    Button(isKorean ? "지금 확인" : "Check now") {
                        Task { await limits.checkForUpdates() }
                    }
                    .disabled(limits.isCheckingUpdates)
                }
            }

            Section(isKorean ? "Codex 한도" : "Codex limits") {
                Toggle(isKorean ? "메뉴 막대 창에 표시" : "Show in menu bar panel", isOn: $showCodexLimits)
                Text(isKorean
                     ? "연결 방법: 터미널에서 codex login status로 로그인 상태를 확인하세요. 로그아웃 상태라면 codex login을 실행한 뒤 아래 새로고침을 누르세요."
                     : "Connect: In Terminal, check your sign-in with codex login status. If signed out, run codex login, then select Refresh below.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(limits.codex == nil ? (isKorean ? "Codex 연결 상태 확인" : "Codex connection status") : (isKorean ? "Codex 계정 한도 연결됨" : "Connected to Codex account limits"))
                        if let message = limits.codexMessage {
                            Text(localized(message)).font(.caption).foregroundStyle(.secondary)
                        } else if let date = limits.codex?.updatedAt {
                            Text(isKorean ? "마지막 확인 \(date, style: .relative)" : "Checked \(date, style: .relative)")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text(isKorean ? "Codex CLI의 로컬 계정 세션을 사용합니다." : "Uses the local account session from Codex CLI.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(isKorean ? "새로고침" : "Refresh") {
                        Task { await limits.refreshCodex() }
                    }
                    .disabled(limits.isCheckingCodex)
                }
            }

            Section(isKorean ? "Claude Code 한도" : "Claude Code limits") {
                Toggle(isKorean ? "메뉴 막대 창에 표시" : "Show in menu bar panel", isOn: $showClaudeLimits)
                Picker(isKorean ? "연결 방식" : "Connection", selection: $readClaudeDesktop) {
                    Text("CLI").tag(false)
                    Text("Desktop").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: readClaudeDesktop) { _, _ in
                    Task { await limits.refreshClaudeDesktop() }
                }
                if readClaudeDesktop {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(limits.claudeDesktopHasAccess
                                  ? (limits.claudeDesktopLive ? (isKorean ? "사용량 수신 중" : "Receiving usage") : (isKorean ? "사용량 패널 대기" : "Waiting for usage panel"))
                                  : (isKorean ? "Claude 접근 권한 필요" : "Claude access required"),
                                  systemImage: limits.claudeDesktopLive ? "checkmark.circle.fill" : "info.circle")
                                .foregroundStyle(limits.claudeDesktopLive ? Color.green : Color.primary)
                            Text(limits.claudeDesktopHasAccess
                                 ? (isKorean ? "Claude 사이드바의 사용량을 열면 갱신됩니다." : "Open the usage panel in Claude to refresh.")
                                 : (ClaudeDesktopLimits.hasTargetedPermissions
                                    ? (isKorean ? "시스템 및 앱 보호 기능 오버라이드에서 Token Meter에 Claude와 Claude Helper (Renderer)를 허용하세요." : "In System & App Protection Override, allow Claude and Claude Helper (Renderer) for Token Meter.")
                                    : (isKorean ? "시스템 설정의 손쉬운 사용에서 Token Meter를 허용하세요." : "Allow Token Meter in Accessibility settings.")))
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if !limits.claudeDesktopHasAccess {
                            Button(isKorean ? "권한 설정" : "Set up access") {
                                if !ClaudeDesktopLimits.requestAccess() { ClaudeDesktopLimits.openPermissionSettings() }
                                Task { await limits.refreshClaudeDesktop() }
                            }
                        }
                    }
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(limits.claudeBridgeInstalled
                                 ? (isKorean ? "CLI 상태줄 연결됨" : "CLI status line connected")
                                 : (isKorean ? "CLI 연결 필요" : "CLI connection required"))
                            Text(isKorean ? "Claude Code가 첫 응답을 보내면 지원되는 구독 한도가 갱신됩니다." : "Supported subscription limits update after Claude Code responds.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if limits.claudeBridgeInstalled {
                            Button(isKorean ? "연결 해제" : "Disconnect", role: .destructive) { showRemoveConfirmation = true }
                        } else {
                            Button(isKorean ? "연결" : "Connect") {
                                do {
                                    try limits.configureClaudeBridge()
                                    claudeError = nil
                                } catch {
                                    claudeError = error.localizedDescription
                                }
                            }
                        }
                    }
                    if let claudeError {
                        Text(localized(claudeError)).font(.caption).foregroundStyle(.red)
                    }
                }
                if let snapshot = limits.displayedClaude {
                    Text(isKorean ? "마지막 데이터 \(snapshot.updatedAt, style: .relative)" : "Last data \(snapshot.updatedAt, style: .relative)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section(isKorean ? "데이터 처리" : "Data access") {
                Text(isKorean
                     ? "Codex 한도는 Codex CLI app-server에서 읽습니다. Claude 한도는 Claude Code의 상태줄 입력을 이 Mac 안에 저장합니다. 데스크톱 연동은 선택한 경우 사용량 패널의 한도를 읽습니다. Token Meter는 세션 본문이나 인증 토큰을 저장하지 않습니다."
                     : "Codex limits come from the Codex CLI app-server. Claude limits are copied from Claude Code status line input and kept on this Mac. Optional Desktop integration reads limits from the usage panel. Token Meter does not store session transcripts or authentication tokens.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { await refreshActivityAuthorization() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await refreshActivityAuthorization() }
        }
        .formStyle(.grouped)
        .padding(.top, 10)
        .frame(width: 470, height: 650)
        .font(AppFont.regular(12))
        .onChange(of: checkForUpdates) { _, enabled in
            guard enabled else { return }
            Task { await limits.checkForUpdates() }
        }
        .onChange(of: showCodexLimits) { _, enabled in
            guard enabled else { return }
            Task { await limits.refreshCodex() }
        }
        .confirmationDialog(
            isKorean ? "Claude Code 설정에서 Token Meter 상태줄 연결을 제거할까요?" : "Remove the Token Meter status line from Claude Code settings?",
            isPresented: $showRemoveConfirmation,
            titleVisibility: .visible
        ) {
            Button(isKorean ? "연결 해제" : "Disconnect", role: .destructive) {
                do {
                    try limits.removeClaudeBridge()
                    claudeError = nil
                } catch {
                    claudeError = error.localizedDescription
                }
            }
            Button(isKorean ? "취소" : "Cancel", role: .cancel) {}
        } message: {
            Text(isKorean ? "연결 전에 사용하던 상태줄 설정은 그대로 복원됩니다." : "Your previous status line configuration will be restored.")
        }
    }

    private var activityPermissionMessage: String {
        if let activityPermissionError { return activityPermissionError }
        switch activityAuthorization {
        case .authorized, .provisional:
            return isKorean ? "macOS 알림 권한이 허용되어 있습니다." : "macOS notification permission is enabled."
        case .denied:
            return isKorean ? "macOS에서 알림이 차단되어 있습니다. 시스템 설정에서 Token Meter 알림을 허용해 주세요." : "macOS has blocked notifications. Allow Token Meter in System Settings."
        case .notDetermined:
            return isKorean ? "macOS 알림 권한이 필요합니다." : "macOS notification permission is required."
        default:
            return isKorean ? "알림 권한 상태를 확인할 수 없습니다." : "Notification permission status is unavailable."
        }
    }

    private func refreshActivityAuthorization() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        activityAuthorization = settings.authorizationStatus
        if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
            activityPermissionError = nil
        }
    }

    private func requestActivityAuthorization() async {
        guard !requestingActivityPermission else { return }
        requestingActivityPermission = true
        defer { requestingActivityPermission = false }
        activityPermissionError = nil
        await refreshActivityAuthorization()
        if activityAuthorization == .notDetermined {
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            } catch {
                activityPermissionError = (isKorean ? "알림 권한 요청 실패: " : "Notification permission request failed: ") + error.localizedDescription
            }
            await refreshActivityAuthorization()
        }
    }

    private func localized(_ message: String) -> String {
        guard isKorean else {
            if message == "Codex CLI를 찾을 수 없습니다." { return "Codex CLI could not be found." }
            if message == "최신 버전을 확인할 수 없습니다." { return "Could not check for updates." }
            return message
        }
        return message
    }
}

struct UsageLimitsCompactView: View {
    let limits: LimitMonitor
    let isKorean: Bool
    @AppStorage(LimitPreference.codex, store: SettingsDefaults.shared) private var showCodex = true
    @AppStorage(LimitPreference.claude, store: SettingsDefaults.shared) private var showClaude = true
    @AppStorage(LimitPreference.claudeDesktop, store: SettingsDefaults.shared) private var readClaudeDesktop = false

    private var visibleProviders: [(String, LimitSnapshot?, String?)] {
        var providers: [(String, LimitSnapshot?, String?)] = []
        if showCodex { providers.append(("Codex", limits.codex, limits.codexMessage)) }
        if showClaude { providers.append(("Claude", limits.displayedClaude, nil)) }
        return providers
    }

    var body: some View {
        if !visibleProviders.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(visibleProviders, id: \.0) { name, snapshot, message in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(name).font(AppFont.semibold(10))
                            Text(isKorean ? "남은 한도" : "Remaining").font(AppFont.regular(9)).foregroundStyle(.secondary)
                            Spacer()
                            if let snapshot {
                                Text(isKorean ? "확인 \(snapshot.updatedAt, style: .time)" : "Checked \(snapshot.updatedAt, style: .time)")
                                    .font(AppFont.regular(9)).foregroundStyle(.secondary)
                            }
                        }
                        if let snapshot, !snapshot.windows.isEmpty {
                            ForEach(snapshot.windows) { window in
                                quotaLine(window)
                            }
                        } else {
                            Text(emptyMessage(for: name, message: message))
                                .font(.system(size: 9)).foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func quotaLine(_ window: LimitWindow) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            let expired = window.isExpired(at: timeline.date)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(window.title).font(AppFont.medium(9)).foregroundStyle(.secondary)
                        .frame(width: 25, alignment: .leading)
                    GeometryReader { geometry in
                        Capsule().fill(.primary.opacity(0.08))
                            .overlay(alignment: .leading) {
                                Capsule().fill(.primary.opacity(0.45))
                                    .frame(width: expired ? 0 : geometry.size.width * window.remainingPercent / 100)
                            }
                    }.frame(height: 4)
                    Text(expired ? "—" : "\(Int(window.remainingPercent.rounded()))%")
                        .font(AppFont.semibold(9).monospacedDigit())
                        .frame(width: 29, alignment: .trailing)
                }
                HStack {
                    Spacer()
                    if expired {
                        Text(isKorean ? "초기화 후 데이터 대기" : "Waiting for post-reset data")
                    } else if let reset = window.resetsAt {
                        Text(reset.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                        Text(isKorean ? "초기화" : "reset")
                    } else {
                        Text(isKorean ? "초기화 시각 미확인" : "Reset time unavailable")
                    }
                }.font(AppFont.regular(8)).foregroundStyle(.secondary)
            }.accessibilityElement(children: .combine)
        }
    }

    private func emptyMessage(for provider: String, message: String?) -> String {
        if provider == "Claude" && readClaudeDesktop {
            if !limits.claudeDesktopHasAccess { return isKorean ? "설정에서 Claude 접근 권한 허용" : "Allow Claude access in Settings" }
            return isKorean ? "Claude 데스크톱 사용량 패널을 열어 주세요" : "Open the Claude Desktop usage panel"
        }
        if provider == "Claude" && !limits.claudeBridgeInstalled {
            return isKorean ? "설정에서 Claude Code 연결" : "Connect Claude Code in Settings"
        }
        if let message, provider == "Codex" {
            if !isKorean && message == "Codex CLI를 찾을 수 없습니다." { return "Codex CLI not found" }
            if !isKorean && message == "Codex 계정 한도 정보를 사용할 수 없습니다." { return "Codex limits unavailable" }
            return message
        }
        if provider == "Claude" {
            return isKorean ? "Claude Code 세션에서 데이터 대기 중" : "Waiting for a Claude Code session"
        }
        return limits.isCheckingCodex
            ? (isKorean ? "Codex 한도 확인 중" : "Checking Codex limits")
            : (isKorean ? "Codex 한도 대기 중" : "Waiting for Codex limits")
    }
}
