# Migrating from RevenueCat

Move an app from RevenueCat's Purchases SDK to RevanieKit without losing a subscriber, running both side by side
first.

## Overview

RevanieKit follows the same model as RevenueCat: customers with app user IDs, entitlements and offerings with packages.
Most code changes are renames. The safe path is to run RevanieKit in observer mode next to RevenueCat for one
release, check that both agree, then remove RevenueCat.

### What carries over, and what doesn't

RevanieKit covers configuring, customer info and its live stream, entitlements, offerings and packages with metadata,
purchasing, restore and sync, log in and log out, attributes, and observer mode.

It doesn't have these RevenueCat features yet:

- RevenueCatUI paywalls and Customer Center. Build your own paywall; see <doc:BuildingAPaywall>.
- Android, web billing and Stripe. RevanieKit is Apple-only for now.
- Targeting (different offerings by country or audience). A/B tests between 2 to 4 offerings or paywalls are supported; see <doc:TestingPaywalls>.
- Promotional entitlements granted from a dashboard.
- Integrations: webhooks to your server, attribution partners.

If you depend on one of these, keep RevenueCat for now.

### API mapping

| RevenueCat | RevanieKit |
|---|---|
| `Purchases.configure(withAPIKey:)` | ``Revanie/configure(apiKey:appUserID:purchasesCompletedBy:)`` |
| `Purchases.configure(withAPIKey:appUserID:)` | `Revanie.configure(apiKey:appUserID:)` |
| `Purchases.shared` | ``Revanie/shared`` |
| `try await Purchases.shared.customerInfo()` | `try await Revanie.shared.customerInfo()` |
| `customerInfo.entitlements["pro"]?.isActive == true` | `info.isActive("pro")` |
| `customerInfo.entitlements.active` | ``CustomerInfo/activeEntitlements`` |
| `Purchases.shared.customerInfoStream` | ``Revanie/customerInfoUpdates`` |
| `try await Purchases.shared.offerings()` | ``Revanie/offerings()`` |
| `offerings.current?.availablePackages` | `offerings.current?.packages` |
| `offering.package(identifier:)` / `offering.annual` | `offering.package("annual")` |
| `package.storeProduct` | ``Package/product`` (StoreKit 2's `Product`) |
| `offering.metadata` | ``Offering/metadata`` (`[String: String]`) |
| `try await Purchases.shared.purchase(package:)` → `(transaction, customerInfo, userCancelled)` | ``Revanie/purchase(_:)`` → ``PurchaseResult`` |
| `restorePurchases()` | ``Revanie/restorePurchases()`` |
| `syncPurchases()` | ``Revanie/syncPurchases()`` |
| `logIn(_:)` → `(customerInfo, created)` | ``Revanie/logIn(_:)`` → ``CustomerInfo`` |
| `logOut()` | ``Revanie/logOut()`` |
| `Purchases.shared.attribution.setAttributes(_:)` | ``Revanie/setAttributes(_:)`` |
| `purchasesAreCompletedBy: .myApp` | `purchasesCompletedBy: .myApp` |
| `PurchasesDelegate.receivedUpdated` | `for await info in await Revanie.shared.customerInfoUpdates` |

Purchase results change shape. RevenueCat returns `userCancelled` and throws for pending purchases. RevanieKit returns
`.cancelled` and `.pending` as ordinary cases.

### Step 1: Recreate the catalog in Revanie

In the Revanie app's SDK screen, recreate your entitlements and offerings with the **same identifiers** as in RevenueCat
(`pro`, `default`, `$rc_annual` → any identifier you like, e.g. `annual`). Keep the product IDs exactly as they are in
App Store Connect. Copy any offering metadata.

### Step 2: Get your history into Revanie

Revanie reads sales from App Store Server Notifications. App Store Connect has one notification URL per environment,
and it probably points at RevenueCat. Two options:

- **Point it at Revanie and forward to RevenueCat** (recommended while comparing; forwarding is in every plan).
  Revanie can pass every notification on, unchanged, to the URL you used before. First copy the URL App Store Connect
  shows today (your RevenueCat URL). In the Revanie app, open your app (the app picker on Overview) ›
  **Forward notifications**, paste it and tap Save. Then switch
  App Store Connect to your Revanie URL, in both Production and Sandbox. Both services keep receiving everything.
  The forward URL must be https on the standard port; tap **Turn off** when you remove RevenueCat.
- **Switch it at the end** (any plan). RevenueCat keeps the notifications until you remove it; Revanie fills in from
  the devices in the meantime.

To bring in the past, add an App Store Server API key in the Revanie app (Settings › Apple key). Revanie then imports the
last 180 days of notification history.

### Step 3: Ship both, with RevanieKit observing

Keep RevenueCat in charge of purchases and add RevanieKit in observer mode. It sees renewals and purchases that arrive
through StoreKit's updates, and never finishes one:

```swift
Purchases.configure(withAPIKey: "appl_…", appUserID: user?.id)
Revanie.configure(apiKey: "rv_pk_…", appUserID: user?.id, purchasesCompletedBy: .myApp)
```

Use the same app user IDs in both. If your users are anonymous in RevenueCat (`$RCAnonymousID:…`), let RevanieKit make
its own anonymous IDs. The purchases themselves link customers up.

StoreKit hands a purchase made on this device only to the code that made it, here RevenueCat, so RevanieKit can't see it
by itself. **Send what StoreKit knows at every launch of this release, and right after each RevenueCat purchase.** That
also brings in existing subscribers with their entitlements:

```swift
// at launch, every time while both SDKs are in the app
Task { _ = try? await Revanie.shared.syncPurchases() }

// after a purchase RevenueCat completed
let result = try await Purchases.shared.purchase(package: package)
if !result.userCancelled { Task { _ = try? await Revanie.shared.syncPurchases() } }
```

Don't do this only once per install: someone who subscribes later would be missing in Revanie, and locked out after the
switch until they tap Restore. ``Revanie/syncPurchases()`` doesn't prompt the customer. Mirror your sign-in and sign-out calls to both SDKs.

### Step 4: Compare

For a while, compare `customerInfo.entitlements["pro"]?.isActive` from RevenueCat with `info.isActive("pro")` from
RevanieKit (logging both is enough), and compare revenue in both dashboards. Small differences in revenue are
expected. Revanie shows proceeds after Apple's commission and VAT, using Apple's own rules per storefront.

### Step 5: Switch over

In the next release:

1. Remove the Purchases SDK and replace the calls using the mapping above.
2. Drop `purchasesCompletedBy: .myApp`, so RevanieKit finishes transactions.
3. Call `syncPurchases()` once at the first launch of this release (with a new flag, if you keep one), for users who come
   straight from an older version.
4. If you were forwarding, once nobody runs the old version, open **Forward notifications** and tap **Turn off**.

Subscribers notice nothing, as long as this release and the one before it sync as described. Their subscriptions live with Apple, not with either SDK.
