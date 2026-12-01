import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Tests for `LoadSequence`, which keeps the generic view models' loads in order (issue #59).
@MainActor
@Suite("Load sequence")
struct LoadSequenceTests {

    /// A load that waits up to 10 seconds, records whether it was cancelled, and reports its ticket.
    private func longLoad(
        started: TestSignal,
        cancelled: LockedBox<Bool>,
        ticket: LockedBox<LoadSequence.Ticket>? = nil
    ) -> @MainActor @Sendable (LoadSequence.Ticket) async -> Void {
        { current in
            ticket?.set(current)
            started.fire()
            do {
                try await Task.sleep(nanoseconds: 10_000_000_000)
            } catch {
                cancelled.set(true)
            }
        }
    }

    @Test("Starting a load cancels the one in progress")
    func newLoadCancelsRunningOne() async {
        let sequence = LoadSequence()
        let started = TestSignal()
        let cancelled = LockedBox<Bool>()

        let first = Task { await sequence.run(longLoad(started: started, cancelled: cancelled)) }
        await started.wait()
        await sequence.run { _ in }
        await first.value

        #expect(cancelled.value == true)
    }

    @Test("Only the newest load is current")
    func onlyNewestIsCurrent() async throws {
        let sequence = LoadSequence()
        let first = LockedBox<LoadSequence.Ticket>()
        let second = LockedBox<LoadSequence.Ticket>()

        await sequence.run { first.set($0) }
        await sequence.run { second.set($0) }

        #expect(!sequence.isCurrent(try #require(first.value)))
        #expect(sequence.isCurrent(try #require(second.value)))
    }

    @Test("cancel() stops the load, and nothing it finishes counts")
    func cancelStopsTheLoad() async throws {
        let sequence = LoadSequence()
        let started = TestSignal()
        let cancelled = LockedBox<Bool>()
        let ticket = LockedBox<LoadSequence.Ticket>()

        let load = Task { await sequence.run(longLoad(started: started, cancelled: cancelled, ticket: ticket)) }
        await started.wait()
        sequence.cancel()
        await load.value

        #expect(cancelled.value == true)
        #expect(!sequence.isCurrent(try #require(ticket.value)))
    }

    @Test("Cancelling the caller cancels the load, as SwiftUI's .task does on disappear")
    func callerCancellationReachesTheLoad() async {
        let sequence = LoadSequence()
        let started = TestSignal()
        let cancelled = LockedBox<Bool>()

        let caller = Task { await sequence.run(longLoad(started: started, cancelled: cancelled)) }
        await started.wait()
        caller.cancel()
        await caller.value

        #expect(cancelled.value == true)
    }
}
