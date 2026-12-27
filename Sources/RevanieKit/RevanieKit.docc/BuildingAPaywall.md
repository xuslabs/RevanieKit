# Building a paywall

Show the offering that is current in Revanie, buy a package, and handle every outcome StoreKit can give.

## Overview

RevanieKit has no UI of its own. You draw the paywall your way; RevanieKit tells you what to show and does the buying.
Because the offering lives in Revanie, you can swap the products a paywall offers (a new price point, an annual-only
test) from the Revanie app without shipping an update.

### Load the current offering

``Revanie/offerings()`` returns every offering with its StoreKit products already loaded. ``Offerings/current`` is
the one marked current in Revanie:

```swift
let offerings = try await Revanie.shared.offerings()
let packages = offerings.current?.packages ?? []
```

Each ``Package`` has the identifier you gave it in Revanie (`annual`) and the StoreKit `Product` behind it, so prices,
periods and introductory offers come from StoreKit, localised for the customer's storefront. A package whose product
StoreKit doesn't return (not yet approved, a typo in the ID, not on sale in that storefront) is left out instead of
failing the whole paywall.

An offering also carries free-form ``Offering/metadata`` from Revanie: headlines, a highlighted package, colours. Values
are strings; anything else in the JSON arrives as its JSON text.

```swift
let title = offerings.current?.metadata["title"] ?? "Go Pro"
let highlighted = offerings.current?.metadata["highlight"] ?? "annual"
```

### A/B tests

