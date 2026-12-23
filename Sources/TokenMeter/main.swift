import AppKit
import SwiftUI
import UserNotifications

@main
private struct TokenMeterEntryPoint {
    @MainActor
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--claude-usage-bridge" {
            ClaudeStatuslineBridge.captureStatuslineInput()
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--activity-hook",
           ["Codex", "Claude Code"].contains(CommandLine.arguments[2]) {
            ActivityHookBridge.capture(provider: CommandLine.arguments[2])
            return
        }
        TokenMeterApp.main()
    }
}

struct TokenMeterApp: App {
    @NSApplicationDelegateAdaptor(TokenMeterDelegate.self) private var delegate

    var body: some Scene {
        Settings { TokenMeterSettingsView(limits: LimitMonitor.shared) }
    }
}

private final class MeterPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class MeterHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class MeterScrollView: NSScrollView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
enum AppLanguage {
    static let key = "appLanguage"
    static let defaults = UserDefaults(suiteName: "com.lightframe.TokenMeter") ?? .standard

    static var isKorean: Bool {
        if let selectedLanguage = defaults.string(forKey: key) {
            return selectedLanguage == "ko"
        }
        return Locale.preferredLanguages.first?.hasPrefix("ko") ?? false
    }
}

@MainActor
private final class TokenMeterDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private let meter = TokenMeter()
    private let limits = LimitMonitor.shared
    private var statusItem: NSStatusItem?
    private var panel: MeterPanel?
    private var panelHostingView: NSHostingView<AnyView>?
    private var panelScrollView: NSScrollView?
    private var settingsWindow: NSWindow?
    private var titleTimer: Timer?
    private var lastGaugePercents: [Int?]?
    private var hasRenderedGauge = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        UNUserNotificationCenter.current().delegate = self
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else { return }
        button.title = " " + meter.menuTitle
        button.target = self
        button.action = #selector(togglePanel)
        statusItem = item
        updateStatusGauge()
        limits.start()
        ActivityMonitor.shared.start()

        titleTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateTitle() }
        }
        if CommandLine.arguments.contains("--show-panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else { return }
                NSApp.activate(ignoringOtherApps: true)
                for window in NSApp.windows where window !== self.panel {
                    window.orderOut(nil)
                }
                if self.panel?.isVisible != true { self.togglePanel() }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    private func updateTitle() {
        // Do not move the status item or panel while a click or drag is in progress.
        guard NSEvent.pressedMouseButtons == 0 else { return }
        let title = " " + meter.menuTitle
        if statusItem?.button?.title != title { statusItem?.button?.title = title }
        updateStatusGauge()
        if panel?.isVisible == true { fitPanelToContent() }
    }

    private func updateStatusGauge() {
        let windows = limits.codex?.windows ?? []
        let shortWindow = windows.first(where: {
            $0.id.hasSuffix("-primary") || $0.title.localizedCaseInsensitiveContains("5h")
        })
        let longWindow = windows.first(where: {
            $0.id.hasSuffix("-secondary") || $0.title.localizedCaseInsensitiveContains("7d")
        })
        let percents = [shortWindow, longWindow].map { $0.flatMap { $0.isExpired() ? nil : Int($0.remainingPercent.rounded()) } }
        guard !hasRenderedGauge || percents != lastGaugePercents else { return }
        hasRenderedGauge = true
        lastGaugePercents = percents
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let radius: CGFloat = 7.0
            let segments: [(start: CGFloat, end: CGFloat, percent: Int?, bright: Bool)] = [
                (start: 264, end: 96, percent: percents[0], bright: true),
                (start: 84, end: -84, percent: percents[1], bright: false)
            ]
            for segment in segments {
                let track = NSBezierPath()
                track.lineWidth = 1.6
                track.lineCapStyle = .round
                track.appendArc(withCenter: center, radius: radius, startAngle: segment.start,
                                endAngle: segment.end, clockwise: true)
                NSColor.tertiaryLabelColor.setStroke()
                track.stroke()

                if let percent = segment.percent, percent > 0 {
                    let progress = NSBezierPath()
                    progress.lineWidth = 1.6
                    progress.lineCapStyle = .round
                    let span = segment.start > segment.end
                        ? segment.start - segment.end
                        : segment.start + 360 - segment.end
                    let sweep = span * CGFloat(min(max(percent, 0), 100)) / 100
                    progress.appendArc(withCenter: center, radius: radius,
                                       startAngle: segment.start, endAngle: segment.start - sweep,
                                       clockwise: true)
                    (segment.bright ? NSColor.labelColor : NSColor.secondaryLabelColor).setStroke()
                    progress.stroke()
                }
            }

            let diamondSize: CGFloat = 3.2
            let diamond = NSBezierPath()
            diamond.move(to: NSPoint(x: center.x, y: center.y + diamondSize))
            diamond.line(to: NSPoint(x: center.x + diamondSize, y: center.y))
            diamond.line(to: NSPoint(x: center.x, y: center.y - diamondSize))
            diamond.line(to: NSPoint(x: center.x - diamondSize, y: center.y))
            diamond.close()
            NSColor.labelColor.setFill()
            diamond.fill()
            return true
        }
        image.isTemplate = false
        let shortDescription = percents[0].map { "Codex five-hour limit \($0)% used" }
            ?? "Codex five-hour limit unavailable"
        let longDescription = percents[1].map { "Codex weekly limit \($0)% used" }
            ?? "Codex weekly limit unavailable"
        image.accessibilityDescription = "\(shortDescription); \(longDescription)"
        statusItem?.button?.image = image
        statusItem?.button?.imagePosition = .imageLeading
        statusItem?.button?.toolTip = image.accessibilityDescription
    }

    @objc private func togglePanel() {
        if panel?.isVisible == true {
            meter.panelPresented = false
            panel?.orderOut(nil)
            return
        }

        if panel == nil {
            let window = MeterPanel(contentRect: NSRect(x: 0, y: 0, width: 316, height: 342),
                                    styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
            window.becomesKeyOnlyIfNeeded = false
            window.isOpaque = false
            window.backgroundColor = .clear
            // The panel's rectangular shadow remains visible outside the rounded glass.
            window.hasShadow = false
            window.level = .popUpMenu
            window.collectionBehavior = [.transient, .moveToActiveSpace]
            window.delegate = self
            let hosting = MeterHostingView(rootView: AnyView(MeterView(
                meter: meter,
                limits: limits,
                openSettings: { [weak self] in self?.showSettings() },
                onSectionChange: { [weak self] in
                    DispatchQueue.main.async {
                        self?.fitPanelToContent()
                        self?.scrollPanelToTop()
                    }
                }
            ).frame(width: 316).fixedSize(horizontal: false, vertical: true)))
            hosting.sizingOptions = [.intrinsicContentSize]
            let scrollView = MeterScrollView()
            scrollView.drawsBackground = false
            scrollView.borderType = .noBorder
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = false
            scrollView.autohidesScrollers = true
            scrollView.scrollerStyle = .overlay
            scrollView.contentView.drawsBackground = false
            scrollView.documentView = hosting
            if #available(macOS 26.0, *) {
                let glass = NSGlassEffectView()
                glass.style = .regular
                glass.cornerRadius = 24
                glass.contentView = NSView()
                glass.alphaValue = 0.94

                let surface = NSView()
                surface.wantsLayer = true
                surface.layer?.cornerRadius = 24
                surface.layer?.masksToBounds = true
                glass.frame = surface.bounds
                glass.autoresizingMask = [.width, .height]
                scrollView.frame = surface.bounds
                scrollView.autoresizingMask = [.width, .height]
                surface.addSubview(glass)
                surface.addSubview(scrollView)
                window.contentView = surface
            } else {
                let backdrop = NSVisualEffectView()
                backdrop.material = .popover
                backdrop.blendingMode = .behindWindow
                backdrop.state = .active
                scrollView.frame = backdrop.bounds
                scrollView.autoresizingMask = [.width, .height]
                backdrop.addSubview(scrollView)
                window.contentView = backdrop
            }
            panelHostingView = hosting
            panelScrollView = scrollView
            panel = window
        }

        meter.panelPresented = true
        panel?.makeKeyAndOrderFront(nil)
        fitPanelToContent()
        scrollPanelToTop()
    }

    private func scrollPanelToTop() {
        guard let scrollView = panelScrollView,
              let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let y = document.isFlipped
            ? document.bounds.minY
            : max(document.bounds.minY, document.bounds.maxY - clip.bounds.height)
        clip.scroll(to: NSPoint(x: document.bounds.minX, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    private func fitPanelToContent() {
        guard let panel, let button = statusItem?.button, let buttonWindow = button.window else { return }
        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screenFrame = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        panelHostingView?.layoutSubtreeIfNeeded()
        let measuredHeight = ceil(panelHostingView?.fittingSize.height ?? 342)
        let availableHeight = max(220, buttonFrame.minY - screenFrame.minY - 12)
        let height = min(max(342, measuredHeight), availableHeight)
        let documentFrame = NSRect(x: 0, y: 0, width: 316, height: measuredHeight)
        if let hosting = panelHostingView, hosting.frame != documentFrame {
            hosting.frame = documentFrame
        }
        let x = min(max(buttonFrame.midX - 158, screenFrame.minX + 8), screenFrame.maxX - 324)
        let target = NSRect(x: x, y: buttonFrame.minY - 6 - height, width: 316, height: height)
        if panel.frame != target {
            panel.setFrame(target, display: true)
        }
    }

    private func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 470, height: 650),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Token Meter Settings"
            window.center()
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: TokenMeterSettingsView(limits: limits))
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        meter.panelPresented = false
        panel?.orderOut(nil)
    }
}

