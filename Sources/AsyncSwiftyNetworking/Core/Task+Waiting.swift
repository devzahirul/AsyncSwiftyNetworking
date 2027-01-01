import Foundation

extension Task where Failure == Never {
    /// Waits for the task's value, or until the *waiting* task is cancelled: then it returns `nil`
    /// at once, and this task goes on. `value` ignores the waiting task's cancellation.
    func valueUnlessCancelled() async -> Success? {
        // Iterating a stream ends when the iterating task is cancelled.
        let (values, continuation) = AsyncStream.makeStream(of: Success.self)
        Task<Void, Never> {
            continuation.yield(await value)
            continuation.finish()
        }
        var iterator = values.makeAsyncIterator()
        return await iterator.next()
    }
}
