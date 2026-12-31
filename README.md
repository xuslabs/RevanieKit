<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/banner-dark.png">
    <img alt="RevanieKit — purchases, entitlements and offerings for Apple apps" src=".github/assets/banner-light.png" width="840">
  </picture>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/platforms-iOS%2015%20%7C%20macOS%2012%20%7C%20tvOS%2015%20%7C%20watchOS%208%20%7C%20visionOS%201-15181E" alt="Platforms">
  <img src="https://img.shields.io/badge/SPM-compatible-E5781F" alt="Swift Package Manager">
  <img src="https://img.shields.io/badge/StoreKit-2-15181E" alt="StoreKit 2">
  <img src="https://img.shields.io/badge/license-MIT-6B6D74" alt="MIT">
</p>

**RevanieKit** is the client for [Revanie](https://revanie.app): in-app purchases, entitlements and remotely configured
offerings for Apple apps, with every customer visible in the Revanie app on your phone.

- **StoreKit 2 only, no dependencies, no UI.** A small, readable Swift 6 package.
- **Honest by construction.** Purchases go up as Apple-signed JWS; every answer comes back signed by Revanie and is checked
  on device. Nothing unsigned unlocks anything.
- **Never loses a sale.** A transaction is finished only after Revanie has it; offline, the last signed answer stands,
  up to three days past an entitlement's end date.
- **Starts without it.** Revanie works SDK-free from App Store Server Notifications; adding RevanieKit later keeps the
  same history — no migration.
- **No share of your revenue.** Free until your apps earn $10,000 a month, with every feature; past that, a flat price
  (Growth to $50,000, Scale with no limit).

## Requirements

| | Minimum |
|---|---|
| iOS / iPadOS | 15 |
| macOS | 12 |
| tvOS | 15 |
| watchOS | 8 |
| visionOS | 1 |
| Xcode | 16 (Swift 6) |

## Installation

**Xcode:** File › Add Package Dependencies… › `https://github.com/xuslabs/RevanieKit`

**Package.swift**
```swift
.package(url: "https://github.com/xuslabs/RevanieKit", from: "0.2.3")
```

## Setting up in Revanie

1. In the Revanie app, add your app and paste its notification URL into App Store Connect (the SDK-free setup).
2. Open the app's **SDK · full control** screen, create the SDK key (`rv_pk_…`) and define:
   - **Entitlements** — what unlocks (`pro`) and which products unlock it;
   - **Offerings** — what the paywall shows, as packages (`annual`, `monthly`); one is current.

## Quick start

```swift
import RevanieKit

@main
struct MyApp: App {
    init() { Revanie.configure(apiKey: "rv_pk_…") }          // as early as possible
    var body: some Scene { WindowGroup { ContentView() } }
}
```

```swift
// The paywall: what is current in Revanie, with StoreKit products loaded
let offerings = try await Revanie.shared.offerings()
let packages = offerings.current?.packages ?? []

// Buying
switch try await Revanie.shared.purchase(packages[0]) {
case .purchased(let info, _): unlocked = info.isActive("pro")
case .cancelled: break
case .pending: break   // Ask to Buy: the answer arrives through customerInfoUpdates
}

// Anywhere
let pro = try await Revanie.shared.customerInfo().isActive("pro")

// Live
Task {
    for await info in await Revanie.shared.customerInfoUpdates { unlocked = info.isActive("pro") }
}

// A "Restore purchases" button
_ = try await Revanie.shared.restorePurchases()
```

### Your own accounts

```swift
_ = try await Revanie.shared.logIn("user-123")   // what was bought anonymously on this device goes with the user
_ = try await Revanie.shared.logOut()            // back to a fresh anonymous user
try await Revanie.shared.setAttributes(["plan_source": "onboarding"])
```

### Next to other purchase code

```swift
Revanie.configure(apiKey: "rv_pk_…", purchasesCompletedBy: .myApp)
```
Revanie records every transaction and never finishes one, so your code (or another SDK) stays in charge while you compare.
StoreKit hands a purchase your own code makes straight back to that code, so tell Revanie about it before you finish it:

```swift
let result = try await product.purchase(options: [.appAccountToken(token)])
if case .success(.verified(let transaction)) = result {
    Task { try? await Revanie.sharedIfConfigured?.recordPurchase(result) }   // never finishes it; sent again later if offline
    await transaction.finish()
}
```

Renewals and refunds of that purchase then reach the same customer through the notification URL, by its original
transaction, whatever `appAccountToken` your code put on it. Call `syncPurchases()` once to bring in purchases made
before RevanieKit.

## Testing in Xcode

You can try RevanieKit with a StoreKit configuration file before anything is set up in App Store Connect:

1. In Xcode, open your `.storekit` file and choose **Editor › Save Public Certificate**.
2. In Revanie, open the app's SDK screen and tap **Add your StoreKit certificate to test in Xcode**; pick the `.cer`.
3. Run your app with the StoreKit configuration. Purchases reach Revanie as test (`Xcode`) transactions and unlock
   entitlements; they never count as revenue.

[`Examples/RevanieKitDemo`](Examples/RevanieKitDemo) is a small paywall on RevanieKit with a StoreKit configuration.
Its `EndToEndTests` buy, check the entitlement and refund through StoreKit testing against a locally running Revanie
server.

## How it works

| Step | What happens |
|---|---|
| Launch | Unfinished transactions are sent first, then RevanieKit listens to `Transaction.updates` (renewals, Ask to Buy, refunds, offer codes). |
| Purchase | The customer's `appAccountToken` goes on the purchase, so Apple ties every later renewal and refund to them — even when the app is closed. |
| Verify | Revanie checks Apple's signature chain and your bundle id, stores the transaction, links it to the customer. |
| Answer | `CustomerInfo` comes back signed (Ed25519 over a fresh nonce and the body). RevanieKit checks it before trusting it. |
| Finish | Only then is the StoreKit transaction finished. If the network drops, StoreKit gives it back next launch. |

## Privacy

RevanieKit ships a privacy manifest (`PrivacyInfo.xcprivacy`): no tracking, no tracking domains. It sends Apple's signed
transactions, your app user id, any attributes you set, your paywalls and which one was shown, and whether the install is
a test one (TestFlight or Xcode) — nothing else. No IDFA, no device fingerprinting.
Declare *Purchase History* and *User ID* (App Functionality, linked, not tracking) in your App Store privacy label.
That is RevanieKit's part only: combine it with your other SDKs' declarations. If an ads SDK (Meta, for example) uses
purchase events for tracking with App Tracking Transparency, Purchase History is also *used for tracking* in your label.

## Guides

**Using a coding agent?** Point it at [AGENTS.md](AGENTS.md): what to build, the limits, and what stays with you.

- [Getting started](Sources/RevanieKit/RevanieKit.docc/GettingStarted.md): set up in Revanie, configure, check an entitlement
- [Building a paywall](Sources/RevanieKit/RevanieKit.docc/BuildingAPaywall.md): offerings, purchase outcomes, a complete SwiftUI paywall
- [A/B testing paywalls](Sources/RevanieKit/RevanieKit.docc/TestingPaywalls.md): ship several designs, test 2 to 4, pick the winner without an update
- [Users and identity](Sources/RevanieKit/RevanieKit.docc/UsersAndIdentity.md): anonymous users, `logIn`, attributes, deleting a user
- [Testing purchases](Sources/RevanieKit/RevanieKit.docc/TestingPurchases.md): Xcode StoreKit files, sandbox, TestFlight
- [Migrating from RevenueCat](Sources/RevanieKit/RevanieKit.docc/MigratingFromRevenueCat.md): API mapping and a side-by-side switch
- [FAQ](Sources/RevanieKit/RevanieKit.docc/FAQ.md)

The same guides and the full API reference are in the DocC catalog: build it in Xcode (Product › Build Documentation)
or read it on the Swift Package Index.

## Security

Please report vulnerabilities privately — see [SECURITY.md](SECURITY.md).

## License

MIT © XUSLABS LTD. See [LICENSE](LICENSE).
