/// Raw values are stored in the user's provider preferences.
enum Provider: Int, CaseIterable, Identifiable, Codable, Sendable {
    case codex = 0
    case claude = 1
    // Preference ID 2 is retired; existing Antigravity preferences use 3.
    case antigravity = 3
    case copilot = 4
    case gemini = 5
    case opencode = 6
    case amp = 7
    case custom = 8

    static let defaultVisible: [Provider] = [.codex, .claude, .antigravity]

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .codex: "Codex"
        case .claude: "Claude Code"
        case .antigravity: "Antigravity"
        case .copilot: "GitHub Copilot"
        case .gemini: "Gemini CLI"
        case .opencode: "OpenCode"
        case .amp: "Amp"
        case .custom: "Custom CLI"
        }
    }

    var quotaExecutable: String {
        switch self {
        case .codex: "codex"
        case .claude: "claude"
        case .antigravity: "agy"
        case .copilot: "gh"
        case .gemini: "gemini"
        case .opencode: "opencode"
        case .amp: "amp"
        case .custom: ""
        }
    }
}
