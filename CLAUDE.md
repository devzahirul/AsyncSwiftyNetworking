# CLAUDE.md

Rules for AI agents working in this repository. People should start with
[CONTRIBUTING.md](CONTRIBUTING.md), which has the build, test and release commands.

## What this is

AsyncSwiftyNetworking is a Swift package, not an app: one library target with no third-party
dependencies, plus an example app in `Examples/`. It handles access tokens, refresh and request
logging, and other people's apps depend on its public API.

- Tools version: Swift 5.9, in Swift 5 language mode. Platforms: iOS 15, macOS 12, tvOS 15,
  watchOS 8, visionOS 1.
- `Sources/AsyncSwiftyNetworking/`: the client at the top level, `Core/` (interceptors, retries,
  token storage, logging), `DI/` (container, services, view models, SwiftUI views) and `Auth/`
  (deprecated, removed in 3.0; don't extend it).
- `Tests/AsyncSwiftyNetworkingTests/`: Swift Testing and XCTest. `Tests/iOSTestHost/` is the host
  app CI uses for the Keychain tests.

Priorities, in order: correctness, reliability, maintainability, performance, security,
scalability, accessibility, developer experience. Never trade security away for one of the others.

## Workflow

1. **Discover.** Read the code, its tests and the linked issue before changing anything. An issue
   may already be partly fixed; check it against the current source.
2. **Design.** For a significant decision, compare alternatives and test assumptions. Record it in
   `docs/adr/NNNN-title.md`: context, problem, alternatives, decision, trade-offs, consequences.
3. **Red.** Write the test first, run it, and check that it fails for the intended reason.
4. **Green.** Write the smallest correct implementation.
5. **Refactor.** Tidy up with the tests passing. Review cancellation, actor isolation, retain
   cycles and task lifetime.
6. **Validate.** Run the checks in CONTRIBUTING.md that this machine can run.
7. **Report.** Say what changed, which commands ran, their real results, and what's left.

## Never

- Claim a check passed without running it. If something can't run here, report it as **BLOCKED**
  with the reason.
- Skip, disable or weaken a test or a CI check to get green.
- Commit, push, open a pull request, merge or release unless the maintainer asked for it.
- Commit directly to `main`, or force-push a branch someone else uses.
- Merge while a required check is red, missing or still running.
- Commit secrets, or print them in logs.
- Discard changes you didn't make.
- Add a dependency without the maintainer's agreement. Prefer Apple's frameworks.

## Code

- **Public API.** Stay source-compatible within a major version: add, and deprecate before
  removing. Adding a defaulted parameter to a public function breaks references to it, so add an
  overload and keep the old signature. CI compares the API with the base branch.
- **Errors.** Don't swallow errors. Avoid force unwraps, `try!` and `as!`. Keep what users see
  (`userMessage`) separate from technical detail.
- **Concurrency.** Prefer structured concurrency, and propagate cancellation. Don't block a thread
  in `async` code. New `@unchecked Sendable` needs a lock or queue guarding its mutable state and
  a comment saying so. The count of Swift 6 diagnostics may only go down.
- **State.** Inject dependencies rather than reaching for a new singleton or global.
- **SwiftUI.** Keep logic out of view bodies, so it can be tested. Cover the loading, empty, error
  and content states. Support VoiceOver and Dynamic Type.
- **Credentials.** Never send a token to a host it isn't meant for, over plain HTTP (except to
  localhost), or into a log, an error message or a cache. Never disable TLS checks.
- **Performance.** Measure before optimizing.

## Tests

- In-scope code needs 100% line coverage, but coverage isn't the goal: assert behaviour, including
  failures, edge cases and races.
- Every bug fix comes with a test that fails without it.
- Tests must be deterministic and independent of order. Don't use sleeps to coordinate work;
  inject the clock, the delay or the dependency.
- Never call a production service. Use the mocks in `Tests/AsyncSwiftyNetworkingTests/Mocks/`.
- Give tests that need DI their own `DI()` container. Tests that must use `DI.shared` or other
  shared state have to restore it.

## CI and pull requests

- **CI passed** is the check that must be green. "The job was not acquired by Runner" means the
  job never ran: re-run it, and don't count it as a pass.
- Pin actions to a full commit SHA, and verify downloaded tools by checksum. Give workflows the
  least permissions they need.
- Fill in the pull request template, and add a CHANGELOG line for anything users will notice.
- Never release without the maintainer's explicit approval.

## Done means

The acceptance criteria are met, the tests came first and pass, CI is green, the public API is
unchanged or additive, concurrency and security were reviewed, and the docs match the behaviour.
