import Testing
import Foundation
@testable import AsyncSwiftyNetworking

// MARK: - Throwing resolution (#90)

/// Two types with the same name in different scopes, like `Profile` in two modules (#98).
/// At file scope, so they're nested only one level deep.
private enum ModuleA { struct Profile {} }
private enum ModuleB { struct Profile {} }

@Suite("DI resolution errors")
struct DIResolutionErrorTests {

    private final class Leaf {}
    private final class Middle {
        let leaf: Leaf
        init(leaf: Leaf) { self.leaf = leaf }
    }
    private final class First {
        init(second: Second) {}
    }
    private final class Second {
        init(first: First) {}
    }
    private struct FactoryFailure: Error, Equatable {}

    @Test("A type that isn't registered is an error, not a crash")
    func notRegistered() {
        let container = DI()

        #expect(throws: DIError.notRegistered(type: "Leaf")) {
            try container.resolveOrThrow(Leaf.self)
        }
        #expect(container.tryResolve(Leaf.self) == nil)
    }

    @Test("A missing dependency of a registered type names the dependency")
    func missingDependency() {
        let container = DI()
        container.register(Middle.self) { Middle(leaf: try container.resolveOrThrow(Leaf.self)) }

        #expect(throws: DIError.notRegistered(type: "Leaf")) {
            try container.resolveOrThrow(Middle.self)
        }
    }

    @Test("A dependency cycle is an error that shows the path")
    func circularDependency() {
        let container = DI()
        container.register(First.self) { First(second: try container.resolveOrThrow(Second.self)) }
        container.register(Second.self) { Second(first: try container.resolveOrThrow(First.self)) }

        #expect(throws: DIError.circularDependency(path: ["First", "Second", "First"])) {
            try container.resolveOrThrow(First.self)
        }
        // The failed attempt leaves nothing behind: an unrelated type still resolves.
        container.register(Leaf.self) { Leaf() }
        #expect((try? container.resolveOrThrow(Leaf.self)) != nil)
    }

    @Test("An error thrown by a factory reaches the caller")
    func factoryErrorPropagates() {
        let container = DI()
        container.register(Leaf.self) { throw FactoryFailure() }

        #expect(throws: FactoryFailure()) {
            try container.resolveOrThrow(Leaf.self)
        }
    }

    @Test("Registered types resolve as before")
    func registeredTypesResolve() throws {
        let container = DI()
        let leaf = Leaf()
        container.registerSingleton(Leaf.self, instance: leaf)
        container.register(Middle.self) { Middle(leaf: container.resolve(Leaf.self)) }

        #expect(try container.resolveOrThrow(Middle.self).leaf === leaf)
        #expect(container.resolve(Middle.self).leaf === leaf)
        #expect(container.tryResolve(Middle.self)?.leaf === leaf)
    }

    @Test("A different type with the same name doesn't resolve as the requested type")
    func sameNameDifferentType() {
        let container = DI()
        container.register(ModuleA.Profile.self) { ModuleA.Profile() }

        // Registrations are keyed by type, not name (#98), so ModuleB.Profile isn't registered;
        // the error names it without its scope.
        #expect(throws: DIError.notRegistered(type: "Profile")) {
            try container.resolveOrThrow(ModuleB.Profile.self)
        }
        #expect((try? container.resolveOrThrow(ModuleA.Profile.self)) != nil)
    }

    @Test("Errors explain what to do")
    func descriptions() {
        let notRegistered = DIError.notRegistered(type: "Leaf")
        let cycle = DIError.circularDependency(path: ["A", "B", "A"])
        #expect(notRegistered.description
            == "Leaf isn't registered in the DI container. Register it in DI.configure { ... } first.")
        #expect(cycle.description
            == "Circular dependency in the DI container: A -> B -> A")
        #expect(notRegistered.errorDescription == notRegistered.description)
        #expect(cycle.errorDescription == cycle.description)
    }
}
