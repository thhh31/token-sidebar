import SwiftUI

struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.94 : 1)
            .animation(.easeOut(duration: 0.11), value: configuration.isPressed)
    }
}

// One outline, including the inward curves where it touches the bezel. Each
// row has its own animatable extent so a new hover can interrupt a transition.
struct EdgeShape: Shape {
    var width: CGFloat
    var height: CGFloat
    var extensions: SIMD8<Double>
    var count: Int

    typealias Pair = AnimatablePair<CGFloat, CGFloat>
    typealias Quad = AnimatablePair<Pair, Pair>
    typealias Octet = AnimatablePair<Quad, Quad>
    var animatableData: AnimatablePair<Pair, Octet> {
        get {
            .init(
                .init(width, height),
                .init(
                    .init(.init(extensions[0], extensions[1]), .init(extensions[2], extensions[3])),
                    .init(.init(extensions[4], extensions[5]), .init(extensions[6], extensions[7]))
                )
            )
        }
        set {
            width = newValue.first.first
            height = newValue.first.second
            let lo = newValue.second.first
            let hi = newValue.second.second
            extensions = SIMD8(
                lo.first.first, lo.first.second, lo.second.first, lo.second.second,
                hi.first.first, hi.first.second, hi.second.first, hi.second.second
            )
        }
    }

    func path(in rect: CGRect) -> Path {
        let right = rect.maxX
        let top = rect.midY - height / 2
        let bottom = top + height
        let radius = min(width / 2, 24)
        let rows = min(max(1, count), 8)
        let xs = (0..<rows).map { right - width - max(0, extensions[$0]) }
        var p = Path()
        func line(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: .init(x: x, y: y)) }
        func bend(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ dy: CGFloat, vertical: Bool) {
            let k = 0.55228475
            p.addCurve(to: .init(x: x + dx, y: y + dy),
                       control1: .init(x: x + (vertical ? 0 : dx*k), y: y + (vertical ? dy*k : 0)),
                       control2: .init(x: x + (vertical ? dx*(1-k) : dx), y: y + (vertical ? dy : dy*(1-k))))
        }
        p.move(to: .init(x: right, y: top-radius))
        bend(right, top-radius, -radius, radius, vertical: true)
        line(xs[0]+radius, top)
        bend(xs[0]+radius, top, -radius, radius, vertical: false)
        for i in 0..<(rows-1) {
            let d = xs[i+1] - xs[i]
            let direction: CGFloat = d < 0 ? -1 : 1
            let r = min(abs(d)/2, radius, height / CGFloat(rows * 2))
            let y = top + height * CGFloat(i+1) / CGFloat(rows)
            line(xs[i], y-r)
            if r > 0 {
                bend(xs[i], y-r, direction*r, r, vertical: true)
                line(xs[i+1]-direction*r, y)
                bend(xs[i+1]-direction*r, y, direction*r, r, vertical: false)
            }
        }
        line(xs[rows-1], bottom-radius)
        bend(xs[rows-1], bottom-radius, radius, radius, vertical: true)
        line(right-radius, bottom)
        bend(right-radius, bottom, radius, radius, vertical: false)
        p.closeSubpath()
        return p
    }
}

struct Backdrop: View {
    let state: Overlay
    @Environment(\.accessibilityReduceMotion) var reduced

    private var extents: SIMD8<Double> {
        var result = SIMD8<Double>.zero
        if let selection = state.selection,
           let index = state.visibleProviders.firstIndex(of: selection),
           index < 8 {
            result[index] = Double(Layout.card)
        }
        return result
    }

    var body: some View {
        let tab = state.stage == .tab
        let settings = state.stage == .settings
        let canvas = Layout.canvas(for: state.visibleProviders.count)
        let height = tab ? Layout.tab.height : settings ? Layout.settings.height : Layout.stripHeight(state.visibleProviders.count)
        let width = tab ? Layout.tab.width : settings ? Layout.settings.width : Layout.stripWidth
        ZStack {
            EdgeShape(width: width, height: height, extensions: extents, count: max(1, state.visibleProviders.count))
                .fill(Color(white: 0.015))
                .animation(reduced ? nil : .smooth(duration: tab ? 0.43 : settings ? 0.34 : 0.28), value: state.stage)
                .animation(reduced ? nil : .smooth(duration: 0.23), value: state.selection)
            Circle().fill(.white).frame(width: 4.5, height: 4.5)
                .offset(x: canvas.width/2 - 7)
                .opacity(tab ? 1 : 0)
                .animation(.easeOut(duration: 0.10).delay(tab && !reduced ? 0.19 : 0), value: tab)
        }
        .frame(width: canvas.width, height: canvas.height)
        .accessibilityHidden(true)
    }
}