struct Usage: Codable, Equatable, Sendable {
    var input = 0
    var output = 0
    var cached = 0

    var total: Int { input + output }

    static func - (lhs: Usage, rhs: Usage) -> Usage {
        Usage(input: max(0, lhs.input - rhs.input),
              output: max(0, lhs.output - rhs.output),
              cached: max(0, lhs.cached - rhs.cached))
    }

    mutating func add(_ other: Usage) {
        input += other.input
        output += other.output
        cached += other.cached
    }
}

struct ViewedUsage: Codable, Equatable {
    var today: Usage
    var allTime: Usage
    var viewedAt: Date
    var claudeToday: Usage? = nil

    var codexToday: Usage { today - (claudeToday ?? Usage()) }

    func hasSameCounts(as other: ViewedUsage) -> Bool {
        today == other.today && allTime == other.allTime && claudeToday == other.claudeToday
    }
}

@Observable
@MainActor
final class TokenMeter {
    var today = Usage()
    var claudeToday: Usage?
    var allTime = Usage()
    var sessionCount = 0
    var lastUpdated: Date?
    var error: String?
    var isLoading = false
    var panelPresented = false

    var menuTitle: String {
        if AppLanguage.isKorean {
            return today.total == 0 ? "토큰" : today.total.compact + " 오늘"
        }
        return today.total == 0 ? "Tokens" : today.total.compact + " today"
    }

