import SwiftUI

enum PanelTab: String, CaseIterable {
    case sidebar = "Sidebar"
    case limits = "Limits"
    case sessions = "Sessions"
}

struct SettingsPanel: View {
    @Bindable var state: Overlay
    @Environment(\.accessibilityReduceMotion) var reduced
    private let secondaryText = Color.white.opacity(0.61)

    var body: some View {
        let visible = state.stage == .settings
        VStack(spacing: 0) {
            HStack(spacing: 15) {
                ForEach(PanelTab.allCases, id: \.self) { tab($0) }
                Spacer()
                Button { state.close() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .medium))
                        .frame(width: 24, height: 24).background(Color(white: 0.10), in: Circle())
                }.accessibilityLabel("Close settings").buttonStyle(Press())
            }.padding(.bottom, 14)
            ScrollView {
                Group {
                    switch state.panelTab {
                    case .sidebar: liveFeed
                    case .limits: QuotaList(state: state)
                    case .sessions:
                        if visible {
                            SessionList(providers: state.visibleProviders)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
                .padding(.bottom, 5)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .id(state.panelTab)
            .animation(.easeInOut(duration: 0.14), value: state.panelTab)
        }
        .padding(17)
        .frame(width: Layout.settings.width, height: Layout.settings.height, alignment: .top)
        .foregroundStyle(.white)
        .opacity(visible ? 1 : 0)
        .offset(x: visible || reduced ? 0 : 14)
        .animation(.easeOut(duration: visible ? 0.18 : 0.095).delay(visible && !reduced ? 0.135 : 0), value: visible)
    }

    private func tab(_ tab: PanelTab) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) { state.panelTab = tab }
        } label: {
            Text(tab.rawValue).foregroundStyle(state.panelTab == tab ? .white : secondaryText)
                .font(.system(size: 16, weight: .regular)).frame(height: 26)
        }.buttonStyle(Press()).accessibilityAddTraits(state.panelTab == tab ? .isSelected : [])
    }

    private var liveFeed: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Live feed").fontWeight(.medium)
                Spacer()
                Button { state.feed.refresh() } label: {
                    if state.feed.scanning {
                        Text("Checking…")
                    } else if let date = state.feed.checkedAt {
                        Label(date.formatted(date: .omitted, time: .standard), systemImage: "arrow.clockwise")
                    } else { Text("Refresh") }
                }.buttonStyle(Press()).disabled(!state.feed.canRefresh).help("Refresh limits")
            }.foregroundStyle(secondaryText)
            VStack(alignment: .leading, spacing: 7) {
                Text("Refresh interval").foregroundStyle(secondaryText)
                refreshPicker("While open", selection: $state.openRefreshInterval)
                refreshPicker("While collapsed", selection: $state.collapsedRefreshInterval)
            }
            Divider()
            ForEach(Provider.allCases) { model in
                let quota = state.quota(model)
                let visible = state.visibleProviders.contains(model)
                Toggle(isOn: Binding(
                    get: { state.visibleProviders.contains(model) },
                    set: { state.setProvider(model, visible: $0) }
                )) {
                    HStack {
                        Mark(model: model, size: 13)
                        Text(model.name)
                        if visible, let primary = quota.primary, !primary.group.isEmpty {
                            Text(primary.group).foregroundStyle(secondaryText)
                        }
                        Spacer()
                        if visible {
                            Text(quota.issue ?? quota.label)
                                .monospacedDigit()
                                .foregroundStyle(secondaryText)
                        }
                    }
                }
                .toggleStyle(.switch)
                .accessibilityLabel("Enable \(model.name)")
                .controlSize(.small)
                if model == .custom && visible {
                    TextField("Executable path (prints JSON)", text: $state.customCommand)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                        .onSubmit { state.feed.refresh() }
                        .accessibilityLabel("Custom CLI executable path")
                }
            }
            Button { state.panelTab = .limits } label: {
                HStack {
                    Text("All limits and reset times")
                    Spacer()
                    Image(systemName: "chevron.right")
                }.frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(Press()).foregroundStyle(secondaryText)
            Divider()
            Text("Enabled CLIs may contact their providers to check limits. Opening Sessions reads local history and can show private text.")
                .foregroundStyle(secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 12))
    }

    private func refreshPicker(_ label: String, selection: Binding<RefreshInterval>) -> some View {
        HStack {
            Text(label).accessibilityHidden(true)
            Spacer()
            Picker(label, selection: selection) {
                ForEach(RefreshInterval.allCases, id: \.self) { interval in
                    Text(interval.title).tag(interval)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
        }
    }
}
