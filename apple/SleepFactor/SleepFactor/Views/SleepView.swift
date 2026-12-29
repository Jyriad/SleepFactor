import Charts
import SleepFactorKit
import SwiftUI

struct SleepView: View {
    enum Range: Int, CaseIterable {
        case week = 7, month = 30, quarter = 90
        var label: String { ["Week", "Month", "3 months"][Self.allCases.firstIndex(of: self)!] }
    }

    @Environment(AppModel.self) private var model
    @State private var range = Range.month
    @State private var selected: Date?
    @State private var addsNight = false

    var body: some View {
        let first = model.today.adding(1 - range.rawValue)
        let nights = model.snapshot.nights.values.filter { $0.hasSleep && $0.day >= first && $0.day <= model.today }.sorted { $0.day > $1.day }
        NavigationStack {
            List {
                Section {
                    Picker("Range", selection: $range) { ForEach(Range.allCases, id: \.self) { Text($0.label) } }
                        .pickerStyle(.segmented)
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if nights.isEmpty {
                    ContentUnavailableView {
                        Label("No sleep yet", systemImage: "bed.double")
                    } description: {
                        Text(model.usesHealth ? "Nothing arrived from Apple Health for these days. Check that SleepFactor may read Sleep in the Health app, under Sharing." : "Connect Apple Health, or add a night by hand.")
                    } actions: {
                        if !model.usesHealth && HealthReader.isAvailable {
                            Button("Connect Apple Health") { Task { await model.connectHealth() } }.buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    Section { summary(nights); chart(nights, first: first) }
                    Section("Nights") {
                        ForEach(nights) { night in NavigationLink(value: night.day) { NightRow(night: night) } }
                    }
                }
            }
            .listSectionSpacing(16)
            .refreshable { await model.refreshAndWait() }
            .navigationTitle("Sleep")
            .modifier(ProfileButton())
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Add a night", systemImage: "plus") { addsNight = true } } }
            .navigationDestination(for: Day.self) { NightView(day: $0) }
            .sheet(isPresented: $addsNight) { AddNightView(day: model.today) }
        }
    }

    private func summary(_ nights: [SleepNight]) -> some View {
        let chosen = selected.map { Day($0) }.flatMap { day in nights.first { $0.day == day } }
        let average = Statistics.mean(nights.compactMap(\.total).map(Double.init))
        return VStack(alignment: .leading, spacing: 2) {
            Text(chosen?.day.title(today: model.today) ?? "Average over \(nights.count) night\(nights.count == 1 ? "" : "s")")
                .font(.subheadline).foregroundStyle(.secondary)
            MinutesText(minutes: chosen?.total ?? Int(average.rounded())).font(.system(.largeTitle, design: .rounded, weight: .bold))
        }
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
    }

    private func chart(_ nights: [SleepNight], first: Day) -> some View {
        Chart(nights) { night in
            BarMark(
                x: .value("Night", night.day.noon, unit: .day), y: .value("Hours", Double(night.total ?? 0) / 60),
                width: .ratio(range == .quarter ? 0.8 : 0.65))
                .foregroundStyle(Color.brand)
                .opacity(selected == nil || selected.map { Day($0) } == night.day ? 1 : 0.35)
                .cornerRadius(range == .quarter ? 1 : 4)
        }
        .chartXScale(domain: first.start()...model.today.next.start())
        .chartXSelection(value: $selected)
        .chartXAxis {
            AxisMarks(values: labelledDays(from: first)) { _ in
                AxisValueLabel(format: range == .week ? .dateTime.weekday(.narrow) : .dateTime.day().month(.abbreviated), centered: range == .week)
            }
        }
        .chartYAxis { AxisMarks { value in AxisGridLine(); AxisValueLabel { if let hours = value.as(Double.self) { Text("\(Int(hours))h") } } } }
        .frame(height: 180)
        .padding(.vertical, 4)
        .accessibilityLabel("Hours asleep each night. The list below has every value.")
    }

    /// The days named under the chart. A day too close to the right edge for its label is left out.
    private func labelledDays(from first: Day) -> [Date] {
        let step = range == .week ? 1 : range == .month ? 7 : 28
        return stride(from: 0, through: range.rawValue - (step + 1) / 2, by: step).map { first.adding($0).start() }
    }
}

private struct NightRow: View {
    let night: SleepNight
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(night.day.title(today: model.today))
                if let start = night.start, let end = night.end {
                    Text("\(start.clock) – \(end.clock)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if night.isExcluded { Image(systemName: "eye.slash").foregroundStyle(.secondary).accessibilityLabel("Left out of insights") }
            MinutesText(minutes: night.total).fontWeight(.semibold)
        }
    }
}

/// How the night divides into stages, with the minutes written out.
struct StageBar: View {
    let night: SleepNight

    var body: some View {
        let parts: [(SleepStage, Int)] = [(.deep, night.deep ?? 0), (.light, night.light ?? 0), (.rem, night.rem ?? 0), (.awake, night.awake ?? 0)]
        let total = max(parts.reduce(0) { $0 + $1.1 }, 1)
        VStack(spacing: 10) {
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(parts.filter { $0.1 > 0 }, id: \.0) { stage, minutes in
                        RoundedRectangle(cornerRadius: 3).fill(stage.color)
                            .frame(width: max(2, (proxy.size.width - 6) * CGFloat(minutes) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 12)
            .accessibilityHidden(true)
            HStack(alignment: .top) {
                ForEach(parts, id: \.0) { stage, minutes in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Circle().fill(stage.color).frame(width: 8, height: 8)
                            Text(stage.label).font(.caption).foregroundStyle(.secondary)
                        }
                        MinutesText(minutes: minutes).font(.subheadline.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

struct NightView: View {
    let day: Day

    @Environment(AppModel.self) private var model
    @State private var checksIn = false
    @State private var edits = false

    var body: some View {
        let night = model.snapshot.nights[day]
        List {
            if let night, night.hasSleep {
                Section {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            MinutesText(minutes: night.total).font(.system(size: 40, weight: .bold, design: .rounded))
                            if let start = night.start, let end = night.end {
                                Text("\(start.clock) – \(end.clock)").foregroundStyle(.secondary)
                            }
                        }
                        if let stages = night.stages, stages.contains(where: { $0.stage == .deep || $0.stage == .rem }) { stageChart(stages) }
                        if night.hasStages { StageBar(night: night) }
                    }
                    .padding(.vertical, 8)
                    if let count = night.awakenings, night.hasStages { LabeledContent("Awakenings", value: "\(count)") }
                }
            }
            if !model.snapshot.morningMeasures.isEmpty {
                Section("That morning") {
                    ForEach(model.snapshot.morningMeasures) { measure in
                        LabeledContent(measure.label, value: model.snapshot.score(measure, on: day).map { "\($0)/10" } ?? "–")
                    }
                    Button("Change scores") { checksIn = true }
                }
            }
            let before = model.snapshot.journalHabits.compactMap { habit in entry(habit).map { (habit, $0) } }
            if !before.isEmpty {
                Section("The day before") { ForEach(before, id: \.0.id) { habit, text in LabeledContent(habit.name, value: text) } }
            }
            if let night, night.hasSleep {
                Section {
                    Toggle("Use this night for insights", isOn: Binding { !night.isExcluded } set: { model.perform(.excludeNight(day, !$0)) })
                    if night.source == .manual {
                        Button("Edit") { edits = true }
                        Button("Remove this night", role: .destructive) { model.perform(.clearNight(day)) }
                    }
                } footer: {
                    Text("Turn this off for nights that were not typical, such as when you were ill or travelling.")
                }
            }
        }
        .navigationTitle(day.title(today: model.today))
        .navigationBarTitleDisplayMode(.inline)
        .task { if night?.hasStages == true { await model.loadStages(for: day) } }
        .sheet(isPresented: $checksIn) { CheckInView(day: day) }
        .sheet(isPresented: $edits) { AddNightView(day: day) }
    }

    private func entry(_ habit: Habit) -> String? {
        if habit.kind == .drinks {
            let drinks = model.snapshot.drinks(for: habit, on: day.previous)
            guard !drinks.isEmpty else { return nil }
            let count = drinks.filter { !$0.isNone }.count
            return count == 0 ? "None" : "\(count) drink\(count == 1 ? "" : "s")"
        }
        guard let log = model.snapshot.log(habit, on: day.previous) else { return nil }
        switch habit.kind {
        case .yesNo: return log.isYes ? "Yes" : "No"
        case .number: return [log.amount.formatted(), habit.unit].compactMap { $0 }.joined(separator: " ")
        default: return log.value
        }
    }

    private func stageChart(_ stages: [StageSpan]) -> some View {
        Chart(stages, id: \.start) { span in
            RectangleMark(
                xStart: .value("Start", span.start), xEnd: .value("End", span.end), y: .value("Stage", span.stage.label), height: .ratio(0.55))
                .foregroundStyle(span.stage.color)
                .cornerRadius(3)
        }
        .chartYScale(domain: SleepStage.chartOrder.map(\.label))
        .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 2)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
        .chartYAxis { AxisMarks(position: .leading) { _ in AxisValueLabel() } }
        .frame(height: 150)
        .accessibilityLabel("Sleep stages through the night")
    }
}

struct AddNightView: View {
    @State var day: Day

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var asleep = Date()
    @State private var awake = Date()

    var body: some View {
        let existing = model.snapshot.nights[day]
        let isFromHealth = existing?.hasSleep == true && existing?.source != .manual
        NavigationStack {
            Form {
                Section {
                    DatePicker("Woke up on", selection: Binding { day.noon } set: { day = Day($0); reset() }, in: ...model.today.noon, displayedComponents: .date)
                    DatePicker("Fell asleep", selection: $asleep, displayedComponents: .hourAndMinute)
                    DatePicker("Woke up", selection: $awake, displayedComponents: .hourAndMinute)
                } footer: {
                    if isFromHealth { Text("This night already has sleep from Apple Health. Saving replaces it.") }
                }
                LabeledContent("Time asleep") { MinutesText(minutes: minutes) }
            }
            .navigationTitle("Add a night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(minutes < 10 || minutes > 16 * 60) }
            }
        }
        .presentationDetents([.medium])
        .onAppear(perform: reset)
    }

    private func reset() {
        let night = model.snapshot.nights[day]
        asleep = night?.start ?? day.previous.time(hour: 23, minute: 0)
        awake = night?.end ?? day.time(hour: 7, minute: 0)
    }

    /// The pickers only choose times. The wake-up is on the chosen day, and falling asleep is the last such time before it.
    private var span: (start: Date, end: Date) {
        let end = ClockTime(awake), start = ClockTime(asleep)
        let endDate = day.time(hour: end.hour, minute: end.minute)
        let sameDay = day.time(hour: start.hour, minute: start.minute)
        return (sameDay < endDate ? sameDay : day.previous.time(hour: start.hour, minute: start.minute), endDate)
    }

    private var minutes: Int { Int((span.end.timeIntervalSince(span.start) / 60).rounded()) }

    private func save() {
        let night = SleepNight(day: day, total: minutes, source: .manual, start: span.start, end: span.end)
        model.perform(.saveNights([RecordedNight(
            night: night, sessions: [SleepSession(start: span.start, end: span.end, totalMinutes: minutes, stages: [])])]))
        dismiss()
    }
}
