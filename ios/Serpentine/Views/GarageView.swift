import SwiftUI

/// The unit the rider's locale uses for road distances, and the consumption unit that goes with it.
///
/// The rest of the app is locale-aware (see `Format`), and the garage was not: it showed miles and
/// Wh/mi to everyone. The model stays in SI — kWh and Wh/km — and conversion happens here, at the
/// edge, exactly once.
struct RoadUnit {
    /// How many km are in one of these units. Multiply a display value by this to get km.
    let kmPerUnit: Double
    let distance: String
    let consumption: String

    static func current(_ locale: Locale = .current) -> RoadUnit {
        // Matches `Format.nearby`: metric means km, and everyone else — the UK included — gets
        // miles for roads.
        locale.measurementSystem == .metric
            ? RoadUnit(kmPerUnit: 1, distance: "km", consumption: "Wh/km")
            : RoadUnit(kmPerUnit: 1.609344, distance: "mi", consumption: "Wh/mi")
    }

    func range(_ km: Double) -> Int { Int((km / kmPerUnit).rounded()) }

    // The four conversions the editor needs, in pairs, here rather than inline in a `Binding` so
    // that they can be tested and so that the two directions cannot drift apart.

    /// Wh per display unit, from the model's Wh/km.
    func consumption(fromWhPerKM wh: Double) -> Double { wh * kmPerUnit }
    func whPerKM(fromConsumption perUnit: Double) -> Double { perUnit / kmPerUnit }

    /// Range in display units that a battery and a consumption imply.
    func range(usableKWh: Double, whPerKM: Double) -> Double {
        guard whPerKM > 0 else { return 0 }
        return usableKWh / (whPerKM / 1000) / kmPerUnit
    }

    /// The consumption that a battery and a wanted range imply — the inverse of the above.
    func whPerKM(usableKWh: Double, range: Double) -> Double {
        guard range > 0 else { return 0 }
        return usableKWh / (range * kmPerUnit) * 1000
    }
}

/// The bikes on this phone: pick one, add from the catalogue, or type your own numbers. Nothing here
/// leaves the device except as part of a plan request (ADR-025).
struct GarageView: View {
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var editing: Bike?
    private let unit = RoadUnit.current()

    var body: some View {
        @Bindable var garage = garage
        NavigationStack {
            List {
                Section {
                    ForEach(garage.bikes) { bike in
                        Button {
                            garage.selectedID = bike.id
                        } label: {
                            row(bike)
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            if garage.bikes.count > 1 {
                                Button("Delete", role: .destructive) { garage.remove(bike) }
                            }
                            Button("Edit") { editing = bike }.tint(.accentColor)
                        }
                    }
                } footer: {
                    Text("Charge stops are planned for the bike you pick here. Swipe a bike to edit its numbers or remove it.")
                }

                Section {
                    Button("Add a bike", systemImage: "plus") { adding = true }
                }
            }
            .navigationTitle("Garage")
            .toolbar { Button("Done") { dismiss() } }
            .sheet(isPresented: $adding) { AddBikeView() }
            .sheet(item: $editing) { bike in BikeEditor(bike: bike) }
        }
    }

    private func row(_ bike: Bike) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bike.name).bold()
                Text("\(bike.usableKWh, specifier: "%.1f") kWh · \(unit.range(bike.cityRangeKM))–\(unit.range(bike.highwayRangeKM)) \(unit.distance) · \(bike.acKW, specifier: "%.1f") kW")
                    .font(.subheadline).foregroundStyle(.secondary)
                if bike.estimated {
                    Text("Some figures estimated — check them against your bike.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            if bike.id == garage.selectedID {
                Image(systemName: "checkmark").foregroundStyle(Color.accentColor).bold()
            }
        }
        .contentShape(Rectangle())
    }
}

