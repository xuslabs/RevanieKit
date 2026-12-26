# Frequently asked questions

Short answers to what developers ask most about RevanieKit and Revanie's SDK mode.

## Overview

### Do I need RevanieKit to use Revanie?

No. Revanie works without any SDK: it reads every sale, renewal and refund from App Store Server Notifications. Add
RevanieKit when you want entitlements per user, remotely configured paywalls and a customer list.

### What does it cost?

Revanie is free until your apps earn $10,000 a month (what your customers paid over the last 30 days, in US dollars),
with every feature: SDK mode, A/B tests, refund answers and forwarding. Past that, Growth covers up to $50,000 a month and
Scale has no limit, each at a flat price. Revanie never takes a share of your revenue. If your revenue outgrows your plan
and you don't move up, RevanieKit keeps answering your users with what is saved; only editing offerings and entitlements
waits for the plan.

### Is the API key a secret?

No. `rv_pk_…` is a public key that ships inside your app. It can only create customers and send transactions for that
one app, and only transactions Apple has signed for your bundle ID are accepted. Requests are rate-limited per app and
per network address, so a leaked key can't flood your customer list.

### Can someone fake a purchase or an answer?

Purchases go to Revanie as Apple-signed JWS. Revanie checks the signature chain back to Apple's root and that the bundle
ID is yours. Every answer from Revanie is signed with Ed25519 over a fresh nonce and the body. RevanieKit checks the
signature with a public key built into the package and throws ``RevanieError/untrustedResponse`` for anything else.
A proxy or a jailbroken network stack can't turn a "no" into a "yes" without breaking the signature.

### What happens when the device is offline or Revanie is down?

``Revanie/customerInfo(fetchPolicy:)`` returns the last signed answer it has. An entitlement in it keeps working until
three days after its end date; past that the device has to reach Revanie once. Unfinished purchases stay unfinished, and
RevanieKit sends them again while the app runs, on `customerInfo()` and at the next launch, so no purchase is lost.

### Why does my entitlement not unlock after a purchase?

Check these, in order:

1. Is the product ID mapped to the entitlement in Revanie? Product IDs are case-sensitive.
2. Is the bundle ID of the build the same as the app in Revanie? Transactions for another bundle ID are rejected
   (`bundle_mismatch`).
3. Testing in Xcode? Upload your StoreKit certificate (see <doc:TestingPurchases>).
4. Is the product a consumable? Consumables never grant entitlements.

### Why is a package missing from my offering?

StoreKit didn't return its product. Usual causes: the product isn't approved or *Ready to Submit*, the ID has a typo,
the Paid Applications agreement isn't active, or the product isn't on sale in the device's storefront. RevanieKit
leaves such packages out instead of failing the whole paywall.

### Does it work with my own StoreKit code, or with another SDK?

Yes. Configure with `purchasesCompletedBy: .myApp`. RevanieKit then records every transaction and never finishes
one, so your code stays in charge. This is also how you migrate (see <doc:MigratingFromRevenueCat>).

### Which purchases does RevanieKit see?

Everything StoreKit 2 delivers to the app: purchases made through ``Revanie/purchase(_:)``, renewals, Ask to Buy
approvals, offer codes, refunds and revocations. A purchase your own code makes with `product.purchase()` comes back
only to your code, so in observer mode pass it to `recordPurchase(_:)` before you finish it. Events that happen while the app is
closed reach Revanie through the notification URL.

### Does RevanieKit collect personal data or track users?

It sends Apple's signed transactions, your app user ID and the attributes you set, and nothing else: no IDFA, no device
fingerprinting, no tracking domains. A privacy manifest is included. For the App Store privacy label, declare *Purchase
History* and *User ID* as App Functionality, linked to the user, not used for tracking. For GDPR, you are the
controller and Revanie is your processor. The [data processing terms](https://api.revanie.app/dpa) apply.

### How do I delete one user's data?

Open the customer in the Revanie app and choose **Erase this user's data**. See <doc:UsersAndIdentity>.

### Android? Web? Flutter, React Native?

Not yet. RevanieKit is Swift and Apple platforms only for now. Revanie's data model keeps a `store` field on every
entitlement, so other stores can be added without changing your entitlements.

### What errors can it throw?

| Error | Meaning |
|---|---|
| ``RevanieError/notConfigured`` | `configure` wasn't called. |
| ``RevanieError/untrustedResponse`` | The answer wasn't signed by Revanie and was ignored. |
| ``RevanieError/server(status:code:)`` | Revanie said no: `401 invalid_api_key`, `400 bundle_mismatch`, `429 rate_limited`, … |
| ``RevanieError/network(_:)`` | No connection. The last signed answer is used where possible. |
| ``RevanieError/unverifiedTransaction`` | StoreKit itself reported the transaction as unverified. |
| ``RevanieError/productNotFound(_:)`` | StoreKit doesn't know the product ID. |

### Where do I get help?

Write to [support@revanie.app](mailto:support@revanie.app). Report security issues privately as described in
`SECURITY.md`. Bugs and ideas are welcome as GitHub issues.
