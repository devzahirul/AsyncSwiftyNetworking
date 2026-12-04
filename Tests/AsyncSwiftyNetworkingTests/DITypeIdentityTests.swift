import Testing
import Foundation
@testable import AsyncSwiftyNetworking

/// Two types with the same name in different scopes, like `Profile` in two modules.
private enum Feed { struct Profile { let source = "feed" } }
private enum Account { struct Profile { let source = "account" } }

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
}
