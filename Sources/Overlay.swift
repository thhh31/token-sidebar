import SwiftUI
import os

enum RefreshInterval: Int, CaseIterable {
    case thirtySeconds = 30
    case oneMinute = 60
    case twoMinutes = 120
    case fiveMinutes = 300
    case tenMinutes = 600

    var title: String {
        switch self {
        case .thirtySeconds: "30 seconds"
        case .oneMinute: "1 minute"
        case .twoMinutes: "2 minutes"
        case .fiveMinutes: "5 minutes"
        case .tenMinutes: "10 minutes"
        }
    }

    var seconds: TimeInterval { TimeInterval(rawValue) }
}

@MainActor
private final class TrackingHost<Content: View>: NSHostingView<Content> {
    var track: (() -> Void)?
    private var regions = [NSTrackingArea]()
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Separate enter/exit boundaries also work when another app owns keyboard focus.
    func setRegions(_ rects: [CGRect], canvasHeight: CGFloat) {
        for region in regions { removeTrackingArea(region) }
        regions = rects.map { rect in
            let local = isFlipped ? CGRect(x: rect.minX, y: canvasHeight - rect.maxY,
                                           width: rect.width, height: rect.height) : rect
            var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .activeAlways]
            if let window, rect.contains(window.mouseLocationOutsideOfEventStream) {
                options.insert(.assumeInside)
            }
            let area = NSTrackingArea(rect: local, options: options, owner: self, userInfo: nil)
            addTrackingArea(area)
            return area
        }
    }
    override func mouseEntered(with event: NSEvent) { track?() }
    override func mouseExited(with event: NSEvent) { track?() }
    override func mouseMoved(with event: NSEvent) { track?() }
}

private final class Panel: NSPanel {
    var edit = false
    var onKeyboard: (() -> Void)?
    var escape: (() -> Void)?
    override var canBecomeKey: Bool { edit }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            onKeyboard?()
            if event.keyCode == 53 { escape?(); return }
        }
        super.sendEvent(event)
    }
}

@Observable @MainActor
final class Overlay: NSObject {
    private(set) var stage = Stage.tab {
        didSet {
            guard stage != oldValue else { return }
            updateRegions()
            feed.interval = activeRefreshInterval.seconds
        }
    }
    private(set) var hidden = false
    private(set) var selection: Provider? {
        didSet { if selection != oldValue { updateRegions() } }
    }
    private(set) var pinned: Provider?
    private(set) var visibleProviders: [Provider]
    let feed: QuotaFeed
    func quota(_ model: Provider) -> Quota { feed.limits[model] ?? Quota() }
    var openRefreshInterval: RefreshInterval {
        didSet {
            guard openRefreshInterval != oldValue else { return }
            defaults.set(openRefreshInterval.rawValue, forKey: Self.openRefreshIntervalKey)
            if stage != .tab { feed.interval = activeRefreshInterval.seconds }
        }
    }
    var collapsedRefreshInterval: RefreshInterval {
        didSet {
            guard collapsedRefreshInterval != oldValue else { return }
            defaults.set(collapsedRefreshInterval.rawValue, forKey: Self.collapsedRefreshIntervalKey)
            if stage == .tab { feed.interval = activeRefreshInterval.seconds }
        }
    }
    var activeRefreshInterval: RefreshInterval {
        stage == .tab ? collapsedRefreshInterval : openRefreshInterval
    }
    var panelTab = PanelTab.sidebar
    var customCommand: String {
        didSet {
            guard customCommand != oldValue else { return }
            let value = customCommand
            defaults.set(value, forKey: QuotaCLI.customCommandKey)
            customCommandLock.withLock { $0 = value }
        }
    }

    private static let enabledProvidersKey = "enabledProviders"
    private static let hiddenProvidersKey = "hiddenProviders"
    private static let openRefreshIntervalKey = "openRefreshInterval"
    private static let collapsedRefreshIntervalKey = "collapsedRefreshInterval"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let customCommandLock: OSAllocatedUnfairLock<String>
    @ObservationIgnored private let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var keyboard = false

    init(defaults: UserDefaults = .standard, readQuota: QuotaFeed.Reader? = nil) {
        self.defaults = defaults
        if let enabled = defaults.array(forKey: Self.enabledProvidersKey) as? [Int] {
            visibleProviders = Provider.allCases.filter { enabled.contains($0.rawValue) }
        } else {
            let hidden = defaults.array(forKey: Self.hiddenProvidersKey) as? [Int] ?? []
            visibleProviders = Provider.defaultVisible.filter { !hidden.contains($0.rawValue) }
        }
        let initialCustom = defaults.string(forKey: QuotaCLI.customCommandKey) ?? ""
        customCommand = initialCustom
        let lock = OSAllocatedUnfairLock(initialState: initialCustom)
        customCommandLock = lock
        let previous = RefreshInterval(rawValue: defaults.integer(forKey: "refreshInterval"))
        openRefreshInterval = RefreshInterval(rawValue: defaults.integer(forKey: Self.openRefreshIntervalKey))
            ?? previous ?? .oneMinute
        let collapsed = RefreshInterval(rawValue: defaults.integer(forKey: Self.collapsedRefreshIntervalKey))
            ?? previous ?? .twoMinutes
        collapsedRefreshInterval = collapsed
        let reader: QuotaFeed.Reader = readQuota ?? { provider in
            QuotaCLI.read(provider, customCommand: lock.withLock { $0 })
        }
        feed = QuotaFeed(interval: collapsed.seconds, read: reader)
        super.init()
    }

