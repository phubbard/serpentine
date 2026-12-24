import Foundation
import Testing
import CoreLocation
@testable import Serpentine

// Fixtures are real serpentine-api responses: a 150 km Ramona loop with charging from 60 %, a 120 km
// out-and-back (both 2026-09-18), and a Santa Cruz mountains loop carrying Open Charge Map
// reliability data (2026-09-19). If these stop decoding, docs/API.md and the app have drifted.

private final class BundleToken {}

private func fixture(_ name: String) throws -> PlanResult {
    let url = try #require(Bundle(for: BundleToken.self).url(forResource: name, withExtension: "json"))
    return try SerpentineAPI.decoder().decode(PlanResult.self, from: Data(contentsOf: url))
}

@Test func decodesLoopWithCharging() throws {
    let plan = try fixture("plan_loop_ev")
    #expect(plan.mode == "loop")
    #expect(plan.distanceM > 100_000)
    #expect(plan.polyline.count > 100)
    #expect(plan.polyline[0].count == 3, "polyline carries elevation")
    #expect(plan.loop != nil)
    let energy = try #require(plan.energy)
    #expect(energy.stops >= 1)
    #expect(energy.totalTimeS > plan.timeS, "charging adds time")
    let chargers = try #require(plan.chargers)
    #expect(chargers.contains { $0.stop && $0.role == "stop" && ($0.dwellMin ?? 0) > 0 })
    #expect(plan.handoff.appleMapsUrl.hasPrefix("https://maps.apple.com/directions?"))
    #expect(plan.handoff.waypoints.count == plan.handoff.waypointRoads.count)
    #expect(plan.handoff.waypointRoads.contains { $0.hasPrefix("Charge: ") })
    #expect(plan.gpxUrl.hasSuffix(".gpx"))
}

@Test func decodesOutAndBack() throws {
    let plan = try fixture("plan_outback")
    let ob = try #require(plan.outAndBack)
    #expect(ob.outKm > 0 && ob.backKm > 0)
    #expect(plan.handoff.waypointRoads.contains("Turnaround"))
    #expect(plan.energy == nil && plan.chargers == nil, "no charging asked for, none returned")
}

@Test func encodesRequestInWireFormat() throws {
    let req = PlanRequest(mode: .outAndBack, start: [-116.868, 33.042], distanceM: 150_000,
                          headingDeg: nil, seed: 3, twistiness: 0.5,
                          charging: ChargingOptions(socStart: 0.6, reserveForBackup: true))
    let json = try #require(try JSONSerialization.jsonObject(with: SerpentineAPI.encoder().encode(req)) as? [String: Any])
    #expect(json["mode"] as? String == "out_and_back")
    #expect(json["distance_m"] as? Double == 150_000)
    #expect(json["heading_deg"] == nil, "nil options are omitted, not null")
    #expect((json["start"] as? [Double])?.first == -116.868, "[lon, lat] order")
    let chargingJSON = try #require(json["charging"] as? [String: Any])
    #expect(chargingJSON["soc_start"] as? Double == 0.6)
    #expect(chargingJSON["enabled"] as? Bool == true)
    #expect(chargingJSON["reserve_for_backup"] as? Bool == true, "the reserve rule travels with charging")
}

@Test func coordinatesAreLonLatOnTheWire() {
    let c = [-116.868, 33.042].coordinate
    #expect(c.latitude == 33.042 && c.longitude == -116.868)
    #expect(c.lonLat == [-116.868, 33.042])
}

@MainActor @Test func plannerBuildsRequests() {
    let p = Planner()
    #expect(p.request(seed: 1) == nil, "no start, no request")
    p.start = StartPoint(name: "Ramona", coordinate: [-116.868, 33.042].coordinate)
    p.budget = .distance // stated, not inherited: the default is time
    p.distanceKm = 200
    p.heading = .east
    let r = p.request(seed: 5)
    #expect(r?.distanceM == 200_000 && r?.headingDeg == 90 && r?.seed == 5 && r?.charging == nil)
    p.charging = true
    p.socPercent = 70
    #expect(p.request(seed: 1)?.charging?.socStart == 0.7)
}

