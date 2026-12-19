import SwiftUI

struct QuotaDetail: View {
    let model: Provider
    let quota: Quota
    private let muted = Color.white.opacity(0.65)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tick in
            if quota.windows.isEmpty {
                Text(quota.issue ?? "Checking limits…").foregroundStyle(muted)
            } else if model == .antigravity {
                Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 3) {
                    ForEach(quota.groups.prefix(2), id: \.self) { group in
                        GridRow {
                            Text(group).gridColumnAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                            ForEach(["Weekly", "5h"], id: \.self) { label in
                                let window = quota.windows.first { $0.label == label && $0.group == group }
                                VStack(alignment: .trailing, spacing: 0) {
                                    Text(window?.remainingLabel ?? "—")
                                    let reset = window?.resetText(at: tick.date, compact: true) ?? ""
                                    Text(reset.isEmpty ? label : "\(label) · \(reset)").font(.system(size: 9.5)).foregroundStyle(muted)
                                }.frame(width: 71, alignment: .trailing)
                            }
                        }
                    }
                }
            } else if quota.windows.count == 1, let window = quota.primary {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(window.label) · \(window.remainingLabel)").font(.system(size: 17, weight: .light))
                    Text(window.resetText(at: tick.date)).foregroundStyle(muted)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(quota.windows.prefix(2).enumerated()), id: \.offset) { _, window in
                        HStack(spacing: 4) {
                            Text(window.label)
                            Spacer(minLength: 0)
                            Text(window.remainingLabel)
                            Text(window.resetText(at: tick.date, compact: true))
                                .foregroundStyle(muted).frame(width: 76, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .font(.system(size: 11.5)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
    }
}

struct QuotaList: View {
    let state: Overlay
    private let muted = Color.white.opacity(0.62)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tick in
            VStack(alignment: .leading, spacing: 15) {
                if state.visibleProviders.isEmpty {
                    Text("Choose providers in Sidebar to see their limits.").foregroundStyle(muted)
                }
                ForEach(state.visibleProviders) { provider in
                    let quota = state.quota(provider)
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 6) {
                            Mark(model: provider, size: 13)
                            Text(provider.name).font(.system(size: 13, weight: .medium))
                            Spacer()
                            if quota.windows.isEmpty { Text(quota.issue ?? "Checking…").foregroundStyle(muted) }
                        }
                        ForEach(quota.groups, id: \.self) { group in
                            if !group.isEmpty { Text(group == "Claude & GPT" ? "Claude and GPT models" : group + " Models").fontWeight(.medium) }
                            ForEach(Array(quota.windows.filter { $0.group == group }.enumerated()), id: \.offset) { _, window in
                                VStack(spacing: 4) {
                                    HStack {
                                        Text(window.label)
                                        Spacer()
                                        Text(window.remainingLabel)
                                    }
                                    ProgressView(value: Double(window.remaining), total: 100)
                                        .tint(provider.tint).progressViewStyle(.linear)
                                    let reset = window.resetText(at: tick.date)
                                    if !reset.isEmpty {
                                        Text(reset).font(.system(size: 11)).foregroundStyle(muted)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                        }
                    }
                    if provider != state.visibleProviders.last { Divider() }
                }
            }.font(.system(size: 12)).monospacedDigit()
        }
    }
}
