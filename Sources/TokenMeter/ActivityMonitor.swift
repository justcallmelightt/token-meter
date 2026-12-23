import Foundation
import CoreServices
import Observation
import UserNotifications
import SwiftUI

enum ActivityProvider: String, Codable, Sendable { case codex = "Codex", claude = "Claude Code" }
enum ActivityStatus: String, Codable, Sendable {
    case active, approval, completed, failed, interrupted, unknown
    var terminal: Bool { self == .completed || self == .failed || self == .interrupted }
    func label(_ ko: Bool) -> String {
        switch self {
        case .active: ko ? "최근 실행 확인" : "Recently active"
        case .approval: ko ? "승인 요청 확인" : "Approval requested"
        case .completed: ko ? "응답 완료" : "Turn completed"
        case .failed: ko ? "실패" : "Failed"
        case .interrupted: ko ? "중단" : "Interrupted"
        case .unknown: ko ? "상태 확인 불가" : "Status unavailable"
        }
    }
}

struct ActivityTask: Identifiable, Equatable, Sendable {
    var id: String
    var session: String
    var provider: ActivityProvider
    var project: String
    var title: String
    var status: ActivityStatus
    var recent: String
    var started: Date?
    var updated: Date
    var ended: Date?
    var tokens: Int?
    var effectiveStatus: ActivityStatus {
        if status == .active || status == .approval {
            return Date().timeIntervalSince(updated) > 90 ? .unknown : status
        }
        return status
    }
}

enum ActivityPreferences {
    static let notifications = "activity.notifications"
    static let completionNotifications = "activity.notifications.completed"
    static let approvalNotifications = "activity.notifications.approval"
    static let errorNotifications = "activity.notifications.errors"

    static func notificationEnabled(_ key: String) -> Bool {
        defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }
    static let hooks = "activity.hooks"
    static var defaults: UserDefaults { UserDefaults(suiteName: "com.lightframe.TokenMeter") ?? .standard }
    static var hookDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TokenMeter/Activity", isDirectory: true)
    }
}

private struct ActivityFile {
    var inode: UInt64 = 0
    var offset: UInt64 = 0
    var session = ""
    var project = ""
    var title = ""
    var current: String?
    var excluded = false
    var messageTotals: [String: Int] = [:]
    var turnPrompt: String?
}