/// Pick from the catalogue the server publishes, or start from blank.
struct AddBikeView: View {
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss
    @State private var custom: Bike?
    private let unit = RoadUnit.current()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Enter my own numbers", systemImage: "square.and.pencil") {
                        // No placeholder name: the editor opens with this field focused, and a
                        // seeded "My bike" would have to be deleted before the first letter lands.
                        // An empty name already fails validation, so Save stays off until it's named.
                        custom = Bike(name: "", usableKWh: 10, cityWhPerKM: 55, highwayWhPerKM: 80,
                                      acKW: 6.6, dcKW: 0, connectors: ["J1772"])
                    }
                }
                Section("Catalogue") {
                    if let error = garage.catalogError {
                        Text("Couldn't load the catalogue: \(error)").foregroundStyle(.secondary)
                    }
                    ForEach(garage.catalog) { entry in
                        if let bike = Bike(from: entry) {
                            Button {
                                garage.add(bike)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(bike.name).bold()
                                    Text("\(bike.usableKWh, specifier: "%.1f") kWh · \(unit.range(bike.cityRangeKM))–\(unit.range(bike.highwayRangeKM)) \(unit.distance)")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                    if let note = entry.notes, entry.confidence != "verified" {
                                        Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Add a bike")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
            .task { await garage.loadCatalog() }
            .sheet(item: $custom) { bike in BikeEditor(bike: bike, isNew: true) }
        }
    }
}

/// Every number the model uses, editable. A rider who has measured their own consumption should be
/// able to say so — the spec sheet is only a starting point.
struct BikeEditor: View {
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Bike
    private let isNew: Bool
    private let unit = RoadUnit.current()
    /// A new bike opens on its own empty name field; editing an existing one does not, because
    /// there the keyboard would cover the numbers the rider came to change.
    @FocusState private var nameFocused: Bool

    init(bike: Bike, isNew: Bool = false) {
        _draft = State(initialValue: bike)
        self.isNew = isNew
    }

    private let allConnectors = ["J1772", "TESLA", "J1772COMBO", "CHADEMO"]
    private func label(_ c: String) -> String {
        switch c {
        case "J1772": "J1772 (Level 2)"
        case "TESLA": "Tesla destination"
        case "J1772COMBO": "CCS (Level 3)"
        default: "CHAdeMO (Level 3)"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Bike") {
                    TextField("Name", text: $draft.name)
                        .focused($nameFocused)
                }
                Section {
                    // Bounds match server/vehicle.go's validate: 0–60 kWh, 0–25 kW AC.
                    numberRow("Battery", value: $draft.usableKWh, unit: "kWh",
                              decimals: 1, in: 0...60, step: 0.1)
                    numberRow("Charges at", value: $draft.acKW, unit: "kW",
                              decimals: 1, in: 0...25, step: 0.1)
                } header: {
                    Text("Battery and charging")
                } footer: {
                    Text("Usable capacity, not the headline number, and the bike's own charger rate — a public post rarely gives more.")
                }
                Section {
                    numberRow("Uses", value: perUnit($draft.cityWhPerKM),
                              unit: unit.consumption, decimals: 0, in: 0...1000, step: 1)
                    numberRow("Range", value: range($draft.cityWhPerKM),
                              unit: unit.distance, decimals: 0, in: 0...600, step: 1)
                } header: {
                    Text("In town")
                }
                Section {
                    numberRow("Uses", value: perUnit($draft.highwayWhPerKM),
                              unit: unit.consumption, decimals: 0, in: 0...1000, step: 1)
                    numberRow("Range", value: range($draft.highwayWhPerKM),
                              unit: unit.distance, decimals: 0, in: 0...600, step: 1)
                } header: {
                    Text("On the highway")
                } footer: {
                    Text("Two ways of saying the same thing — type whichever you know and the other follows. What you actually get, not the brochure; Serpentine is pessimistic on top of these.")
                }
                Section {
                    ForEach(allConnectors, id: \.self) { c in
                        Toggle(label(c), isOn: binding(for: c, in: \.connectors))
                    }
                } header: {
                    Text("Plugs the bike takes")
                } footer: {
                    // Said here rather than discovered on the road: the server picks stops from
                    // Level 2 posts only (`acConnectors` in server/vehicle.go), so ticking a DC
                    // plug changes nothing a plan does yet. Better to admit that than to let a
                    // CCS rider assume a fast stop is being planned for them.
                    Text("Charge stops are planned for Level 2 (J1772 and Tesla destination) only. A CCS or CHAdeMO tick is recorded for later and doesn't change a plan yet.")
                }
                Section {
                    ForEach(allConnectors, id: \.self) { c in
                        Toggle(label(c), isOn: binding(for: c, in: \.adapters))
                    }
                } header: {
                    Text("Adapters you carry")
                } footer: {
                    Text("Adapters belong to you, not the bike. Serpentine will look for these too.")
                }
                if let problem = draft.problem {
                    Section { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                }
            }
            .navigationTitle(isNew ? "New bike" : draft.name)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if isNew { nameFocused = true } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var saved = draft
                        saved.estimated = false // the rider has looked at the numbers now
                        if isNew { garage.add(saved) } else { garage.update(saved) }
                        dismiss()
                    }
                    .disabled(draft.problem != nil)
                }
            }
        }
    }

    private func binding(for connector: String, in keyPath: WritableKeyPath<Bike, [String]>) -> Binding<Bool> {
        Binding(
            get: { draft[keyPath: keyPath].contains(connector) },
            set: { on in
                var list = draft[keyPath: keyPath]
                list.removeAll { $0 == connector }
                if on { list.append(connector) }
                draft[keyPath: keyPath] = list.sorted()
            })
    }

    /// A number the rider types. This used to be a `Stepper` alone, which meant 10.0 kWh to 14.4
    /// took forty-four taps and 55 miles of range to 171 took a hundred and sixteen — so in
    /// practice nobody could enter their own bike, only nudge a catalogue one. Typing is the
    /// primary path now; the stepper stays for the last tenth.
    private func numberRow(_ title: String, value: Binding<Double>, unit: String,
                           decimals: Int, in bounds: ClosedRange<Double>, step: Double) -> some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, value: value, format: .number.precision(.fractionLength(0...decimals)))
                    .keyboardType(decimals == 0 ? .numberPad : .decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 76)
                Text(unit).foregroundStyle(.secondary)
                Stepper(title, value: value, in: bounds, step: step).labelsHidden()
            }
        }
    }

    /// What the bike uses per unit of distance — the number off the dash. The model stores Wh/km;
    /// a US rider types Wh/mi.
    ///
    /// Until 2026-12-07 only the range form below was editable, so a rider who had actually
    /// measured their consumption had to divide it into a range first and hope the arithmetic
    /// matched. These two bindings are one value seen two ways: edit either and the other follows.
    private func perUnit(_ wh: Binding<Double>) -> Binding<Double> {
        Binding(get: { unit.consumption(fromWhPerKM: wh.wrappedValue) },
                set: { v in if v > 0 { wh.wrappedValue = unit.whPerKM(fromConsumption: v) } })
    }

    /// The range that consumption implies, given the battery. Changing the battery moves this row
    /// and leaves consumption alone, which is the right way round: a bigger pack goes further at
    /// the same Wh/mi.
    private func range(_ wh: Binding<Double>) -> Binding<Double> {
        Binding(get: { unit.range(usableKWh: draft.usableKWh, whPerKM: wh.wrappedValue) },
                set: { d in
                    if d > 0 { wh.wrappedValue = unit.whPerKM(usableKWh: draft.usableKWh, range: d) }
                })
    }
}
