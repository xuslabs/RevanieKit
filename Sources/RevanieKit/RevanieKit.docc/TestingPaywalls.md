# A/B testing paywalls

Ship two or more paywall designs once, then test them and pick the winner from the Revanie app, without another update.

## Overview

The work is split in two:

| In your code, once | In the Revanie app, whenever you like |
|---|---|
| Draw each design | See them as pictures |
| Register them all with ``Revanie/registerPaywalls(_:language:)`` | Pick the live one |
| Draw the one ``Revanie/paywall(at:)`` returns | Start a test between 2 to 4 of them |
| Call ``Revanie/paywallShown(_:)`` when it is on screen | End the test and put the winner live for everyone |

Your code never decides who sees what. Don't pick a design at random, keep a flag for it or name a winner: draw what
Revanie returns.

### What is possible

- **Up to 20 paywalls** can be registered. **A test compares 2 to 4.** With more designs, test the winner against the
  rest in a second round.
- **One test at a time in each place.** An app that shows a paywall after onboarding and another one inside can run a
  test in each; see "Paywalls in more than one place" in <doc:BuildingAPaywall>.
- **A new design needs an app update.** Changing declared texts or plans, starting a test and picking the winner don't.
  A changed copy made in Revanie counts as another paywall, so one design is enough to test two headlines.
- **Prices come from the App Store.** A test can offer other products you already have there; it can't invent a price.
- Until someone picks a live one in Revanie, everyone sees the first paywall you registered.

### Set it up

```swift
Revanie.configure(apiKey: "rv_pk_…")
Revanie.shared.registerPaywalls([                 // the usual one first
    Paywall("film", name: "Film",
            texts: [.init("title", name: "Title", value: String(localized: "Sleep deeper"))],
            plans: .init(["pro.yearly", "pro.monthly"], front: "pro.yearly"),
            preview: { content in await FilmPaywall.picture(content) }),
    Paywall("mosaic", name: "Mosaic",
            texts: [.init("title", name: "Title", value: String(localized: "Sleep deeper"))],
            plans: .init(["pro.yearly", "pro.monthly"], front: "pro.yearly"),
            preview: { content in await MosaicPaywall.picture(content) }),
])
```

```swift
struct PaywallScreen: View {
    @State private var content: PaywallContent?

    var body: some View {
        Group {
            switch content?.id {
            case nil: ProgressView()
            case "mosaic": MosaicPaywall(content: content!)
            default: FilmPaywall(content: content!)
            }
        }
        .task {
            let c = await Revanie.shared.paywall()
            content = c
            Revanie.shared.paywallShown(c)
        }
    }
}
```

Drawing the picture is covered in <doc:BuildingAPaywall>.

### Who is counted

- Someone joins a test when ``Revanie/paywallShown(_:)`` says their side is on screen. Without that call a test has no
  results. If you draw something else than what you were given, don't call it.
- The same customer keeps the same side. The answer stays the same until the app is launched again, so a test you start
  or end reaches people at their next launch.
- **Older versions of your app are left out.** A test includes only builds that have every design in it. The others see
  the live paywall if they have it, else their own first one, and are not counted.
- Someone whose language a changed text doesn't cover is left out too.
- If Revanie can't answer within about two seconds, the last known paywall is shown, else your first one.
- Only real App Store purchases count as sales. Testers can still be counted as people who saw a side, so start the test
  after the version is out, not while it is on TestFlight.

### Read the result

Compare what each side earns **per person**, not totals. The sides are measured on trials, buyers and proceeds after
someone saw them, and Revanie shows how likely each is to have the best
buy rate. With few people, start with two designs: every
extra side makes the answer slower. Revanie never ends a test by itself.

### Check it before release

1. Run the app once. Every registered paywall appears in Revanie under the app's Paywalls, with its picture.
2. Give each design a debug switch of your own to look at it. Keep that switch out of the release build, and don't call
   ``Revanie/paywallShown(_:)`` for a design it forced.
3. Turn the network off and open the paywall: it still opens.