@MainActor @Test func timeBudgetReplacesDistance() throws {
    let p = Planner()
    p.start = StartPoint(name: "Ramona", coordinate: [-116.868, 33.042].coordinate)
    p.budget = .time
    p.durationMin = 120
    let r = try #require(p.request(seed: 1))
    #expect(r.durationS == 7200 && r.distanceM == nil, "the server rejects both together")
    // The wire must omit distance_m entirely, not send null.
    let json = String(data: try SerpentineAPI.encoder().encode(r), encoding: .utf8) ?? ""
    #expect(json.contains("\"duration_s\":7200") && !json.contains("distance_m"))
}

@MainActor @Test func goSomewhereNeedsADestination() throws {
    let p = Planner()
    p.start = StartPoint(name: "San Jose", coordinate: [-121.8863, 37.3382].coordinate)
    p.mode = .pointToPoint
    #expect(!p.canPlan, "a destination is the whole point of this mode")
    #expect(p.request(seed: 1) == nil)
    p.destination = StartPoint(name: "NVIDIA", coordinate: [-121.9633, 37.3702].coordinate)
    p.maxExtraMin = 20
    let r = try #require(p.request(seed: 1))
    #expect(r.end == [-121.9633, 37.3702] && r.maxExtraS == 1200)
    // Loop settings must not leak into an A→B request: the server rejects some and ignores the rest.
    #expect(r.distanceM == nil && r.durationS == nil && r.seed == nil && r.headingDeg == nil)
}

@Test func climbUsesFeetOrMetres() {
    #expect(Format.climb(meters: 1000, locale: Locale(identifier: "en_US")) == "3,281 ft")
    #expect(Format.climb(meters: 1000, locale: Locale(identifier: "en_GB")).hasSuffix("m"))
    #expect(Format.climb(meters: 1000, locale: Locale(identifier: "de_DE")).hasSuffix("m"))
    #expect(!Format.climb(meters: 3000, locale: Locale(identifier: "en_US")).contains("mi"))
}


@Test func decodesChargerReliability() throws {
    let plan = try fixture("plan_loop_reliability")
    let chargers = try #require(plan.chargers)
    // Only stops and backups are looked up; alternates are left alone (ADR-022).
    for c in chargers where c.reliability != nil {
        #expect(c.role == "stop" || c.role == "backup", "\(c.role ?? "?") shouldn't carry reliability")
    }
    let rated = chargers.filter { $0.reliability != nil }
    #expect(!rated.isEmpty, "the fixture should carry reliability data")
    let r = try #require(rated.first?.reliability)
    #expect(r.operational)
    #expect(r.lastConfirmed?.isEmpty == false, "a verification date is the useful part")
    // A stop reported dead never reaches the app: it gets replanned server-side.
    for c in chargers where c.stop {
        #expect(c.reliability?.operational ?? true)
    }
}

@MainActor @Test func errandRideAsksForTheDirectStyle() throws {
    let p = Planner()
    p.start = StartPoint(name: "Ramona", coordinate: [-116.868, 33.042].coordinate)
    p.destination = StartPoint(name: "Helmet shop", coordinate: [-117.86, 33.68].coordinate)
    p.mode = .pointToPoint

    // The ride: better roads, with a detour budget.
    let scenic = try #require(p.request(seed: 1))
    #expect(scenic.style == "curvy")
    #expect(scenic.maxExtraS == 900)

    // The errand: fastest, and no detour budget to confuse the server.
    p.directRoute = true
    let errand = try #require(p.request(seed: 1))
    #expect(errand.style == "direct")
    #expect(errand.maxExtraS == nil)
    #expect(errand.end == [-117.86, 33.68])

    // Style belongs to A→B; a loop shouldn't carry it.
    p.mode = .loop
    #expect(p.request(seed: 1)?.style == nil)
}

