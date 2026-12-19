import SwiftUI

/// Run with the cursor away from the screen edge in an unlocked session.
/// Query only the test panel's hit surface, without sending input to other apps.
@main
struct WindowChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let domain = "TokenSidebar.WindowChecks.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: domain) else { fatalError("Missing test defaults") }
        let overlay = Overlay(defaults: defaults, readQuota: { _ in Quota() })
        assert(overlay.visibleProviders == Provider.defaultVisible)
        assert(Provider.allCases.allSatisfy { Artwork.provider($0) != nil })
        assert(Artwork.menuBarImage?.isTemplate == true)
        assert(overlay.openRefreshInterval == .oneMinute)
        assert(overlay.collapsedRefreshInterval == .twoMinutes)
        // Older preferences can contain the retired ID. Keep the remaining
        // providers' numeric IDs stable when loading those preferences.
        defaults.set([2], forKey: "hiddenProviders")
        assert(Overlay(defaults: defaults).visibleProviders == Provider.defaultVisible)
        defaults.set([2, 3], forKey: "hiddenProviders")
        assert(Overlay(defaults: defaults).visibleProviders == [.codex, .claude])
        defaults.removeObject(forKey: "hiddenProviders")
        defaults.set(300, forKey: "refreshInterval")
        let migrated = Overlay(defaults: defaults)
        assert(migrated.openRefreshInterval == .fiveMinutes && migrated.collapsedRefreshInterval == .fiveMinutes)
        overlay.start()
        guard let panel = app.windows.first(where: { $0.title == "Token Sidebar" }) else {
            fatalError("Missing sidebar")
        }
        func hit(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let point = CGPoint(x: panel.frame.maxX - x, y: panel.frame.midY - y)
            return NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == panel.windowNumber
        }
        Task { @MainActor in
            try await Task.sleep(for: .milliseconds(500))
            guard panel.occlusionState.contains(.visible) else {
                defaults.removePersistentDomain(forName: domain)
                FileHandle.standardError.write(Data("The test panel is obscured. Unlock the desktop and clear the right edge.\n".utf8))
                exit(1)
            }
            assert(overlay.activeRefreshInterval == .oneMinute)
            assert(!panel.isKeyWindow && hit(30, 98) && hit(6, 0) && !hit(125, 98))
            overlay.pin(.antigravity)
            try await Task.sleep(for: .milliseconds(500))
            assert(!panel.isKeyWindow && hit(125, 98) && !hit(125, -98))
            overlay.pin(.antigravity)
            try await Task.sleep(for: .milliseconds(950))
            assert(overlay.stage == .tab && hit(6, 0) && !hit(30, 98))
            assert(overlay.activeRefreshInterval == .twoMinutes)
            overlay.showSettings()
            try await Task.sleep(for: .milliseconds(410))
            assert(overlay.stage == .settings && hit(250, -90))
            assert(overlay.activeRefreshInterval == .oneMinute)
            try await Task.sleep(for: .milliseconds(620))
            assert(overlay.stage == .tab && !hit(250, -90))
            for model in Provider.allCases where model != .antigravity {
                overlay.setProvider(model, visible: false)
            }
            assert(Overlay(defaults: defaults).visibleProviders == [.antigravity])
            overlay.reveal()
            try await Task.sleep(for: .milliseconds(500))
            assert(hit(30, 0) && hit(30, 81) && !hit(30, -98))
            overlay.pin(.antigravity)
            try await Task.sleep(for: .milliseconds(500))
            assert(hit(125, 0) && !hit(125, 98))
            overlay.setProvider(.antigravity, visible: false)
            try await Task.sleep(for: .milliseconds(500))
            assert(overlay.pinned == nil && overlay.selection == nil && !hit(125, 0))
            assert(Overlay(defaults: defaults).visibleProviders.isEmpty)
            overlay.setProvider(.antigravity, visible: true)
            overlay.setProvider(.codex, visible: true)
            assert(Overlay(defaults: defaults).visibleProviders == [.codex, .antigravity])
            overlay.openRefreshInterval = .thirtySeconds
            let partiallyConfigured = Overlay(defaults: defaults)
            assert(partiallyConfigured.openRefreshInterval == .thirtySeconds)
            assert(partiallyConfigured.collapsedRefreshInterval == .fiveMinutes)
            overlay.collapsedRefreshInterval = .tenMinutes
            let reloaded = Overlay(defaults: defaults)
            assert(reloaded.openRefreshInterval == .thirtySeconds)
            assert(reloaded.collapsedRefreshInterval == .tenMinutes)
            defaults.removePersistentDomain(forName: domain)
            print("Panel hit testing, auto-hide, provider selection and refresh interval persistence passed.")
            app.terminate(nil)
        }
        app.run()
    }
}
