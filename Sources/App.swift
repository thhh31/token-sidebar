import SwiftUI

@main
struct TokenSidebarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        MenuBarExtra {
            let overlay = delegate.overlay
            ForEach(overlay.visibleProviders) { model in
                let quota = overlay.quota(model)
                let group = quota.primary?.group ?? ""
                let scope = group.isEmpty ? "" : " · \(group)"
                Text("\(model.name)\(scope) · \(quota.label)")
            }
            Divider()
            Button(overlay.hidden ? "Show Sidebar" : "Hide Sidebar") { overlay.toggleHidden() }
            Menu("Pin Details") {
                ForEach(overlay.visibleProviders) { model in
                    Button { overlay.pin(model) } label: {
                        if overlay.pinned == model {
                            Label(model.name, systemImage: "checkmark")
                        } else { Text(model.name) }
                    }
                }
            }
            .disabled(overlay.stage == .settings || overlay.visibleProviders.isEmpty)
            Button("Refresh Limits") { overlay.feed.refresh() }.disabled(!overlay.feed.canRefresh)
            Button("Sessions…") { overlay.showSettings(fromMenu: true, tab: .sessions) }
            Button("Settings…") { overlay.showSettings(fromMenu: true) }.keyboardShortcut(",")
            Divider()
            Button("Quit Token Sidebar") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
        } label: {
            if let artwork = Artwork.menuBarImage {
                Image(nsImage: artwork).accessibilityLabel("Token Sidebar")
            } else {
                Image(systemName: "circle.dotted.circle").accessibilityLabel("Token Sidebar")
            }
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let overlay = Overlay()
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        overlay.start()
    }
    func applicationWillTerminate(_ notification: Notification) {
        overlay.feed.stop()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        overlay.reveal()
        return true
    }
}
