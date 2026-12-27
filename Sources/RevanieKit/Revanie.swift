import Foundation
import StoreKit

/// RevanieKit's entry point.
///
/// ```swift
/// Revanie.configure(apiKey: "rv_pk_…")                       // at launch, before any UI
/// let offerings = try await Revanie.shared.offerings()
/// let result = try await Revanie.shared.purchase(offerings.current!.packages[0])
/// if try await Revanie.shared.customerInfo().isActive("pro") { … }
/// ```
public final class Revanie: Sendable {
    public static let version = "0.2.2"

    /// Who finishes StoreKit transactions. `.myApp` (observer mode) lets Revanie run next to your own purchase code or
    /// another SDK: Revanie records every transaction but never finishes one.
    public enum PurchasesCompletedBy: Sendable { case revanie, myApp }

    public enum FetchPolicy: Sendable {
        /// The cached answer if it is younger than five minutes, else the server's (falling back to the cache offline).
        case cachedOrFetched
        /// Always ask the server.
        case fetchCurrent
    }

    private static let holder = Holder()
    private let engine: Engine

    /// The configured instance. Call `configure` first.
    public static var shared: Revanie {
        guard let r = holder.value else { preconditionFailure("RevanieKit: call Revanie.configure(apiKey:) before Revanie.shared") }
        return r
    }
    public static var isConfigured: Bool { holder.value != nil }
    /// The configured instance, or `nil` before `configure`: for apps that configure RevanieKit only sometimes.
    public static var sharedIfConfigured: Revanie? { holder.value }

    /// Starts RevanieKit: listens for StoreKit transactions (renewals, Ask to Buy, refunds, offer codes) and sends them to
    /// Revanie. Call once, as early as possible. `appUserID`: your own user id if you have one; otherwise an anonymous id is
    /// made and kept, and `logIn` can attach it to an account later.
    @discardableResult
    public static func configure(apiKey: String, appUserID: String? = nil, purchasesCompletedBy: PurchasesCompletedBy = .revanie) -> Revanie {
        configure(api: API(apiKey: apiKey), appUserID: appUserID, purchasesCompletedBy: purchasesCompletedBy, suite: suite)
    }

    /// Where the customer id is kept. A Mac app outside the sandbox shares its preferences with every other one, so there
    /// each app needs its own.
    private static var suite: String {
        #if os(macOS)
        "com.revanie.kit" + (Bundle.main.bundleIdentifier.map { ".\($0)" } ?? "")
        #else
        "com.revanie.kit"
        #endif
    }

    /// For tests and local development only: talk to another Revanie server (e.g. `wrangler dev`) that signs with its
    /// own key. Not part of the public API.
    @_spi(Testing) @discardableResult
    public static func configure(apiKey: String, baseURL: URL, publicKeyBase64: String, appUserID: String? = nil,
                                 purchasesCompletedBy: PurchasesCompletedBy = .revanie) -> Revanie {
        configure(api: API(apiKey: apiKey, base: baseURL, publicKeyBase64: publicKeyBase64), appUserID: appUserID,
                  purchasesCompletedBy: purchasesCompletedBy, suite: "com.revanie.kit.testing")
    }

    @discardableResult
    static func configure(api: API, appUserID: String?, purchasesCompletedBy: PurchasesCompletedBy, suite: String,
                          listen: Bool = true) -> Revanie {
        if let r = holder.value { return r }
        let r = Revanie(engine: Engine(api: api, appUserID: appUserID, completedBy: purchasesCompletedBy, suite: suite))
        holder.value = r
        if listen { Task { await r.engine.start() } }
        return r
    }

    private init(engine: Engine) { self.engine = engine }

    /// The current user's id (yours after `logIn`, else the anonymous one).
    public var appUserID: String { get async { await engine.appUserID } }
    public var isAnonymous: Bool { get async { await engine.appUserID.hasPrefix(Engine.anonPrefix) } }

    public func customerInfo(fetchPolicy: FetchPolicy = .cachedOrFetched) async throws -> CustomerInfo {
        try await engine.customerInfo(policy: fetchPolicy)
    }

