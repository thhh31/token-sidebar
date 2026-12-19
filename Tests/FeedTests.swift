import Foundation
import Testing
import os
@testable import TokenSidebar

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !condition() {
        try #require(ContinuousClock.now < deadline, "Timed out waiting for a test reader")
        try await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor @Test func onlyEnabledProvidersRunAndKeepResults() async throws {
    let calls = OSAllocatedUnfairLock(initialState: [Provider]())
    let feed = QuotaFeed(interval: 600) { provider in
        calls.withLock { $0.append(provider) }
        return Quota(issue: provider.name)
    }
    defer { feed.stop() }

    feed.setProviders([])
    feed.refresh()
    #expect(!feed.canRefresh)
    #expect(feed.checkedAt == nil)

    feed.setProviders([.codex])
    feed.refresh() // An in-flight check must not start a duplicate.
    try await waitUntil { !feed.scanning }
    #expect(feed.limits[.codex]?.issue == "Codex")
    #expect(feed.checkedAt != nil)

    feed.setProviders([.claude])
    #expect(feed.limits[.codex] == nil)
    try await waitUntil { !feed.scanning }
    feed.refresh()
    try await waitUntil { !feed.scanning }
    #expect(calls.withLock { $0 } == [.codex, .claude, .claude])

    feed.setProviders([])
    #expect(feed.limits.isEmpty)
    #expect(!feed.canRefresh)
    #expect(feed.checkedAt == nil)
}

@MainActor @Test func disablingOneReaderCancelsOnlyItsRequest() async throws {
    let started = OSAllocatedUnfairLock(initialState: false)
    let cancelled = OSAllocatedUnfairLock(initialState: false)
    let feed = QuotaFeed(interval: 600) { provider in
        if provider == .codex {
            started.withLock { $0 = true }
            let deadline = ContinuousClock.now + .seconds(3)
            while !Task.isCancelled && ContinuousClock.now < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
            cancelled.withLock { $0 = Task.isCancelled }
        }
        return Quota(issue: provider.name)
    }
    defer { feed.stop() }

    feed.setProviders([.codex, .claude])
    try await waitUntil { started.withLock { $0 } && feed.limits[.claude] != nil }
    feed.setProviders([.claude])
    try await waitUntil { cancelled.withLock { $0 } }
    #expect(feed.canRefresh)
    #expect(feed.limits[.claude]?.issue == "Claude Code")
    #expect(feed.limits[.codex] == nil)
}

@MainActor @Test func shorterIntervalReschedulesThePendingCheck() async throws {
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let feed = QuotaFeed(interval: 600) { _ in
        calls.withLock { $0 += 1 }
        return Quota()
    }
    defer { feed.stop() }
    feed.setProviders([.codex])
    try await waitUntil { !feed.scanning }
    #expect(calls.withLock { $0 } == 1)

    feed.interval = 0.05
    try await waitUntil { calls.withLock { $0 } >= 2 }
}
