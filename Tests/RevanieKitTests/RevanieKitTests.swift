import CryptoKit
import Foundation
import Testing
@testable import RevanieKit

// A stub server: answers every request from `handler`, signing with a test key the way api.revanie.app does.
final class Stub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data, Bool))?
    nonisolated(unsafe) static var key = Curve25519.Signing.PrivateKey()
    nonisolated(unsafe) static var seen: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Stub.seen.append(request)
        do {
            guard let (status, body, sign) = try Stub.handler?(request) else { throw URLError(.notConnectedToInternet) }
            var headers = ["content-type": "application/json"]
            if sign, let nonce = request.value(forHTTPHeaderField: "x-revanie-nonce") {
                var m = Data((nonce + ".").utf8); m.append(body)
                headers["x-revanie-signature"] = try Stub.key.signature(for: m).base64EncodedString()
            }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

func stubAPI() -> API {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Stub.self]
    return API(apiKey: "rv_pk_test_0123456789abcdef", base: URL(string: "https://api.test")!,
               publicKeyBase64: Stub.key.publicKey.rawRepresentation.base64EncodedString(), session: URLSession(configuration: config))
}

// What the server sends (backend/src/sdk.ts customerInfo), byte for byte in shape.
let serverInfo = """
{"appUserID":"alice","appAccountToken":"0b5c3a1e-1c2d-4e5f-8a9b-0c1d2e3f4a5b","entitlements":{"pro":{"identifier":"pro","active":true,"productIdentifier":"eph.pro.annual","expiresDate":1890000000000,"willRenew":true,"periodType":"trial","store":"app_store","isSandbox":false,"latestPurchaseDate":1764000000000},"old":{"identifier":"old","active":false,"productIdentifier":"eph.old","expiresDate":null,"willRenew":false,"periodType":"normal","store":"app_store","isSandbox":true,"latestPurchaseDate":1700000000000}},"activeSubscriptions":["eph.pro.annual"],"allPurchasedProductIdentifiers":["eph.pro.annual","eph.old"],"requestDate":1764300000000}
"""

