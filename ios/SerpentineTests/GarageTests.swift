import Foundation
import Testing
@testable import Serpentine

private func catalogEntry(
    id: String = "test", make: String = "Zero", model: String = "SR/S",
    nominal: Double? = 15.1, max: Double? = 17.3, city: Double? = 171,
    highway: Double? = 116, highwayLow: Double? = nil, ac: Double? = 6.6, dc: Double? = 0,
    connectors: [String]? = ["J1772"]
) -> CatalogVehicle {
    let json: [String: Any?] = [
        "id": id, "make": make, "model": model, "year": 2025, "kind": "electric",
        "battery_max_kwh": max, "battery_nominal_kwh": nominal,
        "range_city_mi": city, "range_highway_mi": highway, "range_highway_low_mi": highwayLow,
        "ac_kw": ac, "dc_kw": dc, "connectors": connectors,
        "confidence": "verified", "notes": nil,
    ]
    let data = try! JSONSerialization.data(withJSONObject: json.compactMapValues { $0 })
    return try! SerpentineAPI.decoder().decode(CatalogVehicle.self, from: data)
}

@Test func catalogueEntryBecomesARideableBike() throws {
    let bike = try #require(Bike(from: catalogEntry()))
    #expect(bike.name == "Zero SR/S")
    #expect(bike.usableKWh == 15.1, "the nominal pack, not the headline 17.3")
    // Round-tripping the published range through Wh/km must land back where it started.
    #expect(bike.cityRangeMiles == 171)
    #expect(bike.highwayRangeMiles == 116)
    #expect(!bike.estimated)
}

@Test func missingFiguresAreDerivedAndFlagged() throws {
    // Can-Am publishes neither a usable capacity nor a real highway figure.
    let bike = try #require(Bike(from: catalogEntry(
        make: "Can-Am", model: "Pulse", nominal: nil, max: 8.9, city: 100,
        highway: nil, highwayLow: 55)))
    #expect(bike.usableKWh == 8.9, "gross capacity is the only number published")
    #expect(bike.estimated, "a rider must be told which numbers we guessed")
    #expect(bike.highwayRangeMiles < bike.cityRangeMiles)
}

@Test func aBikeWithNoUsableFiguresIsRejected() {
    #expect(Bike(from: catalogEntry(nominal: nil, max: nil)) == nil)
    #expect(Bike(from: catalogEntry(city: nil)) == nil)
}

@Test func adaptersWidenTheSearchButNotTheChargeRate() {
    var bike = Bike.srs
    bike.adapters = ["TESLA"]
    #expect(bike.wire.connectors == ["J1772", "TESLA"])
    #expect(bike.wire.acKw == 6.6, "an adapter doesn't make the onboard charger faster")
}

@Test func aDCOnlyBikeIsCaughtBeforePlanning() {
    // The LiveWire ONE: the server refuses this, and the app shouldn't let it get that far.
    let one = Bike(name: "LiveWire ONE", usableKWh: 15.4, cityWhPerKM: 65, highwayWhPerKM: 100,
                   acKW: 1.4, dcKW: 13, connectors: ["J1772COMBO"])
    #expect(one.problem != nil)
    #expect(Bike.srs.problem == nil)
}

@MainActor @Test func garagePersistsAndNeverEmpties() throws {
    let defaults = try #require(UserDefaults(suiteName: "garage-test-\(UUID().uuidString)"))
    let garage = Garage(defaults: defaults)
    #expect(garage.bikes.count == 1, "a fresh garage holds the default bike")

    let pulse = Bike(name: "Can-Am Pulse", usableKWh: 8.9, cityWhPerKM: 55, highwayWhPerKM: 69,
                     acKW: 6.6, dcKW: 0, connectors: ["J1772"])
    garage.add(pulse)
    #expect(garage.selected.id == pulse.id, "adding a bike selects it")

    // A second garage on the same defaults is what relaunching the app looks like.
    let reopened = Garage(defaults: defaults)
    #expect(reopened.bikes.count == 2)
    #expect(reopened.selected.name == "Can-Am Pulse")

    reopened.remove(reopened.selected)
    #expect(reopened.bikes.count == 1)
    reopened.remove(reopened.selected)
    #expect(reopened.bikes.count == 1, "the last bike can't be removed")
}