actor ActivityReader {
    private var files: [String: ActivityFile] = [:]
    private var tasks: [String: ActivityTask] = [:]
    private var titles: [String: String] = [:]
    private let iso = ISO8601DateFormatter()
    private let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions.insert(.withFractionalSeconds)
        return f
    }()

    static var codexRoot: URL {
        (ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
         ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex"))
    }
    static var claudeRoot: URL {
        (ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
         ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude"))
    }
    private func date(_ value: Any?) -> Date? {
        if let s = value as? String { return fractional.date(from: s) ?? iso.date(from: s) }
        if let n = value as? NSNumber {
            return Date(timeIntervalSince1970: n.doubleValue > 1e12 ? n.doubleValue / 1000 : n.doubleValue)
        }
        return nil
    }
    private func object(_ value: Any?) -> [String: Any] { value as? [String: Any] ?? [:] }
    private func short(_ s: String?) -> String {
        String((s ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(100))
    }
    private func project(_ cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return "" }
        return URL(fileURLWithPath: cwd).lastPathComponent
    }
    private func json(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
    private func tokenTotal(_ usage: [String: Any], claude: Bool) -> Int? {
        if let total = usage["total_tokens"] as? Int { return max(0, total) }
        guard let input = usage["input_tokens"] as? Int, let output = usage["output_tokens"] as? Int else { return nil }
        return max(0,input) + max(0,output) + (claude ? max(0, usage["cache_read_input_tokens"] as? Int ?? 0) + max(0, usage["cache_creation_input_tokens"] as? Int ?? 0) : 0)
    }

    func scan(hooks: Bool) -> [ActivityTask] {
        let index = Self.codexRoot.appendingPathComponent("session_index.jsonl")
        if let data = try? Data(contentsOf: index) {
            for line in data.split(separator: 10) {
                if let r = json(Data(line)), let id = r["id"] as? String, let title = r["thread_name"] as? String {
                    titles[id] = short(title)
                }
            }
        }
        let roots: [(URL, ActivityProvider)] = [
            (Self.codexRoot.appendingPathComponent("sessions"), .codex),
            (Self.claudeRoot.appendingPathComponent("projects"), .claude)
        ]
        let cutoff = Date().addingTimeInterval(-7 * 86400)
        for (root, provider) in roots {
            guard let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in entries where url.pathExtension == "jsonl" {
                guard let attributes = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      attributes.isRegularFile == true, let modified = attributes.contentModificationDate,
                      modified >= cutoff else { continue }
                read(url, provider: provider, hook: false)
            }
        }
        if hooks, let entries = try? FileManager.default.contentsOfDirectory(at: ActivityPreferences.hookDirectory, includingPropertiesForKeys: nil) {
            for url in entries where url.pathExtension == "jsonl" {
                read(url, provider: .codex, hook: true)
            }
        }
        for id in tasks.keys {
            if let task = tasks[id], task.provider == .codex, let title = titles[task.session] {
                tasks[id]?.title = title
            }
        }
        tasks = tasks.filter { $0.value.updated >= cutoff }
        return tasks.values.sorted { $0.updated > $1.updated }
    }

    private func read(_ url: URL, provider: ActivityProvider, hook: Bool) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value,
              let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value else { return }
        var file = files[url.path] ?? ActivityFile()
        if file.inode != inode || size < file.offset {
            file = ActivityFile(inode: inode)
        }
        guard size > file.offset, let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        do {
            // Bound initial I/O while retaining full incremental reads afterwards.
            if !hook && file.offset == 0 && size > 4 * 1024 * 1024 {
                if provider == .codex {
                    let prefix = try handle.read(upToCount: 1024 * 1024) ?? Data()
                    if let first = prefix.firstIndex(of: 10), let record = json(Data(prefix[..<first])) {
                        codex(record, file: &file)
                    }
                }
                let tail = size - 4 * 1024 * 1024
                try handle.seek(toOffset: tail)
                let boundary = try handle.read(upToCount: 4 * 1024 * 1024) ?? Data()
                if let newline = boundary.firstIndex(of: 10) {
                    file.offset = tail + UInt64(newline) + 1
                } else {
                    return
                }
            }
            try handle.seek(toOffset: file.offset)
            var pending = Data()
            var position = file.offset
            while position + UInt64(pending.count) < size {
                let chunk = try handle.read(upToCount: Int(min(262144, size - position - UInt64(pending.count)))) ?? Data()
                if chunk.isEmpty { break }
                pending.append(chunk)
                while let newline = pending.firstIndex(of: 10) {
                    let line = pending[..<newline]
                    let consumed = line.count + 1
                    if let data = json(Data(line)) {
                        if hook { applyHook(data) }
                        else if provider == .codex { codex(data, file: &file) }
                        else { claude(data, file: &file) }
                    }
                    pending.removeFirst(consumed)
                    position += UInt64(consumed)
                }
            }
            file.offset = position
        } catch { }
        files[url.path] = file
    }

    private func create(_ id: String, file: ActivityFile, provider: ActivityProvider, date: Date, title: String? = nil) -> ActivityTask {
        ActivityTask(id: id, session: file.session, provider: provider, project: file.project,
                     title: title ?? file.title, status: .active, recent: "", started: date, updated: date)
    }

    private func codex(_ r: [String: Any], file: inout ActivityFile) {
        let p = object(r["payload"])
        let type = r["type"] as? String ?? ""
        let event = p["type"] as? String ?? ""
        if type == "session_meta" {
            file.session = p["id"] as? String ?? p["session_id"] as? String ?? ""
            file.project = project(p["cwd"] as? String)
            let source = p["thread_source"] as? String ?? ""
            file.excluded = source == "guardian_review" || (p["parent_thread_id"] as? String) != nil
        }
        guard !file.excluded, !file.session.isEmpty, let timestamp = date(r["timestamp"]) else { return }
        if type == "turn_context" { file.project = project(p["cwd"] as? String); return }
        let turn = p["turn_id"] as? String
        if event == "task_started", let turn {
            let id = "codex:" + file.session + ":" + turn
            file.current = id
            tasks[id] = create(id, file: file, provider: .codex, date: date(p["started_at"]) ?? timestamp)
            tasks[id]?.recent = "Turn started"
            return
        }
        guard let id = turn.map({ "codex:" + file.session + ":" + $0 }) ?? file.current else { return }
        if tasks[id] == nil, turn != nil, ["item_completed", "task_complete", "turn_aborted"].contains(event) || type == "token_usage_record" {
            var recovered = create(id, file: file, provider: .codex, date: timestamp)
            recovered.started = date(p["started_at"])
            recovered.status = .unknown
            tasks[id] = recovered
        }
        guard var task = tasks[id] else { return }
        if type == "token_usage_record" {
            task.tokens = tokenTotal(object(p["turn_token_usage"]), claude: false) ?? task.tokens
        } else if event == "task_complete" || event == "turn_aborted" {
            task.status = event == "turn_aborted" ? .interrupted : (p["error"] is [String: Any] ? .failed : .completed)
            task.ended = date(p["completed_at"]) ?? timestamp
        } else if event == "item_completed" {
            let item = object(p["item"])
            let kind = item["type"] as? String ?? ""
            if kind == "UserMessage" {
                let content = item["content"] as? [[String: Any]] ?? []
                task.title = short(content.compactMap { $0["text"] as? String }.first)
            }
            if task.status == .approval && timestamp > task.updated { task.status = .active }
            task.recent = kind.isEmpty ? "Item completed" : kind
            if let exit = item["exit_code"] as? Int, exit != 0 { task.recent = "Command failed (exit \(exit))" }
            if item["error"] is [String: Any] { task.recent = "Tool error" }
        } else { return }
        if task.status == .unknown && event == "item_completed" { task.status = .active }
        task.project = file.project
        task.updated = max(task.updated, timestamp)
        tasks[id] = task
    }

    private func claude(_ r: [String: Any], file: inout ActivityFile) {
        guard r["isSidechain"] as? Bool != true else { return }
        if let sid = r["sessionId"] as? String { file.session = sid }
        if let cwd = r["cwd"] as? String { file.project = project(cwd) }
        let type = r["type"] as? String ?? ""
        if type == "custom-title" { file.title = short(r["customTitle"] as? String); return }
        guard !file.session.isEmpty, let timestamp = date(r["timestamp"]) else { return }
        let message = object(r["message"])
        let content = message["content"] as? [[String: Any]] ?? []
        if type == "user", r["isMeta"] as? Bool != true,
           !content.contains(where: { $0["type"] as? String == "tool_result" }),
           let prompt = (message["content"] as? String) ?? content.first(where: { $0["type"] as? String == "text" })?["text"] as? String,
           let uuid = r["uuid"] as? String {
            let id = "claude:" + file.session + ":" + uuid
            if let previous = file.current, let task = tasks[previous], !task.status.terminal {
                tasks[previous]?.status = .unknown
            }
            file.current = id
            file.messageTotals.removeAll()
            tasks[id] = create(id, file: file, provider: .claude, date: timestamp, title: file.title.isEmpty ? short(prompt) : file.title)
            tasks[id]?.recent = "Prompt submitted"
            return
        }
        guard let id = file.current, var task = tasks[id] else { return }
        if type == "assistant" {
            if task.status == .approval && timestamp > task.updated { task.status = .active }
            if let mid = message["id"] as? String, mid != "<synthetic>", let total = tokenTotal(object(message["usage"]), claude: true) {
                file.messageTotals[mid] = max(file.messageTotals[mid] ?? 0, total)
                task.tokens = file.messageTotals.values.reduce(0,+)
            }
            if let tool = content.last(where: { $0["type"] as? String == "tool_use" })?["name"] as? String {
                task.recent = "Tool · " + short(tool)
            } else { task.recent = "Assistant response" }
            if message["stop_reason"] as? String == "end_turn" {
                task.status = .completed
                task.ended = timestamp
            }
        } else if type == "user", content.contains(where: { $0["type"] as? String == "tool_result" }) {
            if task.status == .approval && timestamp > task.updated { task.status = .active }
            task.recent = content.contains(where: { $0["is_error"] as? Bool == true }) ? "Tool error" : "Tool result"
        } else { return }
        task.updated = max(task.updated,timestamp)
        tasks[id] = task
    }

    private func applyHook(_ r: [String: Any]) {
        guard let provider = r["provider"] as? String, let session = r["session"] as? String,
              let event = r["event"] as? String, let at = date(r["timestamp"]),
              let id = tasks.values.filter({ $0.session == session && $0.provider.rawValue == provider && !$0.status.terminal })
                .max(by: { $0.updated < $1.updated })?.id,
              var task = tasks[id], at >= task.updated else { return }
        switch event {
        case "PermissionRequest": task.status = .approval
        case "PostToolUse", "PostToolUseFailure", "PreToolUse": task.status = .active
        case "Stop": task.status = .completed; task.ended = at
        case "StopFailure": task.status = .failed; task.ended = at
        case "Interrupt": task.status = .interrupted; task.ended = at
        default: return
        }
        task.updated = at
        task.recent = event
        tasks[id] = task
    }
}

@MainActor @Observable
final class ActivityMonitor {
    static let shared = ActivityMonitor()
    private(set) var tasks: [ActivityTask] = []
    private(set) var loading = true
    private var started = false
    private var scanning = false
    private var pending = false
    private var baseline = false
    private var notified = Set<String>()
    private let reader = ActivityReader()
    private var stream: FSEventStreamRef?
    private var timer: Timer?
    var activeCount: Int { tasks.filter { [.active,.approval].contains($0.effectiveStatus) }.count }
    var approvalCount: Int { tasks.filter { $0.effectiveStatus == .approval }.count }

    func start() {
        guard !started else { return }
        started = true
        let paths = [ActivityReader.codexRoot.path, ActivityReader.claudeRoot.path, ActivityPreferences.hookDirectory.path]
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            let monitor = Unmanaged<ActivityMonitor>.fromOpaque(info).takeUnretainedValue()
            Task { @MainActor in monitor.refresh() }
        }, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.7,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
            FSEventStreamStart(stream)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
            Task { @MainActor in ActivityMonitor.shared.refresh() }
        }
        refresh()
    }

    func refresh() {
        guard !scanning else { pending = true; return }
        scanning = true
        Task {
            let next = await reader.scan(hooks: ActivityPreferences.defaults.bool(forKey: ActivityPreferences.hooks))
            let previous = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id,$0) })
            if baseline && ActivityPreferences.defaults.bool(forKey: ActivityPreferences.notifications) {
                let authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                if authorization == .authorized || authorization == .provisional {
                for task in next where Date().timeIntervalSince(task.updated) < 30 {
                    let statusChanged = previous[task.id]?.status != task.status && [.completed,.approval,.failed].contains(task.status)
                    let toolError = (task.recent == "Tool error" || task.recent.hasPrefix("Command failed")) &&
                        previous[task.id]?.recent != task.recent
                    guard statusChanged || toolError else { continue }
                    let preference: String
                    if !statusChanged || task.status == .failed {
                        preference = ActivityPreferences.errorNotifications
                    } else if task.status == .approval {
                        preference = ActivityPreferences.approvalNotifications
                    } else {
                        preference = ActivityPreferences.completionNotifications
                    }
                    guard ActivityPreferences.defaults.bool(forKey: ActivityPreferences.notifications),
                          ActivityPreferences.notificationEnabled(preference) else { continue }
                    let key = task.id + ":" + (toolError && !statusChanged ? "tool-error" : task.status.rawValue)
                    guard notified.insert(key).inserted else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = task.provider.rawValue + " · " + (toolError && !statusChanged ? (AppLanguage.isKorean ? "도구 실행 오류" : "Tool error") : task.status.label(AppLanguage.isKorean))
                    content.body = task.project.isEmpty ? task.provider.rawValue : task.project
                    let request = UNNotificationRequest(identifier: key, content: content, trigger: nil)
                    do {
                        try await UNUserNotificationCenter.current().add(request)
                    } catch {
                        notified.remove(key)
                    }
                }
                }
            }
            tasks = next
            baseline = true
            loading = false
            scanning = false
            if pending { pending = false; refresh() }
        }
    }
}

