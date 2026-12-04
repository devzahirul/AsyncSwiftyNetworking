import SwiftUI

/// Generic Network ViewModel that works with any HTTPResponseDecodable type
/// Automatically fetches data from GenericNetworkService<T>
@MainActor
public final class GenericNetworkViewModel<T: HTTPResponseDecodable>: ObservableObject, DefaultInitializable {

    @Published public var data: T?
    @Published public var isLoading = false
    @Published public var error: NetworkError?

    private var service: GenericNetworkService<T>?
    private let loads = LoadSequence()
    private var container: DI = .shared

    /// Resolves its service from `DI.shared` on first load.
    public required init() {}

    /// Resolves its service from `container` on first load: a container of your own keeps
    /// registrations apart, for example in tests.
    public init(container: DI) {
        self.container = container
    }

    /// Initialize with a pre-configured service
    public init(service: GenericNetworkService<T>) {
        self.service = service
    }

    /// Set service dynamically (for parameterized endpoints)
    public func setService(_ service: GenericNetworkService<T>) {
        self.service = service
    }

    /// Loads the data, replacing any load in progress.
    ///
    /// The load in progress is cancelled, and only the newest load's result is published,
    /// whichever finishes first. Cancelling the calling task, for example when SwiftUI cancels a
    /// disappearing view's `.task`, cancels the load.
    public func load() async {
        // Show the spinner right away, before the load's own task gets to run.
        isLoading = true
        error = nil
        await loads.run { [weak self] ticket in
            await self?.performLoad(ticket)
        }
    }

    private func performLoad(_ ticket: LoadSequence.Ticket) async {
        // However this load ends (finished, failed or cancelled), stop showing the spinner,
        // unless a newer load has taken over.
        defer {
            if loads.isCurrent(ticket) {
                isLoading = false
            }
        }

        // Yield to let SwiftUI render loading state
        await Task.yield()
        guard !Task.isCancelled, loads.isCurrent(ticket) else { return }

        do {
            let resolvedService = try getService()
            let value = try await resolvedService.fetch()
            // A newer load has started since: its result, not this one, belongs on screen.
            guard loads.isCurrent(ticket) else { return }
            data = value
        } catch is CancellationError {
            // Ignored - user navigated away or called cancel()
        } catch NetworkError.cancelled {
            // Also a cancellation, not a failure to show the user
        } catch let networkError as NetworkError {
            if loads.isCurrent(ticket) {
                error = networkError
            }
        } catch {
            if loads.isCurrent(ticket) {
                self.error = .underlying(error.localizedDescription)
            }
        }
    }

    /// Starts a load without waiting for it. It replaces any load in progress.
    public func loadWithTask() {
        Task { await load() }
    }

    /// Cancel the current load operation
    public func cancel() {
        loads.cancel()
        isLoading = false
    }

    /// Refresh data (cancels existing load first)
    public func refresh() async {
        cancel()
        await load()
    }

    private func getService() throws -> GenericNetworkService<T> {
        if let existingService = service {
            return existingService
        }

        let resolved: GenericNetworkService<T>
        do {
            resolved = try container.resolveOrThrow(GenericNetworkService<T>.self)
        } catch let error as DIError {
            throw NetworkError.underlying(error.description)
        }

        service = resolved
        return resolved
    }
}

// MARK: - List ViewModel

/// Generic Network ViewModel for lists
@MainActor
public final class GenericListViewModel<T: Decodable>: ObservableObject, DefaultInitializable {

    @Published public var items: [T] = []
    @Published public var isLoading = false
    @Published public var error: NetworkError?

    private var service: GenericListService<T>?
    private let loads = LoadSequence()
    private var container: DI = .shared

    /// Resolves its service from `DI.shared` on first load.
    public required init() {}

    /// Resolves its service from `container` on first load: a container of your own keeps
    /// registrations apart, for example in tests.
    public init(container: DI) {
        self.container = container
    }

    public init(service: GenericListService<T>) {
        self.service = service
    }

    /// Set service dynamically (for parameterized endpoints)
    public func setService(_ service: GenericListService<T>) {
        self.service = service
    }

    /// Loads the data, replacing any load in progress.
    ///
    /// The load in progress is cancelled, and only the newest load's result is published,
    /// whichever finishes first. Cancelling the calling task, for example when SwiftUI cancels a
    /// disappearing view's `.task`, cancels the load.
    public func load() async {
        // Show the spinner right away, before the load's own task gets to run.
        isLoading = true
        error = nil
        await loads.run { [weak self] ticket in
            await self?.performLoad(ticket)
        }
    }

    private func performLoad(_ ticket: LoadSequence.Ticket) async {
        // However this load ends (finished, failed or cancelled), stop showing the spinner,
        // unless a newer load has taken over.
        defer {
            if loads.isCurrent(ticket) {
                isLoading = false
            }
        }

        // Yield to let SwiftUI render loading state
        await Task.yield()
        guard !Task.isCancelled, loads.isCurrent(ticket) else { return }

        do {
            let resolvedService = try getService()
            let value = try await resolvedService.fetch()
            // A newer load has started since: its result, not this one, belongs on screen.
            guard loads.isCurrent(ticket) else { return }
            items = value
        } catch is CancellationError {
            // Ignored - user navigated away or called cancel()
        } catch NetworkError.cancelled {
            // Also a cancellation, not a failure to show the user
        } catch let networkError as NetworkError {
            if loads.isCurrent(ticket) {
                error = networkError
            }
        } catch {
            if loads.isCurrent(ticket) {
                self.error = .underlying(error.localizedDescription)
            }
        }
    }

    /// Starts a load without waiting for it. It replaces any load in progress.
    public func loadWithTask() {
        Task { await load() }
    }

    /// Cancel the current load operation
    public func cancel() {
        loads.cancel()
        isLoading = false
    }

    /// Refresh data (cancels existing load first)
    public func refresh() async {
        cancel()
        await load()
    }

    private func getService() throws -> GenericListService<T> {
        if let existingService = service {
            return existingService
        }

        let resolved: GenericListService<T>
        do {
            resolved = try container.resolveOrThrow(GenericListService<T>.self)
        } catch let error as DIError {
            throw NetworkError.underlying(error.description)
        }

        service = resolved
        return resolved
    }
}