@MainActor @Test func theBikeTravelsOnlyWithCharging() throws {
    let p = Planner()
    p.start = StartPoint(name: "Ramona", coordinate: [-116.868, 33.042].coordinate)
    p.bike = Bike(name: "Can-Am Pulse", usableKWh: 8.9, cityWhPerKM: 55, highwayWhPerKM: 69,
                  acKW: 6.6, dcKW: 0, connectors: ["J1772"])
    #expect(p.request(seed: 1)?.vehicle == nil, "no charging, nothing to model")
    p.charging = true
    let req = try #require(p.request(seed: 1))
    let vehicle = try #require(req.vehicle)
    #expect(vehicle.usableKwh == 8.9 && vehicle.name == "Can-Am Pulse")
}

// MARK: - The editor's units and bounds (2026-12-07)
//
// The garage could always hold every number the model uses, but two of them were only reachable
// through controls that made them impractical to set, and two bad values were reachable through
// controls that let you save them. These tests pin the arithmetic and the bounds.

private let us = RoadUnit(kmPerUnit: 1.609344, distance: "mi", consumption: "Wh/mi")
private let metric = RoadUnit(kmPerUnit: 1, distance: "km", consumption: "Wh/km")

@Test func theGarageFollowsTheLocaleLikeTheRestOfTheApp() {
    // It showed miles to everyone until now, while Format.nearby already followed the locale.
    #expect(RoadUnit.current(Locale(identifier: "en_US")).distance == "mi")
    #expect(RoadUnit.current(Locale(identifier: "de_DE")).distance == "km")
    // The UK rides in miles, as Format.nearby also decides.
    #expect(RoadUnit.current(Locale(identifier: "en_GB")).distance == "mi")
}

@Test func consumptionConvertsBothWaysWithoutDrifting() {
    // The measured figure from the first calibration ride: ~46 Wh/km.
    #expect(abs(us.consumption(fromWhPerKM: 46) - 74.03) < 0.01)
    #expect(metric.consumption(fromWhPerKM: 46) == 46)
    for unit in [us, metric] {
        let back = unit.whPerKM(fromConsumption: unit.consumption(fromWhPerKM: 46))
        #expect(abs(back - 46) < 1e-9, "\(unit.consumption) should round-trip")
    }
}

@Test func rangeAndConsumptionAreOneValueSeenTwoWays() {
    // The SR/S catalogue entry: 15.1 kWh, 171 city miles.
    let wh = us.whPerKM(usableKWh: 15.1, range: 171)
    #expect(abs(us.range(usableKWh: 15.1, whPerKM: wh) - 171) < 1e-6)
    // Editing one must move the other, or the two rows would disagree on screen.
    #expect(abs(us.consumption(fromWhPerKM: wh) - 88.3) < 0.1)
}

@Test func aBiggerBatteryGoesFurtherAtTheSameConsumption() {
    // The right way round: the battery row moves range and leaves consumption alone.
    let wh = us.whPerKM(usableKWh: 15.1, range: 171)
    let bigger = us.range(usableKWh: 17.3, whPerKM: wh)
    #expect(bigger > 171)
    #expect(abs(bigger - 196) < 1)
}

@Test func anEmptyOrZeroFigureCannotDivideByZero() {
    #expect(us.range(usableKWh: 15.1, whPerKM: 0) == 0)
    #expect(us.whPerKM(usableKWh: 15.1, range: 0) == 0)
    #expect(us.whPerKM(fromConsumption: 0) == 0)
}

// The two validation gaps. Both were reachable through the editor's own controls and both were
// caught only by the server, as a 400 at plan time — which ADR-025 says is the thing to avoid.
@Test func anImpossiblyShortRangeIsCaughtBeforePlanning() {
    // What the old stepper's floor of 5 miles produced on a big pack.
    var bike = Bike.srs
    bike.cityWhPerKM = us.whPerKM(usableKWh: bike.usableKWh, range: 5)
    #expect(bike.cityWhPerKM > 600, "precondition: this is the server's limit")
    #expect(bike.problem != nil, "the server would 400 on this; the app must say so first")
}

@Test func anImplausibleOnboardChargerIsCaughtBeforePlanning() {
    var bike = Bike.srs
    bike.acKW = 30 // the old stepper allowed up to 60; the server's limit is 25
    #expect(bike.problem != nil)
    bike.acKW = 25
    #expect(bike.problem == nil, "25 kW is the server's limit, so it must be allowed")
}

@Test func aGoodBikeStillPasses() {
    // Paul's actual bike (zero-srs-2020), so the guards above cannot have been set too tight.
    let bike = Bike(name: "Zero SR/S 2020", usableKWh: 12.2,
                    cityWhPerKM: 12.2 / (140 * 1.609344) * 1000,
                    highwayWhPerKM: 12.2 / (95 * 1.609344) * 1000,
                    acKW: 6.0, dcKW: 0, connectors: ["J1772"])
    #expect(bike.problem == nil)
}
