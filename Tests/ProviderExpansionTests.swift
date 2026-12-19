import Foundation
import SwiftUI
import Testing
@testable import TokenSidebar

@Test func edgeShapeHandlesOneThroughEightRowsAndAnimatableRoundTrip() {
    for count in 1...8 {
        let canvas = Layout.canvas(for: count)
        let height = Layout.stripHeight(count)
        for active in 0..<count {
            var ext = SIMD8<Double>.zero
            ext[active] = Double(Layout.card)
            var shape = EdgeShape(width: Layout.stripWidth, height: height, extensions: ext, count: count)
            let data = shape.animatableData
            shape.animatableData = data
            #expect(shape.width == Layout.stripWidth)
            #expect(shape.height == height)
            #expect(shape.extensions[active] == Double(Layout.card))
            let path = shape.path(in: CGRect(origin: .zero, size: canvas))
            #expect(!path.isEmpty)
            let bounds = path.boundingRect
            #expect(bounds.width.isFinite && bounds.height.isFinite)
            #expect(bounds.width >= Layout.stripWidth + Layout.card - 1)
            #expect(bounds.height >= height)
        }
    }
}

@MainActor @Test func overlayPersistsOptionalProvidersAndCustomCommand() async throws {
    let domain = "TokenSidebar.OverlayTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }

    // Fresh launch defaults to the three core providers.
    let first = Overlay(defaults: defaults, readQuota: { _ in Quota() })
    #expect(first.visibleProviders == Provider.defaultVisible)

    // Legacy hiddenProviders migration preserves retired ID 2 and hides ID 3.
    defaults.set([2, 3], forKey: "hiddenProviders")
    #expect(Overlay(defaults: defaults, readQuota: { _ in Quota() }).visibleProviders == [.codex, .claude])
    defaults.removeObject(forKey: "hiddenProviders")

    // Enabling optional providers persists across reloads.
    let script = URL.temporaryDirectory.appending(path: "custom-quota-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: script) }
    try Data("#!/bin/sh\necho '{\"windows\":[{\"label\":\"Weekly\",\"remaining\":73}]}'\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)

    let live = Overlay(defaults: defaults)
    live.customCommand = script.path
    live.setProvider(.copilot, visible: true)
    live.setProvider(.opencode, visible: true)
    live.setProvider(.custom, visible: true)
    defer { live.feed.stop() }

    let reloaded = Overlay(defaults: defaults, readQuota: { _ in Quota() })
    #expect(reloaded.visibleProviders == [.codex, .claude, .antigravity, .copilot, .opencode, .custom])
    #expect(reloaded.customCommand == script.path)

    // Wait for the real default QuotaCLI reader to execute the custom script through Overlay's lock.
    let deadline = ContinuousClock.now + .seconds(3)
    while live.quota(.custom).primary == nil && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(live.quota(.custom).primary?.remaining == 73)
    #expect(live.quota(.custom).label == "73% left")

    // Disabling a pinned provider clears pinned and selection state.
    live.pin(.custom)
    #expect(live.pinned == .custom && live.selection == .custom)
    live.setProvider(.custom, visible: false)
    #expect(live.pinned == nil && live.selection == nil)
}

@Test func quotaParserEdgeCasesAndFallbacks() throws {
    func parse(_ model: Provider, _ raw: String) throws -> Quota {
        let obj = try #require(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? QuotaParser.JSON)
        return try QuotaParser.parse(model, obj)
    }

    // Copilot legacy monthly_quotas + limited_user_quotas fallback
    let legacyCopilot = try parse(.copilot, """
        {"limited_user_reset_date":"2027-02-01","monthly_quotas":{"chat":50,"completions":2000},"limited_user_quotas":{"chat":25,"completions":1500}}
        """)
    #expect(legacyCopilot.windows.map(\.remaining) == [50, 75])
    #expect(legacyCopilot.windows[0].reset != nil)

    // Copilot unlimited-only snapshot throws unavailable
    #expect((try? parse(.copilot, #"{"quota_snapshots":{"chat":{"unlimited":true}}}"#)) == nil)

    // OpenCode explicit quota windows take priority over stats fallback
    let ocQuota = try parse(.opencode, #"{"windows":[{"label":"5h","used_percent":20}],"sessions":9}"#)
    #expect(ocQuota.primary?.remaining == 80 && ocQuota.label == "80% left")

    // Custom single-window shorthand + clamping out-of-range values
    let clampedHigh = try parse(.custom, #"{"label":"Daily","remaining":150}"#)
    #expect(clampedHigh.primary?.remaining == 100)
    let clampedLow = try parse(.custom, #"{"label":"Daily","remaining":-12}"#)
    #expect(clampedLow.primary?.remaining == 0)

    // Custom value_text override
    let customText = try parse(.custom, #"{"windows":[{"label":"Budget","remaining":60,"value_text":"$12 left"}]}"#)
    #expect(customText.label == "$12 left" && customText.remainingFraction == 0.6)

    // Reject boolean masquerading as number across new providers
    #expect((try? parse(.custom, #"{"label":"Daily","remaining":true}"#)) == nil)
    #expect((try? parse(.amp, #"{"remaining":false,"daily_cap":10}"#)) == nil)
}
