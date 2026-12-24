import CoreLocation
import MapKit
import Observation

/// Where a ride starts: the rider's location or a searched place.
struct StartPoint: Equatable, Sendable, Identifiable {
    var name: String
    var coordinate: CLLocationCoordinate2D
    /// Street, town and state as MapKit knows them. A search for a chain — or for "Speed Addicts" —
    /// returns several hits with the same name, and the name alone doesn't say which one is which.
    var address: String?

    /// Search results aren't unique by name, so identify them by where they are.
    var id: String { "\(name)|\(coordinate.latitude),\(coordinate.longitude)" }

    /// Straight-line metres to another point. Not the riding distance — that would cost a route per
    /// result — but enough to tell the shop across town from the one three states away.
    func metres(from other: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }

    static func == (a: StartPoint, b: StartPoint) -> Bool {
        a.name == b.name && a.coordinate.latitude == b.coordinate.latitude && a.coordinate.longitude == b.coordinate.longitude
    }
}

/// How the rider says how big a ride they want: a distance, or the time they have.
enum RideBudget: String, CaseIterable, Identifiable, Sendable {
    case distance, time
    var id: String { rawValue }
    var label: String { self == .distance ? "Distance" : "Time" }
}

/// Compass directions offered for "head this way first"; nil = let the server try all eight.
enum Heading: Double, CaseIterable, Identifiable {
    case north = 0, northeast = 45, east = 90, southeast = 135, south = 180, southwest = 225, west = 270, northwest = 315
    var id: Double { rawValue }
    var label: String {
        switch self {
        case .north: "North"
        case .northeast: "Northeast"
        case .east: "East"
        case .southeast: "Southeast"
        case .south: "South"
        case .southwest: "Southwest"
        case .west: "West"
        case .northwest: "Northwest"
        }
    }
}

/// Plan-screen state and the call to the API.
@MainActor @Observable
final class Planner {
    var mode: RideMode = .loop
    /// Time, not distance. A rider has an afternoon far more often than they have 150 km in mind,
    /// and the question "how long do you want to be out?" is the one they can answer without doing
    /// arithmetic — 120 km means nothing until you know how twisty it is, and on these roads the
    /// answer is "slower than you think" (ADR-045 measured the gap at a sixth to a third).
    var budget: RideBudget = .time
    var distanceKm: Double = 150
    var durationMin: Double = 120
    var twistiness: Double = 0.5
    var heading: Heading?
    var charging = false
    var socPercent: Double = 100
    var reserveForBackup = true
    /// The bike being ridden, set from the garage. Only sent when charging is on: without it the
    /// server has nothing to model and it would only split the route cache (ADR-025).
    var bike: Bike = .srs
    var start: StartPoint?
    /// Where the rider wants to go. On "Go somewhere" it is the end of the ride; on "Out and back"
    /// it is the turnaround, and naming one turns "150 km somewhere east" into "Julian and back"
    /// (ADR-048). One property for both modes deliberately: switching mode shouldn't throw away
    /// the place that was just searched for.
    var destination: StartPoint?
    var maxExtraMin: Double = 15
    /// "Go somewhere" comes in two flavours: the ride, and the errand (ADR-031). An errand takes
    /// freeways and asks Apple Maps not to avoid them.
    var directRoute = false
    /// Errands to run on the way, in the order they'll be ridden (ADR-047).
    var stops: [StartPoint] = []
    /// Each stop spends one of Apple Maps' ten waypoint slots, and the rest are what hold the
    /// route to the roads we picked. The server enforces the same cap.
    static let maxStops = 6

    private(set) var isPlanning = false
    /// True when the ride on screen is the rest of one that was put down earlier (ADR-035). Only
    /// the title depends on it — "The way there" is true of a resumed loop but reads as a new trip.
    private(set) var isResumedRide = false
    private(set) var errorMessage: String?
    var result: PlanResult?
    private var seed = 1
    /// Which of the ways to a fixed destination is on screen (ADR-055). Seed's counterpart: the
    /// server clears whichever of the two cannot apply, so only one is ever doing anything.
    private var variant = 0

    private let api: SerpentineAPI

    init(api: SerpentineAPI = .production) {
        self.api = api
    }

    /// Everything a plan needs is chosen: a start, and for "go somewhere" a destination too.
    var canPlan: Bool { start != nil && (mode != .pointToPoint || destination != nil) }

    /// The rider has named the far end of an out-and-back (ADR-048). The place is then the whole
    /// brief: the server normalises `distance_m`, `heading_deg` and `seed` away, because those
    /// exist to *choose* a turnaround and that is no longer its job.
    var namedTurnaround: Bool { mode == .outAndBack && destination != nil }

    /// Whether "another one like this" can actually come back with a different ride.
    ///
    /// A loop or an unnamed out-and-back varies by seed, and always has somewhere else to go. A
    /// ride with both ends fixed varies by taking a different way there (ADR-055), and whether
    /// there *is* another way is a question only the server can answer — four miles across a
    /// street grid has one way and no amount of asking invents a second. So this reads
    /// `ways_found` off the last plan rather than guessing from the mode: offering a button that
    /// returns the ride already on screen is the complaint that produced ADR-055 in the first
    /// place, and a mode predicate would walk straight back into it.
    var canPlanAnother: Bool {
        if mode == .loop || (mode == .outAndBack && destination == nil) { return true }
        guard mode == .pointToPoint || namedTurnaround else { return false }
        // Nil means a server too old to answer, or a style with no alternatives (direct,
        // efficient). Both mean: don't offer it.
        return (result?.waysFound ?? 0) > 1
    }

