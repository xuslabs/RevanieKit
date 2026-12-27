import Foundation
import ImageIO

/// A paywall your app draws itself. Tell Revanie which ones you have with ``Revanie/registerPaywalls(_:language:)``; then pick the
/// live one, change its texts and plans, or test up to four, in the Revanie app without shipping an update.
public struct Paywall: Sendable, Identifiable {
    /// A text that can be changed from Revanie, with what it says in your app now, in the language the app is running in.
    public struct Text: Sendable, Equatable {
        public let key: String, name: String, value: String
        /// `key` is what you ask ``PaywallContent/text(_:)`` for; `name` is what Revanie calls it ("Title").
        public init(_ key: String, name: String, value: String) { self.key = key; self.name = name; self.value = value }
    }

    /// The products the paywall offers: the ones it shows now, the one it puts in front, and all it could show.
    public struct Plans: Sendable, Equatable {
        public let shown: [String], front: String?, all: [String]
        public init(_ shown: [String], front: String? = nil, all: [String]? = nil) {
            self.shown = shown; self.front = front; self.all = all ?? shown
        }
    }

    /// Where in your app a paywall opens. Each place has its own live paywall and its own test in Revanie.
    public struct Place: Sendable, Equatable {
        public let id: String, name: String
        /// `id` is what you ask ``Revanie/paywall(at:)`` for (letters, digits, `_`, `-` or `.`); `name` is what Revanie calls it.
        public init(_ id: String, name: String) { self.id = id; self.name = name }
    }

    /// Your code's name for it: 1–64 letters, digits, `_`, `-` or `.`. Give a new design a new one.
    public let id: String
    /// What Revanie shows.
    public let name: String
    /// Where it opens; leave it out when your app shows paywalls in one place. It stays there: for another place, register
    /// the design again with another id.
    public let place: Place?
    /// What can be changed from Revanie. Leave both out for a paywall that can only be picked and tested as it is.
    public let texts: [Text]
    public let plans: Plans?
    /// A picture of it (PNG, JPEG or HEIC data) with the content given, for the list in Revanie. Made smaller on the device;
    /// called only when Revanie has none; return nil when it can't be drawn now, and it is asked for again at a later launch. It is drawn on a customer's phone: keep anything about them out of it.
    public let preview: (@Sendable (PaywallContent) async -> Data?)?

    public init(_ id: String, name: String, place: Place? = nil, texts: [Text] = [], plans: Plans? = nil, preview: (@Sendable (PaywallContent) async -> Data?)? = nil) {
        self.id = id
        self.name = name
        self.place = place
        self.texts = texts
        self.plans = plans
        self.preview = preview
    }

    /// As it is in the app.
    var original: PaywallContent {
        PaywallContent(id: id, version: id, plans: plans?.shown ?? [], frontPlan: plans?.front,
                       texts: Dictionary(texts.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a }))
    }

    /// With Revanie's changes, as far as this build knows them: nothing it didn't declare gets through.
    func content(_ a: PaywallAnswer) -> PaywallContent {
        var c = original
        for (key, value) in a.texts ?? [:] where c.texts[key] != nil && !value.isEmpty { c.texts[key] = value }
        if let wanted = a.plans, let plans {
            let shown = wanted.filter(plans.all.contains)
            if !shown.isEmpty { c.plans = shown; c.frontPlan = a.front.flatMap { shown.contains($0) ? $0 : nil } }
        }
        c.version = a.version ?? id
        c.test = a.test
        return c
    }
}

/// The paywall to show and what it says: your own words and plans, with the changes made in Revanie.
public struct PaywallContent: Sendable, Equatable {
    /// Which of your paywalls to draw.
    public internal(set) var id: String
    /// Which version of it: the same as `id`, or one changed in Revanie.
    public internal(set) var version: String
    /// The product ids to offer, in order.
    public internal(set) var plans: [String]
    /// The one to put in front.
    public internal(set) var frontPlan: String?
    var texts: [String: String]
    /// The test Revanie gave it for, if any.
    var test: String? = nil

    /// The text for a key you registered; empty for any other.
    public func text(_ key: String) -> String { texts[key] ?? "" }
}

struct PaywallAnswer: Codable {
    let paywall: String?
    var version: String? = nil, texts: [String: String]? = nil, plans: [String]? = nil, front: String? = nil, test: String? = nil, picture: Bool? = nil
}

enum PaywallPicture {
    /// At most 720 pixels on the long side, as JPEG small enough for the server.
    static func jpeg(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 720] as CFDictionary) else { return nil }
        for quality in [0.75, 0.5, 0.3] {
            let out = NSMutableData()
            guard let to = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(to), out.length <= 290_000 { return out as Data }
        }
        return nil
    }
}
