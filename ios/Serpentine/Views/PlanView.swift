import CoreLocation
import SwiftUI

/// Where, what kind of ride, how far, how twisty, and whether to plan charging.
struct PlanView: View {
    @Environment(Planner.self) private var planner
    @Environment(LocationProvider.self) private var location
    @State private var searching = false
    @State private var showingDemoRides = false
    @State private var demoRides = DemoRides()
    @State private var searchingDestination = false
    @State private var searchingStop = false
    @State private var showingGarage = false
    @State private var showingAbout = false
    @State private var showingRides = false
    @State private var showingReach = false
    @Environment(Garage.self) private var garage
    @Environment(ReachFinder.self) private var reach
    @Environment(RideProgress.self) private var progress

    var body: some View {
        @Bindable var planner = planner
        Form {
            if let paused = progress.paused, paused.isWorthResuming {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(paused.title).font(.headline)
                        Text("\(Format.distance(km: paused.remainingDistanceM / 1000)) still to ride · "
                             + "put down \(paused.pausedAt.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Carry on with this ride", systemImage: "play.circle") { carryOn() }
                        .disabled(planner.isPlanning)
                    Button("Forget it", systemImage: "xmark.circle", role: .destructive) {
                        progress.discard()
                    }
                    .font(.footnote)
                } header: {
                    Text("Paused ride")
                } footer: {
                    Text("Picks up from wherever you are now, so a detour to a charger isn't ridden twice. Charging settings below apply to the rest of it.")
                }
            }

            Section("Start") {
                startRow
                Button("Use my location", systemImage: "location") {
                    Task {
                        await location.locate()
                        if let c = location.coordinate {
                            planner.start = StartPoint(name: "My location", coordinate: c)
                        }
                    }
                }
                Button("Search for a place", systemImage: "magnifyingglass") { searching = true }
                // Last in the section because it answers a different question — not "where am I"
                // but "show me what this does". Hidden until the catalogue arrives rather than
                // shown broken: it is the first thing a new rider sees.
                if !demoRides.rides.isEmpty {
                    Button("Ride a famous road", systemImage: "map") { showingDemoRides = true }
                }
            }

            Section {
                Picker("Ride", selection: $planner.mode) {
                    Text("Loop").tag(RideMode.loop)
                    Text("Out and back").tag(RideMode.outAndBack)
                    Text("Go somewhere").tag(RideMode.pointToPoint)
                }
                .pickerStyle(.segmented)
                if planner.mode == .pointToPoint {
                    destinationRow
                    Button("Choose destination", systemImage: "magnifyingglass") { searchingDestination = true }
                    // Errands nearly always end back at the house, and making the rider search for
                    // their own address to say so is a silly amount of work.
                    if let start = planner.start, planner.destination != start {
                        Button("Finish where I started", systemImage: "arrow.uturn.left") {
                            planner.destination = start
                        }
                        .font(.footnote)
                    }
                    Toggle("Just get me there", isOn: $planner.directRoute).tint(.accentColor)
                    if !planner.directRoute {
                        LabeledContent("Extra time", value: "+\(Int(planner.maxExtraMin)) min")
                        Slider(value: $planner.maxExtraMin, in: 0...60, step: 5)
                    }
                } else {
                    // "Julian and back" (ADR-048). An out-and-back can be told where to turn
                    // round, and then the place is the brief: the distance budget and the heading
                    // are how the server *picks* a turnaround, so they stop meaning anything.
                    if planner.mode == .outAndBack {
                        if let turnaround = planner.destination {
                            Label(turnaround.name, systemImage: "arrow.uturn.backward.circle.fill")
                            Button("Somewhere else", systemImage: "magnifyingglass") {
                                searchingDestination = true
                            }
                            .font(.footnote)
                            Button("Let Serpentine choose instead", systemImage: "dice") {
                                planner.destination = nil
                            }
                            .font(.footnote)
                        } else {
                            Button("Ride somewhere and back", systemImage: "magnifyingglass") {
                                searchingDestination = true
                            }
                        }
                    }
                    if !planner.namedTurnaround {
                        Picker("Plan by", selection: $planner.budget) {
                            ForEach(RideBudget.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        switch planner.budget {
                        case .distance:
                            LabeledContent("Distance", value: Format.distance(km: planner.distanceKm))
                            Slider(value: $planner.distanceKm, in: 40...400, step: 10)
                        case .time:
                            LabeledContent("Time", value: Format.duration(seconds: planner.durationMin * 60))
                            Slider(value: $planner.durationMin, in: 30...480, step: 15)
                        }
                    }
                }
                // Not on "Just get me there": the server nils twistiness out in normalize()
                // (plan.go, "skips the curvy machinery") *before* it hashes the cache key, so every
                // position of this slider returns the one cached plan. Leaving it live is how a
                // beta tester came to report that the app ignores the control and repeats itself.
                if !(planner.mode == .pointToPoint && planner.directRoute) {
                    LabeledContent("Twistiness", value: twistLabel)
                    Slider(value: $planner.twistiness, in: 0...1, step: 0.1)
                }
                if planner.mode != .pointToPoint && !planner.namedTurnaround {
                    Picker("Head", selection: $planner.heading) {
                        Text("Any direction").tag(Heading?.none)
                        ForEach(Heading.allCases) { Text($0.label).tag(Heading?.some($0)) }
                    }
                }
            } header: {
                Text("Ride")
            } footer: {
                if planner.mode == .pointToPoint {
                    Text(planner.directRoute
                         ? "Fastest way, freeways and all — for the errand, not the ride. Charge stops are still planned."
                         : "The quickest way, plus up to the extra time you allow spent on better roads.")
                } else if let turnaround = planner.destination, planner.mode == .outAndBack {
                    Text("Out to \(turnaround.name) and home a different way: the roads you rode out on are avoided coming back, wherever there's another road to use. The place sets how long the ride is, so there's no distance to choose.")
                }
            }

            // Errands (ADR-047). Only on "Go somewhere": a loop has no endpoints to put them
            // between, and the server drops the field on other modes anyway.
            if planner.mode == .pointToPoint {
                Section {
                    ForEach(planner.stops) { stop in
                        Label(stop.name, systemImage: "bag.circle.fill")
                    }
                    .onDelete { planner.stops.remove(atOffsets: $0) }
                    .onMove { planner.stops.move(fromOffsets: $0, toOffset: $1) }
                    if planner.stops.count < Planner.maxStops {
                        Button("Add a stop", systemImage: "plus.circle") { searchingStop = true }
                    }
                } header: {
                    Text("Stops on the way")
                } footer: {
                    Text(planner.stops.isEmpty
                         ? "The pharmacy, the ATM, the school. Apple Maps is told to stop at each one, and charging is planned around them."
                         : "Ridden in this order — swipe to remove, drag to reorder. Which order is right is your call: the cold shopping goes last.")
                }
            }

            Section {
                Toggle("Plan charging", isOn: $planner.charging).tint(.accentColor)
                if planner.charging {
                    LabeledContent("Starting charge", value: "\(Int(planner.socPercent)) %")
                    Slider(value: $planner.socPercent, in: 20...100, step: 5)
                    Toggle("Keep enough for a backup", isOn: $planner.reserveForBackup).tint(.accentColor)
                }
            } header: {
                HStack {
                    Text(garage.selected.name)
                    Spacer()
                    Button("Garage") { showingGarage = true }.font(.caption).textCase(nil)
                }
            } footer: {
                Text(chargingFootnote)
            }

            Section {
                Button {
                    Task { await planner.plan() }
                } label: {
                    HStack {
                        Spacer()
                        if planner.isPlanning { ProgressView() } else { Text(planButtonTitle).bold() }
                        Spacer()
                    }
                }
                .disabled(!planner.canPlan || planner.isPlanning)
                if let error = planner.errorMessage {
                    Text(error).foregroundStyle(.red)
                }
                #if !targetEnvironment(macCatalyst)
                // On the Mac this lives in the app menu; everywhere else it needs a way in.
                Button("About Serpentine") { showingAbout = true }
                    .font(.footnote)
                #endif
            }
        }
        .navigationTitle("Serpentine")
        .toolbar {
            // Explicit placement, as in ResultView: Mac Catalyst has no navigation bar to fall back on.
            ToolbarItem(placement: .primaryAction) {
                Button("Saved rides", systemImage: "bookmark") { showingRides = true }
            }
            // Wanted in a hurry and usually when something has gone wrong, so it lives in the bar
            // rather than three taps down in the charging section.
            ToolbarItem(placement: .primaryAction) {
                Button("Find a charger", systemImage: "bolt.badge.clock") { openReach() }
            }
        }
        .sheet(isPresented: $showingRides) { RidesView() }
        .sheet(isPresented: $showingReach) { ReachView() }
        .onChange(of: garage.selected) { _, bike in planner.bike = bike }
        .task { planner.bike = garage.selected }
        .sheet(isPresented: $searching) {
            // Falls back to the start already chosen, so a Mac with location switched off still
            // measures from somewhere rather than showing a column of nothing.
            PlaceSearchView(title: "Start from",
                            near: location.coordinate ?? planner.start?.coordinate) { planner.start = $0 }
        }
        .sheet(isPresented: $showingDemoRides) {
            DemoRidesView(rides: demoRides.rides) { ride in
                // Runs on the planner, not on this view, so closing the sheet cannot cancel it.
                let request = DemoRides.request(
                    for: ride,
                    twistiness: planner.twistiness,
                    charging: planner.charging ? ChargingOptions(socStart: planner.socPercent / 100,
                                                                 reserveForBackup: planner.reserveForBackup) : nil,
                    vehicle: planner.charging ? planner.bike.wire : nil)
                Task { await planner.run(request) }
            }
        }
        .task { await demoRides.load() }
        .sheet(isPresented: $showingGarage) { GarageView() }
        .sheet(isPresented: $showingAbout) { AboutView() }
        .sheet(isPresented: $searchingDestination) {
            PlaceSearchView(title: planner.mode == .outAndBack ? "Turn round at" : "Go to",
                            near: planner.start?.coordinate ?? location.coordinate) {
                planner.destination = $0
            }
        }
        .sheet(isPresented: $searchingStop) {
            // Searched near the start rather than the destination: errands are things near home,
            // and ranking them by distance from the far end of the ride buries the right one.
            PlaceSearchView(title: "Stop at", near: planner.start?.coordinate ?? location.coordinate) {
                if planner.stops.count < Planner.maxStops { planner.stops.append($0) }
            }
        }
    }

    @ViewBuilder private var startRow: some View {
        switch (planner.start, location.state) {
        case let (start?, _):
            Label(start.name, systemImage: "mappin.circle.fill")
        case (nil, .locating):
            Label("Finding you…", systemImage: "location.circle")
        case (nil, .denied):
            Label("Location is off for Serpentine; search for a start instead.", systemImage: "location.slash")
                .foregroundStyle(.secondary)
        case (nil, .failed):
            // Says so rather than falling back to "No start chosen", which looked like the tap had
            // simply not registered (ADR-050).
            Label("Couldn't find you. Try again, or search for a start.", systemImage: "location.slash")
                .foregroundStyle(.secondary)
        default:
            Label("No start chosen", systemImage: "mappin.slash").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var destinationRow: some View {
        if let destination = planner.destination {
            Label(destination.name, systemImage: "flag.circle.fill")
        } else {
            Label("No destination chosen", systemImage: "flag.slash").foregroundStyle(.secondary)
        }
    }

    /// Says what was assumed, in the rider's terms: a steady rate at the plugs we'll look for.
    private var chargingFootnote: String {
        let bike = garage.selected
        let plugs = Set(bike.connectors + bike.adapters)
        var names: [String] = []
        if plugs.contains("J1772") { names.append("J1772") }
        if plugs.contains("TESLA") { names.append("Tesla destination") }
        if names.isEmpty { names = ["Level 2"] }
        var s = "Stops are planned at \(names.joined(separator: " and ")) chargers, assuming a steady "
            + String(format: "%.1f", bike.acKW) + " kW — real charging slows as the battery fills."
        if planner.reserveForBackup {
            s += " You'll arrive at each stop with enough charge to reach another one, in case it's dead or busy."
        }
        return s
    }

    private var planButtonTitle: String {
        switch planner.mode {
        case .loop: "Plan loop"
        case .outAndBack:
            // The place is the point of this ride, so name it. A long one truncates, which is
            // better than hiding what was asked for.
            if let turnaround = planner.destination { "Plan \(turnaround.name) and back" }
            else { "Plan out and back" }
        case .pointToPoint:
            if planner.stops.isEmpty {
                planner.directRoute ? "Get me there" : "Plan the way there"
            } else {
                planner.directRoute ? "Run the errands" : "Plan the errand ride"
            }
        }
    }

    /// Plans the rest of a ride that was put down earlier (ADR-035), from wherever the rider is now.
    private func carryOn() {
        Task {
            if location.coordinate == nil { await location.locate() }
            guard let here = location.coordinate else {
                planner.setError("This needs your location to work out what's left of the ride.")
                return
            }
            guard let req = progress.resumeRequest(
                from: here,
                charging: planner.charging ? ChargingOptions(socStart: planner.socPercent / 100,
                                                             reserveForBackup: planner.reserveForBackup) : nil,
                vehicle: planner.charging ? garage.selected.wire : nil)
            else {
                planner.setError("There's no ride left to carry on with.")
                return
            }
            await planner.run(req)
            if planner.errorMessage == nil { progress.discard() }
        }
    }

    /// Carries the charge from the plan screen across, so a rider who already set it isn't asked
    /// twice — but it stays editable there, because this is the number everything else rests on.
    private func openReach() {
        reach.socPercent = planner.charging ? planner.socPercent : min(reach.socPercent, 20)
        showingReach = true
    }

    private var twistLabel: String {
        switch planner.twistiness {
        case ..<0.25: "Relaxed"
        case ..<0.65: "Twisty"
        default: "Very twisty"
        }
    }
}

/// MapKit place search for a start or destination.
struct PlaceSearchView: View {
    var title = "Start from"
    let near: CLLocationCoordinate2D?
    let choose: (StartPoint) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [StartPoint] = []
    /// This sheet exists to be typed into, so it opens with the cursor already in the box. A rider
    /// who has just asked for a destination should not have to tap the field they asked for.
    @FocusState private var queryFocused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(results) { place in
                        row(place)
                    }
                } footer: {
                    if near != nil && !results.isEmpty {
                        Text("Distances are straight-line, not riding distance.")
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Town, address or place")
            .searchFocused($queryFocused)
            .onAppear { queryFocused = true }
            .task(id: query) {
                guard query.count >= 3 else { results = []; return }
                try? await Task.sleep(for: .milliseconds(300)) // debounce typing
                results = await Planner.search(query, near: near)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
        }
    }

    @ViewBuilder private func row(_ place: StartPoint) -> some View {
        Button {
            choose(place)
            dismiss()
        } label: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name)
                    if let address = place.address {
                        Text(address).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 12)
                if let near {
                    // As the crow flies, not as the road runs — say so, or a rider will read
                    // it as the ride length.
                    Text(Format.nearby(meters: place.metres(from: near)))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .buttonStyle(.plain)
    }
}