// Via only shapes a route; stops are announced. Sending errands as via points had the server hand
// Apple Maps two road names and nothing else, so it would have ridden straight past the pharmacy
// and the grocery (measured 2026-11-18, ADR-047). The field they go in is the whole fix.
@MainActor @Test func errandsTravelAsStopsNotVia() throws {
    let home = StartPoint(name: "Home", coordinate: [-117.19, 32.82].coordinate)
    let p = Planner()
    p.mode = .pointToPoint
    p.start = home
    p.destination = home
    p.directRoute = true
    p.stops = [StartPoint(name: "Pharmacy", coordinate: [-117.135, 32.835].coordinate),
               StartPoint(name: "Grocery", coordinate: [-117.16, 32.79].coordinate)]

    let req = try #require(p.request(seed: 1))
    #expect(req.stops == [[-117.135, 32.835], [-117.16, 32.79]], "in the order the rider set")
    #expect(req.via == nil, "the server rejects stops and via together")

    let json = try #require(try JSONSerialization.jsonObject(
        with: SerpentineAPI.encoder().encode(req)) as? [String: Any])
    #expect((json["stops"] as? [[Double]])?.count == 2)
    #expect(json["via"] == nil, "nil is omitted, not null")

    // A loop has no endpoints to put errands between, and the server drops the field there.
    p.mode = .loop
    #expect(p.request(seed: 1)?.stops == nil)

    // No errands is the ordinary A→B ride, and must not send an empty array.
    p.mode = .pointToPoint
    p.stops = []
    #expect(p.request(seed: 1)?.stops == nil)
}

// MARK: - Search results

@Test func searchResultCarriesAddressAndDistance() {
    let ramona = CLLocationCoordinate2D(latitude: 33.042, longitude: -116.868)
    let shop = StartPoint(name: "Speed Addicts", coordinate: [-117.161, 32.716].coordinate,
                          address: "1234 Main St, San Diego, CA")
    // Ramona to downtown SD is ~40 km as the crow flies; the row must not claim riding distance.
    let km = shop.metres(from: ramona) / 1000
    #expect(km > 35 && km < 50)
    #expect(shop.address == "1234 Main St, San Diego, CA")
    // Two shops of the same name in different towns must be distinct rows.
    let other = StartPoint(name: "Speed Addicts", coordinate: [-117.86, 33.68].coordinate)
    #expect(shop.id != other.id)
}

@Test func nearbyDistanceKeepsADecimalWhenClose() {
    let us = Locale(identifier: "en_US")
    // Half a mile must read as a fraction of a mile, not as thousands of feet.
    #expect(Format.nearby(meters: 640, locale: us) == "0.4 mi")
    #expect(Format.nearby(meters: 64_000, locale: us) == "40 mi")
    #expect(Format.nearby(meters: 400_000, locale: us) == "249 mi")
    #expect(Format.nearby(meters: 80, locale: us) == "< 0.1 mi")
    #expect(Format.nearby(meters: 5_000, locale: Locale(identifier: "de_DE")) == "5,0 km")
}

