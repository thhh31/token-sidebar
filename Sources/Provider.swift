/// Raw values are stored in the user's provider preferences.
enum Provider: Int, CaseIterable, Identifiable, Codable, Sendable {
    case codex = 0
    case claude = 1
    // Preference ID 2 is retired; existing Antigravity preferences use 3.
    case antigravity = 3

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .codex: "Codex"
        case .claude: "Claude Code"
        case .antigravity: "Antigravity"
        }
    }

    var quotaExecutable: String {
        switch self {
        case .codex: "codex"
        case .claude: "claude"
        case .antigravity: "agy"
        }
    }
}