Start an A/B test between 2 to 4 offerings in the Revanie app (the app's SDK screen › Offerings). Nothing changes in your
code: while the test runs, ``Offerings/current`` is the customer's side, and the same customer always gets the same
side, on every device where they use the same app user ID. Revanie counts trials, buyers and proceeds per side; when you
end the test you can put the winner live for everyone.

To show a specific offering instead of the current one, for example a winback screen, use its identifier:
`offerings["winback"]`.

### Change and test it from Revanie

> Tip: Testing designs against each other? <doc:TestingPaywalls> has the limits and who is counted.

An offering decides *what* is sold. To change what your paywall says and which plans it offers, or to test one design
against another, tell Revanie which paywalls your app has, once at launch, the usual one first:

```swift
Revanie.shared.registerPaywalls([
    Paywall("film", name: "Film",
            texts: [.init("title", name: "Title", value: String(localized: "Sleep deeper")),
                    .init("button", name: "Button", value: String(localized: "Try free"))],
            plans: .init(["pro.yearly", "pro.monthly"], front: "pro.yearly", all: ["pro.yearly", "pro.monthly", "pro.weekly"]),
            preview: { content in await FilmPaywall.picture(content) }),
    Paywall("mosaic", name: "Mosaic", preview: { _ in await MosaicPaywall.picture() }),
])
```

They appear in the Revanie app as pictures, filled in with what they say today. There you change a text or the plans, put
the result live, or test it against the original. Then draw what ``Revanie/paywall(at:)`` returns, and say when it is on
screen; a test counts only people who really saw their side:

```swift
struct AnyPaywall: View {
    @State private var content: PaywallContent?
    var body: some View {
        Group {
            switch content?.id {
            case nil: ProgressView()
            case "mosaic": MosaicPaywall()
            default: FilmPaywall(content!)      // content.text("title"), content.plans, content.frontPlan
            }
        }
        .task {
            let c = await Revanie.shared.paywall()
            content = c
            Revanie.shared.paywallShown(c)
        }
    }
}

extension FilmPaywall {
    @MainActor static func picture(_ content: PaywallContent) -> Data? {
        ImageRenderer(content: FilmPaywall(content).frame(width: 390, height: 844)).uiImage?.pngData()
    }
}
```

``Revanie/paywall(at:)`` never throws and answers within about two seconds; without a connection it is the last known
paywall, else the first in your list, exactly as it is in your app. It works in observer mode too. Texts are changed per
language: where a change has none in the customer's language, your own text stays. The picture of a changed paywall is
drawn on a customer's phone, so keep anything personal out of it. A new design still ships in an app update.

#### Paywalls in more than one place

If your app opens one paywall after onboarding and another one inside, say so. Each place then has its own live paywall
and its own test:

```swift
let onboarding = Paywall.Place("onboarding", name: "End of onboarding"), inside = Paywall.Place("inside", name: "In the app")
Revanie.shared.registerPaywalls([
    Paywall("film", name: "Film", place: onboarding), Paywall("mosaic", name: "Mosaic", place: onboarding),
    Paywall("panel", name: "Panel", place: inside),
])
let c = await Revanie.shared.paywall(at: "onboarding")
```

A paywall keeps the place it was first given. To use the same design in another place, register it again with another id.

#### Drawing the picture

`ImageRenderer` draws your view alone, outside your app's view tree. Three things to know:

- A view that reads `@Environment(Store.self)` **crashes** when nothing provides it. Pass what it needs in the picture
  too: `FilmPaywall(content).environment(Store.shared)`.
- `ScrollView`, video, maps and Metal views come out empty. Give the picture a plain stand-in: a `VStack` instead of the
  `ScrollView`, a still image instead of the video.
- Return nil when something isn't ready yet, such as prices that haven't loaded. RevanieKit asks again at a later launch.

#### Your app's own language setting

RevanieKit takes the texts to be in the language your app runs in. If people pick the language inside your app, pass it,
and register again when they change it: `registerPaywalls(paywalls, language: "tr")`. Revanie learns a language's texts
when a phone first opens the app in it, so open yours once in each language you want to edit.

### Buy

``Revanie/purchase(_:)`` runs the StoreKit purchase, sends the signed transaction to Revanie, waits for the signed
answer and only then finishes the transaction. It returns a ``PurchaseResult``:

```swift
switch try await Revanie.shared.purchase(package) {
case .purchased(let info, _):
    isPro = info.isActive("pro")       // already includes this purchase
case .cancelled:
    break                              // the customer closed the sheet; say nothing
case .pending:
    showPendingNote = true             // Ask to Buy or a bank; the answer arrives via customerInfoUpdates
}
```

If the network drops after Apple has charged the customer, the transaction stays unfinished. StoreKit hands it back at
the next launch and RevanieKit sends it again, so no paid purchase is lost.

### A complete SwiftUI paywall

```swift
import SwiftUI
import StoreKit
import RevanieKit

struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var offering: Offering?
    @State private var selected: Package?
    @State private var busy = false
    @State private var note: String?

    var body: some View {
        VStack(spacing: 20) {
            Text(offering?.metadata["title"] ?? "Go Pro").font(.largeTitle.bold())

            if let offering {
                ForEach(offering.packages) { package in
                    PackageRow(package: package, isSelected: package.id == selected?.id)
                        .onTapGesture { selected = package }
                }
            } else {
                ProgressView()
            }

            Button {
                Task { await buy() }
            } label: {
                Text(buttonTitle).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(selected == nil || busy)

            Button("Restore purchases") { Task { await restore() } }
                .font(.footnote)

            if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
        }
        .padding()
        .task { await load() }
    }

    private var buttonTitle: String {
        guard let product = selected?.product else { return "Continue" }
        if product.subscription?.introductoryOffer?.paymentMode == .freeTrial { return "Start free trial" }
        return "Subscribe for \(product.displayPrice)"
    }

    private func load() async {
        do {
            let offerings = try await Revanie.shared.offerings()
            offering = offerings.current
            let highlight = offering?.metadata["highlight"] ?? "annual"
            selected = offering?.package(highlight) ?? offering?.packages.first
        } catch {
            note = "The store is not reachable right now."
        }
    }

    private func buy() async {
        guard let selected else { return }
        busy = true
        defer { busy = false }
        do {
            switch try await Revanie.shared.purchase(selected) {
            case .purchased(let info, _):
                if info.isActive("pro") { dismiss() }
            case .cancelled:
                break
            case .pending:
                note = "Waiting for approval. Pro unlocks as soon as it comes through."
            }
        } catch {
            note = "The purchase didn't go through. You have not been charged twice; please try again."
        }
    }

    private func restore() async {
        busy = true
        defer { busy = false }
        if let info = try? await Revanie.shared.restorePurchases(), info.isActive("pro") {
            dismiss()
        } else {
            note = "No purchases to restore for this Apple Account."
        }
    }
}

private struct PackageRow: View {
    let package: Package
    let isSelected: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(package.product.displayName).font(.headline)
                if let offer = package.product.subscription?.introductoryOffer, offer.paymentMode == .freeTrial {
                    Text("Free for \(offer.period.value) \(unit(offer.period.unit))").font(.caption)
                }
            }
            Spacer()
            Text(package.product.displayPrice)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).stroke(isSelected ? Color.accentColor : .secondary.opacity(0.3), lineWidth: 2))
    }

    private func unit(_ unit: Product.SubscriptionPeriod.Unit) -> String {
        switch unit {
        case .day: "days"
        case .week: "weeks"
        case .month: "months"
        case .year: "years"
        @unknown default: "periods"
        }
    }
}
```

The free-trial check above only tells you that the product has a trial. Whether *this* customer still qualifies is
StoreKit's call: use `product.subscription?.isEligibleForIntroOffer` (iOS 16+) before promising a trial.

### Restore purchases

App Review expects a "Restore purchases" button on every paywall. ``Revanie/restorePurchases()`` asks the App Store for
everything this Apple Account bought (it may ask the customer to sign in), sends it to Revanie and returns the new
``CustomerInfo``. Call it only from that button. To bring purchases across without a prompt, for example once after
moving from your own StoreKit code, use ``Revanie/syncPurchases()``.

### Gating features

Check entitlements, not products. Your code asks `info.isActive("pro")`, and Revanie decides which products grant
`pro`. A new lifetime product, a cheaper annual plan or a promotional product then needs a change in Revanie, not in
the app.
