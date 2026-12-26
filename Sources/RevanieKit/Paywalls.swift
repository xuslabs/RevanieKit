import Foundation
import ImageIO

/// A paywall your app draws itself. Tell Revanie which ones you have with ``Revanie/registerPaywalls(_:)``; then pick the
/// live one, or test up to four of them, in the Revanie app without shipping an update.
public struct Paywall: Sendable, Identifiable {
    /// Your code's name for it: 1–64 letters, digits, `_`, `-` or `.`. Give a changed design a new one.
    public let id: String
    /// What Revanie shows.
    public let name: String
    /// A picture of it (PNG, JPEG or HEIC data) for the list in Revanie. Made smaller on the device and sent once; called
    /// only when Revanie has none.
    public let preview: (@Sendable () async -> Data?)?

    public init(_ id: String, name: String, preview: (@Sendable () async -> Data?)? = nil) {
        self.id = id
        self.name = name
        self.preview = preview
    }
}

struct PaywallAnswer: Decodable { let paywall: String? }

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
