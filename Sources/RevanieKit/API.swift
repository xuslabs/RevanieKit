import CryptoKit
import Foundation

/// Talks to api.revanie.app. Every answer must carry Revanie's Ed25519 signature over the request's nonce and the
/// exact body; anything else is treated as if the network failed (Trusted Entitlements).
struct API: Sendable {
    /// Revanie's SDK signing key (public half). The private half lives only on the server.
    static let revaniePublicKey = "ZIquI7IVWtkUWuNvXfJqWENJfPQKElFxxwDwPNVXuy0="

    let apiKey: String
    let base: URL
    let publicKey: Curve25519.Signing.PublicKey
    let session: URLSession

    init(apiKey: String, base: URL = URL(string: "https://api.revanie.app")!, publicKeyBase64: String = API.revaniePublicKey,
         session: URLSession = .shared) {
        self.apiKey = apiKey
        self.base = base
        // A malformed key would make every answer untrusted; that is the safe failure.
        self.publicKey = (try? Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: publicKeyBase64) ?? Data()))
            ?? (try! Curve25519.Signing.PublicKey(rawRepresentation: Data(repeating: 0, count: 32)))
        self.session = session
    }

    func customer(_ appUserID: String) async throws -> CustomerInfo {
        try await signedCall("GET", "sdk/v1/customers/\(escape(appUserID))", body: nil)
    }

    /// `passive`: nobody asked for it (a renewal arriving in the background), so a purchase stays with whoever bought it.
    func post(transactions: [String], for appUserID: String, passive: Bool = false) async throws -> CustomerInfo {
        var body: [String: Any] = ["transactions": transactions]
        if passive { body["passive"] = true }
        return try await signedCall("POST", "sdk/v1/customers/\(escape(appUserID))/transactions", body: body)
    }

    func logIn(from current: String, to next: String) async throws -> CustomerInfo {
        try await signedCall("POST", "sdk/v1/customers/\(escape(current))/login", body: ["newAppUserID": next])
    }

    /// The offerings as this customer should see them: with an A/B test running, their side is `current`.
    /// The checked body comes along, so the last good answer can be kept for when Revanie can't be reached.
    func offerings(for appUserID: String) async throws -> (OfferingsDoc, Data) {
        let data = try await signedData("GET", "sdk/v1/customers/\(escape(appUserID))/offerings", body: nil)
        return (try JSONDecoder().decode(OfferingsDoc.self, from: data), data)
    }

    func setAttributes(_ attributes: [String: String?], for appUserID: String) async throws {
        let body = attributes.mapValues { $0 as Any? ?? NSNull() }
        _ = try await raw("POST", "sdk/v1/customers/\(escape(appUserID))/attributes", body: ["attributes": body], nonce: nil)
    }

    /// What the app's products are called and cost, as StoreKit loaded them, so the developer sees them in Revanie.
    func reportProducts(_ products: [[String: String]], storefront: String?) async throws {
        var body: [String: Any] = ["products": products]
        if let storefront { body["storefront"] = storefront }
        _ = try await raw("POST", "sdk/v1/products", body: body, nonce: nil)
    }

    /// The paywalls this build has; the answer names the ones Revanie has no picture of.
    func registerPaywalls(_ paywalls: [Paywall], language: String) async throws -> [String] {
        struct Out: Decodable { let needs: [String] }
        let list = paywalls.map { p -> [String: Any] in
            var o: [String: Any] = ["id": p.id, "name": p.name, "texts": p.texts.map { ["key": $0.key, "name": $0.name, "value": $0.value] }]
            if let l = p.plans {
                var plans: [String: Any] = ["shown": l.shown, "all": l.all]
                if let front = l.front { plans["front"] = front }
                o["plans"] = plans
            }
            if let place = p.place { o["place"] = ["id": place.id, "name": place.name] }
            return o
        }
        let (data, _) = try await raw("PUT", "sdk/v1/paywalls", body: ["language": language, "paywalls": list], nonce: nil)
        return try JSONDecoder().decode(Out.self, from: data).needs
    }

    func sendPicture(_ jpeg: Data, of paywall: String) async throws {
        _ = try await raw("PUT", "sdk/v1/paywalls/\(escape(paywall))/image", body: ["jpeg": jpeg.base64EncodedString()], nonce: nil)
    }

    /// Which paywall this customer should see (`paywall` nil: the app's own first one), and what is changed in it; with
    /// `shown`, also that this version was on screen `ago` ms ago.
    func paywall(for appUserID: String, known: [Paywall], language: String, shown: String? = nil, ago: Int = 0, test: String? = nil) async throws -> PaywallAnswer {
        var has: [String: Any] = [:]
        for p in known { has[p.id] = ["texts": p.texts.map(\.key), "plans": p.plans?.all ?? []] }
        var body: [String: Any] = ["known": has, "language": language]
        if let shown { body["shown"] = shown; body["ago"] = ago; if let test { body["test"] = test } }
        return try await signedCall("POST", "sdk/v1/customers/\(escape(appUserID))/paywall", body: body)
    }

    // MARK: -

    private func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~$@:+"))) ?? s }

    private func signedCall<T: Decodable>(_ method: String, _ path: String, body: [String: Any]?) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await signedData(method, path, body: body))
    }

    private func signedData(_ method: String, _ path: String, body: [String: Any]?) async throws -> Data {
        let nonce = Self.nonce()
        let (data, response) = try await raw(method, path, body: body, nonce: nonce)
        guard let sig = response.value(forHTTPHeaderField: "x-revanie-signature"),
              Self.verify(body: data, nonce: nonce, signature: sig, key: publicKey) else { throw RevanieError.untrustedResponse }
        return data
    }

    private func raw(_ method: String, _ path: String, body: [String: Any]?, nonce: String?) async throws -> (Data, HTTPURLResponse) {
        var r = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: 20)
        r.httpMethod = method
        r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("RevanieKit/\(Revanie.version)", forHTTPHeaderField: "X-Revanie-SDK")
        if Self.isTestInstall { r.setValue("test", forHTTPHeaderField: "X-Revanie-Install") }
        if let nonce { r.setValue(nonce, forHTTPHeaderField: "x-revanie-nonce") }
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: r) } catch { throw RevanieError.network(error.localizedDescription) }
        guard let http = resp as? HTTPURLResponse else { throw RevanieError.network("no response") }
        guard (200..<300).contains(http.statusCode) else {
            let code = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw RevanieError.server(status: http.statusCode, code: code)
        }
        return (data, http)
    }

    /// Not from the App Store: TestFlight, App Review, Xcode or the simulator. Revanie leaves these out of downloads.
    static let isTestInstall: Bool = {
        #if DEBUG || targetEnvironment(simulator)
        return true
        #else
        return isSandboxReceipt(Bundle.main.appStoreReceiptURL)
        #endif
    }()
    /// Apple names the receipt of an install outside the App Store `sandboxReceipt`; an App Store one is `receipt`.
    static func isSandboxReceipt(_ url: URL?) -> Bool { url?.lastPathComponent == "sandboxReceipt" }

    static func nonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 18)
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
    }

    static func verify(body: Data, nonce: String, signature: String, key: Curve25519.Signing.PublicKey) -> Bool {
        guard let sig = Data(base64Encoded: signature) else { return false }
        var message = Data((nonce + ".").utf8)
        message.append(body)
        return key.isValidSignature(sig, for: message)
    }
}
