import Foundation

/// The app's only network peer (CLAUDE.md principle 1). Ephemeral session: no cookies, no disk
/// cache, so nothing about planned rides persists outside the app.
struct SerpentineAPI: Sendable {
    static let production: SerpentineAPI = {
        #if DEBUG
        // `-apiBase http://127.0.0.1:18990/v1/` points a simulator build at a dev server, so a new
        // endpoint can be driven through the real UI before it is deployed. Debug builds only.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-apiBase"), i + 1 < args.count, let url = URL(string: args[i + 1]) {
            return SerpentineAPI(base: url)
        }
        #endif
        return SerpentineAPI(base: URL(string: "https://serpentine.phfactor.net/v1/")!)
    }()

    let base: URL
    private let session: URLSession

    /// `protocolClasses` is the one seam for tests: it lets a stub answer without a network, and is
    /// nil everywhere else. Ephemeral config regardless, so nothing about a ride touches disk.
    init(base: URL, protocolClasses: [AnyClass]? = nil) {
        self.base = base
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 90 // loops fan out 16 routes; charging adds an NREL call
        if let protocolClasses { config.protocolClasses = protocolClasses }
        session = URLSession(configuration: config)
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    func plan(_ request: PlanRequest) async throws -> PlanResult {
        var req = URLRequest(url: base.appending(path: "plan"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        Self.stamp(&req)
        req.httpBody = try Self.encoder().encode(request)
        let data = try await send(req)
        return try Self.decoder().decode(PlanResult.self, from: data)
    }

    /// Chargers within what's left in the pack, cheapest to reach first (ADR-034). Several routes
    /// server-side, so it is slower than a plan and shares the same rate limit.
    func reach(_ request: ReachRequest) async throws -> ReachResult {
        var req = URLRequest(url: base.appending(path: "reach"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        Self.stamp(&req)
        req.httpBody = try Self.encoder().encode(request)
        return try Self.decoder().decode(ReachResult.self, from: await send(req))
    }

    /// The bike catalogue. A convenience the app caches — planning never depends on it.
    func vehicles() async throws -> [CatalogVehicle] {
        let data = try await send(URLRequest(url: base.appending(path: "vehicles")))
        return try Self.decoder().decode(CatalogResponse.self, from: data).vehicles
    }

    /// The demo-ride catalogue (ADR-043). Like the bike catalogue, a convenience the app caches —
    /// planning a demo ride is an ordinary plan and does not depend on this having succeeded.
    func demoRides() async throws -> [DemoRide] {
        let data = try await send(URLRequest(url: base.appending(path: "rides")))
        return try Self.decoder().decode(DemoRidesResponse.self, from: data).rides
    }

    /// Downloads one GPX variant to a temporary file, for the share sheet (ADR-039).
    ///
    /// `name` is the ride as a rider would say it ("132 mi loop from Clairemont"), because the file
    /// name is what they read when picking it in the Beeline app or in their Downloads folder — a
    /// plan hash tells them nothing. Each plan gets its own directory, so a readable name can't
    /// collide with another ride's.
    func downloadGPX(for plan: PlanResult, kind: GPXKind, named name: String? = nil) async throws -> URL {
        guard var url = URL(string: plan.gpxUrl, relativeTo: base) else {
            throw Failure(message: "bad GPX link")
        }
        if kind != .track { // a bare .gpx is the track, and has been since the first build
            url.append(queryItems: [URLQueryItem(name: "for", value: kind.rawValue)])
        }
        let data = try await send(URLRequest(url: url))
        let dir = FileManager.default.temporaryDirectory.appending(path: "gpx/\(plan.id)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stem = (name?.isEmpty == false ? name! : "serpentine-\(plan.id)-\(kind.rawValue)")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let file = dir.appending(path: "\(stem).gpx")
        try data.write(to: file, options: .atomic)
        return file
    }

    /// Says who is asking (ADR-053): the platform /stats already counts, the build a version
    /// floor compares against, the marketing version for anything a rider is shown, and this
    /// install's id, which gives the server a rate-limit bucket that survives a changing address.
    ///
    /// Only the two planning calls carry this. The catalogues and the GPX download do not need
    /// it, and sending an identifier on a request that has no use for it is the habit this app
    /// exists to avoid.
    private static func stamp(_ req: inout URLRequest) {
        req.setValue(ClientPlatform.name, forHTTPHeaderField: "X-Serpentine-Platform")
        req.setValue(ClientBuild.number, forHTTPHeaderField: "X-Serpentine-Build")
        req.setValue(ClientBuild.version, forHTTPHeaderField: "X-Serpentine-Version")
        req.setValue(InstallID.current, forHTTPHeaderField: "X-Serpentine-Install")
    }

    /// The error shape every endpoint uses. Decoded as a struct rather than `[String: String]`
    /// so that a body carrying anything else — a 426's build numbers, say — still yields its
    /// message instead of falling back to "server error 426", which tells a rider nothing.
    private struct ErrorBody: Decodable { let error: String }

    private func send(_ req: URLRequest) async throws -> Data {
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw Failure(message: "no response") }
        guard (200..<300).contains(http.statusCode) else {
            // The API answers errors as {"error": "..."}; 422 means "can't route this", not a bug.
            let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
            throw Failure(message: body?.error ?? "server error \(http.statusCode)")
        }
        return data
    }
}
