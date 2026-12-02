import Foundation

/// Runs a view model's loads so that only the newest one counts (issue #59).
///
/// - Starting a load cancels the one in progress, so its request stops using the network.
/// - A load checks `isCurrent(_:)` before publishing anything, so a load that finishes late
///   can never replace a newer load's result, whichever finishes first.
/// - Cancelling the task that called `run(_:)` (for example, SwiftUI cancelling a view's
///   `.task` when the view disappears) cancels the load.
@MainActor
final class LoadSequence {

    /// Identifies one load.
    struct Ticket: Equatable, Sendable {
        fileprivate let id: UInt64
    }

    private var current = Ticket(id: 0)
    private var running: Task<Void, Never>?

    nonisolated init() {}

    /// Cancels the running load, then runs `operation` and returns when it finishes.
    func run(_ operation: @escaping @MainActor @Sendable (Ticket) async -> Void) async {
        let ticket = Ticket(id: current.id &+ 1)
        current = ticket
        running?.cancel()

        let task = Task { await operation(ticket) }
        running = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if current == ticket {
            running = nil
        }
    }

    /// Whether `ticket` belongs to the newest load, so its result may be published.
    func isCurrent(_ ticket: Ticket) -> Bool {
        ticket == current
    }

    /// Cancels the running load, and makes sure nothing it finishes is published.
    func cancel() {
        current = Ticket(id: current.id &+ 1)
        running?.cancel()
        running = nil
    }

    deinit {
        running?.cancel()
    }
}
