import Foundation
import Testing
@testable import TokenSidebar

@Test func hitRegionsFollowProviderSelection() {
    func hit(_ x: CGFloat, _ y: CGFloat, _ stage: Stage = .strip, _ model: Provider? = nil,
             providers: [Provider] = Provider.defaultVisible) -> Pointer {
        let canvas = Layout.canvas(for: providers.count)
        return Pointer.hit(CGPoint(x: canvas.width - x, y: canvas.height / 2 - y),
                           stage: stage, selected: model, providers: providers)
    }
    #expect(hit(5, 0, .tab) == .tab && hit(20, 0, .tab) == .outside)
    #expect(hit(5, 0) == .strip)
    #expect(Provider.defaultVisible == [.codex, .claude, .antigravity])
    #expect(Provider.allCases == [.codex, .claude, .antigravity, .copilot, .gemini, .opencode, .amp, .custom])
    #expect(Provider.allCases.map(\.rawValue) == [0, 1, 3, 4, 5, 6, 7, 8])
    #expect(Provider(rawValue: 2) == nil)
    for (model, y) in zip(Provider.defaultVisible, [-98.0, 0.0, 98.0]) {
        #expect(hit(30, y) == .ring(model))
        #expect(hit(160, y) == .outside)
        #expect(hit(160, y, .strip, model) == .card)
    }
    #expect(hit(30, 179) == .gear && hit(30, 255, .settings) == .gear)
    #expect(hit(250, -110, .settings) == .settings)

    // Verify 5+ providers expand canvas height and hit regions cleanly.
    let five: [Provider] = [.codex, .claude, .antigravity, .copilot, .gemini]
    #expect(Layout.canvas(for: 5).height == 5 * Layout.row + 128)
    for (model, y) in zip(five, [-196.0, -98.0, 0.0, 98.0, 196.0]) {
        #expect(hit(30, y, providers: five) == .ring(model))
        #expect(hit(160, y, .strip, model, providers: five) == .card)
    }
    #expect(hit(30, 277, providers: five) == .gear)

    let pair: [Provider] = [.claude, .antigravity]
    #expect(hit(30, -49, providers: pair) == .ring(.claude))
    #expect(hit(30, 49, providers: pair) == .ring(.antigravity))
    #expect(hit(160, 49, .strip, .antigravity, providers: pair) == .card)
    #expect(hit(30, -147, providers: pair) == .outside)
    #expect(hit(30, 0, providers: [.antigravity]) == .ring(.antigravity))
    #expect(hit(30, 0, providers: []) == .strip)
    #expect(hit(30, 82, providers: []) == .gear)
}
