# Changelog

All notable changes to RevanieKit. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the
project uses [Semantic Versioning](https://semver.org).

## [0.2.3] — Unreleased

### Changed
- Installs from TestFlight, App Review and Xcode tell Revanie so, and are left out of your downloads. Nothing to change
  in your app.

## [0.2.2] — 2026-12-28

### Added
- Guide: A/B testing paywalls, with the limits (2 to 4 in a test, one test per place) and who is counted.
- `AGENTS.md`: what a coding agent needs to add RevanieKit to an app.

## [0.2.1] — 2026-12-27

### Added
- Paywalls in several places of one app: give a paywall its `place` and ask `paywall(at:)`. Each place has its own live
  paywall and its own test in Revanie.
- `registerPaywalls(_:language:)` for apps with their own language setting.

### Fixed
- The names and prices of the plans you declare on a paywall reach Revanie without calling `offerings()`.
- A paywall picture that couldn't be drawn or sent is tried again at the next launches.
- Someone who signs in to an existing account between `paywall()` and `paywallShown(_:)` is counted in the test, on the
  side they saw.

## [0.2.0] — 2026-12-27

### Added
- Paywalls: `registerPaywalls(_:)` tells Revanie which paywalls your app draws, with a picture of each; `paywall()` says
  which one to show; `paywallShown(_:)` counts it. Pick the live one or test up to four in the Revanie app, no update
  needed. Works in observer mode too.
- Paywalls can be changed from Revanie: declare the texts and plans that may change, and `paywall()` returns them with
  the changes made there. Your original stays, to go back to or to test against.

### Changed
- The privacy manifest now lists Product Interaction (which of your paywalls a customer saw). If you use paywalls, add it
  to your app's privacy answers in App Store Connect.

## [0.1.6] — 2026-12-27

### Fixed
- A paid purchase that couldn't reach Revanie is tried again right away, while the app runs and on `customerInfo()`, not
  only at the next launch. A purchase no longer waits for Revanie before Apple's sheet opens.
- `offerings()` returns the last known offerings while Revanie can't be reached.
- An answer that arrives after `logIn` or `logOut` no longer shows the previous user's access.
- Renewals arriving in the background, and purchases kept by `recordPurchase`, stay with the customer who bought them.
- `logOut()` while already anonymous keeps the customer instead of leaving their purchases behind.
- Offline, an entitlement stops working three days after its end date instead of never.
- `syncPurchases()` and `restorePurchases()` work with any number of purchases.
- macOS: each app keeps its own customer id.

### Changed
- Docs: app user IDs must be unguessable; when moving from RevenueCat, sync at every launch while both SDKs run;
  non-renewing subscriptions aren't supported yet.

## [0.1.5] — 2026-12-07

### Fixed
- A purchase waiting to be resent is no longer dropped when the API key isn't accepted (401, 403, 404): only a
  transaction Revanie refuses for good (400, 409, 410, 422) is dropped.

## [0.1.4] — 2026-12-07

### Added
- `EntitlementInfo.PeriodType.intro`: a paid introductory offer (pay up front or pay as you go), apart from free trials
  and full price. Unknown period types now read as `normal`, so a newer server never breaks an older app.
- `Revanie.sharedIfConfigured`: the instance or `nil`, for apps that configure RevanieKit only sometimes.
- `recordPurchase(_:)` keeps a purchase it couldn't send on the device and sends it at the next launch.

### Changed
- README: call `recordPurchase` without awaiting it; combine the privacy label with your other SDKs'.

## [0.1.3] — 2026-12-07

### Added
- `recordPurchase(_:)` for observer mode (`purchasesCompletedBy: .myApp`): a purchase made by the app's own
  `product.purchase()` is returned only to that code, never through `Transaction.updates`, so the app passes it to
  Revanie before finishing it. Revanie never finishes it.

### Fixed
- The FAQ said RevanieKit sees purchases made by your own code on its own; it needs `recordPurchase(_:)`.

## [0.1.2] — 2026-11-28

### Added
- A/B tests: `offerings()` asks Revanie for this customer's offerings, so a running test's side comes back as `current`.
- `offerings()` tells Revanie the products' names and prices as StoreKit loaded them (only when they change), so the
  developer sees real names and prices in the Revanie app.
- Guides in the DocC catalog: getting started, building a paywall, users and identity, testing purchases, migrating
  from RevenueCat, FAQ.

### Fixed
- Quick repeated `offerings()` calls no longer report the same product list more than once.
- `Revanie.version` (sent as `X-Revanie-SDK`) reported 0.1.0 in 0.1.1.

## [0.1.1] — 2026-11-28

### Changed
- `customerInfo()` also falls back to the last signed answer when Revanie is busy (429) or down (5xx), not only offline.

### Added
- `Examples/RevanieKitDemo`: a paywall on RevanieKit with a StoreKit configuration, and end-to-end tests (purchase
  unlocks, refund locks) against a local Revanie server.
- Testing in Xcode: StoreKit-configuration purchases are accepted by Revanie once the app's StoreKit certificate is added.

## [0.1.0] — 2026-11-28

### Added
- `Revanie.configure(apiKey:appUserID:purchasesCompletedBy:)`, `Revanie.shared`.
- `customerInfo(fetchPolicy:)`, `customerInfoUpdates`, `CustomerInfo.isActive(_:)`.
- `offerings()` with StoreKit products loaded; `Offering`, `Package`.
- `purchase(_:)`, `purchase(product:)` with the customer's `appAccountToken`; `PurchaseResult`.
- `restorePurchases()`, `syncPurchases()`.
- `logIn(_:)`, `logOut()`, `setAttributes(_:)`.
- Transaction listener (`unfinished`, then `updates`), finish-after-server, observer mode.
- Signed responses (Ed25519 over nonce and body), offline cache of the last signed answer.
- Privacy manifest.
