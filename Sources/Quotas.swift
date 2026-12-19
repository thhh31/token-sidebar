import Foundation

struct QuotaWindow: Equatable, Sendable {
    let group: String
    let label: String
    let remaining: Int
    let reset: Date?
    let valueText: String?

    init(group: String, label: String, remaining: Int, reset: Date?, valueText: String? = nil) {
        self.group = group
        self.label = label
        self.remaining = remaining
        self.reset = reset
        self.valueText = valueText
    }

    var weekly: Bool { label == "Weekly" || label == "This week" }
    var remainingLabel: String { valueText ?? "\(remaining)% left" }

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
        if label == "Monthly" || label == "Premium" {
            return (compact ? "" : "Resets ") + reset.formatted(.dateTime.month(.abbreviated).day())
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
            ?? windows.first { $0.weekly }
            ?? windows.first { $0.label == "Premium" || $0.label == "Monthly" }
            ?? windows.first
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
        if let n = field as? Int, n > 0 { return Date(timeIntervalSince1970: Double(n)) }
        guard let value = field as? String else { return nil }
        let iso = (try? Date(value, strategy: .iso8601))
            ?? (try? Date(value, strategy: .iso8601.time(includingFractionalSeconds: true)))
        if let iso, iso.timeIntervalSince1970 > 0 { return iso }
        // Support date-only reset strings such as "2027-01-01" (GitHub Copilot).
        if value.count == 10, let day = try? Date(value + "T00:00:00Z", strategy: .iso8601),
           day.timeIntervalSince1970 > 0 {
            return day
        }
        return nil
    }

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }

    private static func percent(_ value: Any?, fraction: Bool = false) -> Int? {
        guard let raw = number(value) else { return nil }
        let scaled = raw * (fraction ? 100 : 1)
        return Int(min(100, max(0, scaled)).rounded())
    }

    private static func parseWindowObject(_ row: JSON, defaultGroup: String = "", defaultLabel: String = "Limit") -> QuotaWindow? {
        let group = (row["group"] as? String) ?? defaultGroup
        let label = (row["label"] as? String)
            ?? (row["window"] as? String).map { $0 == "weekly" ? "Weekly" : $0 }
            ?? (row["name"] as? String)
            ?? defaultLabel
        let reset = date(row["resets_at"] ?? row["reset_time"] ?? row["resetsAt"] ?? row["reset_at"])
        let valueText = row["value_text"] as? String

        if let left = percent(row["remaining_fraction"], fraction: true) {
            return QuotaWindow(group: group, label: label, remaining: left, reset: reset, valueText: valueText)
        }
        if let left = percent(row["remaining_percent"] ?? row["percent_remaining"] ?? row["remaining"]) {
            return QuotaWindow(group: group, label: label, remaining: left, reset: reset, valueText: valueText)
        }
        if let used = percent(row["used_percent"] ?? row["usedPercent"] ?? row["utilization"]) {
            return QuotaWindow(group: group, label: label, remaining: 100 - used, reset: reset, valueText: valueText)
        }
        if let usedFrac = percent(row["used_fraction"], fraction: true) {
            return QuotaWindow(group: group, label: label, remaining: 100 - usedFrac, reset: reset, valueText: valueText)
        }
        return nil
    }

    private static func formatCompactCount(_ value: Double) -> String {
        if value >= 1_000_000_000 { return String(format: "%.1fB", value / 1_000_000_000) }
        if value >= 1_000_000 { return String(format: "%.1fM", value / 1_000_000) }
        if value >= 1_000 { return String(format: "%.1fK", value / 1_000) }
        return "\(Int(value.rounded()))"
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
        case .copilot:
            let reset = date(result["quota_reset_date_utc"] ?? result["quota_reset_date"] ?? result["limited_user_reset_date"])
            if let snapshots = result["quota_snapshots"] as? [String: JSON] {
                let ordered: [(String, String)] = [
                    ("premium_interactions", "Premium"),
                    ("chat", "Chat"),
                    ("completions", "Completions"),
                ]
                for (key, label) in ordered {
                    guard let row = snapshots[key] else { continue }
                    if row["unlimited"] as? Bool == true { continue }
                    if let left = percent(row["percent_remaining"]) {
                        windows.append(.init(group: "", label: label, remaining: left, reset: reset))
                    } else if let rem = number(row["remaining"]), let total = number(row["entitlement"]), total > 0 {
                        let left = Int(min(100, max(0, (rem / total) * 100)).rounded())
                        windows.append(.init(group: "", label: label, remaining: left, reset: reset))
                    }
                }
            } else if let monthly = result["monthly_quotas"] as? JSON,
                      let limited = result["limited_user_quotas"] as? JSON {
                for (key, label) in [("chat", "Chat"), ("completions", "Completions")] {
                    if let total = number(monthly[key]), let rem = number(limited[key]), total > 0 {
                        let left = Int(min(100, max(0, (rem / total) * 100)).rounded())
                        windows.append(.init(group: "", label: label, remaining: left, reset: reset))
                    }
                }
            }
        case .gemini:
            let container = (result["command"] as? JSON)?["data"] as? JSON ?? (result["data"] as? JSON) ?? result
            if let groups = container["groups"] as? [JSON] {
                for group in groups {
                    let groupName = group["name"] as? String ?? ""
                    for bucket in group["buckets"] as? [JSON] ?? [] {
                        if let window = parseWindowObject(bucket, defaultGroup: groupName) {
                            windows.append(window)
                        }
                    }
                }
            }
            if windows.isEmpty, let list = (container["buckets"] ?? container["windows"] ?? container["quotas"]) as? [JSON] {
                for item in list {
                    if let window = parseWindowObject(item) { windows.append(window) }
                }
            }
            if windows.isEmpty, let window = parseWindowObject(container, defaultLabel: "Daily") {
                windows.append(window)
            }
        case .opencode:
            if let list = (result["windows"] ?? result["limits"]) as? [JSON] {
                for item in list {
                    if let window = parseWindowObject(item) { windows.append(window) }
                }
            }
            if windows.isEmpty {
                let sessions = number(result["sessions"])
                let prompts = number(result["prompts"])
                let tokensObj = result["tokens"] as? JSON
                if sessions != nil || prompts != nil || tokensObj != nil {
                    if let sessions {
                        let count = Int(sessions.rounded())
                        let label = count == 1 ? "1 session" : "\(count) sess"
                        windows.append(.init(group: "", label: "Last 7 days", remaining: 100, reset: nil, valueText: label))
                    }
                    if let tokensObj {
                        let total = (number(tokensObj["input"]) ?? 0)
                            + (number(tokensObj["output"]) ?? 0)
                            + (number(tokensObj["reasoning"]) ?? 0)
                        windows.append(.init(group: "", label: "Tokens", remaining: 100, reset: nil,
                                             valueText: formatCompactCount(total)))
                    } else if let prompts {
                        windows.append(.init(group: "", label: "Prompts", remaining: 100, reset: nil,
                                             valueText: "\(Int(prompts.rounded()))"))
                    }
                }
            }
        case .amp:
            let container = (result["data"] as? JSON) ?? result
            if let list = (container["windows"] ?? container["limits"] ?? container["quotas"]) as? [JSON] {
                for item in list {
                    if let window = parseWindowObject(item) { windows.append(window) }
                }
            }
            if windows.isEmpty,
               let rem = number(container["remaining"] ?? container["free_tier_remaining"]),
               let limit = number(container["limit"] ?? container["daily_cap"] ?? container["allowance"] ?? container["free_tier_limit"]),
               limit > 0 {
                let left = Int(min(100, max(0, (rem / limit) * 100)).rounded())
                let reset = date(container["resets_at"] ?? container["reset_time"] ?? container["resetsAt"])
                let label = (container["label"] as? String) ?? "Daily"
                windows.append(.init(group: "", label: label, remaining: left, reset: reset))
            }
            if windows.isEmpty, let window = parseWindowObject(container, defaultLabel: "Daily") {
                windows.append(window)
            }
        case .custom:
            if let list = result["windows"] as? [JSON] {
                for item in list {
                    if let window = parseWindowObject(item) { windows.append(window) }
                }
            } else if let window = parseWindowObject(result) {
                windows.append(window)
            }
        }
        guard !windows.isEmpty else { throw QuotaError.unavailable }
        return Quota(windows: windows)
    }
}
