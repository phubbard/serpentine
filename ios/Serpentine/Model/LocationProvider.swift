import CoreLocation
import Observation

/// One-shot "where am I" for the start point. iOS 18 service sessions handle the when-in-use prompt.
@MainActor @Observable
final class LocationProvider {
    enum State: Equatable {
        case idle, locating, denied, failed
        case located(CLLocationCoordinate2D)

        static func == (a: State, b: State) -> Bool {
            switch (a, b) {
            case (.idle, .idle), (.locating, .locating), (.denied, .denied), (.failed, .failed): true
            case let (.located(x), .located(y)): x.latitude == y.latitude && x.longitude == y.longitude
            default: false
            }
        }
    }

    /// What one attempt came back with. Plain `Double`s rather than the `State` above because this
    /// crosses an actor boundary and `CLLocationCoordinate2D` is not `Sendable`.
    private enum Outcome: Sendable {
        case fix(lat: Double, lon: Double)
        case denied
        case nothing
    }

    /// Give up and say so. A Mac can take several seconds over a Wi-Fi fix; it should never take
    /// this long, and before ADR-050 there was no upper bound at all.
    private nonisolated static let deadline = Duration.seconds(15)

    /// Good enough to stop looking. Anything worse is kept as a fallback rather than discarded —
    /// a desktop with no Wi-Fi scan to go on can only offer a coarse fix, and a coarse start point
    /// is far better than "Finding you…" forever (ADR-050).
    private nonisolated static let goodAccuracyM = 200.0

    private(set) var state: State = .idle

    var coordinate: CLLocationCoordinate2D? {
        if case let .located(c) = state { return c }
        return nil
    }

    func locate() async {
        state = .locating
        let outcome = await withTaskGroup(of: Outcome.self) { group in
            group.addTask { await Self.firstFix() }
            group.addTask {
                try? await Task.sleep(for: Self.deadline)
                return .nothing
            }
            let first = await group.next() ?? .nothing
            group.cancelAll()
            return first
        }
        switch outcome {
        case let .fix(lat, lon): state = .located(CLLocationCoordinate2D(latitude: lat, longitude: lon))
        case .denied: state = .denied
        case .nothing: state = .failed
        }
    }

    /// Runs the live-updates stream to its first usable fix.
    ///
    /// The stream ending is a normal outcome, not an error, and on the Mac it is the *common* one:
    /// it yields an update or two and finishes within a second, having never carried a location
    /// (confirmed in `locationd`'s own log — "#LocationUpdates yielding an Update" followed
    /// straight away by "#LocationUpdates terminating"). Falling out of the loop therefore has to
    /// produce an answer. It used not to, which left `state == .locating` and the start row saying
    /// "Finding you…" for the rest of the session with nothing else to come (ADR-050).
    private nonisolated static func firstFix() async -> Outcome {
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        var best: CLLocation?
        do {
            for try await update in CLLocationUpdate.liveUpdates() {
                if update.authorizationDenied || update.authorizationDeniedGlobally {
                    return .denied
                }
                if let loc = update.location {
                    if loc.horizontalAccuracy > 0, loc.horizontalAccuracy < goodAccuracyM {
                        return .fix(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
                    }
                    // Negative accuracy means the fix is invalid; anything else is a candidate.
                    if loc.horizontalAccuracy > 0,
                       best.map({ loc.horizontalAccuracy < $0.horizontalAccuracy }) ?? true {
                        best = loc
                    }
                }
            }
        } catch {
            // A thrown error still leaves whatever we had: a coarse start beats no start.
        }
        guard let best else { return .nothing }
        return .fix(lat: best.coordinate.latitude, lon: best.coordinate.longitude)
    }
}