    func setProvider(_ model: Provider, visible: Bool) {
        guard visible != visibleProviders.contains(model) else { return }
        visibleProviders = Provider.allCases.filter {
            $0 == model ? visible : visibleProviders.contains($0)
        }
        if !visible {
            if pinned == model { pinned = nil }
            if selection == model { selection = nil }
        }
        defaults.set(visibleProviders.map(\.rawValue), forKey: Self.enabledProvidersKey)
        defaults.set(Provider.allCases.filter { !visibleProviders.contains($0) }.map(\.rawValue),
                     forKey: Self.hiddenProvidersKey)
        feed.setProviders(visibleProviders)
        position()
        updateRegions()
    }

    func start() {
        feed.setProviders(visibleProviders)
        makePanel()
        position()
        panel.orderFrontRegardless()
        let center = NotificationCenter.default
        for name in [NSApplication.didChangeScreenParametersNotification, .NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
            center.addObserver(self, selector: #selector(refresh), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
                                                        name: NSWorkspace.didWakeNotification, object: nil)
        reveal()
    }

    private func makePanel() {
        panel.title = "Token Sidebar"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenNone]
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.escape = { [weak self] in self?.close() }
        panel.onKeyboard = { [weak self] in self?.keyboard = true }
        let host = TrackingHost(rootView: SidebarSurface(state: self))
        host.sizingOptions = []
        host.track = { [weak self] in self?.track() }
        panel.contentView = host
        updateRegions()
    }

    private func updateRegions() {
        let host = panel.contentView as? TrackingHost<SidebarSurface>
        let canvas = Layout.canvas(for: visibleProviders.count)
        host?.setRegions(Pointer.regions(stage: stage, selected: selection, providers: visibleProviders).map { $0.1 },
                         canvasHeight: canvas.height)
    }

    @objc private func refresh() {
        feed.refresh()
        position()
    }

    private func position() {
        guard let screen = NSScreen.screens.first else { return }
        let frame = screen.visibleFrame
        let canvas = Layout.canvas(for: visibleProviders.count)
        let mid = frame.midY.rounded()
        let rect = CGRect(x: frame.maxX - canvas.width, y: mid - canvas.height / 2,
                          width: canvas.width, height: canvas.height)
        panel.setFrame(rect, display: true)
    }

    private func after(_ milliseconds: Int, _ action: @escaping (Overlay) -> Void) {
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(milliseconds)) } catch { return }
            guard let self else { return }
            self.timer = nil
            action(self)
        }
    }

    private var pointer: Pointer {
        Pointer.hit(panel.mouseLocationOutsideOfEventStream, stage: stage, selected: selection, providers: visibleProviders)
    }

    private func track() {
        guard !hidden else { return }
        let target = pointer
        if target == .outside {
            if stage == .tab { timer?.cancel(); timer = nil }
            else if timer == nil { after(stage == .settings ? 500 : 250) { $0.collapseIfOutside() } }
            return
        }
        if target == .tab {
            if timer == nil {
                after(120) { if $0.pointer == .tab { $0.reveal() } }
            }
            return
        }
        timer?.cancel()
        timer = nil
        guard stage == .strip, pinned == nil else { return }
        switch target {
        case .ring(let model) where selection != model: selection = model
        case .gear where selection != nil: selection = nil
        default: break
        }
    }

    private func collapseIfOutside() {
        guard !hidden, pinned == nil, stage != .tab else { return }
        if stage == .settings && keyboard { return }
        if pointer == .outside { collapse() }
    }

    func reveal() {
        if stage == .settings { return }
        hidden = false
        stage = .strip
        position()
        if !panel.isVisible { panel.orderFrontRegardless() }
        after(3000) { $0.collapseIfOutside() }
    }

    private func collapse() {
        timer?.cancel()
        pinned = nil
        selection = nil
        stage = .tab
        timer = nil
        if panel.isKeyWindow {
            panel.makeFirstResponder(nil)
            panel.resignKey()
        }
        panel.edit = false
        if hidden { panel.orderOut(nil) }
    }

    func toggleHidden() {
        if hidden { reveal(); return }
        hidden = true
        collapse()
    }

    func pin(_ model: Provider) {
        guard stage != .settings, visibleProviders.contains(model) else { return }
        reveal()
        pinned = pinned == model ? nil : model
        selection = model
        if pinned == nil { after(300) { $0.collapseIfOutside() } }
    }

    func toggleSettings() {
        if stage == .settings { close() } else { showSettings() }
    }

    func showSettings(fromMenu: Bool = false, tab: PanelTab = .sidebar) {
        timer?.cancel()
        if stage != .settings {
            hidden = false
            pinned = nil
            selection = nil
            stage = .settings
            position()
            panel.edit = true
        }
        panelTab = tab
        keyboard = fromMenu
        timer = nil
        panel.makeKeyAndOrderFront(nil)
        if !fromMenu { after(500) { $0.collapseIfOutside() } }
    }

    func close() {
        collapse()
    }
}
