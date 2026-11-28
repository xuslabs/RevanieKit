# Testing purchases

Try the whole flow before release: in Xcode with a StoreKit configuration, in the sandbox, and on TestFlight.

## Overview

Revanie tells test purchases apart from real ones. They unlock entitlements so you can test the app, but never count as
revenue in Revanie. ``EntitlementInfo/isSandbox`` is `true` for them.

| Where | Signed by | Needs App Store Connect | What to set up in Revanie |
|---|---|---|---|
| Xcode, StoreKit configuration file | Xcode's local certificate | No | Your StoreKit certificate |
| Sandbox (development build, sandbox account) | Apple | Yes: products created | Sandbox notification URL |
| TestFlight | Apple (sandbox) | Yes | Sandbox notification URL |

### In Xcode, with a StoreKit configuration

The fastest loop: no App Store Connect products, no sandbox account, purchases complete instantly, and you can refund,
expire and renew from Xcode.

1. Create a StoreKit configuration file (**File › New › File › StoreKit Configuration File**) with the same product IDs
   your entitlements and offerings use in Revanie.
2. Select it in your scheme: **Product › Scheme › Edit Scheme › Run › Options › StoreKit Configuration**.
3. With the file open, choose **Editor › Save Public Certificate** and save the `.cer`.
4. In Revanie, open the app's SDK screen, tap **Add your StoreKit certificate to test in Xcode** and pick the `.cer`.

Purchases made in the simulator or on a device running from Xcode now reach Revanie as `Xcode` transactions. Revanie
checks them against your certificate, and only for this app. Use **Debug › StoreKit › Manage Transactions** to refund
one and watch the entitlement go inactive through ``Revanie/customerInfoUpdates``.

Xcode only signs these transactions on your Mac, so Apple sends no server notifications for them. Renewals and
refunds are picked up by RevanieKit's transaction listener while the app is running.

### In the sandbox

1. Create the products in App Store Connect (they can stay in *Ready to Submit*).
2. Make sure the **Sandbox** notification URL in App Store Connect is the same Revanie URL as Production.
3. Run a development build on a device. Remove the StoreKit configuration from the scheme. At the purchase prompt, sign
   in with a sandbox Apple Account. Add one in Settings › Developer › Sandbox Apple Account.

Sandbox subscriptions renew quickly (a month lasts minutes) and stop after a few renewals. Revanie reads them as the
plan they stand for, so a sandbox monthly plan still shows as monthly.

### On TestFlight

TestFlight builds use the sandbox, with the same setup as above. Testers are not charged. Their purchases appear in
Revanie marked as sandbox.

### Automated tests

`Examples/RevanieKitDemo` in the repository has a small paywall app and end-to-end tests. Using StoreKit testing
(`SKTestSession`), they buy a product, check that the entitlement unlocks, refund it and check that it locks again,
against a Revanie server running on your Mac. They are skipped when no local server is running. Use them as a template
for your own UI tests.
