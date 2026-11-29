import XCTest
import StoreKit
import StoreKitTest
@_spi(Testing) import RevanieKit

/// RevanieKit against a real Revanie server running locally (`wrangler dev --env dev` in revenue-console/backend, seeded
/// with this demo app, its SDK key, a "pro" entitlement, a second offering "sale" with only the lifetime package, an owner
/// token `rv_local_owner_e2e` for account acct-e2e, and this Mac's StoreKit testing certificate), with StoreKit
/// testing (Demo.storekit). Skipped when no local server answers.
final class EndToEndTests: XCTestCase {
    static let base = URL(string: "http://127.0.0.1:8787")!
    static let key = "rv_pk_demo_local_0123456789"
    static let serverKey = "9Md+iuaqwOItYoed8JQVFf8TRfA0WnIknvzoh9L4K6Y="   // the local server's throwaway SDK signing key

    override func setUp() async throws {
        let up = try? await URLSession.shared.data(from: Self.base.appendingPathComponent("health"))
        try XCTSkipIf(up == nil, "local Revanie server not running")
    }

    func testPurchaseUnlocksAndRefundLocks() async throws {
        let session = try SKTestSession(configurationFileNamed: "Demo")
        session.resetToDefaultState(); session.disableDialogs = true; session.clearTransactions()
        let revanie = Revanie.configure(apiKey: Self.key, baseURL: Self.base, publicKeyBase64: Self.serverKey)
        _ = try await revanie.logIn("e2e-\(UUID().uuidString.prefix(8))")   // configure runs once per process; a fresh customer

        // a new customer: nothing unlocked, a token for StoreKit
        let before = try await revanie.customerInfo(fetchPolicy: .fetchCurrent)
        XCTAssertFalse(before.isActive("pro"))
        XCTAssertNotNil(UUID(uuidString: before.appAccountToken))

        // offerings come from Revanie, products from StoreKit
        let offerings = try await revanie.offerings()
        XCTAssertEqual(offerings.current?.identifier, "default")
        XCTAssertEqual(offerings.current?.packages.map(\.identifier), ["monthly", "lifetime"])
        XCTAssertEqual(offerings.current?.packages.first?.product.displayName, "Pro Monthly")

        // a purchase made outside RevanieKit's purchase() (like a renewal or Ask to Buy approval) reaches Revanie through
        // the transaction listener and unlocks "pro"
        let updates = await revanie.customerInfoUpdates
        try await session.buyProduct(identifier: "demo.pro.monthly")
        let unlocked = try await first(updates, within: 20) { $0.isActive("pro") }
        XCTAssertEqual(unlocked.entitlements["pro"]?.productIdentifier, "demo.pro.monthly")
        XCTAssertEqual(unlocked.entitlements["pro"]?.isSandbox, true)
        XCTAssertEqual(unlocked.activeSubscriptions, ["demo.pro.monthly"])

        // the same answer from the server, signed, on a fresh request
        let fresh = try await revanie.customerInfo(fetchPolicy: .fetchCurrent)
        XCTAssertTrue(fresh.isActive("pro"))

        // StoreKit refunds it: the revoked transaction comes through the listener, Revanie locks "pro" again
        var txId: UInt64?
        for await r in Transaction.currentEntitlements { if case .verified(let t) = r, t.productID == "demo.pro.monthly" { txId = t.id } }
        try session.refundTransaction(identifier: UInt(try XCTUnwrap(txId)))
        let locked = try await first(updates, within: 20) { !$0.isActive("pro") }
        XCTAssertFalse(locked.isActive("pro"))
    }

    /// An A/B test between "default" and "sale" (seeded with only the lifetime package): every customer keeps their side,
    /// both sides get customers, and offerings() tells Revanie the products' real names and prices.
    func testABSidesAndProductReport() async throws {
        let app = "v1/apps/44444444-4444-4444-4444-444444444444"
        UserDefaults(suiteName: "com.revanie.kit.testing")?.removeObject(forKey: "reportedProducts")
        let started = try await owner("POST", "\(app)/experiments", ["offerings": ["default", "sale"], "weights": [50, 50]])
        let id = try XCTUnwrap(started["id"] as? String)
        addTeardownBlock { _ = try? await Self.owner("POST", "\(app)/experiments/\(id)/stop", [:]) }

        var sides: [String: Int] = [:]
        let revanie = Revanie.configure(apiKey: Self.key, baseURL: Self.base, publicKeyBase64: Self.serverKey)
        for i in 0..<12 {
            _ = try await revanie.logIn("ab-\(i)-\(UUID().uuidString.prefix(6))")   // signed-in user to signed-in user: a switch
            let first = try await revanie.offerings()
            let again = try await revanie.offerings()
            let side = try XCTUnwrap(first.current?.identifier)
            XCTAssertEqual(again.current?.identifier, side, "a customer must keep their side")
            XCTAssertEqual(first.all.keys.sorted(), ["default", "sale"])
            if side == "sale" { XCTAssertEqual(first.current?.packages.map(\.identifier), ["lifetime"]) }
            sides[side, default: 0] += 1
        }
        XCTAssertEqual(sides.keys.sorted(), ["default", "sale"], "12 customers at 50/50 should reach both sides: \(sides)")

        // the server counts them on the test
        let shaped = try await owner("GET", "\(app)/experiments", nil)
        let x = try XCTUnwrap(shaped["running"] as? [String: Any])
        XCTAssertEqual(x["id"] as? String, id)
        let counted = (x["sides"] as? [[String: Any]])?.compactMap { $0["customers"] as? Int }.reduce(0, +)
        XCTAssertEqual(counted, 12)

        // names and prices arrive in the background
        var products: [String: [String: Any]] = [:]
        for _ in 0..<20 where products.count < 2 {
            products = (try await owner("GET", "\(app)/catalog", nil)["products"] as? [String: [String: Any]]) ?? [:]
            if products.count < 2 { try await Task.sleep(for: .milliseconds(500)) }
        }
        XCTAssertEqual(products["demo.pro.monthly"]?["name"] as? String, "Pro Monthly")
        XCTAssertNotNil(products["demo.lifetime"]?["displayPrice"] as? String)
    }

    /// The developer's own calls (what the Revanie app does), with the local owner token the seed adds.
    @discardableResult
    static func owner(_ method: String, _ path: String, _ body: [String: Any]?) async throws -> [String: Any] {
        var r = URLRequest(url: base.appendingPathComponent(path))
        r.httpMethod = method
        r.setValue("Bearer rv_local_owner_e2e", forHTTPHeaderField: "authorization")
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body); r.setValue("application/json", forHTTPHeaderField: "content-type") }
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw URLError(.badServerResponse, userInfo: ["body": String(decoding: d, as: UTF8.self), "code": code]) }
        return (try JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }
    private func owner(_ m: String, _ p: String, _ b: [String: Any]?) async throws -> [String: Any] { try await Self.owner(m, p, b) }

    /// The first value from the stream that matches, or a failure after `seconds`.
    private func first(_ s: AsyncStream<CustomerInfo>, within seconds: Double, where ok: @escaping @Sendable (CustomerInfo) -> Bool) async throws -> CustomerInfo {
        try await withThrowingTaskGroup(of: CustomerInfo?.self) { g in
            g.addTask { for await i in s where ok(i) { return i }; return nil }
            g.addTask { try await Task.sleep(for: .seconds(seconds)); return nil }
            let r = try await g.next() ?? nil
            g.cancelAll()
            return try XCTUnwrap(r, "no matching CustomerInfo within \(seconds)s")
        }
    }
}
