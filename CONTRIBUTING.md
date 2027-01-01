# Contributing

Thanks for helping. This page covers building and testing locally, what CI checks, and how
releases work.

## Before you start

- **Bugs and features:** open an issue first, using the bug or feature form, so we can agree on
  the approach before you write code.
- **Security problems:** don't open a public issue. Use GitHub's private vulnerability reporting
  (**Security → Report a vulnerability**). [SECURITY.md](SECURITY.md) has the details.

## Building and testing

Requirements: Xcode 16.0 or later. The package supports iOS 15, macOS 12,
tvOS 15, watchOS 8 and visionOS 1.

```bash
swift build --build-tests
swift test
```

The test suite uses Swift Testing and XCTest. Some suites need the Keychain or SwiftUI and only
run on Apple platforms.

### Coverage

CI requires **100% line coverage** of in-scope code. To check locally (the `-Xllvm` flag makes
the coverage counters atomic, so tests running in parallel can't make a line that ran look unrun):

```bash
swift test --enable-code-coverage -Xswiftc -Xllvm -Xswiftc -instrprof-atomic-counter-update-all
BIN=$(swift build --show-bin-path)
xcrun llvm-cov export -format=lcov \
  -instr-profile "$BIN/codecov/default.profdata" \
  "$BIN/AsyncSwiftyNetworkingPackageTests.xctest/Contents/MacOS/AsyncSwiftyNetworkingPackageTests" \
  -ignore-filename-regex '(Tests|\.build)/' > coverage.lcov
python3 .github/scripts/coverage_gate.py coverage.lcov
```

The gate lists every in-scope line no test runs. Add a test for it. If a line truly can't run in
a test (for example a `fatalError` after a setup mistake), mark it with
`// coverage:ignore: <reason>`. Files left out entirely are listed, each with a reason, in
`.github/coverage/exclusions.txt`. Every exclusion needs a reason that reviewers can check.

### Strict concurrency

CI builds the library with `-strict-concurrency=complete` and counts, per file, the diagnostics
that would be errors in Swift 6 language mode. `.github/concurrency-baseline.txt` holds the counts
allowed today:

- a file with more than its count fails: fix the new diagnostic rather than raising the count;
- a file with fewer fails too, and the job summary prints the new baseline to commit, so the
  numbers only go down.

At zero, the package moves to Swift 6 language mode and the ratchet goes away. To check locally:

```bash
swift build --target AsyncSwiftyNetworking -Xswiftc -strict-concurrency=complete 2>&1 | tee build.log
python3 .github/scripts/concurrency_ratchet.py build.log
```

### SwiftLint

CI runs SwiftLint 0.65.1 in strict mode, so every warning fails the build:

```bash
swiftlint lint --strict
```

## Pull requests

- Link the issue the PR fixes.
- For a bug fix, add a test that fails without the fix and passes with it.
- Add a line to `CHANGELOG.md` under **Unreleased** for anything users will notice: **Fixed**,
  **Added**, **Changed** or **Deprecated**.
- Keep public API changes source-compatible within a major version. Add, don't change; deprecate
  before removing.
- One logical change per commit makes review easier.

### Public API compatibility

Every pull request compares the public API with its base branch
(`swift package diagnose-api-breaking-changes`), and fails if anything was removed or changed
incompatibly. Within a major version, add new API instead, and deprecate what should go.

For a change meant for the next major release, accept each reported break by adding its line,
exactly as the report prints it but without the emoji, to `.github/api-breakage-allowlist.txt`.
For example:

```
API breakage: func Client.remove(id:) has been removed
```

The file holds those lines and nothing else: the tool doesn't skip `#` lines, and one comment
makes every entry stop matching. Empty it again after the major release ships.

To run the check locally against `main`:

```bash
swift package diagnose-api-breaking-changes origin/main
```

## What CI runs

CI runs on pull requests and on pushes to `main`. A push to another branch runs nothing; use
**Actions → CI → Run workflow** to test a branch without a pull request.

| Job | Where |
|---|---|
| Tests, the coverage gate and the strict-concurrency ratchet | Oldest Xcode |
| Public API compared with the base branch (pull requests only) | Oldest Xcode |
| Tests with Thread Sanitizer | Newest Xcode |
| Builds for iOS, tvOS, watchOS and visionOS | Newest Xcode, one job |
| Tests on the iOS Simulator, in a host app so Keychain tests run | Newest Xcode |
| UI tests of the example app, on the iOS Simulator | Newest Xcode |
| SwiftLint (official image) and actionlint | Linux |
| Secret scan (gitleaks) of the commits the change adds | Linux |

A pull request that only changes documentation skips the Swift jobs, but never the secret scan. The **CI passed** check
summarises the rest, and it's the one that must be green before a merge.

GitHub's macOS runners are sometimes short of capacity. A job that fails with "The job was not
acquired by Runner" never started: open the run and choose **Re-run failed jobs**. Nothing needs
fixing in the code.

The workflows pin every action to a full commit SHA, with the version in a comment. Dependabot
proposes updates weekly; review them like any other change.

### Example app

`Examples/SwiftUIExample` runs on bundled demo data. Its Xcode project is generated from `project.yml`
with [XcodeGen](https://github.com/yonaskolb/XcodeGen) and committed: run `xcodegen generate` there
after adding, removing or renaming files.

The UI tests take the screenshots in `README.md`. When the app's look changes, download
**example-app-screenshots** from the CI run and copy the images to `docs/images/`, each with an
`example-` prefix.

### Xcode versions

Every macOS job selects an exact Xcode, because the images' defaults change without notice:

| Xcode | Runner | Used by |
|---|---|---|
| 16.0 | `macos-15` | The oldest supported: CI, CodeQL and release checks |
| 16.4 | `macos-15` | Nightly iOS Simulator tests: the oldest Xcode whose simulator is on the image |
| 26.6 | `macos-26` | Nightly |
| 27.2 | `xcode-27` | The newest release: CI |

The suite runs on the oldest and newest Xcode for every pull request, and `nightly.yml` covers the
rest: GitHub runs at most five macOS jobs at a time, and CI already uses them. To try another
combination, run **Actions → Nightly → Run workflow**.

The manifest asks for Swift 5.9 tools, but no runner image has Xcode 15 any more, so CI can't test
it, and the tests need the Swift Testing framework that came with Xcode 16.

To move to a new Xcode:

1. Find the exact version in the [runner images' lists](https://github.com/actions/runner-images).
   Use a release, not a beta or release candidate.
2. Change the job's name, `runs-on` and `version`, and this table. `test_toolchains.py` fails if
   they disagree.
3. Moving the oldest version drops support for the one before it: say so in the changelog. The
   strict-concurrency counts depend on the compiler, so check that a new count comes from the
   compiler and not from the code.

### Security scanning

- **Secrets.** GitHub secret scanning and push protection are on for the repository, and the
  **Secret scan** job runs gitleaks on every change. If it flags a real secret, revoke the secret
  first: deleting it from the branch doesn't un-publish it. If it flags a test fixture, add the
  fixture's exact value to `.gitleaks.toml` with a reason. Don't allowlist whole paths.
- **CodeQL** (`codeql.yml`) analyzes the library on pull requests, on `main` and weekly, with the
  `security-extended` queries. Results are under **Security → Code scanning**. A pull request
  that adds an alert of high severity or above fails the **CodeQL** check, and the ruleset blocks
  merging it. If an alert is a false positive, dismiss it there with a reason.
- **OpenSSF Scorecard** (`scorecard.yml`) rates the repository's supply-chain practices weekly
  and on each push to `main`, for the badge in the README.

## Releases

1. Move the **Unreleased** entries in `CHANGELOG.md` to a section for the new version, and merge
   that to `main`.
2. Tag the commit on `main` with a semantic version (no `v` prefix) and push the tag, or run
   **Actions → Release → Run workflow** on `main` with the version.
3. The release workflow publishes the GitHub release, with that version's CHANGELOG section as
   the notes, once CI has passed on that commit. If CI already passed on it (from the push to
   `main` or a manual run), that result is reused; otherwise the release runs the full CI first.

The release also checks that the version number matches the API changes since the previous
release: a new major version if anything public was removed or changed incompatibly, at least a
new minor version if anything was added. The CHANGELOG must have a dated section for the version,
an empty **Unreleased** section, and compare links updated for the new version. The release
notes end with a one-line API summary. A pull request that changes a workflow runs these checks
as a dry run, reporting what the next release would need.

Tags like `2.1.0-beta.1` become pre-releases. A pull request that changes a workflow runs the
release checks as a dry run, without publishing.