struct ActivityStatusIndicator: View {
    let status: ActivityStatus
    @Environment(\.colorScheme) private var colorScheme

    private var tint: Color {
        switch status {
        case .active:
            return colorScheme == .dark
                ? Color(red: 0.28, green: 1, blue: 0.49)
                : Color(red: 0.04, green: 0.65, blue: 0.29)
        case .approval: return .orange
        default: return .secondary
        }
    }

    var body: some View {
        Circle()
            .fill(tint)
            .frame(width: status == .active ? 7 : 5, height: status == .active ? 7 : 5)
            .shadow(color: status == .active ? tint.opacity(0.55) : .clear, radius: 2)
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
    }
}

struct ActivityListView: View {
    let monitor: ActivityMonitor
    let ko: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 12) {
                if monitor.loading {
                    ProgressView(ko ? "세션 읽는 중" : "Reading sessions").controlSize(.small)
                } else {
                    let open = monitor.tasks.filter { !$0.status.terminal }
                    let finished = monitor.tasks.filter { $0.status.terminal }
                    section(ko ? "현재 및 미확인 작업" : "Current & unconfirmed", tasks: Array(open.prefix(30)), now: context.date)
                    section(ko ? "최근 종료" : "Recently ended", tasks: Array(finished.prefix(12)), now: context.date)
                }
                Text(ko ? "최근 7일간 변경된 기록의 최근 부분 · 90초간 새 이벤트가 없으면 상태 확인 불가로 표시합니다." : "Recent portions of records modified within 7 days · Status becomes unavailable after 90 seconds without an observed event.")
                    .font(AppFont.regular(10)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func section(_ title: String, tasks: [ActivityTask], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(AppFont.semibold(11)).foregroundStyle(.secondary)
            if tasks.isEmpty {
                Text(ko ? "기록 없음" : "No records").font(AppFont.regular(11)).foregroundStyle(.tertiary)
                    .padding(.vertical, 5)
            }
            ForEach(tasks) { task in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        ActivityStatusIndicator(status: task.effectiveStatus)
                        Text(task.provider.rawValue).font(AppFont.medium(11))
                        Spacer(minLength: 4)
                        Text(task.effectiveStatus.label(ko)).font(AppFont.medium(10))
                    }
                    .foregroundStyle(.secondary)
                    Text(task.title.isEmpty ? (ko ? "제목 없음" : "Untitled") : task.title)
                        .font(AppFont.semibold(13)).lineLimit(2)
                    Text(task.project.isEmpty ? (ko ? "프로젝트 확인 불가" : "Unknown project") : task.project)
                        .font(AppFont.regular(11)).foregroundStyle(.secondary).lineLimit(1)
                    Text(task.recent.isEmpty ? (ko ? "최근 이벤트 없음" : "No recent event") : task.recent)
                        .font(AppFont.regular(11)).foregroundStyle(.secondary).lineLimit(2)
                    HStack {
                        if let start = task.started {
                            if task.effectiveStatus == .unknown && task.ended == nil {
                                Text(ko ? "마지막 관측까지" : "Until last event")
                            }
                            Text(Duration.seconds(max(0, (task.ended ?? (task.effectiveStatus == .unknown ? task.updated : now)).timeIntervalSince(start))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)))
                                .monospacedDigit()
                        }
                        Spacer(minLength: 4)
                        if let tokens = task.tokens { Text(tokens.formatted() + (ko ? " 토큰" : " tokens")).monospacedDigit() }
                        else { Text(ko ? "토큰 미확인" : "Tokens unavailable") }
                    }
                    .font(AppFont.medium(10)).foregroundStyle(.secondary)
                }
                .padding(10)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
            }
        }
    }
}

enum ActivityHookBridge {
    static func capture(provider: String) {
        guard ActivityPreferences.defaults.bool(forKey: ActivityPreferences.hooks),
              let parsed = try? JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile()) as? [String: Any],
              let session = (parsed["session_id"] ?? parsed["thread_id"]) as? String,
              let event = parsed["hook_event_name"] as? String,
              ["PermissionRequest","PreToolUse","PostToolUse","PostToolUseFailure","Stop","StopFailure","Interrupt"].contains(event)
        else { return }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions.insert(.withFractionalSeconds)
        let record: [String: String] = ["provider": provider, "session": session, "event": event,
                                        "timestamp": formatter.string(from: Date())]
        do {
            let directory = ActivityPreferences.hookDirectory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var data = try JSONSerialization.data(withJSONObject: record)
            data.append(10)
            try data.write(to: directory.appendingPathComponent(UUID().uuidString + ".jsonl"), options: .atomic)
        } catch { }
    }
}