    /// Every new CustomerInfo: after purchases, renewals arriving through StoreKit, restores, logins.
    public var customerInfoUpdates: AsyncStream<CustomerInfo> { get async { await engine.updates() } }

    /// The offerings set up in Revanie, with their StoreKit products loaded. Packages whose product StoreKit doesn't know
    /// (not yet approved, wrong id) are left out. While an A/B test runs in Revanie, `current` is this customer's side;
    /// the same customer always gets the same side.
    public func offerings() async throws -> Offerings { try await engine.offerings() }

    /// The paywalls your app has, the usual one first. Call once at launch, right after `configure`. They appear in the
    /// Revanie app with their pictures, where you pick the live one or start a test. At most 20.
    /// `language`: the one the texts are in, when your app has its own language setting ("tr"); otherwise the app's language
    /// is used. Call it again when the person changes it.
    public func registerPaywalls(_ paywalls: [Paywall], language: String? = nil) { Task { await engine.register(paywalls: paywalls, language: language) } }

    /// The paywall to show this customer, with the texts and plans to put in it: the live one or, while a test runs, their
    /// side of it. Never throws and answers within about two seconds: without Revanie it is the last known one, else the
    /// first you registered, as it is in your app. The same until the app is launched again.
    /// `place`: the ``Paywall/Place`` it opens in, by its id; not needed when your app has only one.
    public func paywall(at place: String? = nil) async -> PaywallContent { await engine.paywall(at: place) }

    /// Tell Revanie the paywall is on screen (`onAppear`). A test counts only people who really saw their side, so without
    /// this it has no results. Returns at once; while offline it is kept and sent later.
    public func paywallShown(_ paywall: PaywallContent) { let at = Date(); Task { await engine.shown(paywall.version, at: at, test: paywall.test) } }

    public func purchase(_ package: Package) async throws -> PurchaseResult { try await engine.purchase(package.product) }
    public func purchase(product: Product) async throws -> PurchaseResult { try await engine.purchase(product) }

    /// Observer mode (`.myApp`): tells Revanie about a purchase your own code made with `product.purchase()`. StoreKit hands
    /// that result straight back to your code, not through `Transaction.updates`, so RevanieKit can't see it otherwise.
    /// Call it right after `.success(.verified)` and before you finish the transaction, without awaiting it
    /// (`Task { try? await … }`); Revanie never finishes it. If it can't reach Revanie, it keeps the purchase on the
    /// device and sends it again by itself, for the same customer.
    /// Returns `nil` for a cancelled or pending purchase (a pending one arrives later through `Transaction.updates`).
    @discardableResult
    public func recordPurchase(_ result: Product.PurchaseResult) async throws -> CustomerInfo? {
        guard case .success(let verification) = result else { return nil }
        return try await recordPurchase(verification)
    }

    /// The same, for the verification result your code already unwrapped.
    @discardableResult
    public func recordPurchase(_ verification: VerificationResult<StoreKit.Transaction>) async throws -> CustomerInfo {
        guard case .verified = verification else { throw RevanieError.unverifiedTransaction }
        return try await engine.record(jws: verification.jwsRepresentation)
    }

    /// Asks the App Store for every purchase of this Apple account (it may ask the user to sign in), then tells Revanie.
    /// Call only from a "Restore purchases" button.
    public func restorePurchases() async throws -> CustomerInfo { try await engine.restore() }

    /// Sends the purchases StoreKit already knows on this device, without prompting. Use when moving to RevanieKit from
    /// your own code.
    public func syncPurchases() async throws -> CustomerInfo { try await engine.sync() }

    /// Switches to your user. What the anonymous user bought on this device goes with them.
    public func logIn(_ appUserID: String) async throws -> CustomerInfo { try await engine.logIn(appUserID) }

    /// Back to a fresh anonymous user (e.g. when your user signs out). Already anonymous: nothing changes, so it is safe to
    /// call whenever nobody is signed in.
    public func logOut() async throws -> CustomerInfo { try await engine.logOut() }

    /// Your own key–value notes on the customer, shown in Revanie (`nil` removes one). At most 50 keys.
    public func setAttributes(_ attributes: [String: String?]) async throws { try await engine.setAttributes(attributes) }
}