/// Records what was asked for, and answers with a stub body. The export differs only in the query,
/// so the URL is the whole behaviour under test.
final class RecordingProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var urls: [URL] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.urls.append(request.url!)
        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                   headerFields: ["Content-Type": "application/gpx+xml"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("<gpx/>".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

// One file, not three (ADR-041). A device builds its own import menu from what the file holds, so
// the app asks for everything — the track that keeps the ride, and the stops.
@MainActor
@Test func sharingAskedForOneFileHoldingEverything() async throws {
    let plan = try fixture("plan_loop_ev")
    RecordingProtocol.urls = []
    let api = SerpentineAPI(base: URL(string: "https://example.invalid/v1/")!,
                            protocolClasses: [RecordingProtocol.self])

    let file = try #require(await Planner(api: api).gpxFile(for: plan))

    #expect(RecordingProtocol.urls.count == 1, "three downloads per ride was the old design")
    let asked = try #require(RecordingProtocol.urls.first).absoluteString
    #expect(asked.hasSuffix("?for=all"), "got \(asked)")
    #expect(file.lastPathComponent.hasSuffix(".gpx"), "the name is what a rider picks when importing")
    #expect(FileManager.default.fileExists(atPath: file.path))
    try? FileManager.default.removeItem(at: file)
}

/// Answers like the server does: a waypoints-only export of a ride with no charge stops is refused,
/// because the file would be empty. The combined export is the whole ride and never is.
final class NoStopsGPXProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let refused = url.query?.contains("for=waypoints") == true
        let resp = HTTPURLResponse(url: url, statusCode: refused ? 422 : 200, httpVersion: nil,
                                   headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        let body = refused
            ? Data(#"{"error":"this ride has no charge stops, so a waypoints file would be empty"}"#.utf8)
            : Data("<gpx/>".utf8)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

// A ride the battery covers outright has no charge stops. That refuses a waypoints-only export, and
// must not stop a rider sharing the ride: build 99 showed a menu and an explainer disagreeing about
// exactly this, and came back as TestFlight feedback within a day.
@MainActor
@Test func aRideWithNoChargeStopsIsStillShareable() async throws {
    let plan = try fixture("plan_loop_ev")
    let api = SerpentineAPI(base: URL(string: "https://example.invalid/v1/")!,
                            protocolClasses: [NoStopsGPXProtocol.self])

    let file = await Planner(api: api).gpxFile(for: plan)
    #expect(file != nil, "the ride is still a ride, with or without a charge stop")
    if let file { try? FileManager.default.removeItem(at: file) }

    // And the refusal is still honoured for the export it applies to.
    await #expect(throws: (any Error).self) {
        _ = try await api.downloadGPX(for: plan, kind: .waypoints)
    }
}

// A search result has to be tellable apart from the others: which town, which postcode, how far.
// MapKit names a plain address result after its own street, so the pieces need assembling rather
// than printing.
@Test func addressLinesSayWhichTownAndWhichPostcode() {
    // The case that prompted this: an address result whose name is its own street.
    #expect(Planner.addressLine(street: "2902 Vista del Mar", locality: "Rancho Palos Verdes",
                                admin: "CA", postcode: "90275", name: "2902 Vista del Mar")
            == "Rancho Palos Verdes, CA 90275")
    // A named place keeps its street, because the name doesn't carry it.
    #expect(Planner.addressLine(street: "1234 Main St", locality: "Poway", admin: "CA",
                                postcode: "92064", name: "Speed Addicts")
            == "1234 Main St, Poway, CA 92064")
    // State and postcode are one unit — "CA, 90275" is not how anyone writes an address.
    #expect(Planner.addressLine(street: nil, locality: "Julian", admin: "CA", postcode: "92036",
                                name: "Julian") == "CA 92036")
    // Sparse placemarks are normal abroad and in the backcountry; say what we have, or nothing.
    #expect(Planner.addressLine(street: "", locality: "Ramona", admin: nil, postcode: nil,
                                name: "Somewhere") == "Ramona")
    #expect(Planner.addressLine(street: nil, locality: nil, admin: nil, postcode: nil,
                                name: "Nowhere") == nil)
}