    func request(seed: Int) -> PlanRequest? {
        guard let start, canPlan else { return nil }
        let goingSomewhere = mode == .pointToPoint
        // How the size of the ride is decided: a budget the server fills by picking a turnaround,
        // or a place the rider named. The two are exclusive, and sending budget fields alongside a
        // turnaround would be noise the server throws away anyway.
        let byBudget = !goingSomewhere && !namedTurnaround
        return PlanRequest(
            mode: mode,
            start: start.coordinate.lonLat,
            via: nil,
            stops: goingSomewhere && !stops.isEmpty ? stops.map(\.coordinate.lonLat) : nil,
            end: goingSomewhere ? destination?.coordinate.lonLat : nil,
            turnaround: namedTurnaround ? destination?.coordinate.lonLat : nil,
            distanceM: byBudget && budget == .distance ? distanceKm * 1000 : nil,
            durationS: byBudget && budget == .time ? durationMin * 60 : nil,
            maxExtraS: goingSomewhere && !directRoute ? maxExtraMin * 60 : nil,
            style: goingSomewhere ? (directRoute ? "direct" : "curvy") : nil,
            headingDeg: byBudget ? heading?.rawValue : nil,
            seed: byBudget ? seed : nil,
            variant: byBudget ? nil : variant,
            twistiness: twistiness,
            charging: charging ? ChargingOptions(socStart: socPercent / 100,
                                                reserveForBackup: reserveForBackup) : nil,
            vehicle: charging ? bike.wire : nil
        )
    }

    /// Plans a new ride; `another` asks for a different one with the same settings. Each server
    /// plan already tries seeds n and n+1, so "another" steps by two. A ride with both ends fixed
    /// has no seed and steps `variant` instead (ADR-055); the server clamps it to the ways it
    /// actually found, so running off the end returns the last one rather than failing.
    func plan(another: Bool = false) async {
        seed = another ? seed + 2 : 1
        variant = another ? variant + 1 : 0
        guard let req = request(seed: seed) else {
            errorMessage = "Choose a start point first."
            return
        }
        isPlanning = true
        errorMessage = nil
        defer { isPlanning = false }
        do {
            result = try await api.plan(req)
            isResumedRide = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Runs a request built elsewhere — carrying on with a paused ride (ADR-035) is planned from
    /// the rest of its route, not from the plan screen's settings.
    func run(_ request: PlanRequest) async {
        isPlanning = true
        errorMessage = nil
        defer { isPlanning = false }
        do {
            result = try await api.plan(request)
            // Set with the result, not before it, so the label can never describe a different ride.
            isResumedRide = !(request.via ?? []).isEmpty
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Surfaces a problem raised outside the planner itself, so one error line serves the screen.
    func setError(_ message: String) { errorMessage = message }

    /// Downloads every export shape at once (ADR-039). Eager because it is nearly free — a real
    /// charging loop is 413 B of waypoints and 1.5 KB of route beside the 154 KB track we already
    /// fetched — and because a share sheet needs the file in hand before it can offer it.
    ///
    /// A ride with no charge stops has no waypoints file; the server says so with a 422 and that
    /// kind is simply absent from the picker.
    func gpxFile(for plan: PlanResult) async -> URL? {
        // Named for the ride rather than the plan hash: on the Mac the rider saves this file
        // themselves and then has to recognise it in Beeline's open dialog (ADR-049).
        let title = RideStore.title(for: plan, from: start?.name, to: destination?.name)
        return try? await api.downloadGPX(for: plan, kind: .all, named: title)
    }

    /// Place search through MapKit (Apple's service, like the map itself), biased to near `near`.
    static func search(_ query: String, near: CLLocationCoordinate2D?) async -> [StartPoint] {
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = query
        req.resultTypes = [.address, .pointOfInterest]
        let center = near ?? CLLocationCoordinate2D(latitude: 33.0, longitude: -116.9) // San Diego County
        req.region = MKCoordinateRegion(center: center, latitudinalMeters: 300_000, longitudinalMeters: 300_000)
        guard let resp = try? await MKLocalSearch(request: req).start() else { return [] }
        return resp.mapItems.prefix(12).map { item in
            let name = item.name ?? "Unnamed place"
            let p = item.placemark
            return StartPoint(name: name, coordinate: p.coordinate,
                              address: addressLine(street: [p.subThoroughfare, p.thoroughfare]
                                                       .compactMap { $0 }.joined(separator: " "),
                                                   locality: p.locality,
                                                   admin: p.administrativeArea,
                                                   postcode: p.postalCode,
                                                   name: name))
        }
    }

    /// One line of address: "1234 Main St, Poway, CA 92064". Takes the pieces rather than a
    /// placemark so it can be tested without standing up MapKit.
    ///
    /// Two rules earn their keep. MapKit names a plain address result after its own street, so the
    /// street is dropped when it would only repeat the title — otherwise every address result reads
    /// "2902 Vista del Mar / 2902 Vista del Mar". And the postcode joins the state with a space
    /// rather than a comma, because "CA, 90275" is not how anyone writes an address.
    nonisolated static func addressLine(street: String?, locality: String?, admin: String?,
                                        postcode: String?, name: String) -> String? {
        var parts = [street, locality].compactMap { $0 }.filter { !$0.isEmpty }
        if let first = parts.first, first == name || name.hasPrefix(first) {
            parts.removeFirst()
        }
        // State and postcode are one unit: "CA 90275", or whichever of them we were given.
        let region = [admin, postcode].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        if !region.isEmpty { parts.append(region) }
        let line = parts.joined(separator: ", ")
        return line.isEmpty ? nil : line
    }
}
