import Foundation

struct QuotaWindow: Equatable, Sendable {
    let group: String
    let label: String
    let remaining: Int
    let reset: Date?
    var weekly: Bool { label == "Weekly" || label == "This week" }
    var remainingLabel: String { "\(remaining)% left" }

    func resetText(at now: Date, compact: Bool = false) -> String {
        guard let reset else {
            if label == "Current session" && remaining == 100 { return compact ? "Not started" : "Starts with your first message" }
            return ""
        }
        let seconds = reset.timeIntervalSince(now)
        guard seconds > 0 else { return "Reset pending" }
        if label == "This week" {
            return (compact ? "" : "Resets ") + reset.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        let minutes = Int(ceil(seconds / 60))
        let days = minutes / 1440, hours = minutes / 60 % 24, mins = minutes % 60
        let text = days > 0 ? "\(days)d" + (hours > 0 ? " \(hours)h" : "")
            : hours > 0 ? "\(hours)h" + (mins > 0 ? " \(mins)m" : "") : "\(mins)m"
        return (compact ? "" : "Resets in ") + text
    }
}

struct Quota: Equatable, Sendable {
    var windows: [QuotaWindow] = []
    var issue: String?
    var primary: QuotaWindow? {
        windows.first { $0.group == "Gemini" && $0.weekly }
            ?? windows.first { $0.weekly } ?? windows.first
    }
    var groups: [String] {
        windows.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
    }
    var label: String { primary?.remainingLabel ?? (issue == nil ? "…" : "—") }
    var remainingFraction: Double { Double(primary?.remaining ?? 0) / 100 }
}

enum QuotaError: Error {
    case unavailable, timeout, malformed
}

enum QuotaParser {
    typealias JSON = [String: Any]
    private static func date(_ field: Any?) -> Date? {
        if let n = field as? Double, n > 0, n < 253402300800 { return Date(timeIntervalSince1970: n) }
        guard let value = field as? String else { return nil }
        let date = (try? Date(value, strategy: .iso8601)) ?? (try? Date(value, strategy: .iso8601.time(includingFractionalSeconds: true)))
        guard let date, date.timeIntervalSince1970 > 0 else { return nil }
        return date
    }

    private static func percent(_ value: Any?, fraction: Bool = false) -> Int? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue.isFinite else { return nil }
        let scaled = n.doubleValue * (fraction ? 100 : 1)
        return Int(min(100, max(0, scaled)).rounded())
    }

    static func parse(_ model: Provider, _ result: JSON) throws -> Quota {
        var windows: [QuotaWindow] = []
        switch model {
        case .codex:
            let limits = result["rateLimitsByLimitId"] as? [String: JSON]
            guard let main = limits?["codex"] ?? result["rateLimits"] as? JSON else { throw QuotaError.unavailable }
            for key in ["primary", "secondary"] {
                guard let row = main[key] as? JSON, let used = percent(row["usedPercent"]) else { continue }
                let minutes = row["windowDurationMins"] as? Int ?? 0
                let label = switch minutes {
                case 10080: "Weekly"
                case 1440: "Daily"
                case 0: key == "primary" ? "Primary" : "Secondary"
                default: minutes % 60 == 0 ? "\(minutes/60)h" : "\(minutes)m"
                }
                windows.append(.init(group: "", label: label, remaining: 100-used, reset: date(row["resetsAt"])))
            }
        case .claude:
            guard result["rate_limits_available"] as? Bool == true, let limits = result["rate_limits"] as? JSON else {
                throw QuotaError.unavailable
            }
            func add(_ row: JSON?, _ label: String) {
                guard let row, let used = percent(row["utilization"]) else { return }
                windows.append(.init(group: "", label: label, remaining: 100-used, reset: date(row["resets_at"])))
            }
            add(limits["five_hour"] as? JSON, "Current session")
            add(limits["seven_day"] as? JSON, "This week")
            for row in limits["model_scoped"] as? [JSON] ?? [] {
                if let label = row["display_name"] as? String { add(row, label) }
            }
        case .antigravity:
            guard result["status"] as? String == "SUCCESS", let command = result["command"] as? JSON,
                  command["name"] as? String == "usage", let data = command["data"] as? JSON,
                  let groups = data["groups"] as? [JSON] else { throw QuotaError.malformed }
            for group in groups {
                for bucket in group["buckets"] as? [JSON] ?? [] {
                    guard let left = percent(bucket["remaining_fraction"], fraction: true) else { continue }
                    let id = bucket["id"] as? String ?? ""
                    let raw = group["name"] as? String ?? ""
                    let name = id.hasPrefix("gemini-") || raw.lowercased().hasPrefix("gemini") ? "Gemini"
                        : id.hasPrefix("3p-") || raw.lowercased().hasPrefix("claude and gpt") ? "Claude & GPT" : raw
                    let label = bucket["window"] as? String == "weekly" ? "Weekly"
                        : bucket["window"] as? String ?? bucket["name"] as? String ?? "Limit"
                    windows.append(.init(group: name, label: label, remaining: left, reset: date(bucket["reset_time"])))
                }
            }
        }
        guard !windows.isEmpty else { throw QuotaError.unavailable }
        return Quota(windows: windows)
    }
}