// The demo catalogue is what a new rider meets first (ADR-043), so a bad entry must be dropped
// rather than offered and then failing at the planner.
@MainActor
@Test func demoRidesOnlyOffersRidesThisBuildCanPlan() {
    func ride(_ id: String, _ country: String, _ mode: RideMode,
              end: [Double]? = nil, turnaround: [Double]? = nil, distanceM: Double? = nil) -> DemoRide {
        DemoRide(id: id, name: id, road: "R", region: nil, country: country, blurb: "b",
                 mode: mode, start: [-117, 33], end: end, turnaround: turnaround, distanceM: distanceM)
    }
    #expect(DemoRides.canPlan(ride("ok", "US", .pointToPoint, end: [-117.1, 33.1])))
    #expect(DemoRides.canPlan(ride("ok", "US", .outAndBack, turnaround: [-117.1, 33.1])))
    #expect(DemoRides.canPlan(ride("ok", "US", .loop, distanceM: 90_000)))
    // The graph is US-only. An older build must not offer a UK ride the day one is added.
    #expect(!DemoRides.canPlan(ride("gb", "GB", .pointToPoint, end: [-0.1, 51.5])))
    // Geometry that doesn't match the mode would fail at the planner, after the rider tapped.
    #expect(!DemoRides.canPlan(ride("bad", "US", .pointToPoint)))
    #expect(!DemoRides.canPlan(ride("bad", "US", .outAndBack)))
}

// One tap has to produce the ride the road is famous for, not a loop in the vicinity.
@MainActor
@Test func aDemoRideAsksForTheRoadAndNotTheNeighbourhood() {
    let dragon = DemoRide(id: "tail-of-the-dragon", name: "Tail of the Dragon", road: "US 129",
                          region: "NC / TN", country: "US", blurb: "b", mode: .pointToPoint,
                          start: [-83.91812, 35.46659], end: [-84.01045, 35.55729],
                          turnaround: nil, distanceM: nil)
    let req = DemoRides.request(for: dragon, twistiness: 0.5, charging: nil, vehicle: nil)

    #expect(req.mode == .pointToPoint)
    #expect(req.start == dragon.start)
    #expect(req.end == dragon.end)
    #expect(req.style == "curvy", "the road is the point; 'direct' would take the fast way round")
    #expect(req.maxExtraS == nil, "a detour budget invites wandering off the famous road")
    #expect(req.distanceM == nil && req.durationS == nil, "the road's length is the ride's length")
    #expect(req.charging == nil, "a demo shows the app as the rider has it set, not charging forced on")

    // An out-and-back demo names the far end rather than letting the planner invent one.
    let pv = DemoRide(id: "pv", name: "PV", road: "Palos Verdes Drive", region: nil, country: "US",
                      blurb: "b", mode: .outAndBack, start: [-118.3329, 33.7311], end: nil,
                      turnaround: [-118.3539, 33.7445], distanceM: nil)
    #expect(DemoRides.request(for: pv, twistiness: 0.5, charging: nil, vehicle: nil).turnaround
            == pv.turnaround)
}

// MARK: - Out and back to a named place (ADR-048)

@MainActor @Test func namingTheTurnaroundReplacesTheDistanceBudget() throws {
    let p = Planner()
    p.start = StartPoint(name: "Clairemont", coordinate: [-117.2116, 32.867].coordinate)
    p.mode = .outAndBack
    p.budget = .distance // stated, not inherited: the default is time (this test is about distance)
    p.distanceKm = 200
    p.heading = .east

    // Without a place it is still "ride 200 km somewhere east".
    let budgeted = try #require(p.request(seed: 5))
    #expect(budgeted.turnaround == nil)
    #expect(budgeted.distanceM == 200_000 && budgeted.headingDeg == 90 && budgeted.seed == 5)

    p.destination = StartPoint(name: "Julian", coordinate: [-116.6017, 33.0786].coordinate)
    let named = try #require(p.request(seed: 5))
    #expect(named.turnaround == [-116.6017, 33.0786])
    // The server clears all three when a turnaround is given, before it hashes the cache key.
    // Sending them anyway would be noise, and a client that believed they mattered would be wrong.
    #expect(named.distanceM == nil && named.durationS == nil)
    #expect(named.headingDeg == nil && named.seed == nil, "the place is the whole brief")

    let json = try #require(try JSONSerialization.jsonObject(
        with: SerpentineAPI.encoder().encode(named)) as? [String: Any])
    #expect(json["turnaround"] as? [Double] == [-116.6017, 33.0786])
    #expect(json["distance_m"] == nil && json["heading_deg"] == nil && json["seed"] == nil,
            "omitted, not null")

    // A time budget is no more relevant than a distance one.
    p.budget = .time
    #expect(p.request(seed: 1)?.durationS == nil)
}

