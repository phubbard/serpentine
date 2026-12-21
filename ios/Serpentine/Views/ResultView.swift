import MapKit
import SwiftUI

/// The planned ride: map, numbers, charge stops, and the hand-off to Apple Maps for voice guidance.
struct ResultView: View {
    let plan: PlanResult
    /// False when the ride wasn't planned from the plan screen — the way to a charger (ADR-034) has
    /// no "another one like this", and offering it would replan whatever the form happens to say.
    var canReplan = true
    @Environment(Planner.self) private var planner
    @Environment(RideStore.self) private var rides
    @Environment(RideProgress.self) private var progress
    @Environment(LocationProvider.self) private var location
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var gpxFile: URL?
    /// The same bytes as `gpxFile`, held for the Mac save panel (ADR-049). A `FileDocument` is what
    /// `fileExporter` writes, and the panel needs it in hand the moment it opens.
    @State private var gpxDoc: GPXDocument?
    @State private var savingGPX = false
    @State private var exportProblem: String?
    @State private var showingExportHelp = false
    /// The saved entry for the ride on screen, when it has been kept.
    @State private var saved: SavedRide?
    @State private var confirmingRemove = false
    @State private var pausedSplit: PausedRide?
    @State private var pauseProblem: String?

    private var coordinates: [CLLocationCoordinate2D] { plan.polyline.map(\.coordinate) }
    private var stops: [Charger] { (plan.chargers ?? []).filter(\.stop) }

    /// The nearest listed backup to a stop, so a rider who finds it dead or full knows where to go
    /// next without opening the app again (ADR-021: "move to the next stall" is the real mitigation).
    private func backup(for stop: Charger) -> Charger? {
        (plan.chargers ?? [])
            .filter { $0.role == "backup" && ($0.reliability?.operational ?? true) }
            .min { abs($0.kmFromStart - stop.kmFromStart) < abs($1.kmFromStart - stop.kmFromStart) }
    }

