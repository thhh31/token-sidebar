import Foundation
import Observation

/// Owns the requests for the enabled providers. The panel can collapse without
/// stopping the feed, but disabling a provider cancels that provider's request.
@Observable @MainActor
final class QuotaFeed {
    typealias Reader = @Sendable (Provider) -> Quota

    private(set) var limits = [Provider: Quota]()
    private(set) var checkedAt: Date?
    private var requests = [Provider: Task<Void, Never>]()
    var scanning: Bool { !requests.isEmpty }
    var canRefresh: Bool { !providers.isEmpty && !scanning }
    var interval: TimeInterval {
        didSet { schedule() }
    }

    private var providers = [Provider]()
    private let read: Reader
    @ObservationIgnored private var timer: Task<Void, Never>?

    init(interval: TimeInterval, read: @escaping Reader = QuotaCLI.read) {
        self.interval = interval
        self.read = read
    }

    func setProviders(_ selection: [Provider]) {
        for provider in providers where !selection.contains(provider) {
            requests.removeValue(forKey: provider)?.cancel()
            limits[provider] = nil
        }
        let added = selection.filter { !providers.contains($0) }
        providers = selection
        if providers.isEmpty { checkedAt = nil }
        request(added)
    }

    func refresh() {
        guard canRefresh else { return }
        request(providers)
    }

    private func request(_ batch: [Provider]) {
        for provider in batch {
            // The CLI uses blocking pipe reads. Keep those off the main actor.
            requests[provider] = Task.detached(priority: .utility) { [weak self, read] in
                guard !Task.isCancelled else { return }
                let quota = read(provider)
                await self?.receive(quota, for: provider)
            }
        }
        schedule()
    }

    private func receive(_ quota: Quota, for provider: Provider) {
        // Even a CLI that ignores cancellation must not restore a disabled ring
        // or overwrite a later request after a quick off/on toggle.
        guard !Task.isCancelled else { return }
        requests[provider] = nil
        limits[provider] = quota
        checkedAt = .now
        schedule()
    }

    private func schedule() {
        timer?.cancel()
        timer = nil
        guard canRefresh, let checkedAt else { return }
        let regularCheck = checkedAt.addingTimeInterval(interval)
        let nextReset = limits.values.flatMap(\.windows).compactMap(\.reset)
            .filter { $0 > checkedAt }.min()
        let deadline = min(regularCheck, nextReset?.addingTimeInterval(2) ?? regularCheck)
        let delay = max(0, deadline.timeIntervalSinceNow)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    func stop() {
        setProviders([])
    }
}
