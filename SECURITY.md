# Security policy

AsyncSwiftyNetworking handles access tokens, refresh flows and request logging, so security
reports are welcome and taken seriously.

## Supported versions

Fixes are released for the latest minor version. Update to it to get them.

| Version | Supported |
|---|---|
| 2.1.x | Yes |
| 2.0.x and earlier | No |

## Reporting a vulnerability

**Don't open a public issue.** Report it privately through GitHub:
[**Security → Report a vulnerability**](https://github.com/devzahirul/AsyncSwiftyNetworking/security/advisories/new).
Only the maintainers can see the report.

Please include:

- the version, platform and Swift version;
- what an attacker can do, and under which conditions;
- steps or code that reproduce it.

If the link above doesn't work, open an issue that asks for a private contact and contains no
details of the problem.

## What happens next

The report is confirmed and assessed privately. If it's a vulnerability, a fix is prepared in a
private fork, released, and announced in a GitHub security advisory that credits you unless you'd
rather not be named.

## In scope

- Credentials (tokens, passwords, API keys) leaking into logs, errors, caches or other requests.
- Token refresh or retry behaviour that sends credentials where they shouldn't go.
- TLS, redirect or URL handling that weakens what the platform enforces.

Problems in your own app's code, or in Apple's frameworks, are out of scope; report the latter to
Apple.