    private static let viewedUsageKey = "lastViewedUsage.v1"
    private static let scanCacheKey = "scanCache.v1"
    private static let preferences = UserDefaults(suiteName: "com.lightframe.TokenMeter") ?? .standard
    @ObservationIgnored private var scanCache: ScanCache?

    var currentUsage: ViewedUsage {
        ViewedUsage(today: today, allTime: allTime, viewedAt: Date(), claudeToday: claudeToday)
    }

    func lastViewedUsage() -> ViewedUsage? {
        guard let data = Self.preferences.data(forKey: Self.viewedUsageKey) else { return nil }
        return try? JSONDecoder().decode(ViewedUsage.self, from: data)
    }

    func rememberViewedUsage(_ usage: ViewedUsage) {
        guard let data = try? JSONEncoder().encode(usage) else { return }
        Self.preferences.set(data, forKey: Self.viewedUsageKey)
    }

    private let root = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".codex/sessions", directoryHint: .isDirectory)

    init() {
        if let data = Self.preferences.data(forKey: Self.scanCacheKey) {
            scanCache = try? JSONDecoder().decode(ScanCache.self, from: data)
        }
        if let scanCache {
            let isToday = Calendar.current.isDateInToday(scanCache.dayStart)
            for file in scanCache.files.values {
                allTime.add(file.allTime)
                if isToday { today.add(file.today) }
                if file.latest != nil { sessionCount += 1 }
            }
            lastUpdated = Date()
        }
        Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.refresh()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        let previousCache = scanCache
        async let claude = ClaudeUsageScanner.scan(now: Date())
        let result = await Task.detached(priority: .utility) { [root] in
            UsageScanner.scan(root: root, previous: previousCache)
        }.value
        if let newCache = result.cache {
            if newCache != scanCache, let data = try? JSONEncoder().encode(newCache) {
                Self.preferences.set(data, forKey: Self.scanCacheKey)
            }
            scanCache = newCache
        }
        let claudeUsage = await claude
        claudeToday = claudeUsage.today
        today = result.today
        today.add(claudeUsage.today)
        allTime = result.allTime
        allTime.add(claudeUsage.allTime)
        sessionCount = result.count + claudeUsage.sessions
        error = result.error
        lastUpdated = Date()
        isLoading = false
    }
}

