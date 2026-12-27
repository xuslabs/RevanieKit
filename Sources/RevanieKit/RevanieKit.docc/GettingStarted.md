# Getting started

Go from nothing to a working "Pro" unlock: set the app up in Revanie, add the package, configure it, check an
entitlement.

## Overview

RevanieKit is the optional client of Revanie's SDK mode. Revanie already reads every sale from App Store Server
Notifications without it; RevanieKit adds what only a client can: who bought (your user, not just an Apple account),
what they are entitled to right now, and which products the paywall shows, all changeable from the Revanie app without
an app update.

SDK mode is in every Revanie plan, free until your apps earn $10,000 a month. Once an SDK key exists, it keeps working
whatever happens to the plan: a lapsed plan never breaks a shipped app.

### 1. Set the app up in Revanie

1. In the Revanie app, add your app and paste its notification URL into App Store Connect › your app › App Information
   › App Store Server Notifications (Production and Sandbox, Version 2). This is the same step as SDK-free mode. If you
   already did it, nothing changes.
2. Open the app's **SDK · full control** screen and create the SDK key. It looks like `rv_pk_…`. It is public: it
   ships inside your app and can only read and write that app's customers.
3. Define **entitlements**: a short identifier for what unlocks (`pro`) and the product IDs that grant it.
4. Define at least one **offering**: an identifier (`default`), and **packages** inside it (`annual`, `monthly`), each
   pointing at one product ID. Mark one offering as current. The paywall shows the current one.

Identifiers may use letters, digits and `_ . @ : $ + -`, up to 128 characters.

> Tip: Renewals, refunds, billing problems and expiry reach Revanie through the notification URL even while your app is
> closed. Keep step 1 in place: RevanieKit alone sees only what happens on the device.

### 2. Add the package

In Xcode: **File › Add Package Dependencies…** and enter `https://github.com/xuslabs/RevanieKit`.

Or in `Package.swift`:

```swift
.package(url: "https://github.com/xuslabs/RevanieKit", from: "0.2.1")
```

RevanieKit has no dependencies. It needs iOS 15, macOS 12, tvOS 15, watchOS 8 or visionOS 1, and Swift 6 (Xcode 16).

### 3. Configure at launch

Call ``Revanie/configure(apiKey:appUserID:purchasesCompletedBy:)`` once, as early as possible, before any UI. From that
moment RevanieKit listens for StoreKit transactions. This covers renewals that arrive while the app is open, Ask to Buy
approvals, offer codes redeemed in the App Store and refunds.

```swift
import SwiftUI
import RevanieKit

@main
struct MyApp: App {
    init() {
        Revanie.configure(apiKey: "rv_pk_…")
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
```

With a UIKit app delegate, call it at the top of `application(_:didFinishLaunchingWithOptions:)`.

### 4. Check an entitlement

```swift
let info = try await Revanie.shared.customerInfo()
if info.isActive("pro") {
    // unlock
}
```

``Revanie/customerInfo(fetchPolicy:)`` returns a cached answer younger than five minutes, otherwise it asks Revanie. When
the device is offline, or Revanie is busy or unreachable, it falls back to the last answer it had. Every answer is
signed by Revanie and checked on the device before it is used.

To react to changes, such as a purchase on another screen, a renewal, a refund or a login, listen to
``Revanie/customerInfoUpdates``:

```swift
.task {
    for await info in await Revanie.shared.customerInfoUpdates {
        isPro = info.isActive("pro")
    }
}
```

An entitlement counts as active for:

| Product type | Active while |
|---|---|
| Auto-renewable subscription | in a free trial, paid, or in Apple's billing grace period |
| Non-renewing subscription | not supported yet: Apple gives these no end date, so they never unlock an entitlement |
| Non-consumable | always, unless refunded |
| Consumable | never. Consumables don't grant entitlements. |

A refunded purchase never counts.

### 5. Ship

Before submitting, check the privacy label. RevanieKit sends Apple's signed transactions, your app user ID and any
attributes you set. Declare **Purchase History** and **User ID** as *App Functionality*, *linked to the user*, *not
used for tracking*. The package ships its own privacy manifest.

Next: <doc:BuildingAPaywall>.