private final class Holder: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Revanie?
    var value: Revanie? {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); _value = newValue; lock.unlock() }
    }
}

// MARK: - engine

actor Engine {
    static let anonPrefix = "$rv_anon_"
    private let api: API
    private var sendingProducts: String?   // the product list being reported right now, so quick repeats don't send it again
    private let completedBy: Revanie.PurchasesCompletedBy
    private let defaults: UserDefaults
    private(set) var appUserID: String
    private var cached: CustomerInfo?
    private var cachedAt: Date?
    private var listeners: [UUID: AsyncStream<CustomerInfo>.Continuation] = [:]
    private var listener: Task<Void, Never>?
    private var unsent = false              // a purchase Revanie hasn't heard of yet
    private var retry: Task<Void, Never>?
    private var paywalls: [Paywall] = []
    private var paywallLanguage: String?                      // the app's own language setting, if it has one
    private var paywallAsk: [String: Task<PaywallAnswer?, Never>] = [:]   // this launch's question per place, asked at registration
    private var paywallGiven: [String: PaywallContent] = [:]  // what the app was told: the same until the next launch
    private var paywallsSeen: Set<String> = []
    private(set) var paywallSend: Task<Void, Never>?           // the list, the pictures and what was kept, in the background

    init(api: API, appUserID: String?, completedBy: Revanie.PurchasesCompletedBy, suite: String) {
        self.api = api
        self.completedBy = completedBy
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        self.defaults = defaults
        let saved = defaults.string(forKey: "appUserID")
        self.appUserID = appUserID ?? saved ?? Engine.anonPrefix + UUID().uuidString.lowercased()
        defaults.set(self.appUserID, forKey: "appUserID")
        if let d = defaults.data(forKey: "customerInfo"), let info = try? JSONDecoder().decode(CustomerInfo.self, from: d), info.appUserID == self.appUserID {
            cached = info
        }
    }

    func start() {
        guard listener == nil else { return }
        // Transactions that never got through (no network, app killed mid-purchase) come first, then everything new.
        listener = Task.detached(priority: .utility) { [weak self] in
            await self?.resendRecorded()
            for await result in StoreKit.Transaction.unfinished { await self?.handle(result) }
            for await result in StoreKit.Transaction.updates { await self?.handle(result) }
        }
    }

    // MARK: customer info

    func customerInfo(policy: Revanie.FetchPolicy) async throws -> CustomerInfo {
        if policy == .cachedOrFetched, let cached, let at = cachedAt, !unsent, Date().timeIntervalSince(at) < 300 { return cached }
        if unsent { await sendUnsent() }
        let id = appUserID
        do {
            let info = try await api.customer(id)
            // someone signed in or out meanwhile: this answer is about the previous user
            guard id == appUserID else { return try await customerInfo(policy: policy) }
            publish(info)
            return info
        } catch {
            guard id == appUserID else { return try await customerInfo(policy: policy) }
            // offline, Revanie busy (429) or down (5xx): the last signed answer is still the truth we have
            if let cached, Self.unreachable(error) { return cached.remembered() }
            throw error
        }
    }

    /// Offline, or Revanie busy or down: nothing wrong with the request itself.
    private static func unreachable(_ error: Error) -> Bool {
        switch error {
        case RevanieError.network: true
        case RevanieError.server(let status, _): status == 429 || status >= 500
        default: false
        }
    }

    func updates() -> AsyncStream<CustomerInfo> {
        let id = UUID()
        return AsyncStream { c in
            self.listeners[id] = c
            if let cached = self.cached { c.yield(cached.remembered()) }
            c.onTermination = { _ in Task { await self.drop(id) } }
        }
    }

    private func drop(_ id: UUID) { listeners[id] = nil }

    private func publish(_ info: CustomerInfo) {
        cached = info
        cachedAt = Date()
        if let d = try? JSONEncoder().encode(info) { defaults.set(d, forKey: "customerInfo") }
        for c in listeners.values { c.yield(info) }
    }

    // MARK: offerings

    func offerings() async throws -> Offerings {
        let doc = try await offeringsDoc()
        let ids = Set(doc.offerings.flatMap { $0.packages.map(\.productId) })
        let products = Dictionary(uniqueKeysWithValues: try await Product.products(for: ids).map { ($0.id, $0) })
        var all: [String: Offering] = [:]
        for o in doc.offerings {
            let packages = o.packages.compactMap { p in products[p.productId].map { Package(identifier: p.identifier, offeringIdentifier: o.identifier, product: $0) } }
            all[o.identifier] = Offering(identifier: o.identifier, name: o.name, metadata: (o.metadata ?? [:]).mapValues(\.text), packages: packages)
        }
        reportProducts(Array(products.values))
        return Offerings(current: doc.current.flatMap { all[$0] }, all: all)
    }

    /// The server's offerings; while it can't be reached, the last ones it sent, so the paywall still opens.
    func offeringsDoc() async throws -> OfferingsDoc {
        do {
            let (doc, data) = try await api.offerings(for: appUserID)
            defaults.set(data, forKey: "offerings")
            return doc
        } catch {
            if Self.unreachable(error), let d = defaults.data(forKey: "offerings"), let doc = try? JSONDecoder().decode(OfferingsDoc.self, from: d) { return doc }
            throw error
        }
    }

    /// Tells Revanie the products' names and prices, in the background, only when they changed since the last time
    /// (so the developer sees real names and prices; nothing here is used to decide access).
    private func reportProducts(_ products: [Product]) {
        guard !products.isEmpty else { return }
        let list: [[String: String]] = products.sorted { $0.id < $1.id }.map { p in
            var d = ["id": p.id, "name": p.displayName, "displayPrice": p.displayPrice, "price": "\(p.price)", "currency": p.priceFormatStyle.currencyCode]
            if let s = p.subscription?.subscriptionPeriod {
                let unit: String = switch s.unit { case .day: "D"; case .week: "W"; case .month: "M"; case .year: "Y"; @unknown default: "D" }
                d["period"] = "P\(s.value)\(unit)"
            }
            return d
        }
        let key = list.map { "\($0["id"] ?? "")=\($0["name"] ?? "")|\($0["displayPrice"] ?? "")" }.joined(separator: ";")
        guard defaults.string(forKey: "reportedProducts") != key, sendingProducts != key else { return }
        sendingProducts = key
        Task(priority: .utility) { [weak self] in await self?.sendProducts(list, key: key) }
    }

    private func sendProducts(_ list: [[String: String]], key: String) async {
        let storefront = await Storefront.current?.countryCode
        if (try? await api.reportProducts(list, storefront: storefront)) != nil { defaults.set(key, forKey: "reportedProducts") }
        sendingProducts = nil
    }

    // MARK: paywalls

    func register(paywalls list: [Paywall], language: String? = nil) {
        var ids = Set<String>()
        let before = self.language
        paywallLanguage = language
        if self.language != before { paywallGiven = [:] }       // the words change, their side of a test doesn't
        paywalls = Array(list.filter { ids.insert($0.id).inserted }.prefix(20))
        guard !paywalls.isEmpty else { return }
        paywallAsk = [:]
        for place in Set(paywalls.map(Self.placeOf)) { paywallAsk[place] = Task { await self.askPaywall(place) } }
        paywallSend = Task(priority: .utility) {
            await self.sendPaywalls()
            await self.sendPaywallProducts()
            await self.sendShown()
        }
    }

    /// The language the app itself is running in: the one its registered texts are in.
    private var language: String { paywallLanguage ?? Bundle.main.preferredLocalizations.first ?? "en" }

    private static func placeOf(_ p: Paywall) -> String { p.place?.id ?? "" }
    private func paywalls(in place: String) -> [Paywall] { paywalls.filter { Self.placeOf($0) == place } }
    private static func savedKey(_ place: String) -> String { place.isEmpty ? "paywall" : "paywall.\(place)" }

    /// Revanie's answer, or the last one it gave this user while it can't be reached. Nil: the app's own first paywall.
    private func askPaywall(_ place: String) async -> PaywallAnswer? {
        let id = appUserID, language = language
        do {
            let answer = try await api.paywall(for: id, known: paywalls(in: place), language: language)
            defaults.set(try? JSONEncoder().encode([id: [language: answer]]), forKey: Self.savedKey(place))
            if answer.picture == true { sendPicture(of: answer) }
            return answer
        } catch { return savedPaywall(place) }
    }

    private func savedPaywall(_ place: String) -> PaywallAnswer? {
        defaults.data(forKey: Self.savedKey(place)).flatMap { try? JSONDecoder().decode([String: [String: PaywallAnswer]].self, from: $0) }?[appUserID]?[language]
    }

    /// A version changed in Revanie can only be drawn by the app: the first phone that gets it sends its picture.
    private func sendPicture(of answer: PaywallAnswer) {
        guard let version = answer.version, let p = paywalls.first(where: { $0.id == answer.paywall }), let preview = p.preview else { return }
        let api = api, content = p.content(answer)
        Task(priority: .utility) {
            guard let data = await preview(content), let jpeg = PaywallPicture.jpeg(data) else { return }
            try? await api.sendPicture(jpeg, of: version)
        }
    }

    func paywall(at wanted: String? = nil, patience: Double = 2) async -> PaywallContent {
        // `registerPaywalls` hands its list over in the background: a paywall opened in the same breath waits for it
        for _ in 0..<20 where paywalls.isEmpty { try? await Task.sleep(nanoseconds: 10_000_000) }
        // a place nobody registered, or none named: where the first one opens
        let place = paywalls.contains { Self.placeOf($0) == wanted ?? "" } ? wanted ?? "" : paywalls.first.map(Self.placeOf) ?? ""
        guard let first = paywalls(in: place).first else { return PaywallContent(id: "default", version: "default", plans: [], frontPlan: nil, texts: [:]) }
        if let given = paywallGiven[place] { return given }
        var answer: PaywallAnswer?
        if let ask = paywallAsk[place] {
            // whichever is first: Revanie, or the end of our patience (the question itself goes on)
            let gate = AsyncStream<PaywallAnswer?> { c in
                Task { c.yield(await ask.value); c.finish() }
                Task { try? await Task.sleep(nanoseconds: UInt64(patience * 1_000_000_000)); c.yield(self.savedPaywall(place)); c.finish() }
            }
            for await a in gate { answer = a; break }
        }
        if let given = paywallGiven[place] { return given }  // asked twice at once: both get the same
        let given = answer.flatMap { a in paywalls(in: place).first { $0.id == a.paywall }?.content(a) } ?? first.original
        paywallGiven[place] = given
        return given
    }

    func shown(_ id: String, at: Date, test: String? = nil) async {
        guard paywalls.contains(where: { $0.id == Self.base(id) }), paywallsSeen.insert("\(appUserID)\t\(id)").inserted else { return }
        var queue = defaults.stringArray(forKey: "paywallsShown") ?? []
        queue.append("\(appUserID)\t\(id)\t\(at.timeIntervalSince1970)\t\(test ?? "")")
        defaults.set(Array(queue.suffix(20)), forKey: "paywallsShown")
        await sendShown()
    }

    /// "film~1a2b3c4d" is a version of "film".
    private static func base(_ version: String) -> String { String(version.prefix { $0 != "~" }) }

    private func sendShown() async {
        for entry in defaults.stringArray(forKey: "paywallsShown") ?? [] {
            let p = entry.components(separatedBy: "\t")
            if p.count >= 3, let at = Double(p[2]), let wall = paywalls.first(where: { $0.id == Self.base(p[1]) }) {
                let ago = max(0, Int((Date().timeIntervalSince1970 - at) * 1000)), test = p.count > 3 && !p[3].isEmpty ? p[3] : nil
                do { _ = try await api.paywall(for: p[0], known: paywalls(in: Self.placeOf(wall)), language: language, shown: p[1], ago: ago, test: test) }
                catch RevanieError.server(let status, _) where status == 400 { }       // refused for good
                catch { return }                                                       // kept for the next launch
            }
            defaults.set((defaults.stringArray(forKey: "paywallsShown") ?? []).filter { $0 != entry }, forKey: "paywallsShown")
        }
    }

    /// Once per app version, in the background: the list, then the pictures Revanie asks for. A picture that couldn't be
    /// drawn or sent is tried again at the next launches, a few times.
    private func sendPaywalls() async {
        let language = language
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let key = ([version, language] + paywalls.map { "\($0.id)=\($0.name)=\($0.texts)=\(String(describing: $0.plans))\($0.place.map { "@\($0.id)=\($0.name)" } ?? "")" }).joined(separator: ";")
        guard defaults.string(forKey: "reportedPaywalls") != key, let needs = try? await api.registerPaywalls(paywalls, language: language) else { return }
        var missing = false
        for p in paywalls where needs.contains(p.id) {
            guard let preview = p.preview else { continue }
            guard let data = await preview(p.original), let jpeg = PaywallPicture.jpeg(data) else { missing = true; continue }
            do { try await api.sendPicture(jpeg, of: p.id) } catch { if Self.unreachable(error) { return }; missing = true }
        }
        var tries = defaults.dictionary(forKey: "paywallPictureTries") as? [String: Int] ?? [:]
        let n = (tries[key] ?? 0) + 1
        if missing, n < 5 { tries = [key: n]; defaults.set(tries, forKey: "paywallPictureTries"); return }
        defaults.removeObject(forKey: "paywallPictureTries")
        defaults.set(key, forKey: "reportedPaywalls")
    }

    /// The names and prices of every plan a paywall can show, at most once a day, so they aren't bare product ids in Revanie.
    private func sendPaywallProducts() async {
        let ids = Set(paywalls.flatMap { $0.plans?.all ?? [] }), key = ids.sorted().joined(separator: ";")
        let last = defaults.dictionary(forKey: "paywallProducts") ?? [:]
        guard !ids.isEmpty, last["ids"] as? String != key || Date().timeIntervalSince(last["at"] as? Date ?? .distantPast) > 86_400 else { return }
        guard let products = try? await Product.products(for: ids), !products.isEmpty else { return }
        defaults.set(["ids": key, "at": Date()] as [String: Any], forKey: "paywallProducts")
        reportProducts(products)
    }

    // MARK: purchases

    func purchase(_ product: Product) async throws -> PurchaseResult {
        // the customer's token goes on the purchase, so Apple ties every renewal and refund to them for good
        // (without it, when Revanie can't be reached, the purchase still goes ahead: sending it is what links it)
        let id = appUserID
        let info = try? await customerInfo(policy: .cachedOrFetched)
        var options: Set<Product.PurchaseOption> = []
        if id == appUserID, let info, let token = UUID(uuidString: info.appAccountToken) { options.insert(.appAccountToken(token)) }
        switch try await product.purchase(options: options) {
        case .success(let result):
            guard case .verified(let tx) = result else { throw RevanieError.unverifiedTransaction }
            let updated = try await sendPaid(result.jwsRepresentation, for: id)
            if completedBy == .revanie { await tx.finish() }
            return .purchased(updated, tx)
        case .userCancelled: return .cancelled
        case .pending: return .pending
        @unknown default: return .pending
        }
    }

    /// Apple has charged: a dropped connection right after gets a few more tries before the app hears of it. If they fail too,
    /// the transaction stays unfinished and `sendUnsent` keeps trying.
    func sendPaid(_ jws: String, for id: String, waits: [Double] = [1, 3]) async throws -> CustomerInfo {
        for wait in waits {
            do { return try await send([jws], for: id) } catch {
                guard Self.unreachable(error) else { throw error }
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
        do { return try await send([jws], for: id) } catch {
            keepTrying()
            throw error
        }
    }

    /// Something bought isn't known to Revanie yet: tries again now and then while the app runs. (`customerInfo` tries too.)
    private func keepTrying() {
        unsent = true
        guard retry == nil else { return }
        retry = Task(priority: .utility) { [weak self] in
            for wait in [15.0, 60, 300, 900, 3600] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard let self, await self.unsent else { break }
                await self.sendUnsent()
            }
            await self?.retryEnded()
        }
    }

    private func retryEnded() { retry = nil }

    private func sendUnsent() async {
        unsent = false      // set again below by whatever still fails
        await resendRecorded()
        for await result in StoreKit.Transaction.unfinished { await handle(result) }
    }

    /// From the StoreKit listener: tell Revanie, then finish (unless the app finishes its own).
    private func handle(_ result: VerificationResult<StoreKit.Transaction>) async {
        guard case .verified(let tx) = result else { return }      // StoreKit's own check failed: never granted, never sent
        do {
            _ = try await send([result.jwsRepresentation], for: appUserID, passive: true)
            if completedBy == .revanie { await tx.finish() }
        } catch {
            // left unfinished: StoreKit hands it back through `unfinished`, tried again soon and at the next launch
            if Self.unreachable(error) { keepTrying() }
        }
    }

    /// A purchase the app's own code made (observer mode): sent, never finished here. The app finishes it right away, so
    /// StoreKit won't hand it back: if sending fails it waits on the device, with whose it is, and is tried again (at most
    /// 50 kept).
    func record(jws: String) async throws -> CustomerInfo {
        let id = appUserID
        do { return try await send([jws], for: id) } catch {
            var queue = defaults.stringArray(forKey: "pendingRecorded") ?? []
            let entry = "\(id)\t\(jws)"
            if !queue.contains(entry) { queue.append(entry) }
            defaults.set(Array(queue.suffix(50)), forKey: "pendingRecorded")
            keepTrying()
            throw error
        }
    }

    /// Sends what `record` couldn't. One whose transaction Revanie refuses for good (400, 409, 410, 422) is dropped; a key
    /// problem (401, 403, 404) or anything else keeps it for the next launch, since the purchase itself is fine.
    func resendRecorded() async {
        for entry in defaults.stringArray(forKey: "pendingRecorded") ?? [] {
            // "user id<tab>transaction"; before 0.1.6 only the transaction
            let parts = entry.split(separator: "\t", maxSplits: 1).map(String.init)
            let (id, jws) = parts.count == 2 ? (parts[0], parts[1]) : (appUserID, entry)
            do { _ = try await send([jws], for: id) } catch RevanieError.server(let status, _) where [400, 409, 410, 422].contains(status) {
            } catch {               // offline, Revanie busy, or the key not accepted right now: keep the rest for next time
                if Self.unreachable(error) { keepTrying() }
                return
            }
            let left = (defaults.stringArray(forKey: "pendingRecorded") ?? []).filter { $0 != entry }
            defaults.set(left, forKey: "pendingRecorded")
        }
    }

    private func send(_ jws: [String], for id: String, passive: Bool = false) async throws -> CustomerInfo {
        let info = try await api.post(transactions: jws, for: id, passive: passive)
        if id == appUserID { publish(info) }      // else it is about someone no longer signed in here
        return info
    }

    func restore() async throws -> CustomerInfo {
        try await AppStore.sync()
        return try await sync()
    }

    func sync() async throws -> CustomerInfo {
        var jws: [String] = []
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified = result { jws.append(result.jwsRepresentation) }
        }
        if jws.isEmpty { return try await customerInfo(policy: .fetchCurrent) }
        // the server takes a limited number at a time
        let id = appUserID
        var info: CustomerInfo?
        for start in stride(from: 0, to: jws.count, by: 50) { info = try await send(Array(jws[start..<min(start + 50, jws.count)]), for: id) }
        return info!
    }

    // MARK: identity

    func logIn(_ next: String) async throws -> CustomerInfo {
        guard next != appUserID else { return try await customerInfo(policy: .fetchCurrent) }
        let from = appUserID
        let info = try await api.logIn(from: from, to: next)
        guard from == appUserID else { return info }      // signed out (or in) again meanwhile: the later call decides
        appUserID = next
        defaults.set(next, forKey: "appUserID")
        publish(info)
        return info
    }

    func logOut() async throws -> CustomerInfo {
        // a new anonymous id would leave this one's purchases behind
        if appUserID.hasPrefix(Engine.anonPrefix) { return try await customerInfo(policy: .cachedOrFetched) }
        appUserID = Engine.anonPrefix + UUID().uuidString.lowercased()
        defaults.set(appUserID, forKey: "appUserID")
        cached = nil
        cachedAt = nil
        defaults.removeObject(forKey: "customerInfo")
        return try await customerInfo(policy: .fetchCurrent)
    }

    func setAttributes(_ a: [String: String?]) async throws { try await api.setAttributes(a, for: appUserID) }
}