private extension Int {
    var compact: String {
        if self >= 1_000_000 { return String(format: "%.1fM", Double(self) / 1_000_000) }
        if self >= 1_000 { return String(format: "%.1fk", Double(self) / 1_000) }
        return formatted()
    }
}

private struct MeterView: View {
    let meter: TokenMeter
    let limits: LimitMonitor
    let openSettings: () -> Void
    let onSectionChange: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppLanguage.key, store: AppLanguage.defaults) private var selectedLanguage = ""
    @AppStorage(CostEstimate.inputKey, store: AppLanguage.defaults) private var estimateInput = CostEstimate.defaultInput
    @AppStorage(CostEstimate.cachedKey, store: AppLanguage.defaults) private var estimateCached = CostEstimate.defaultCached
    @AppStorage(CostEstimate.outputKey, store: AppLanguage.defaults) private var estimateOutput = CostEstimate.defaultOutput
    @State private var showActivity = false
    private let activity = ActivityMonitor.shared
    @State private var displayed: ViewedUsage?
    @State private var settled: ViewedUsage?
    @State private var isOpen = false
    @State private var acceptingUpdates = false
    @State private var openingID = 0

    private var isKorean: Bool { AppLanguage.isKorean }
    private var appVersion: String {
        guard let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              version != "0.1" else { return "0.2.2" }
        return version
    }

    var body: some View {
        Group {
            if let displayed {
                content(displayed)
            } else {
                ProgressView(isKorean ? "기록 읽는 중" : "Loading records")
                    .font(AppFont.regular(12))
                    .frame(maxWidth: .infinity)
                    .frame(height: 248)
            }
        }
        .onChange(of: showActivity) { _, _ in onSectionChange() }
        .onChange(of: meter.panelPresented, initial: true) { _, presented in
            if presented {
                openPresentation()
            } else {
                closePresentation()
            }
        }
        .onDisappear { closePresentation() }
        .onChange(of: meter.lastUpdated) { _, _ in
            guard isOpen && acceptingUpdates else { return }
            showCurrentUsage(for: openingID)
        }
    }

    @MainActor
    private func openPresentation() {
        guard !isOpen else { return }
        isOpen = true
        acceptingUpdates = true
        openingID += 1
        if var previous = meter.lastViewedUsage() {
            if !Calendar.current.isDateInToday(previous.viewedAt) {
                previous.today = Usage()
                previous.claudeToday = nil
                previous.viewedAt = Date()
            }
            displayed = previous
            settled = previous
        } else if meter.lastUpdated != nil {
            displayed = meter.currentUsage
            settled = displayed
        }
        let currentOpening = openingID
        // The startup scan already runs independently of the panel. An open
        // panel observes its result even if the first scan is still in flight.
        Task {
            if meter.lastUpdated != nil {
                try? await Task.sleep(for: .milliseconds(90))
                guard isOpen, openingID == currentOpening else { return }
                showCurrentUsage(for: currentOpening)
            }
            await meter.refresh()
        }
    }

    @MainActor
    private func closePresentation() {
        guard isOpen else { return }
        isOpen = false
        acceptingUpdates = false
        openingID += 1
        if meter.error == nil, let settled {
            meter.rememberViewedUsage(settled)
        }
        displayed = nil
        settled = nil
    }

    @MainActor
    private func showCurrentUsage(for opening: Int) {
        let latest = meter.currentUsage
        guard isOpen, openingID == opening else { return }
        if displayed == nil {
            displayed = latest
            settled = latest
            if meter.error == nil { meter.rememberViewedUsage(latest) }
            return
        }
        guard displayed?.hasSameCounts(as: latest) == false else { return }
        self.displayed = latest

        Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard isOpen, openingID == opening,
                  let displayed = self.displayed,
                  displayed.hasSameCounts(as: latest) else { return }
            settled = latest
            if meter.error == nil { meter.rememberViewedUsage(latest) }
        }
    }

    private func content(_ shown: ViewedUsage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "circle.hexagongrid.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(colorScheme == .dark ? Color(white: 0.11) : .white)
                    .frame(width: 36, height: 36)
                    .background(colorScheme == .dark ? Color(white: 0.88) : Color(white: 0.18),
                                in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Token Meter")
                        .font(AppFont.semibold(14))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(isKorean ? "로컬 토큰 사용량" : "Local token usage")
                    .font(AppFont.regular(11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
                Spacer()
                Button {
                    selectedLanguage = isKorean ? "en" : "ko"
                } label: {
                    Text(isKorean ? "EN" : "한")
                        .font(AppFont.semibold(11))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(PressStyle())
                .help(isKorean ? "영어로 보기" : "한국어로 보기")
                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                        .font(AppFont.semibold(12))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(PressStyle())
                .help(isKorean ? "설정" : "Settings")
                Button { Task { async let usage: Void = meter.refresh(); await limits.refreshVisibleProviders(); await usage } } label: {
                    Image(systemName: "arrow.clockwise")
                    .font(AppFont.semibold(12))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(PressStyle())
                .help(isKorean ? "새로고침" : "Refresh")
                .disabled(meter.isLoading)
            }
            .padding(.bottom, 20)

            HStack(spacing: 4) {
                ForEach([false, true], id: \.self) { value in
                    Button {
                        showActivity = value
                    } label: {
                        Text(value ? "Activity" : "Overview")
                            .font(AppFont.semibold(11))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(.primary.opacity(showActivity == value ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(showActivity == value ? .isSelected : [])
                }
            }
            .padding(3)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            .padding(.bottom, 12)

            if showActivity {
                ActivityListView(monitor: activity, ko: isKorean)
            } else {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Button { showActivity = true } label: {
                    HStack(spacing: 6) {
                        ActivityStatusIndicator(status: activity.approvalCount > 0 ? .approval : (activity.activeCount > 0 ? .active : .unknown))
                        Text(isKorean ? "최근 실행 \(activity.activeCount)개" : "\(activity.activeCount) recently active")
                        Spacer()
                        Text(activity.approvalCount > 0 ? (isKorean ? "승인 요청 \(activity.approvalCount)" : "\(activity.approvalCount) approval requests") : (isKorean ? "승인 요청 미관측" : "No observed requests"))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                    }
                    .font(AppFont.medium(10))
                }
                .buttonStyle(PressStyle())
            }
            .padding(.bottom, 13)
            Text("Today").font(AppFont.semibold(10))
                .tracking(0.1).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                RollingCounter(value: shown.today.total, size: 38, font: AppFont.semibold(38))
                    .tracking(-1.6)
                Text(isKorean ? "토큰" : "tokens").font(AppFont.regular(13)).foregroundStyle(.secondary)
            }
            .padding(.top, 3)
            .padding(.bottom, 8)

            HStack(spacing: 6) {
                Text(isKorean ? "Codex API 요금 추정" : "Codex API estimate")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(CostEstimate.dollars(for: shown.codexToday, input: estimateInput,
                                          cached: estimateCached, output: estimateOutput),
                     format: .currency(code: "USD"))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
            }
            .font(AppFont.medium(11))
            .padding(.top, 8)
            .padding(.bottom, 10)
            .accessibilityElement(children: .combine)

            HStack(spacing: 8) {
                metric(isKorean ? "입력" : "Input", value: shown.today.input)
                metric(isKorean ? "출력" : "Output", value: shown.today.output)
            }

            HStack(spacing: 6) {
                Text("Codex").font(AppFont.medium(11))
                Text(shown.codexToday.total.formatted()).monospacedDigit()
                Spacer(minLength: 4)
                Text("Claude Code").font(AppFont.medium(11))
                Text((shown.claudeToday?.total ?? 0).formatted()).monospacedDigit()
            }
            .font(AppFont.medium(10))
            .foregroundStyle(.secondary)
            .padding(.top, 8)
            .accessibilityElement(children: .combine)

            UsageLimitsCompactView(limits: limits, isKorean: isKorean)
                .padding(.top, 8)

            if let release = limits.release {
                Button { limits.openRelease() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle")
                        Text(isKorean ? "Token Meter 업데이트 · \(release.version)" : "Token Meter update · \(release.version)")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                    }
                    .font(AppFont.medium(10))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(PressStyle())
                .padding(.top, 7)
            }

            Rectangle().fill(.primary.opacity(0.08)).frame(height: 1).padding(.vertical, 18)

            HStack {
                Text(isKorean ? "전체 기록" : "All-time").foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 4) {
                    RollingCounter(value: shown.allTime.total, size: 12, font: AppFont.medium(12))
                    Text(isKorean ? "토큰" : "tokens")
                }
            }
            .font(AppFont.regular(12))
            .padding(.bottom, 8)
            HStack {
                Text(isKorean ? "오늘 캐시 입력" : "Today's cached input").foregroundStyle(.secondary)
                Spacer()
                RollingCounter(value: shown.today.cached, size: 12, font: AppFont.medium(12))
            }
            .font(AppFont.regular(12))

            if let error = meter.error {
                Text(localizedError(error)).font(AppFont.regular(11)).foregroundStyle(.orange)
                    .padding(.top, 14)
            }

            HStack {
                HStack(spacing: 4) {
                    Text("v\(appVersion)")
                        .font(AppFont.medium(11))
                        .foregroundStyle(.secondary)
                    Text("·")
                    Text(isKorean ? "로컬 세션 \(meter.sessionCount)개" : "\(meter.sessionCount) local sessions")
                }
                Spacer()
                if meter.isLoading {
                    Text(isKorean ? "갱신 중…" : "Refreshing…")
                } else if let date = meter.lastUpdated {
                    Text(isKorean ? "업데이트 \(date, style: .time)" : "Updated \(date, style: .time)")
                }
            }
            .font(AppFont.regular(10))
            .foregroundStyle(.tertiary)
            .padding(.top, 18)
            }
        }
        .padding(20)
        .modifier(MeterGlassSurface(colorScheme: colorScheme))
    }

    private func localizedError(_ error: String) -> String {
        guard !isKorean else { return error }
        switch error {
        case "Codex 기록 폴더를 찾을 수 없습니다.":
            return "The Codex sessions folder could not be found."
        case "Codex 기록 폴더를 읽을 수 없습니다.":
            return "The Codex sessions folder could not be read."
        default:
            return error
        }
    }

    private func metric(_ title: String, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Circle().fill(.primary.opacity(0.48)).frame(width: 6, height: 6)
                Text(title).foregroundStyle(.secondary)
            }
            .font(AppFont.regular(11))
            RollingCounter(value: value, size: 17, font: AppFont.semibold(17))
                .tracking(-0.4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(.primary.opacity(colorScheme == .dark ? 0.06 : 0.045),
                    in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct MeterGlassSurface: ViewModifier {
    let colorScheme: ColorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .background {
                    RoundedRectangle(cornerRadius: 24)
                        .fill(LinearGradient(
                            colors: [.clear, .clear, .black.opacity(colorScheme == .dark ? 0.16 : 0.06)],
                            startPoint: .top,
                            endPoint: .bottom
                        ))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 24)
                        .strokeBorder(.white.opacity(colorScheme == .dark ? 0.22 : 0.32), lineWidth: 1)
                }
        } else {
            content.background {
                RoundedRectangle(cornerRadius: 24)
                    .fill(.regularMaterial)
                    .overlay(alignment: .top) {
                        RoundedRectangle(cornerRadius: 24)
                            .strokeBorder(.white.opacity(colorScheme == .dark ? 0.18 : 0.6), lineWidth: 1)
                    }
            }
        }
    }
}

private struct RollingCounter: View {
    let value: Int
    let size: CGFloat
    let font: Font

    private var digitCount: Int { max(1, String(max(0, value)).count) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(Array((0..<digitCount).reversed()), id: \.self) { power in
                DigitWheel(value: value, power: power, size: size, font: font)
                if power > 0 && power.isMultiple(of: 3) {
                    Text(",").font(font)
                }
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(max(0, value).formatted())
    }
}

private struct DigitWheel: View {
    let value: Int
    let power: Int
    let size: CGFloat
    let font: Font

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var trackPosition: Int
    @State private var animationGeneration = 0

    private var rowHeight: CGFloat { size * 1.16 }
    private var trackDigits: [Int] { [9] + Array(0...9) + Array(0...9) + [0] }

    init(value: Int, power: Int, size: CGFloat, font: Font) {
        self.value = value
        self.power = power
        self.size = size
        self.font = font
        _trackPosition = State(initialValue: Self.digit(in: value, at: power) + 1)
    }

    var body: some View {
        Group {
            if reduceMotion {
                Text(String(Self.digit(in: value, at: power)))
                    .font(font)
                    .frame(width: size * 0.64, height: rowHeight)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.15), value: value)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(trackDigits.enumerated()), id: \.offset) { row in
                        Text(String(row.element))
                            .font(font)
                            .frame(width: size * 0.64, height: rowHeight)
                            .fixedSize()
                    }
                }
                .offset(y: -CGFloat(trackPosition) * rowHeight)
                .frame(width: size * 0.64, height: rowHeight, alignment: .top)
                .clipped()
            }
        }
        .accessibilityHidden(true)
        .onChange(of: value) { oldValue, newValue in
            let oldDigit = Self.digit(in: oldValue, at: power)
            let newDigit = Self.digit(in: newValue, at: power)
            guard oldDigit != newDigit else { return }

            if reduceMotion {
                trackPosition = newDigit + 1
                return
            }

            let movingForward = newValue >= oldValue
            var destination = newDigit + 1
            if movingForward && newDigit < oldDigit {
                destination += 10
            } else if !movingForward && newDigit > oldDigit {
                destination -= 10
            }

            animationGeneration += 1
            let generation = animationGeneration
            withAnimation(.spring(response: 0.34, dampingFraction: 1), completionCriteria: .logicallyComplete) {
                trackPosition = destination
            } completion: {
                guard generation == animationGeneration,
                      destination < 1 || destination > 10 else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    trackPosition = newDigit + 1
                }
            }
        }
    }

    private static func digit(in value: Int, at power: Int) -> Int {
        let place = (0..<power).reduce(1) { partial, _ in partial * 10 }
        return (max(0, value) / place) % 10
    }
}

enum AppFont {
    static func regular(_ size: CGFloat) -> Font { .custom("Pretendard-Regular", size: size) }
    static func medium(_ size: CGFloat) -> Font { .custom("Pretendard-Medium", size: size) }
    static func semibold(_ size: CGFloat) -> Font { .custom("Pretendard-SemiBold", size: size) }
}

private struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(configuration.isPressed ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 8))
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.97 : 1))
            .contentShape(Rectangle())
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 1), value: configuration.isPressed)
    }
}
