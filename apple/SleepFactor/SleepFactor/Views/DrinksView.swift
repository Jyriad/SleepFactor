import Charts
import SleepFactorKit
import SwiftUI

/// One day's coffees or alcohol, and how much is still in the body.
struct DrinksView: View {
    let habit: Habit
    let day: Day

    @Environment(AppModel.self) private var model
    @State private var adding: DrinkOption?
    @State private var makesOption = false

    var body: some View {
        let events = model.snapshot.drinks(for: habit)
        let ofDay = model.snapshot.drinks(for: habit, on: day)
        let real = ofDay.filter { !$0.isNone }
        List {
            if events.contains(where: { !$0.isNone }) {
                Section { LevelSummary(habit: habit, events: events, day: day, showsChart: true).padding(.vertical, 8) }
            }
            Section("Drinks") {
                ForEach(real) { event in
                    HStack {
                        let option = model.snapshot.option(for: event)
                        Label(option?.name ?? "Drink", systemImage: option?.symbol ?? "cup.and.saucer")
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text(event.time.clock)
                            Text("\(event.amount.formatted(.number.precision(.fractionLength(0...1)))) \(habit.unit ?? "mg")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in model.perform(offsets.map { .deleteDrink(real[$0].id) }) }
                if real.isEmpty {
                    Toggle("None this day", isOn: Binding { !ofDay.isEmpty } set: { isNone in
                        model.perform(isNone ? [.saveDrink(.none(habitID: habit.id, day: day))] : ofDay.map { .deleteDrink($0.id) })
                    })
                }
            }
            Section("Add a drink") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                    ForEach(model.snapshot.options(for: habit)) { option in
                        tile(option.name, option.symbol) { adding = option }
                    }
                    tile("Your own", "plus") { makesOption = true }
                }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
        }
        .navigationTitle(habit.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) {
            VStack {
                Text(habit.name).font(.headline)
                Text(day.title(today: model.today)).font(.caption).foregroundStyle(.secondary)
            }
        } }
        .sheet(item: $adding) { AddDrinkView(habit: habit, option: $0, day: day) }
        .sheet(isPresented: $makesOption) { NewDrinkView(habit: habit) }
    }

    private func tile(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.title2).foregroundStyle(Color.brand).frame(height: 28)
                Text(title).font(.footnote).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .background(Color.card, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

/// The level now and at the usual bedtime, with an optional curve for the day.
struct LevelSummary: View {
    let habit: Habit
    let events: [DrinkEvent]
    let day: Day
    var showsChart = false

    @Environment(AppModel.self) private var model

    var body: some View {
        let now = Date()
        let isToday = day == model.today
        let recent = events.filter { !$0.isNone && $0.time > day.start().addingTimeInterval(-DrinkLevels.lookback(for: habit)) }
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                if isToday { figure("Now", DrinkLevels.level(of: recent, at: now, habit: habit)) }
                if let bedtime { figure("At \(bedtime.clock), your usual bedtime", DrinkLevels.level(of: recent, at: bedtime, habit: habit)) }
            }
            if showsChart { chart(recent, now: isToday ? now : nil) }
        }
    }

    private var bedtime: Date? {
        model.snapshot.usualBedtimeOffset(before: model.today).map { day.next.start().addingTimeInterval(Double($0) * 60) }
    }

    private func figure(_ title: String, _ level: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(level.formatted(.number.precision(.fractionLength(habit.isAlcohol ? 1 : 0)))) \(habit.unit ?? "mg")")
                .font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func chart(_ recent: [DrinkEvent], now: Date?) -> some View {
        let points = DrinkLevels.curve(of: recent, from: day.start(), to: day.next.start().addingTimeInterval(4 * 3600), habit: habit)
        return Chart {
            ForEach(points, id: \.time) { point in
                AreaMark(x: .value("Time", point.time), y: .value("Level", point.level))
                    .foregroundStyle(LinearGradient(colors: [Color.brand.opacity(0.35), Color.brand.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", point.time), y: .value("Level", point.level))
                    .foregroundStyle(Color.brand).lineStyle(StrokeStyle(lineWidth: 2))
            }
            if let now {
                RuleMark(x: .value("Now", now)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top) { Text("Now").font(.caption2).foregroundStyle(.secondary) }
            }
            if let bedtime {
                RuleMark(x: .value("Bedtime", bedtime)).foregroundStyle(SleepStage.rem.color).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top) { Image(systemName: "bed.double").font(.caption2).foregroundStyle(SleepStage.rem.color) }
            }
        }
        .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 6)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
        .chartYAxisLabel(habit.levelUnit)
        .frame(height: 170)
        .accessibilityLabel("\(habit.name) level through the day")
    }
}

private struct AddDrinkView: View {
    let habit: Habit
    let option: DrinkOption
    let day: Day

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var serving: Serving?
    @State private var customVolume: Double?
    @State private var time = Date()
    @State private var abv = 0.0

    var body: some View {
        let servings = Drinks.servings(for: option, habit: habit, region: model.region)
        NavigationStack {
            Form {
                Section("Size") {
                    ForEach(servings) { size in
                        Button { serving = size; customVolume = nil } label: {
                            HStack {
                                Text(size.label).foregroundStyle(Color.primary)
                                Spacer()
                                Text(volume(size.volumeMl)).foregroundStyle(.secondary)
                                Image(systemName: "checkmark").opacity(customVolume == nil && serving?.id == size.id ? 1 : 0)
                            }
                        }
                        .accessibilityAddTraits(customVolume == nil && serving?.id == size.id ? .isSelected : [])
                    }
                    if option.basis == .volume {
                        HStack {
                            Text("Another size")
                            Spacer()
                            TextField("0", value: $customVolume, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                            Text(model.region == .us ? "fl oz" : "ml").foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    if habit.isAlcohol {
                        Stepper(value: $abv, in: Drinks.abvRange(for: option), step: 0.5) {
                            LabeledContent("Strength", value: "\(abv.formatted(.number.precision(.fractionLength(0...1))))%")
                        }
                    }
                    DatePicker("Time", selection: $time, in: day.start()...min(Date(), day.next.start().addingTimeInterval(-60)), displayedComponents: .hourAndMinute)
                } footer: {
                    if let chosen {
                        let amount = Drinks.amount(of: option, serving: chosen, habit: habit, region: model.region, abv: abv)
                        Text("About \(amount.formatted()) \(habit.levelUnit)")
                    }
                }
            }
            .navigationTitle(option.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add", action: add).disabled(chosen == nil) }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            serving = servings.first(where: \.isDefault) ?? servings.first
            abv = Drinks.defaultABV(for: option)
            time = day == model.today ? Date() : day.noon
        }
    }

    private var chosen: Serving? {
        guard let customVolume else { return serving }
        guard customVolume > 0 else { return nil }
        return Serving(Serving.customID, "Custom", model.region == .us ? (customVolume * Drinks.mlPerFluidOunce).rounded() : customVolume)
    }

    private func volume(_ ml: Double) -> String {
        guard ml > 0 else { return "" }
        return model.region == .us
            ? "\((ml / Drinks.mlPerFluidOunce).formatted(.number.precision(.fractionLength(0...1)))) fl oz" : "\(ml.formatted()) ml"
    }

    private func add() {
        guard let chosen else { return }
        let event = Drinks.event(
            option: option, serving: chosen, habit: habit, region: model.region, time: time, abv: habit.isAlcohol ? abv : nil)
        let nones = model.snapshot.drinks(for: habit, on: day).filter(\.isNone).map { PendingWrite.deleteDrink($0.id) }
        model.perform([.saveDrink(event)] + nones)
        dismiss()
    }
}

/// A drink that is not in the list, such as a favourite brand.
private struct NewDrinkView: View {
    let habit: Habit

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var volume: Double?
    @State private var strength: Double?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                LabeledContent("Size in \(model.region == .us ? "fl oz" : "ml")") {
                    TextField("0", value: $volume, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
                LabeledContent(habit.isAlcohol ? "Alcohol %" : "Caffeine in mg") {
                    TextField("0", value: $strength, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
            }
            .navigationTitle("Your own drink")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!isValid) }
            }
        }
        .presentationDetents([.medium])
    }

    private var isValid: Bool {
        guard let volume, let strength else { return false }
        return !name.trimmingCharacters(in: .whitespaces).isEmpty && volume > 0 && strength > 0 && (!habit.isAlcohol || strength <= 100)
    }

    private func save() {
        guard let volume, let strength else { return }
        let ml = model.region == .us ? (volume * Drinks.mlPerFluidOunce).rounded() : volume
        model.perform(.saveOption(DrinkOption(
            habitID: habit.id, name: name.trimmingCharacters(in: .whitespaces),
            drugAmount: habit.isAlcohol ? Drinks.pureAlcohol(volume: ml, abv: strength) : strength,
            defaultVolume: ml, drugUnit: habit.unit, icon: habit.isAlcohol ? "wine" : "cafe", referenceVolumeML: ml,
            servings: [Serving("default", "Standard", ml, isDefault: true)], defaultABV: habit.isAlcohol ? strength : nil)))
        dismiss()
    }
}