struct Strip: View {
    let state: Overlay
    @Environment(\.accessibilityReduceMotion) var reduced
    var body: some View {
        let visible = state.stage == .strip
        VStack(spacing: 0) {
            if state.visibleProviders.isEmpty {
                Button { state.showSettings(fromMenu: true) } label: {
                    Text("Choose\nproviders")
                        .font(.system(size: 12.5))
                        .multilineTextAlignment(.center)
                        .frame(width: Layout.stripWidth, height: Layout.row)
                        .contentShape(Rectangle())
                }
                .opacity(visible ? 1 : 0)
                .animation(.easeInOut(duration: 0.18), value: visible)
            }
            ForEach(Array(state.visibleProviders.enumerated()), id: \.element) { index, model in
                let quota = state.quota(model)
                let fraction = quota.remainingFraction
                Button { state.pin(model) } label: {
                    VStack(spacing: 5) {
                        ZStack {
                            Circle().strokeBorder(.white.opacity(0.17), lineWidth: 5.2)
                            Circle().inset(by: 2.6).trim(from: 0, to: visible ? min(1, fraction) : 0)
                                .stroke(model.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .shadow(color: model.tint.opacity(0.55), radius: 2)
                                .animation(reduced ? nil : .smooth(duration: 0.42), value: visible)
                                .animation(reduced ? nil : .smooth(duration: 0.42), value: fraction)
                            Mark(model: model, size: 17)
                        }.frame(width: 44, height: 44)
                        Text(quota.label)
                            .font(.system(size: 12.5)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.55)
                    }
                    .padding(.horizontal, 4)
                    .frame(width: Layout.stripWidth, height: Layout.row).contentShape(Rectangle())
                }
                .accessibilityLabel("\(model.name), \(quota.primary?.group ?? "") \(quota.primary?.label ?? "") \(quota.label)")
                .accessibilityHint(state.pinned == model ? "Unpin details" : "Pin details")
                .scaleEffect(visible || reduced ? 1 : 0.65)
                .opacity(visible ? 1 : 0)
                .animation(.smooth(duration: visible ? 0.21 : 0.10).delay(visible && !reduced ? 0.06 + Double(index)*0.024 : 0), value: visible)
            }
        }.buttonStyle(Press()).foregroundStyle(.white)
    }
}

struct Gear: View {
    let state: Overlay
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var hovered = false
    var body: some View {
        let visible = state.stage != .tab
        Button { state.toggleSettings() } label: {
            Image(systemName: "gearshape").font(.system(size: 22, weight: .regular))
                .rotationEffect(.degrees(hovered && !reduced ? 30 : 0))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(hovered ? Color(white: 0.12) : .black, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(Press()).accessibilityLabel("Settings")
        .onHover { hovered = $0 }
        .animation(.smooth(duration: 0.2), value: hovered)
        .scaleEffect(visible || reduced ? 1 : 0.2)
        .opacity(visible ? 1 : 0)
        .animation(.smooth(duration: 0.2).delay(visible && !reduced ? 0.09 : 0), value: visible)
        .frame(width: Layout.gear, height: Layout.gear)
    }
}

struct Detail: View {
    let state: Overlay
    let model: Provider
    @Environment(\.accessibilityReduceMotion) var reduced
    var body: some View {
        let pinned = state.pinned == model
        let visible = state.selection == model
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 0) {
                Text(model.name).font(.system(size: 13, weight: .regular)).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Button { state.pin(model) } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .font(.system(size: 12)).foregroundStyle(pinned ? model.tint : .white.opacity(0.65))
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                        .contentTransition(.symbolEffect(.replace))
                }.accessibilityLabel(pinned ? "Unpin" : "Pin").buttonStyle(Press())
            }
            QuotaDetail(model: model, quota: state.quota(model)).padding(.trailing, 7)
        }
        .foregroundStyle(.white).padding(.leading, 17).padding(.trailing, 4)
        .frame(width: Layout.card, height: Layout.row)
        .opacity(visible ? 1 : 0)
        .offset(x: visible || reduced ? 0 : 11)
        .animation(.easeOut(duration: visible ? 0.14 : 0.07).delay(visible && !reduced ? 0.105 : 0), value: visible)
    }

}

struct SidebarSurface: View {
    let state: Overlay
    @Environment(\.accessibilityReduceMotion) var reduced
    var body: some View {
        let settings = state.stage == .settings
        let tab = state.stage == .tab
        let canvas = Layout.canvas(for: state.visibleProviders.count)
        let h = settings ? Layout.settings.height : Layout.stripHeight(state.visibleProviders.count)
        ZStack(alignment: .trailing) {
            Backdrop(state: state)
            Button { state.reveal() } label: {
                Color.clear.frame(width: Layout.tab.width, height: Layout.tab.height)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Show token usage")
                .allowsHitTesting(tab).accessibilityHidden(!tab)
            Strip(state: state)
                .allowsHitTesting(state.stage == .strip).accessibilityHidden(state.stage != .strip)
            ForEach(Array(state.visibleProviders.enumerated()), id: \.element) { index, model in
                Detail(state: state, model: model)
                    .offset(x: -Layout.stripWidth, y: Layout.rowCenter(index, count: state.visibleProviders.count))
                    .allowsHitTesting(state.selection == model).accessibilityHidden(state.selection != model)
            }
            SettingsPanel(state: state)
                .allowsHitTesting(settings).accessibilityHidden(!settings).disabled(!settings)
            Gear(state: state)
                .offset(y: (h+Layout.gear)/2)
                .animation(reduced ? nil : .smooth(duration: 0.34), value: settings)
                .allowsHitTesting(!tab).accessibilityHidden(tab)
        }
        .frame(width: canvas.width, height: canvas.height)
        .environment(\.colorScheme, .dark)
    }
}
