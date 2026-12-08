import Foundation

/// What this install calls itself, and which build it is (ADR-053).
///
/// The id is a random v4 UUID made on the device the first time it is asked for. It is **not**
/// derived from anything — not `identifierForVendor`, not the advertising id, not the hardware —
/// so it links to nothing else and nobody else can recompute it. It lives in `UserDefaults`,
/// which iOS clears when the app is deleted, so it is per *install* and not per device: reinstall
/// and you are a new rider as far as the server is concerned. That is the intended behaviour.
///
/// It exists so that a promise made to early riders can still be kept if the terms ever change.
/// You cannot identify an install retroactively — installs that predate the id are indistinguishable
/// forever — so it has to exist before the need for it does. The server uses it as a second rate
/// limit, keyed on a salted hash it throws away at restart, and for nothing else.
///
/// It is never shown to the rider, never sent anywhere but serpentine.phfactor.net, and never
/// attached to a route, a place or a saved ride.
enum InstallID {
    private static let defaultsKey = "net.phfactor.serpentine.installID"

    /// Read once per launch. `UserDefaults` is thread-safe and a `static let` initialiser runs
    /// exactly once, so this is safe from whichever thread is building a request.
    static let current: String = {
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: defaultsKey), isWellFormed(existing) {
            return existing
        }
        let fresh = UUID().uuidString.lowercased()
        defaults.set(fresh, forKey: defaultsKey)
        return fresh
    }()

    /// Guards against a stored value that is somehow not a UUID — the server rejects anything
    /// malformed, and silently losing the second rate-limit bucket would be hard to notice.
    static func isWellFormed(_ s: String) -> Bool { UUID(uuidString: s) != nil }

    /// Throws the id away and makes a new one. Nothing calls this yet; it is what a future
    /// "forget this install" control would use, and it is here so that control stays cheap.
    static func reset() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }
}

/// The build and marketing version, read from the bundle.
///
/// The server gates on the **build** number, never on the marketing version: ADR-052 moved this
/// app from 0.1.0 to 0.9.0 in one release, so the marketing version is a label chosen for riders
/// rather than an ordering. The build is `git rev-list --count`, monotonic by construction.
enum ClientBuild {
    /// `CFBundleVersion` — the monotonic one.
    static let number: String =
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""

    /// `CFBundleShortVersionString` — the one on the About screen.
    static let version: String =
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
}
