import AppKit
import ApplicationServices
import Foundation

/// Reads the usage popover of the running Claude desktop application, with user-granted Accessibility access.
enum ClaudeDesktopLimits {
    private static let claudeBundleID = "com.anthropic.claudefordesktop"
    private static let rendererBundleID = "com.anthropic.claudefordesktop.helper"

    private static var targetBundleIDs: [String] {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeBundleID),
              FileManager.default.fileExists(atPath: appURL.appendingPathComponent("Contents/Frameworks/Claude Helper (Renderer).app").path) else { return [claudeBundleID] }
        return [claudeBundleID, rendererBundleID]
    }

    static var hasTargetedPermissions: Bool {
        if #available(macOS 27.3, *) { return true }
        return false
    }

    static var hasAccess: Bool { checkAccess(prompt: false) }

    static func requestAccess() -> Bool { checkAccess(prompt: true) }

    private static func checkAccess(prompt: Bool) -> Bool {
        var options: [String: Any] = ["AXTrustedCheckOptionPrompt": prompt]
        if hasTargetedPermissions {
            // The public option was introduced in macOS 27.3; the build SDK
            // may be older. Use the verified CFString value at runtime.
            options["AXTrustedCheckOptionTargetBundleIdentifier"] = targetBundleIDs
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    static func openPermissionSettings() {
        let address = hasTargetedPermissions
            ? "x-apple.systempreferences:com.apple.preference.security"
            : "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    static func read() -> LimitSnapshot? {
        guard hasAccess,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: claudeBundleID).first else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.3)
        var queue = children(root, kAXWindowsAttribute)
        var index = 0
        while index < queue.count && index < 500 {
            let node = queue[index]
            index += 1
            let labels = [string(node, kAXTitleAttribute), string(node, kAXDescriptionAttribute)]
            if labels.contains(where: { ["Usage limits", "사용 한도"].contains($0) }),
               let snapshot = parseGroup(node) { return snapshot }
            queue.append(contentsOf: children(node, kAXChildrenAttribute))
        }
        return nil
    }

    private static func parseGroup(_ root: AXUIElement) -> LimitSnapshot? {
        var entries: [(String, Double?)] = []
        func visit(_ node: AXUIElement, depth: Int) {
            guard depth < 12, entries.count < 100 else { return }
            let role = string(node, kAXRoleAttribute)
            if role == kAXStaticTextRole {
                entries.append((string(node, kAXValueAttribute), nil))
            } else if role == kAXLevelIndicatorRole || role == kAXProgressIndicatorRole {
                let label = string(node, kAXDescriptionAttribute)
                let title = string(node, kAXTitleAttribute)
                let value = attribute(node, kAXValueAttribute) as? NSNumber
                var percent = value?.doubleValue
                if let max = attribute(node, kAXMaxValueAttribute) as? NSNumber, max.doubleValue == 1 {
                    percent = percent.map { $0 * 100 }
                }
                entries.append(([title, label].filter { !$0.isEmpty }.joined(separator: " "), percent))
            }
            for child in children(node, kAXChildrenAttribute) { visit(child, depth: depth + 1) }
        }
        visit(root, depth: 0)
        return parseEntries(entries, now: Date())
    }

    static func parseEntries(_ entries: [(String, Double?)], now: Date) -> LimitSnapshot? {
        var windows: [LimitWindow] = []
        var title: String?
        var reset: Date?
        for (label, percent) in entries {
            if let percent, percent.isFinite, (0...100).contains(percent),
               let match = windowName(label), match == title, let reset {
                windows.append(LimitWindow(id: match == "5h" ? "five_hour" : "seven_day", title: match, usedPercent: percent, resetsAt: reset))
                title = nil
                continue
            }
            if let match = windowName(label) { title = match; reset = nil }
            else if let title, let date = resetDate(label, window: title, now: now) { reset = date }
        }
        guard Set(windows.map(\.title)) == Set(["5h", "7d"]) else { return nil }
        return LimitSnapshot(windows: windows, updatedAt: now)
    }

    private static func windowName(_ label: String) -> String? {
        let value = label.lowercased()
        if value.contains("5시간 제한") || value.contains("5-hour limit") || value.contains("5 hour limit") || value == "current session" { return "5h" }
        if value.contains("주간 · 모든 모델") || value.contains("weekly · all models") || value == "all models" { return "7d" }
        return nil
    }

    static func resetDate(_ label: String, window: String, now: Date) -> Date? {
        let lower = label.lowercased()
        guard lower.contains("초기화") || lower.contains("reset") else { return nil }
        let pattern = #"(?:(오전|오후)\s*)?(\d{1,2}):(\d{2})(?:\s*(am|pm))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)) else { return nil }
        func group(_ number: Int) -> String? { Range(match.range(at: number), in: label).map { String(label[$0]).lowercased() } }
        guard let hourString = group(2), var hour = Int(hourString), let minuteString = group(3), let minute = Int(minuteString), minute < 60 else { return nil }
        if let period = group(1) ?? group(4) {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (["오후", "pm"].contains(period) ? 12 : 0)
        }
        guard (0...23).contains(hour) else { return nil }
        let weekdays = [["(일)", "sun"], ["(월)", "mon"], ["(화)", "tue"], ["(수)", "wed"], ["(목)", "thu"], ["(금)", "fri"], ["(토)", "sat"]]
        let weekday = weekdays.firstIndex(where: { names in names.contains(where: lower.contains) }).map { $0 + 1 }
        if window == "7d", weekday == nil, !lower.contains("오늘"), !lower.contains("today"), !lower.contains("내일"), !lower.contains("tomorrow") { return nil }
        let calendar = Calendar.current
        var components = DateComponents(hour: hour, minute: minute, second: 0)
        components.weekday = weekday
        let searchStart = lower.contains("내일") || lower.contains("tomorrow")
            ? calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now) ?? now).addingTimeInterval(-1)
            : now.addingTimeInterval(-59)
        guard let date = calendar.nextDate(after: searchStart, matching: components, matchingPolicy: .strict),
              date.timeIntervalSince(now) <= (window == "5h" ? 5 * 3600 + 60 : 7 * 86400 + 60) else { return nil }
        return date
    }

    private static func attribute(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success ? value : nil
    }
    private static func string(_ node: AXUIElement, _ name: String) -> String { attribute(node, name) as? String ?? "" }
    private static func children(_ node: AXUIElement, _ name: String) -> [AXUIElement] { attribute(node, name) as? [AXUIElement] ?? [] }
}
