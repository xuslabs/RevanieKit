# Users and identity

Use anonymous customers or your own user IDs, move purchases to an account at sign-in, and attach your own notes.

## Overview

Every customer in Revanie has an app user ID. Without one of yours, RevanieKit makes an anonymous ID the first time it
runs and keeps it on the device. When your app has accounts, tell RevanieKit who is signed in, and the same customer
follows the user to every device they sign in on.

Each customer also has an `appAccountToken`, a UUID that RevanieKit puts on every purchase. Apple keeps it on the
transaction, so renewals, refunds and expiry that arrive later through the notification URL are tied to the right
customer even when the app is not running.

### Anonymous only

Nothing to do. ``Revanie/configure(apiKey:appUserID:purchasesCompletedBy:)`` without an `appUserID` gives you an
anonymous customer. Purchases follow the Apple Account through ``Revanie/restorePurchases()``.

### Your own accounts

If the user is already known at launch, pass the ID straight away:

```swift
Revanie.configure(apiKey: "rv_pk_…", appUserID: currentUser?.id)
```

When someone signs in later, call ``Revanie/logIn(_:)``. When they sign out, call ``Revanie/logOut()``:

```swift
func didSignIn(_ user: User) async throws {
    let info = try await Revanie.shared.logIn(user.id)
    isPro = info.isActive("pro")
}

func didSignOut() async throws {
    _ = try await Revanie.shared.logOut()   // a fresh anonymous customer on this device
}
```

Use a stable ID that never changes for the same person **and that nobody can guess**, such as a UUID. The API key is in your
app, so whoever knows a user's ID can ask Revanie what that user has and sign in as them: with IDs like `42`, that is
everyone. If your database counts its users, give each one a random UUID for this. Don't use an e-mail address,
which can change and is personal data. IDs may use letters, digits and `_ . @ : $ + -`, up to 128 characters.

### What happens at sign-in

| Situation | Result |
|---|---|
| First sign-in for this user ID | The anonymous customer *becomes* that user: same purchases, same history. Its old anonymous ID keeps working as an alias. |
| The user ID already exists (they used another device) | What the anonymous customer bought on this device moves to the existing user. |
| Same ID as now | Nothing changes. |

When nobody is signed in, ``Revanie/logOut()`` changes nothing, so it is safe to call whenever your app has no user.

A purchase belongs to one customer at a time. A renewal that arrives in the background stays with the customer who bought
it, whoever is signed in on the device. If the same Apple Account's purchase is sent from a different customer,
for example after a restore on a second account, it moves to the customer that sent it last. This is the behaviour
most apps want ("my subscription follows me"). If yours sells per-account access, keep sign-in mandatory before the
paywall.

### Attributes

Attach your own key–value notes to a customer with ``Revanie/setAttributes(_:)``. They show on the customer's page in
the Revanie app. A `nil` value removes a key. Send at most 50 keys at a time. Values are cut at 500 characters.

```swift
try await Revanie.shared.setAttributes([
    "onboarding": "goal-sleep",
    "referrer": nil,
])
```

Keep attributes to what helps you support the customer. Avoid sensitive data. If you store anything personal, mention
it in your privacy policy.

### Deleting a customer

When a user asks you to delete their data, open the customer in the Revanie app and choose **Erase this user's data**.
This erases the customer, their aliases, attributes and purchase ownership. Sales already counted in your revenue stay
as anonymous totals.