@MainActor @Test func theTurnaroundIsOnlySentForOutAndBack() throws {
    let p = Planner()
    p.start = StartPoint(name: "Clairemont", coordinate: [-117.2116, 32.867].coordinate)
    p.destination = StartPoint(name: "Julian", coordinate: [-116.6017, 33.0786].coordinate)

    // The same property feeds both modes so switching keeps the place, but each sends its own
    // field: a loop has no far end, and A-to-B ends there rather than turning round.
    p.mode = .loop
    p.budget = .distance // so distanceM is the field in play; the default budget is time
    let loop = try #require(p.request(seed: 1))
    #expect(loop.turnaround == nil && loop.end == nil && loop.distanceM != nil)

    p.mode = .pointToPoint
    let ab = try #require(p.request(seed: 1))
    #expect(ab.turnaround == nil && ab.end == [-116.6017, 33.0786])

    p.mode = .outAndBack
    let ob = try #require(p.request(seed: 1))
    #expect(ob.turnaround == [-116.6017, 33.0786] && ob.end == nil)
}

@MainActor @Test func anotherOneIsOfferedOnlyWhenItCanDiffer() {
    let p = Planner()
    p.start = StartPoint(name: "Clairemont", coordinate: [-117.2116, 32.867].coordinate)

    p.mode = .loop
    #expect(p.canPlanAnother)
    p.mode = .outAndBack
    #expect(p.canPlanAnother, "the server picks among eight headings")

    // Both ends fixed. Before a plan has come back there is nothing to go on, and a ride whose
    // ends are fixed has no seed to vary, so the button stays away (ADR-048).
    p.destination = StartPoint(name: "Julian", coordinate: [-116.6017, 33.0786].coordinate)
    #expect(!p.canPlanAnother)
    p.mode = .pointToPoint
    #expect(!p.canPlanAnother)
}

/// ADR-055: a ride with both ends fixed varies by taking a different way there, and only the
/// server knows whether another way exists. Four miles across a street grid has exactly one, so
/// the button has to follow `ways_found` and not the mode — offering one that returns the ride
/// already on screen is the bug that started all this.
@MainActor @Test func anotherWayThereFollowsWhatTheServerFound() throws {
    let plan = try fixture("plan_outback")
    let p = Planner()
    p.start = StartPoint(name: "Clairemont", coordinate: [-117.2116, 32.867].coordinate)
    p.mode = .pointToPoint
    p.destination = StartPoint(name: "Julian", coordinate: [-116.6017, 33.0786].coordinate)

    p.result = plan.withWaysFound(nil)
    #expect(!p.canPlanAnother, "a server that doesn't answer is a server with nothing to offer")
    p.result = plan.withWaysFound(1)
    #expect(!p.canPlanAnother, "one way there is not another way there")
    p.result = plan.withWaysFound(3)
    #expect(p.canPlanAnother)

    // The same holds for an out-and-back to a named turnaround: it varies by the way out.
    p.mode = .outAndBack
    #expect(p.canPlanAnother)
    p.result = plan.withWaysFound(1)
    #expect(!p.canPlanAnother)
}

extension PlanResult {
    /// Re-decodes the plan with a different `ways_found`, the way RideProgressTests reshapes a
    /// fixture: the struct's fields are all `let`, and a fixture is the only honest source of one.
    func withWaysFound(_ n: Int?) -> PlanResult {
        var dict = try! JSONSerialization.jsonObject(
            with: try! SerpentineAPI.encoder().encode(self)) as! [String: Any]
        if let n { dict["ways_found"] = n } else { dict.removeValue(forKey: "ways_found") }
        let data = try! JSONSerialization.data(withJSONObject: dict)
        return try! SerpentineAPI.decoder().decode(PlanResult.self, from: data)
    }
}
