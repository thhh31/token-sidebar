import Foundation
import Testing
@testable import TokenSidebar

@Test func reportedLimitsAndResetTimes() throws {
    func parse(_ model: Provider, _ raw: String) throws -> Quota {
        let object = try #require(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? QuotaParser.JSON)
        return try QuotaParser.parse(model, object)
    }
    let codex = try parse(.codex, """
        {"rateLimits":{"primary":{"usedPercent":90}},"rateLimitsByLimitId":{"codex":{
          "primary":{"usedPercent":4,"windowDurationMins":300},
          "secondary":{"usedPercent":18,"windowDurationMins":10080,"resetsAt":1797979798}}}}
        """)
    #expect(codex.label == "82% left" && codex.remainingFraction == 0.82)
    #expect(codex.primary?.reset == Date(timeIntervalSince1970: 1797979798))
    let weekly = try parse(.codex, #"{"rateLimits":{"primary":{"usedPercent":19,"windowDurationMins":10080},"secondary":null}}"#)
    #expect(weekly.label == "81% left" && weekly.primary?.weekly == true)
    let claude = try parse(.claude, """
        {"rate_limits_available":true,"rate_limits":{"five_hour":{"utilization":0,"resets_at":null},
        "seven_day":{"utilization":88,"utilization_precise":87.1,"resets_at":"2026-12-18T17:00:00+00:00"}}}
        """)
    #expect(claude.primary?.remaining == 12 && claude.label == "12% left" && claude.remainingFraction == 0.12)
    #expect(claude.windows.map(\.remainingLabel) == ["100% left", "12% left"])
    #expect(claude.windows[0].resetText(at: .now) == "Starts with your first message")
    #expect(claude.primary?.reset != nil)
    let agy = try parse(.antigravity, """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
        {"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.572786,"reset_time":"2026-12-20T12:48:03Z"},
        {"window":"5h","remaining_fraction":0.974828,"reset_time":"2026-12-17T16:23:30Z"}]},
        {"name":"Claude and GPT models","buckets":[{"window":"weekly","remaining_fraction":0.5525},
        {"window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}]}}}
        """)
    #expect(agy.windows.map(\.remaining) == [57,97,55,100] && agy.label == "57% left")
    #expect(agy.groups == ["Gemini","Claude & GPT"] && agy.windows.last?.reset == nil)
    let now = try Date("2026-12-17T11:24:30Z", strategy: .iso8601)
    #expect(agy.windows[0].resetText(at: now) == "Resets in 3d 1h")
    #expect(agy.windows[1].resetText(at: now) == "Resets in 4h 59m")
    #expect(agy.windows[1].resetText(at: now.addingTimeInterval(18000)) == "Reset pending")
    #expect(Quota().label == "…" && Quota().remainingFraction == 0)
    for provider in Provider.allCases {
        #expect((try? parse(provider, "{}")) == nil)
        #expect(Quota(issue: "Unavailable").label == "—")
    }
    #expect((try? parse(.claude, #"{"rate_limits_available":true,"rate_limits":{"seven_day":{"utilization":false}}}"#)) == nil)

    // New providers: Copilot, Gemini CLI, OpenCode, Amp, and Custom CLI
    let copilot = try parse(.copilot, """
        {"quota_reset_date_utc":"2027-01-01T00:00:00Z","quota_snapshots":{
          "premium_interactions":{"entitlement":300,"remaining":234,"percent_remaining":78.0,"unlimited":false},
          "chat":{"unlimited":true,"percent_remaining":100}}}
        """)
    #expect(copilot.primary?.label == "Premium" && copilot.primary?.remaining == 78 && copilot.windows.count == 1)
    #expect(copilot.primary?.reset != nil)

    let gemini = try parse(.gemini, """
        {"groups":[{"name":"Gemini","buckets":[{"window":"Daily","remaining_fraction":0.64,"reset_time":"2026-12-20T00:00:00Z"}]}]}
        """)
    #expect(gemini.primary?.remaining == 64 && gemini.label == "64% left")

    let opencodeStats = try parse(.opencode, """
        {"sessions":8,"prompts":22,"tokens":{"input":1200000,"output":250000,"reasoning":50000}}
        """)
    #expect(opencodeStats.label == "8 sess" && opencodeStats.windows.count == 2 && opencodeStats.windows[1].remainingLabel == "1.5M")

    let amp = try parse(.amp, #"{"remaining":7.5,"daily_cap":10,"resets_at":"2026-12-20T00:00:00Z"}"#)
    #expect(amp.primary?.remaining == 75 && amp.label == "75% left")

    let custom = try parse(.custom, """
        {"windows":[{"label":"5h","remaining":91,"resets_at":1798000000},{"label":"Weekly","used_percent":35}]}
        """)
    #expect(custom.primary?.label == "Weekly" && custom.primary?.remaining == 65 && custom.windows.count == 2)
}
