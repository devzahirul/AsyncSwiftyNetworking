import Combine
import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Two types with the same name in different scopes, like `Profile` in two modules.
private enum Feed {
    struct Profile { let source = "feed" }
    final class ProfileVM: ObservableObject {}
}
private enum Account {
    struct Profile { let source = "account" }
    final class ProfileVM: ObservableObject {}
}

/// Regression tests for #98: the container keyed types by their bare name, so two different
/// types with the same name shared a registration.
@Suite("DI keeps same-named types apart")
struct DITypeIdentityTests {

    @Test("Factories for same-named types resolve independently")
    func factoriesAreIndependent() throws {
        let container = DI()
        container.register(Feed.Profile.self) { Feed.Profile() }
        container.register(Account.Profile.self) { Account.Profile() }

        #expect(try container.resolveOrThrow(Feed.Profile.self).source == "feed")
        #expect(try container.resolveOrThrow(Account.Profile.self).source == "account")
        #expect(container.tryResolve(Feed.Profile.self)?.source == "feed")
        #expect(container.resolve(Account.Profile.self).source == "account")
    }

    @Test("Singletons for same-named types resolve independently")
    func singletonsAreIndependent() {
        let container = DI()
        container.registerSingleton(Account.Profile.self, instance: Account.Profile())
        container.registerSingleton(Feed.Profile.self, instance: Feed.Profile())

        #expect(container.tryResolve(Feed.Profile.self)?.source == "feed")
        #expect(container.tryResolve(Account.Profile.self)?.source == "account")
    }

    @Test("Registering one doesn't make the other look registered")
    func otherStaysUnregistered() {
        let container = DI()
        container.register(Feed.Profile.self) { Feed.Profile() }

        #expect(container.tryResolve(Account.Profile.self) == nil)
        // Errors still name the type, without its scope.
        #expect(throws: DIError.notRegistered(type: "Profile")) {
            try container.resolveOrThrow(Account.Profile.self)
        }
    }

    @Test("A cycle between same-named types isn't reported where there's none")
    func noFalseCycle() throws {
        let container = DI()
        container.register(Feed.Profile.self) { Feed.Profile() }
        // Account.Profile's factory resolves Feed.Profile: different types, so no cycle.
        container.register(Account.Profile.self) {
            _ = try container.resolveOrThrow(Feed.Profile.self)
            return Account.Profile()
        }

        #expect(try container.resolveOrThrow(Account.Profile.self).source == "account")
    }

    @Test("Same-named ViewModels stay separate and clearViewModel(_:) removes only the exact type")
    func viewModelsAreIndependent() {
        final class FeedVM: ObservableObject {}
        let container = DI()
        let feed = container.viewModel(Feed.ProfileVM.self) { Feed.ProfileVM() }
        let account = container.viewModel(Account.ProfileVM.self) { Account.ProfileVM() }
        let other = container.viewModel(FeedVM.self) { FeedVM() }

        #expect(container.viewModel(Feed.ProfileVM.self) { Feed.ProfileVM() } === feed)
        #expect(container.viewModel(Account.ProfileVM.self) { Account.ProfileVM() } === account)

        container.clearViewModel(Feed.ProfileVM.self)

        #expect(container.viewModel(Feed.ProfileVM.self) { Feed.ProfileVM() } !== feed)
        #expect(container.viewModel(Account.ProfileVM.self) { Account.ProfileVM() } === account)
        #expect(container.viewModel(FeedVM.self) { FeedVM() } === other)
    }

    @Test("A ViewModel cached by type and one cached under the type's name are separate, and cleared by that name")
    func typeAndNameKeysAreSeparate() {
        let container = DI()
        let byType = container.viewModel(Feed.ProfileVM.self) { Feed.ProfileVM() }
        let byKey = container.viewModel(key: "ProfileVM") { Feed.ProfileVM() }
        #expect(byType !== byKey)

        container.clearViewModel(key: "ProfileVM")

        #expect(container.viewModel(Feed.ProfileVM.self) { Feed.ProfileVM() } !== byType)
        #expect(container.viewModel(key: "ProfileVM") { Feed.ProfileVM() } !== byKey)
    }
}