@Suite(.serialized) struct RevanieKitTests {
    @Test func signatureCheck() throws {
        let key = Curve25519.Signing.PrivateKey()
        let body = Data(serverInfo.utf8)
        var m = Data("n1.".utf8); m.append(body)
        let sig = try key.signature(for: m).base64EncodedString()
        #expect(API.verify(body: body, nonce: "n1", signature: sig, key: key.publicKey))
        #expect(!API.verify(body: body, nonce: "n2", signature: sig, key: key.publicKey))                       // replayed
        #expect(!API.verify(body: Data(serverInfo.replacingOccurrences(of: "\"active\":false", with: "\"active\":true").utf8),
                            nonce: "n1", signature: sig, key: key.publicKey))                                    // changed
        #expect(!API.verify(body: body, nonce: "n1", signature: sig, key: Curve25519.Signing.PrivateKey().publicKey))  // not Revanie
    }

    @Test func decodesServerCustomerInfo() throws {
        let info = try JSONDecoder().decode(CustomerInfo.self, from: Data(serverInfo.utf8))
        #expect(info.isActive("pro"))
        #expect(!info.isActive("old"))
        #expect(!info.isActive("missing"))
        #expect(info.activeEntitlements.keys.sorted() == ["pro"])
        #expect(info.entitlements["pro"]?.periodType == .trial)
        #expect(info.entitlements["old"]?.expiration == nil)
    }

    @Test func clientSendsKeyAndNonceAndTrustsOnlySignedAnswers() async throws {
        Stub.seen = []
        Stub.handler = { _ in (200, Data(serverInfo.utf8), true) }
        let info = try await stubAPI().customer("alice")
        #expect(info.appUserID == "alice")
        let req = try #require(Stub.seen.last)
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer rv_pk_test_0123456789abcdef")
        #expect((req.value(forHTTPHeaderField: "x-revanie-nonce") ?? "").count >= 16)
        #expect(req.url?.path == "/sdk/v1/customers/alice")

        Stub.handler = { _ in (200, Data(serverInfo.utf8), false) }      // unsigned: someone in the middle
        await #expect(throws: RevanieError.untrustedResponse) { try await stubAPI().customer("alice") }

        Stub.handler = { _ in (400, Data(#"{"error":"bundle_mismatch"}"#.utf8), false) }
        await #expect(throws: RevanieError.server(status: 400, code: "bundle_mismatch")) { try await stubAPI().post(transactions: ["x"], for: "alice") }
    }

    @Test func anonymousIdIsKeptAndCacheServesOffline() async throws {
        let suite = "revaniekit.test.\(UUID().uuidString)"
        Stub.handler = { req in
            let id = req.url!.lastPathComponent.removingPercentEncoding!
            return (200, Data(serverInfo.replacingOccurrences(of: "\"alice\"", with: "\"\(id)\"").utf8), true)
        }
        let engine = Engine(api: stubAPI(), appUserID: nil, completedBy: .revanie, suite: suite)
        let anon = await engine.appUserID
        #expect(anon.hasPrefix("$rv_anon_"))
        let first = try await engine.customerInfo(policy: .fetchCurrent)
        #expect(first.isActive("pro"))

        // a new launch keeps the same anonymous user and its last signed answer
        let again = Engine(api: stubAPI(), appUserID: nil, completedBy: .revanie, suite: suite)
        #expect(await again.appUserID == anon)
        Stub.handler = { _ in throw URLError(.notConnectedToInternet) }
        let offline = try await again.customerInfo(policy: .fetchCurrent)
        #expect(offline.isActive("pro"))
        Stub.handler = { _ in (429, Data(#"{"error":"rate_limited"}"#.utf8), false) }
        #expect(try await again.customerInfo(policy: .fetchCurrent).isActive("pro"))      // busy: still the cache
        Stub.handler = { _ in (503, Data(), false) }
        #expect(try await again.customerInfo(policy: .fetchCurrent).isActive("pro"))      // down: still the cache
        UserDefaults().removePersistentDomain(forName: suite)
    }

    @Test func logInSwitchesUserAndLogOutStartsFresh() async throws {
        let suite = "revaniekit.test.\(UUID().uuidString)"
        Stub.handler = { req in
            if req.url!.path.hasSuffix("/login") { return (200, Data(serverInfo.utf8), true) }
            let id = req.url!.lastPathComponent.removingPercentEncoding!
            return (200, Data(serverInfo.replacingOccurrences(of: "\"alice\"", with: "\"\(id)\"").utf8), true)
        }
        let engine = Engine(api: stubAPI(), appUserID: nil, completedBy: .revanie, suite: suite)
        let info = try await engine.logIn("alice")
        #expect(info.appUserID == "alice")
        #expect(await engine.appUserID == "alice")
        _ = try await engine.logOut()
        #expect(await engine.appUserID.hasPrefix("$rv_anon_"))
        UserDefaults().removePersistentDomain(forName: suite)
    }

    @Test func recordPurchaseSendsTheAppsOwnPurchaseForThisCustomer() async throws {
        let suite = "revaniekit.test.\(UUID().uuidString)"
        nonisolated(unsafe) var posted: (path: String, body: [String: Any])?
        Stub.handler = { req in
            if req.httpMethod == "POST" {
                let body = req.httpBody ?? req.httpBodyStream.map { s in
                    s.open(); defer { s.close() }
                    var d = Data(); var buf = [UInt8](repeating: 0, count: 4096)
                    while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; d.append(buf, count: n) }
                    return d
                } ?? Data()
                posted = (req.url!.path, (try JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:])
            }
            return (200, Data(serverInfo.utf8), true)
        }
        let engine = Engine(api: stubAPI(), appUserID: "alice", completedBy: .myApp, suite: suite)
        let info = try await engine.record(jws: "header.payload.signature")
        #expect(info.isActive("pro"))
        #expect(posted?.path == "/sdk/v1/customers/alice/transactions")
        #expect(posted?.body["transactions"] as? [String] == ["header.payload.signature"])
        UserDefaults().removePersistentDomain(forName: suite)
    }

    @Test func periodTypesNewerThanThisVersionReadAsNormal() throws {
        func decode(_ v: String) throws -> EntitlementInfo.PeriodType {
            let json = serverInfo.replacingOccurrences(of: "\"periodType\":\"trial\"", with: "\"periodType\":\"\(v)\"")
            return try JSONDecoder().decode(CustomerInfo.self, from: Data(json.utf8)).entitlements["pro"]!.periodType
        }
        #expect(try decode("trial") == .trial)
        #expect(try decode("intro") == .intro)
        #expect(try decode("something_new") == .normal)
    }

    @Test func aRecordedPurchaseThatCantBeSentIsSentAtTheNextLaunch() async throws {
        let suite = "revaniekit.test.\(UUID().uuidString)"
        Stub.handler = { _ in throw URLError(.notConnectedToInternet) }
        let engine = Engine(api: stubAPI(), appUserID: "alice", completedBy: .myApp, suite: suite)
        await #expect(throws: RevanieError.self) { try await engine.record(jws: "a.b.c") }
        #expect(UserDefaults(suiteName: suite)?.stringArray(forKey: "pendingRecorded") == ["alice\ta.b.c"])

        nonisolated(unsafe) var sent = 0
        Stub.handler = { req in
            if req.httpMethod == "POST" { sent += 1 }
            return (200, Data(serverInfo.utf8), true)
        }
        let next = Engine(api: stubAPI(), appUserID: "alice", completedBy: .myApp, suite: suite)
        await next.resendRecorded()
        #expect(sent == 1)
        #expect(UserDefaults(suiteName: suite)?.stringArray(forKey: "pendingRecorded") == [])

        // a key problem keeps it: the purchase itself is fine
        UserDefaults(suiteName: suite)?.set(["good.jws.x"], forKey: "pendingRecorded")
        Stub.handler = { _ in (401, Data(#"{"error":"unauthorized"}"#.utf8), false) }
        await next.resendRecorded()
        #expect(UserDefaults(suiteName: suite)?.stringArray(forKey: "pendingRecorded") == ["good.jws.x"])

        // one Revanie will never accept is dropped, not retried forever
        UserDefaults(suiteName: suite)?.set(["bad.jws.x"], forKey: "pendingRecorded")
        Stub.handler = { _ in (400, Data(#"{"error":"invalid_transaction"}"#.utf8), false) }
        await next.resendRecorded()
        #expect(UserDefaults(suiteName: suite)?.stringArray(forKey: "pendingRecorded") == [])
        UserDefaults().removePersistentDomain(forName: suite)
    }

    /// Answers for whichever id was asked about.
    static func answer(_ req: URLRequest) -> (Int, Data, Bool) {
        let id = req.url!.pathComponents[4].removingPercentEncoding!
        return (200, Data(serverInfo.replacingOccurrences(of: "\"alice\"", with: "\"\(id)\"").utf8), true)
    }

    @Test func loggingOutWhileAnonymousKeepsTheCustomer() async throws {
        let suite = "revaniekit.test.\(UUID().uuidString)"
        Stub.handler = Self.answer
        let engine = Engine(api: stubAPI(), appUserID: nil, completedBy: .revanie, suite: suite)
        let before = await engine.appUserID
        _ = try await engine.logOut()
        #expect(await engine.appUserID == before)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    @Test func aLateAnswerForThePreviousUserIsDropped() async throws {
        let suite = "revaniekit.test.\(UUID().uuidString)"
        Stub.handler = { req in
            if req.url!.lastPathComponent == "alice" { Thread.sleep(forTimeInterval: 0.4) }
            return Self.answer(req)
        }
        let engine = Engine(api: stubAPI(), appUserID: "alice", completedBy: .revanie, suite: suite)
        async let late = engine.customerInfo(policy: .fetchCurrent)
        try await Task.sleep(nanoseconds: 100_000_000)
        _ = try await engine.logOut()
        let anon = await engine.appUserID
        #expect(try await late.appUserID == anon)
        #expect(try await engine.customerInfo(policy: .cachedOrFetched).appUserID == anon)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    @Test func rememberedAccessEndsAFewDaysAfterItsDate() throws {
        let info = try JSONDecoder().decode(CustomerInfo.self, from: Data(serverInfo.utf8))
        let end = Date(timeIntervalSince1970: 1_890_000_000)
        #expect(info.remembered(at: end.addingTimeInterval(86_400)).isActive("pro"))
        let later = info.remembered(at: end.addingTimeInterval(4 * 86_400))
        #expect(!later.isActive("pro"))
        #expect(later.activeSubscriptions.isEmpty)
        #expect(later.entitlements["pro"]?.willRenew == false)
    }

    @Test func offeringsStillOpenWhenRevanieIsDown() async throws {
        let suite = "revaniekit.test.\(UUID().uuidString)"
        let doc = #"{"current":"default","offerings":[{"identifier":"default","name":"Default","isCurrent":true,"packages":[{"identifier":"annual","productId":"p"}]}]}"#
        Stub.handler = { _ in (200, Data(doc.utf8), true) }
        let engine = Engine(api: stubAPI(), appUserID: "alice", completedBy: .revanie, suite: suite)
        #expect(try await engine.offeringsDoc().current == "default")
        Stub.handler = { _ in (503, Data(), false) }
        #expect(try await engine.offeringsDoc().offerings.first?.packages.first?.productId == "p")
        UserDefaults().removePersistentDomain(forName: suite)
    }

    @Test func aPaidPurchaseIsTriedAgainAndAQueuedOneKeepsItsUser() async throws {
        let suite = "revaniekit.test.\(UUID().uuidString)"
        nonisolated(unsafe) var paths: [String] = []
        Stub.handler = { req in
            paths.append(req.url!.path)
            return paths.count < 3 ? (503, Data(), false) : Self.answer(req)
        }
        let engine = Engine(api: stubAPI(), appUserID: "alice", completedBy: .myApp, suite: suite)
        #expect(try await engine.sendPaid("a.b.c", for: "alice", waits: [0, 0]).isActive("pro"))
        #expect(paths.count == 3)

        UserDefaults(suiteName: suite)?.set(["bob\tx.y.z"], forKey: "pendingRecorded")
        await engine.resendRecorded()
        #expect(paths.last == "/sdk/v1/customers/bob/transactions")
        #expect(try await engine.customerInfo(policy: .cachedOrFetched).appUserID == "alice")
        UserDefaults().removePersistentDomain(forName: suite)
    }
}
