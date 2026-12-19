import Foundation

/// Reads only the most recent complete events. Tool arguments, results and reasoning
/// are never used as preview text.
struct TailActivity {
    private typealias Event = [String: Any]
    private static let tailLimit = 256 * 1024

    var cwd: String?
    var title: String?
    var updated: Date?
    var activity: String?
    var excerpt: String?
    private var unfinished = false
    private var provider: Provider

    func status(at now: Date) -> SessionStatus {
        guard unfinished, let updated else { return .recent }
        let age = now.timeIntervalSince(updated)
        if provider == .codex, age < 300 { return .running }
        if provider == .claude, age < 120 { return .updating }
        return .recent
    }

    static func read(_ file: URL, provider: Provider) throws -> TailActivity? {
        try Task.checkCancellation()
        guard file.pathExtension == "jsonl",
              let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size > 0,
              let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let start = max(0, size - tailLimit)
        do {
            try handle.seek(toOffset: UInt64(start))
            guard let data = try handle.read(upToCount: tailLimit) else { return nil }
            return try parse(data, provider: provider, startsMidFile: start > 0)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }

    static func parse(_ data: Data, provider: Provider, startsMidFile: Bool) throws -> TailActivity {
        var result = TailActivity(provider: provider)
        let lines = data.split(separator: 10, omittingEmptySubsequences: false)
        for line in startsMidFile ? lines.dropFirst() : lines[...] {
            try Task.checkCancellation()
            guard !line.isEmpty, let event = try? JSONSerialization.jsonObject(with: Data(line)) as? Event else { continue }
            if provider == .codex { result.codex(event) }
            else if provider == .claude { result.claude(event) }
        }
        return result
    }

    private mutating func recordTime(_ event: Event) {
        if let date = SessionHistory.date(event["timestamp"] as? String) {
            updated = max(updated ?? .distantPast, date)
        }
    }

    private mutating func codex(_ event: Event) {
        let type = event["type"] as? String
        guard let payload = event["payload"] as? Event else { return }
        let kind = payload["type"] as? String ?? ""
        if let location = payload["cwd"] as? String { cwd = location }
        if type == "event_msg" {
            switch kind {
            case "task_started", "turn_started":
                unfinished = true
                activity = "Started a turn"
                excerpt = nil
            case "task_complete", "turn_completed", "turn_aborted":
                unfinished = false
                activity = kind == "turn_aborted" ? "Turn stopped" : "Turn completed"
            case "token_count":
                break
            default:
                return
            }
            recordTime(event)
        } else if type == "response_item" {
            if kind == "function_call" || kind == "custom_tool_call" {
                activity = SessionHistory.toolLabel(payload["name"] as? String)
                unfinished = true
                recordTime(event)
            } else if kind == "message", payload["role"] as? String == "assistant" {
                let content = payload["content"] as? [Event] ?? []
                if let text = content.last(where: { $0["type"] as? String == "output_text" })?["text"] as? String {
                    excerpt = SessionHistory.preview(text)
                    if payload["phase"] as? String == "final_answer" {
                        unfinished = false
                        activity = "Replied"
                    } else {
                        unfinished = true
                        activity = "Posted an update"
                    }
                    recordTime(event)
                }
            } else if kind == "reasoning" || kind.hasSuffix("_tool_call_output") || kind == "function_call_output" {
                recordTime(event)
            }
        }
    }

    private mutating func claude(_ event: Event) {
        guard event["isSidechain"] as? Bool != true else { return }
        if let location = event["cwd"] as? String { cwd = location }
        if event["type"] as? String == "custom-title" {
            title = SessionHistory.preview(event["customTitle"] as? String, limit: 90)
            return
        }
        guard let message = event["message"] as? Event else { return }
        let content = message["content"] as? [Event] ?? []
        switch event["type"] as? String {
        case "user":
            if content.contains(where: { $0["type"] as? String == "tool_result" }) {
                unfinished = true
            } else if content.contains(where: { $0["type"] as? String == "text" }) || message["content"] is String {
                guard event["isMeta"] as? Bool != true else { return }
                activity = "Started a turn"
                excerpt = nil
                unfinished = true
            } else { return }
        case "assistant":
            guard message["model"] as? String != "<synthetic>" else { return }
            if let text = content.last(where: { $0["type"] as? String == "text" })?["text"] as? String {
                excerpt = SessionHistory.preview(text)
                activity = "Replied"
            }
            if let tool = content.last(where: { $0["type"] as? String == "tool_use" }) {
                activity = SessionHistory.toolLabel(tool["name"] as? String)
            }
            let reason = message["stop_reason"] as? String
            unfinished = reason == nil || reason == "tool_use" || reason == "pause_turn"
        default:
            return
        }
        recordTime(event)
    }
}
