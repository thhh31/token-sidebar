import CoreGraphics
import Foundation

enum Stage { case tab, strip, settings }

enum Layout {
    static let settings = CGSize(width: 344, height: 448)
    static let row: CGFloat = 98
    static let stripWidth: CGFloat = 78
    static let card: CGFloat = 266
    static let gear: CGFloat = 64
    static let tab = CGSize(width: 15, height: 30)
    static let canvas = canvas(for: 3)

    static func stripHeight(_ count: Int) -> CGFloat { CGFloat(max(1, count)) * row }

    static func canvas(for count: Int) -> CGSize {
        CGSize(width: settings.width, height: max(settings.height, stripHeight(count)) + 128)
    }

    static func rowCenter(_ index: Int, count: Int) -> CGFloat {
        (CGFloat(index) + 0.5) * row - stripHeight(count) / 2
    }
}

/// Coordinates are AppKit window points, with the origin at bottom left.
enum Pointer: Equatable {
    case outside, tab, strip, ring(Provider), card, gear, settings

    static func regions(stage: Stage, selected: Provider?, providers: [Provider] = Provider.defaultVisible) -> [(Pointer, CGRect)] {
        let canvas = Layout.canvas(for: providers.count)
        func rect(_ w: CGFloat, _ h: CGFloat, y: CGFloat = 0, inset: CGFloat = 0) -> CGRect {
            CGRect(x: canvas.width - inset - w, y: (canvas.height - h)/2 - y, width: w, height: h)
        }
        let h = stage == .settings ? Layout.settings.height : Layout.stripHeight(providers.count)
        let gearRect = rect(Layout.gear, Layout.gear, y: (h + Layout.gear)/2)
        switch stage {
        case .tab:
            return [(.tab, rect(Layout.tab.width, Layout.tab.height))]
        case .settings:
            return [(.settings, rect(Layout.settings.width, h)), (.gear, gearRect)]
        case .strip:
            // Reveal at the bezel without immediately selecting the middle ring.
            let bezelWidth = providers.isEmpty ? Layout.stripWidth : 7
            var result: [(Pointer, CGRect)] = [(.strip, rect(bezelWidth, h)), (.gear, gearRect)]
            for (index, model) in providers.enumerated() {
                let y = Layout.rowCenter(index, count: providers.count)
                result.append((.ring(model), rect(Layout.stripWidth - 7, Layout.row, y: y, inset: 7)))
                if model == selected {
                    result.append((.card, rect(Layout.card, Layout.row, y: y, inset: Layout.stripWidth)))
                }
            }
            return result
        }
    }

    static func hit(_ p: CGPoint, stage: Stage, selected: Provider?, providers: [Provider] = Provider.defaultVisible) -> Pointer {
        regions(stage: stage, selected: selected, providers: providers).first { $0.1.contains(p) }?.0 ?? .outside
    }
}
