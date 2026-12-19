import Foundation
import Testing
@testable import TokenSidebar

/// Exercise the real pipes and parser without resolving anything from PATH.
private func runFixture(_ provider: Provider, timeout: TimeInterval = 3, script: String) throws -> Quota {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try Data(("#!/bin/sh\nset -eu\n" + script + "\n").utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    return try QuotaCLI.request(provider, url: file, timeout: timeout)
}

@Test func codexControlRequest() throws {
    let quota = try runFixture(.codex, script: #"""
        test "$*" = "app-server --listen stdio://"
        read -r line
        case "$line" in *'"method":"initialize"'*) ;; *) exit 1 ;; esac
        echo 'unrelated log line'
        echo '{"id":1,"result":{}}'
        read -r ready
        test "$ready" = '{"method":"initialized"}'
        read -r request
        test "$request" = '{"method":"account/rateLimits/read","id":2,"params":null}'
        echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":35}}}}'
        """#)
    #expect(quota.primary?.remaining == 65)
}

@Test func claudeControlRequest() throws {
    let quota = try runFixture(.claude, script: #"""
        test "$ENABLE_CLAUDEAI_MCP_SERVERS" = false
        case "$*" in *--no-session-persistence*disableAllHooks*--strict-mcp-config*) ;; *) exit 1 ;; esac
        read -r line
        test "$line" = '{"type":"control_request","request_id":"1","request":{"subtype":"initialize"}}'
        echo '{"type":"control_response","response":{"request_id":"1","subtype":"success"}}'
        read -r request
        test "$request" = '{"type":"control_request","request_id":"2","request":{"subtype":"get_usage"}}'
        echo '{"type":"control_response","response":{"request_id":"2","subtype":"success","response":{"rate_limits_available":true,"rate_limits":{"seven_day":{"utilization":24}}}}}'
        """#)
    #expect(quota.primary?.remaining == 76)
}

@Test func antigravityUsage() throws {
    let quota = try runFixture(.antigravity, script: #"""
        test "$*" = "usage --json"
        echo '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini","buckets":[{"window":"weekly","remaining_fraction":0.44}]}]}}}'
        """#)
    #expect(quota.primary?.remaining == 44)
}

@Test func silentAndIncompleteCLIs() {
    #expect(throws: QuotaError.timeout) {
        try runFixture(.codex, timeout: 0.05, script: "read -r first; read -r second")
    }
    #expect(throws: QuotaError.malformed) {
        try runFixture(.claude, script: "read -r first; echo '{'")
    }
}

@Test func additionalProviderCLIs() throws {
    let copilot = try runFixture(.copilot, script: #"""
        test "$*" = "api /copilot_internal/user"
        echo '{"quota_reset_date":"2027-01-01","quota_snapshots":{"premium_interactions":{"percent_remaining":83,"unlimited":false}}}'
        """#)
    #expect(copilot.primary?.remaining == 83)

    let gemini = try runFixture(.gemini, script: #"""
        test "$*" = "usage --json"
        echo '{"buckets":[{"label":"Daily","remaining_fraction":0.71}]}'
        """#)
    #expect(gemini.primary?.remaining == 71)

    let opencode = try runFixture(.opencode, script: #"""
        test "$*" = "stats --days 7 --json"
        echo '{"sessions":4,"prompts":15,"tokens":{"input":40000,"output":12000}}'
        """#)
    #expect(opencode.label == "4 sess")

    let amp = try runFixture(.amp, script: #"""
        test "$*" = "usage --json"
        echo '{"remaining":6,"daily_cap":10}'
        """#)
    #expect(amp.primary?.remaining == 60)

    let custom = try runFixture(.custom, script: #"""
        test "$#" -eq 0
        echo '{"windows":[{"label":"This week","remaining":54}]}'
        """#)
    #expect(custom.primary?.remaining == 54)

    #expect(QuotaCLI.read(.custom, customCommand: "").issue == "Set command in Settings")
    #expect(QuotaCLI.read(.custom, customCommand: "/nonexistent/custom-quota-cli").issue == "Custom CLI missing")
}
