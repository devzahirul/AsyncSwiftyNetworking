# 1. Cache Keychain tokens, and keep both tokens in one item

- Status: accepted
- Issues: #61, #62, #125

## Context

`KeychainTokenStorage` read the Keychain on every access. Each read is a call to another process
(`securityd`) that blocks the calling thread, and the interceptors run on Swift's concurrency
threads, of which there are about as many as CPU cores. A `withAuth` client read twice per request.

`KeychainExtendedTokenStorage` kept the access and refresh tokens in two items, written one after
the other. If the second write failed, the new access token was stored next to a refresh token the
server may already have invalidated. The login helpers couldn't store a refresh token at all, and
left the previous user's in place.

`TokenStorage` is a public, synchronous protocol, so 2.x can't make reads `async`.

## Decision

1. **Cache per item, not per instance.** `TokenCache` is shared by every storage in the process that
   uses the same service and account, so a save through one instance is seen by the others.
2. **Read again before acting on a 401.** `RefreshCoordinator` reloads a caching storage before it
   refreshes, and before it saves refreshed tokens. If another process replaced the tokens, the
   request is retried with them. `AuthState.checkAuthStatus()` reloads too, and apps can call
   `reload()`.
3. **Don't cache items with an access group.** They are shared with other processes on purpose. A
   stale token there could keep sending requests as a user who signed out in another app.
4. **One item for both tokens**, written with a single `SecItemUpdate` or `SecItemAdd`. Tokens in the
   old two items are moved on first read; the old items are deleted only after the new one is
   written.
5. **`withAuth` installs only `RefreshTokenInterceptor`**, which already attaches the token.
6. **A new login never keeps an old refresh token**, and a login whose tokens can't be saved fails.
7. **One refresh coordinator per item too** (#125). Storage objects that share a cache share
   refreshes and sessions. The access group is part of the key, because it makes another item.

## Alternatives

- **An `async` storage protocol.** The best long-term answer, but it breaks every custom storage.
  Left for 3.0 (#50).
- **A cache per instance.** Simpler, but two instances for one item would disagree.
- **Cache access groups too, and rely on `reload()`.** Faster for those apps, but they would have to
  change their code to stay correct.
- **Two items, rolling back the first write if the second fails.** The rollback can fail as well, and
  a crash between the writes still leaves a mismatched pair.
- **Reuse the old access-token item for the pair.** A `KeychainTokenStorage` reading that item would
  send the encoded pair, refresh token included, as the bearer token.

## Consequences

- After the first read, attaching a token takes a short lock instead of a Keychain call.
- The first read still blocks its thread, and so does the first use of `AuthState.shared` on the main
  actor. Storages with an access group still read the Keychain for each request, now once, not twice.
- An app that shares an item with its extension without passing `accessGroup` may send an outdated
  token until a 401, `checkAuthStatus()` or `reload()`.
- Code that read the old `access_token` or `refresh_token` items directly finds them gone after the
  move. Going back to version 2.1 signs users out.
- Saving refreshed tokens still happens under the coordinator's lock, so that a logout can't come
  between the check and the save. It happens once per refresh.