    var body: some View {
        List {
            Section {
                RouteMap(plan: plan)
                    .frame(height: sizeClass == .regular ? 600 : 340)
                    .listRowInsets(EdgeInsets())
            }

            Section {
                HStack {
                    stat(Format.distance(km: plan.distanceM / 1000), "distance")
                    stat(Format.duration(seconds: plan.energy?.totalTimeS ?? plan.timeS), timeLabel)
                    stat(Format.climb(meters: plan.ascendM), "climb")
                }
                Button {
                    if let url = URL(string: plan.handoff.appleMapsUrl) { openURL(url) }
                } label: {
                    Label("Navigate in Apple Maps", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .frame(maxWidth: .infinity)
                        .bold()
                }
                .buttonStyle(.borderedProminent)
                .listRowSeparator(.hidden)
                // Secondary, not equal billing: Apple Maps is already on the phone, and Google only
                // takes nine waypoints to Apple's ten (docs/API.md), so it holds the ride to the
                // planned roads a little less tightly. Riders who live in Google Maps still want it.
                if !plan.handoff.googleMapsUrl.isEmpty {
                    Button {
                        if let url = URL(string: plan.handoff.googleMapsUrl) { openURL(url) }
                    } label: {
                        Label("Navigate in Google Maps", systemImage: "arrow.triangle.turn.up.right.diamond")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .listRowSeparator(.hidden)
                }
                if let gpxFile { shareRow(gpxFile) }
                #if targetEnvironment(macCatalyst)
                // On the Mac the toolbar is easy to miss, and "give me a different ride" is the most
                // used control there is. Keep it in the page as well (⌘R does the same).
                if canVary { anotherButton.frame(maxWidth: .infinity) }
                #endif
            }

            if let saved {
                SavedRideEditor(ride: saved).id(saved.id)
            }

            if let e = plan.energy {
                Section("Charging") {
                    LabeledContent("Energy", value: String(format: "%.1f of %.1f kWh", e.kwhEst, e.usableKwh))
                    LabeledContent("Charge", value: "\(Format.percent(e.socStart)) → \(Format.percent(e.socEndEst))")
                    if let warning = e.warning {
                        Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    ForEach(stops) { c in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).bold()
                            Text("\(Format.distance(km: c.kmFromStart)) in · arrive \(Format.percent(c.socArrivalEst)) · charge \(Int(c.dwellMin ?? 0)) min")
                                .font(.subheadline)
                            Text("\(c.ports) ports · \(c.network)").font(.caption).foregroundStyle(.secondary)
                            if let note = c.reliability?.note {
                                Label(note, systemImage: "exclamationmark.bubble")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                            if let backup = backup(for: c) {
                                Label("Backup: \(backup.name), \(Format.distance(km: backup.kmFromStart)) in",
                                      systemImage: "arrow.triangle.branch")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section("Roads") {
                ForEach(Array(plan.roads.filter { $0.km >= 2 && !$0.name.isEmpty }.enumerated()), id: \.offset) { _, road in
                    LabeledContent(road.name, value: Format.distance(km: road.km))
                }
            }

            Section {
                Text(footnote).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Explicit placement: a bare toolbar button doesn't reliably reach the window toolbar on
            // Mac Catalyst, where there is no navigation bar to fall back on.
            if canVary {
                ToolbarItem(placement: .primaryAction) {
                    anotherButton
                        .keyboardShortcut("r", modifiers: .command)
                }
            }
            ToolbarItem(placement: .primaryAction) { saveButton }
            if canReplan {
                ToolbarItem(placement: .primaryAction) {
                    Button("Pause here", systemImage: "pause.circle") { pauseHere() }
                }
            }
        }
        // The split is shown rather than assumed: on a loop, the start and the finish are the same
        // place, so a rider standing near either gets an answer the app cannot verify. Let them see
        // it and undo it on the spot.
        .alert("Put the ride down here?", isPresented: .constant(pausedSplit != nil)) {
            Button("That's right") { pausedSplit = nil }
            Button("Not right — forget it", role: .destructive) {
                progress.discard()
                pausedSplit = nil
            }
        } message: {
            if let p = pausedSplit {
                Text("\(Format.distance(km: p.riddenDistanceM / 1000)) ridden, "
                     + "\(Format.distance(km: p.remainingDistanceM / 1000)) to go. "
                     + "Carry on from the plan screen when you're ready — you'll pick up the rest "
                     + "from wherever you are then.")
            }
        }
        .alert("Can't pause", isPresented: .constant(pauseProblem != nil)) {
            Button("OK") { pauseProblem = nil }
        } message: {
            Text(pauseProblem ?? "")
        }
        .alert("Couldn't save the GPX", isPresented: .constant(exportProblem != nil)) {
            Button("OK") { exportProblem = nil }
        } message: {
            Text(exportProblem ?? "")
        }
        .task(id: plan.id) {
            gpxFile = await planner.gpxFile(for: plan)
            gpxDoc = gpxFile.flatMap { try? Data(contentsOf: $0) }.map(GPXDocument.init(data:))
        }
        .sheet(isPresented: $showingExportHelp) { GPXHelpView(stops: chargeStopCount) }
        // On the body rather than on the row that holds the button. That placement was first tried
        // on a wrong theory — the panel was failing to draw because the sandbox lacked
        // `files.user-selected.read-write`, not because of where this modifier sat (ADR-049) — and
        // it stays here because presentation modifiers belong beside the sheet and alerts above,
        // not inside a `List` row. Whether the row placement also works was never retested.
        // The default name comes from the file the server gave us, so the panel offers the same
        // readable name the share sheet would have attached.
        .fileExporter(isPresented: $savingGPX, document: gpxDoc,
                      contentType: GPXDocument.gpx,
                      defaultFilename: gpxFile?.deletingPathExtension().lastPathComponent) { result in
            if case .failure(let error) = result { exportProblem = error.localizedDescription }
        }
        // Keyed on the plan so opening a saved ride, or planning another, re-reads the entry.
        .onChange(of: plan.id, initial: true) { _, _ in saved = rides.ride(forPlan: plan.id) }
        .confirmationDialog("Remove this ride from your saved list?",
                            isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let saved { rides.remove(saved) }
                saved = nil
            }
        } message: {
            Text("The rating and notes go with it. The ride itself stays on screen.")
        }
    }

    /// Save, then un-save. A bookmark that can't be undone in the same place it was set is a trap,
    /// but losing typed notes to a stray tap is worse — hence the confirmation on the way out.
    @ViewBuilder private var saveButton: some View {
        if saved == nil {
            Button {
                saved = rides.save(plan, from: planner.start?.name, to: planner.destination?.name)
            } label: {
                Label("Save", systemImage: "bookmark")
            }
            .keyboardShortcut("s", modifiers: .command)
        } else {
            Button {
                confirmingRemove = true
            } label: {
                Label("Saved", systemImage: "bookmark.fill")
            }
        }
    }

    /// Splits the ride at wherever the rider actually is. Needs a location: the whole idea is "the
    /// part I haven't ridden", and without a fix there is nothing to split on.
    private func pauseHere() {
        Task {
            if location.coordinate == nil { await location.locate() }
            guard let here = location.coordinate else {
                pauseProblem = "This needs your location to know how much of the ride is left."
                return
            }
            let title = RideStore.title(for: plan, from: planner.start?.name, to: planner.destination?.name)
            guard let ride = progress.pause(plan, at: here, title: title,
                                            style: plan.style,
                                            twistiness: planner.twistiness) else {
                pauseProblem = "There's no ride left to come back to from here."
                return
            }
            pausedSplit = ride
        }
    }

    /// "Another" is only honest where the server has a seed left to vary. A named turnaround and
    /// an A-to-B ride are fully specified, so a replan returns the identical plan — the button
    /// would spin and change nothing.
    private var canVary: Bool { canReplan && planner.canPlanAnother }

    private var anotherButton: some View {
        Button {
            Task { await planner.plan(another: true) }
        } label: {
            if planner.isPlanning {
                ProgressView()
            } else {
                Label("Another", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .disabled(planner.isPlanning)
    }

    /// One file, and a way to ask what the device will do with it (ADR-041, ADR-051).
    ///
    /// This used to be a three-way menu, on the belief that a device picks its import mode from a
    /// file's contents. It asks instead — so the file carries everything and the choice belongs
    /// where the rider is already being asked for it.
    ///
    /// The layout is deliberate. Until ADR-051 all three controls were stacked two points apart in
    /// one list row, two of them footnote-sized text buttons, and reaching for Share GPX routinely
    /// opened the help sheet instead. Share is now the only full-width target, help is an icon to
    /// the side of it with a 44-point box of its own, and the Mac's save gets its own row.
    private func shareRow(_ file: URL) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ShareLink(item: file, preview: SharePreview("Serpentine ride (GPX)")) {
                    Label("Share GPX", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)

                Button {
                    showingExportHelp = true
                } label: {
                    Image(systemName: "questionmark.circle")
                        .imageScale(.large)
                        // Apple's 44-point minimum, which the old footnote text button was well under.
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Sending it to a Beeline or GPS?")
                .help("Sending it to a Beeline or GPS?")
            }
            #if targetEnvironment(macCatalyst)
            // The Mac share sheet has no "Save to Files" to offer — see GPXDocument — so the only
            // way to get the file to a desktop app is to write it where both apps can read it.
            Button("Save GPX to a folder\u{2026}", systemImage: "square.and.arrow.down") {
                savingGPX = true
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)
            .disabled(gpxDoc == nil)
            #endif
        }
        .padding(.vertical, 4)
    }

    private var chargeStopCount: Int { (plan.chargers ?? []).filter(\.stop).count }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack {
            Text(value).font(.title3.bold()).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var title: String {
        if planner.isResumedRide { return "Rest of the ride" }
        switch plan.mode {
        case "loop": return "Loop"
        case "out_and_back":
            // No distance target means the rider chose the far end (ADR-048), and "out and back"
            // undersells it: they asked to go to a place.
            return plan.outAndBack?.targetM == nil ? "There and back" : "Out and back"
        default:
            // An errand ride that comes home again has no "there" to be the way to (ADR-047).
            return plan.handoff.waypointRoads.contains { $0.hasPrefix("Stop: ") }
                ? "The errand ride" : "The way there"
        }
    }

    /// Under a time budget the second number is what matters, so label it against the budget.
    private var timeLabel: String {
        if let b = plan.budget {
            return "of \(Format.duration(seconds: b.targetS))"
        }
        return (plan.energy?.stops ?? 0) > 0 ? "incl. charging" : "riding"
    }

    private var footnote: String {
        let curvy = Format.distance(km: plan.stats.curvyKm)
        let stops = plan.handoff.waypoints.count
        var s = "\(curvy) of properly twisty road. Apple Maps gets \(stops) stop\(stops == 1 ? "" : "s") so it follows this route."
        if let d = plan.detour {
            s += d.extraS < 60
                ? " No better roads were worth a detour here: this is the quick way."
                : " \(Format.duration(seconds: d.extraS)) longer than the quick way, spent on better roads."
        }
        if let b = plan.budget, !b.fits {
            s += " This is the shortest ride we could find here; it runs over your \(Format.duration(seconds: b.targetS))."
        }
        if let o = plan.outAndBack {
            s += " Out \(Format.distance(km: o.outKm)), back \(Format.distance(km: o.backKm)) on different roads."
        }
        return s
    }
}

/// MapKit display of the route, start, charge stops and turnaround.
struct RouteMap: View {
    let plan: PlanResult

    var body: some View {
        Map(initialPosition: .automatic) {
            MapPolyline(coordinates: plan.polyline.map(\.coordinate))
                // Map content doesn't inherit the app's accent: .tint and Color.accentColor both draw system
                // blue here, so name the asset colour explicitly.
                .stroke(Color("AccentColor"), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            Marker("Start", systemImage: "flag.checkered", coordinate: plan.handoff.source.coordinate)
                .tint(.primary)
            ForEach(Array(zip(plan.handoff.waypoints, plan.handoff.waypointRoads).enumerated()), id: \.offset) { _, pair in
                let (point, name) = pair
                if name == "Turnaround" {
                    Marker("Turnaround", systemImage: "arrow.uturn.backward", coordinate: point.coordinate).tint(.orange)
                } else if name.hasPrefix("Stop: ") {
                    // An errand (ADR-047). The server numbers them; the rider's own name for the
                    // place never left the phone, so there is nothing better to show here.
                    Marker(name, systemImage: "bag.fill", coordinate: point.coordinate).tint(.orange)
                }
            }
            ForEach((plan.chargers ?? []).filter(\.stop)) { c in
                Marker(c.name, systemImage: "bolt.fill", coordinate: c.lonlat.coordinate).tint(.orange)
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
    }
}
