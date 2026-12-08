import Foundation
import Testing
@testable import Serpentine

// The install id (ADR-053). What matters is that it is random, stable for the life of the install,
// and derived from nothing — an id computed from the device would be an identifier for the person
// holding it, which is the thing this app does not do.

@Test func theInstallIDIsAWellFormedUUID() {
    #expect(InstallID.isWellFormed(InstallID.current))
    #expect(UUID(uuidString: InstallID.current) != nil)
}

@Test func theInstallIDIsStableWithinALaunch() {
    #expect(InstallID.current == InstallID.current)
}

@Test func theInstallIDSurvivesInDefaults() {
    // The value the next launch will read. Not a round-trip through a relaunch — which a unit test
    // cannot do — but it does catch the id never being written, in which case every request would
    // carry a fresh one and the second rate-limit bucket would be useless.
    let stored = UserDefaults.standard.string(forKey: "net.phfactor.serpentine.installID")
    #expect(stored == InstallID.current)
}

@Test func malformedStoredIDsAreRejected() {
    for junk in ["", "not-a-uuid", "3f2504e04f8941d39a0c0305e82c3301", "   "] {
        #expect(!InstallID.isWellFormed(junk), "\(junk) should not pass as an id")
    }
}

// The build number is what a version floor compares, so an empty one would make the app look
// older than any floor and strand it. It comes from the bundle, so this also catches a project
// that has stopped stamping CFBundleVersion.
@Test func theBuildNumberIsPresentAndNumeric() {
    #expect(!ClientBuild.number.isEmpty)
    #expect(Int(ClientBuild.number) != nil, "build must be an integer, got \(ClientBuild.number)")
}

@Test func theMarketingVersionIsPresent() {
    #expect(!ClientBuild.version.isEmpty)
}
