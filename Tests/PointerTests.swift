import Foundation
import Testing
@testable import TokenSidebar

@Test func hitRegionsFollowProviderSelection() {
    let mid = Layout.canvas.height / 2
    let right = Layout.canvas.width
    func hit(_ x: CGFloat, _ y: CGFloat, _ stage: Stage = .strip, _ model: Provider? = nil,
             providers: [Provider] = Provider.allCases) -> Pointer {
        Pointer.hit(CGPoint(x: right - x, y: mid - y), stage: stage, selected: model, providers: providers)
    }
    #expect(hit(5, 0, .tab) == .tab && hit(20, 0, .tab) == .outside)
    #expect(hit(5, 0) == .strip)
    #expect(Provider.allCases == [.codex, .claude, .antigravity])
    #expect(Provider.allCases.map(\.rawValue) == [0, 1, 3])
    #expect(Provider(rawValue: 2) == nil)
    for (model, y) in zip(Provider.allCases, [-98.0, 0.0, 98.0]) {
        #expect(hit(30, y) == .ring(model))
        #expect(hit(160, y) == .outside)
        #expect(hit(160, y, .strip, model) == .card)
    }
    #expect(hit(30, 179) == .gear && hit(30, 255, .settings) == .gear)
    #expect(hit(250, -110, .settings) == .settings)
    let pair: [Provider] = [.claude, .antigravity]
    #expect(hit(30, -49, providers: pair) == .ring(.claude))
    #expect(hit(30, 49, providers: pair) == .ring(.antigravity))
    #expect(hit(160, 49, .strip, .antigravity, providers: pair) == .card)
    #expect(hit(30, -147, providers: pair) == .outside)
    #expect(hit(30, 0, providers: [.antigravity]) == .ring(.antigravity))
    #expect(hit(30, 0, providers: []) == .strip)
    #expect(hit(30, 82, providers: []) == .gear)
}
