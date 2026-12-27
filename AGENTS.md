# RevanieKit for coding agents

You are probably adding RevanieKit to someone's app. Read this first; the guides have the details.
(Changing RevanieKit itself? See [CONTRIBUTING.md](CONTRIBUTING.md).)

## Pick the guide

| The owner asks for | Read |
|---|---|
| Purchases, entitlements, first setup | [Getting started](Sources/RevanieKit/RevanieKit.docc/GettingStarted.md) |
| A paywall, offerings, buying | [Building a paywall](Sources/RevanieKit/RevanieKit.docc/BuildingAPaywall.md) |
| **An A/B test, several paywalls, "pick the winner without an update"** | [A/B testing paywalls](Sources/RevanieKit/RevanieKit.docc/TestingPaywalls.md) |
| Sign-in | [Users and identity](Sources/RevanieKit/RevanieKit.docc/UsersAndIdentity.md) |
| Trying it in Xcode, the sandbox or TestFlight | [Testing purchases](Sources/RevanieKit/RevanieKit.docc/TestingPurchases.md) |
| Leaving RevenueCat | [Migrating](Sources/RevanieKit/RevanieKit.docc/MigratingFromRevenueCat.md) |

## A/B tests in short

1. Draw each design as its own view. Register **all** of them at launch with `registerPaywalls`, the usual one first.
2. Where the paywall opens, draw what `await Revanie.shared.paywall()` returns and call `paywallShown` with it.
3. Stop there. Starting the test, reading it and picking the winner happen in the Revanie app, by the owner, with no
   app update.

Limits to tell the owner **before** you build:

- Up to 20 paywalls registered, but **2 to 4 in one test**, and one test at a time per place in the app.
- A new design needs an app update. Changed texts or plans, the test and the winner don't.
- App versions without every tested design are left out of the test, so it starts counting once the new version is out.
- Few people see the paywall? Suggest two designs first; more sides take longer to give an answer.

## Do not

- Split users yourself (random, feature flag, remote config) or hard-code a winner. Revanie assigns the sides.
- Call `paywallShown` for a design other than the one `paywall()` returned: it spoils the result.
- Write prices in the paywall. Take them from StoreKit's `Product.displayPrice`.
- Change the `id` of a paywall that has shipped: its history stays with the old id. A new design gets a new id.
- Put anything about the customer in a paywall's `preview` picture: the owner sees it.
- Drop `purchasesCompletedBy: .myApp` when the app's own code (or another SDK) finishes purchases.
- Put any key but the public `rv_pk_…` one in the app. If you don't have it, ask the owner: it is on the app's SDK screen
  in Revanie.

## Done when

- The app builds, the paywall opens with and without a network, and a purchase unlocks.
- Every paywall is listed in Revanie with its picture after one launch.
- You told the owner what is left for them in the Revanie app: pick the live one, or start the test after release.
