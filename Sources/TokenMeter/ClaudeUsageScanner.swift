import Foundation

enum ClaudeUsageScanner {
    struct Totals: Sendable {
        var today = Usage()
        var allTime = Usage()
        var sessions = 0
    }

    private struct Event: Decodable {
        let type: String
        let timestamp: String?
        let message: Message?
    }

    private struct Message: Decodable {
        let id: String
        let usage: Counters?
    }

    private struct Counters: Decodable {
        let input_tokens: Int
        let output_tokens: Int
        let cache_read_input_tokens: Int?
        let cache_creation_input_tokens: Int?
    }

    private static func sessionFiles() -> [URL] {
        let home = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        let root = home.appendingPathComponent("projects")
        guard let enumerator = FileManager.default.enumerator(at: root,
            includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var files: [URL] = []
        for case let file as URL in enumerator where file.pathExtension == "jsonl" {
            if (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                files.append(file)
            }
        }
        return files
    }

    static func scan(now: Date) async -> Totals {
        let files = sessionFiles()
        let decoder = JSONDecoder()
        let timestamp = ISO8601DateFormatter()
        let fractionalTimestamp = ISO8601DateFormatter()
        fractionalTimestamp.formatOptions.insert(.withFractionalSeconds)
        var messages: [String: (date: Date, usage: Usage)] = [:]
        var totals = Totals()
        for file in files {
            var hasUsage = false
            do {
                for try await line in file.lines {
                    guard let event = try? decoder.decode(Event.self, from: Data(line.utf8)),
                          event.type == "assistant", let message = event.message,
                          message.id != "<synthetic>", let counters = message.usage,
                          let rawDate = event.timestamp,
                          let date = fractionalTimestamp.date(from: rawDate) ?? timestamp.date(from: rawDate)
                    else { continue }
                    let cached = max(0, counters.cache_read_input_tokens ?? 0)
                    let input = max(0, counters.input_tokens) + cached + max(0, counters.cache_creation_input_tokens ?? 0)
                    let usage = Usage(input: input, output: max(0, counters.output_tokens), cached: cached)
                    guard usage.total > 0 else { continue }
                    hasUsage = true
                    if let previous = messages[message.id] {
                        messages[message.id] = (min(date, previous.date),
                            Usage(input: max(usage.input, previous.usage.input),
                                  output: max(usage.output, previous.usage.output),
                                  cached: max(usage.cached, previous.usage.cached)))
                    } else {
                        messages[message.id] = (date, usage)
                    }
                }
            } catch {
                continue
            }
            if hasUsage { totals.sessions += 1 }
        }
        let calendar = Calendar.current
        for message in messages.values {
            totals.allTime.add(message.usage)
            if calendar.isDate(message.date, inSameDayAs: now) {
                totals.today.add(message.usage)
            }
        }
        return totals
    }
}
