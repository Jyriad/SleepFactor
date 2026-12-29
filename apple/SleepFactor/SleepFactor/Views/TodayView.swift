import SleepFactorKit
import SwiftUI

struct TodayView: View {
    let openJournal: (Day) -> Void
    let openInsights: () -> Void

    @Environment(AppModel.self) private var model
    @State private var checkIn: Day?
    @State private var addsNight = false

    var body: some View {
        let snapshot = model.snapshot
        let today = model.today
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    SyncNotice()
                    lastNight(snapshot.nights[today], today: today)
                    if !snapshot.morningMeasures.isEmpty { morning(snapshot, today: today) }
                    journal(snapshot, today: today)
                    ForEach(snapshot.journalHabits.filter(\.isCaffeine)) { habit in caffeine(habit, snapshot, today: today) }
                    insights
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .background(Color.page)
            .refreshable { await model.refreshAndWait() }
            .navigationTitle(greeting)
            .modifier(ProfileButton())
            .navigationDestination(for: Day.self) { NightView(day: $0) }
            .navigationDestination(for: Insight.self) { InsightView(insight: $0) }
            .sheet(item: $checkIn) { CheckInView(day: $0) }
            .sheet(isPresented: $addsNight) { AddNightView(day: today) }
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let hello = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        guard let name = model.snapshot.profile.firstName, !name.isEmpty else { return hello }
        return "\(hello), \(name)"
    }

    @ViewBuilder private func lastNight(_ night: SleepNight?, today: Day) -> some View {
        if let night, night.hasSleep {
            NavigationLink(value: today) {
                Card(title: "Last night") {
                    HStack(alignment: .firstTextBaseline) {
                        MinutesText(minutes: night.total).font(.system(size: 40, weight: .bold, design: .rounded))
                        Spacer()
                        if let start = night.start, let end = night.end {
                            Text("\(start.clock) – \(end.clock)").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    if night.hasStages { StageBar(night: night) }
                }
            }
            .buttonStyle(.plain)
        } else {
            Card(title: "Last night") {
                Text(model.usesHealth ? "No sleep in Apple Health yet. It can take a few minutes to arrive after you wake up." : "Connect Apple Health to bring in your sleep, or add it by hand.")
                    .foregroundStyle(.secondary)
                HStack {
                    if !model.usesHealth && HealthReader.isAvailable {
                        Button("Connect Apple Health") { Task { await model.connectHealth() } }.buttonStyle(.borderedProminent)
                    }
                    Button("Add by hand") { addsNight = true }.buttonStyle(.bordered)
                }
                .buttonBorderShape(.capsule)
            }
        }
    }

    private func morning(_ snapshot: Snapshot, today: Day) -> some View {
        let measures = snapshot.morningMeasures
        let scores = measures.compactMap { measure in snapshot.score(measure, on: today).map { (measure, $0) } }
        return Button { checkIn = today } label: {
            Card {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(scores.isEmpty ? "How did you sleep?" : "This morning").font(.headline)
                        Text(scores.isEmpty ? "Give this morning a quick score" : scores.map { "\($0.0.label) \($0.1)/10" }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Image(systemName: scores.count < measures.count ? "sunrise.fill" : "checkmark.circle.fill")
                        .font(.title2).foregroundStyle(scores.count < measures.count ? SleepStage.awake.color : .helps)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func journal(_ snapshot: Snapshot, today: Day) -> some View {
        let habits = snapshot.journalHabits
        let done = habits.filter { snapshot.isLogged($0, on: today) }.count
        let streak = Snapshot.streak(snapshot.loggedDays(), today: today)
        return Button { openJournal(today) } label: {
            Card {
                HStack(spacing: 16) {
                    Gauge(value: Double(done), in: 0...Double(max(habits.count, 1))) { EmptyView() } currentValueLabel: {
                        Text("\(done)/\(habits.count)").font(.caption.bold())
                    }
                    .gaugeStyle(.accessoryCircularCapacity).tint(Color.brand)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(habits.isEmpty ? "Choose what to log" : done == habits.count ? "Today is logged" : "Log your day").font(.headline)
                        Text(streak > 1 ? "\(streak) days in a row" : "Patterns appear after about 10 days")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func caffeine(_ habit: Habit, _ snapshot: Snapshot, today: Day) -> some View {
        let events = snapshot.drinks(for: habit)
        if events.contains(where: { !$0.isNone && $0.time > Date().addingTimeInterval(-DrinkLevels.lookback(for: habit)) }) {
            NavigationLink { DrinksView(habit: habit, day: today) } label: {
                Card(title: "Caffeine in your body") { LevelSummary(habit: habit, events: events, day: today) }
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var insights: some View {
        let highlights = InsightEngine.highlights(from: model.reports, goal: model.goal, limit: 2)
        if !highlights.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("What goes with your sleep").font(.title3.bold())
                    Spacer()
                    Button("See all", action: openInsights)
                }
                ForEach(highlights) { insight in
                    NavigationLink(value: insight) { InsightCard(insight: insight) }.buttonStyle(.plain)
                }
            }
            .padding(.top, 8)
        }
    }
}

extension Day: @retroactive Identifiable {
    public var id: Int { ordinal }
}

/// Says so when changes are waiting for a connection, or could not be saved.
struct SyncNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.outbox.refusals.isEmpty {
            notice("Some changes could not be saved. Open Settings to see which.", "exclamationmark.triangle")
        } else if model.syncState == .offline {
            let waiting = model.outbox.writes.count
            notice(waiting == 0 ? "Offline. Showing what is saved on this phone." : "Offline. Your changes are safe and will be sent later.", "wifi.slash")
        }
    }

    private func notice(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.card, in: .rect(cornerRadius: 14))
    }
}

struct CheckInView: View {
    let day: Day

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var scores: [UUID: Double] = [:]

    var body: some View {
        let measures = model.snapshot.morningMeasures
        NavigationStack {
            Form {
                ForEach(measures) { measure in
                    Section {
                        VStack(spacing: 12) {
                            HStack {
                                Text(measure.label).font(.headline)
                                Spacer()
                                Text(scores[measure.id].map { "\(Int($0))" } ?? "–").font(.title2.bold().monospacedDigit())
                            }
                            Slider(value: value(measure), in: 1...10, step: 1) { Text(measure.label) }
                                .sensoryFeedback(.selection, trigger: scores[measure.id])
                            HStack {
                                Text(measure.leftLabel)
                                Spacer()
                                Text(measure.rightLabel)
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        if scores[measure.id] != nil {
                            Button("Clear", role: .destructive) { scores[measure.id] = nil }.font(.subheadline)
                        }
                    } footer: {
                        if let hint = measure.hint { Text(hint) }
                    }
                }
            }
            .navigationTitle(day.title(today: model.today))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            for measure in measures { scores[measure.id] = model.snapshot.score(measure, on: day).map(Double.init) }
        }
    }

    private func value(_ measure: MorningMeasure) -> Binding<Double> {
        Binding { scores[measure.id] ?? 5 } set: { scores[measure.id] = $0 }
    }

    private func save() {
        model.perform(model.snapshot.morningMeasures.compactMap { measure in
            let score = scores[measure.id].map { Int($0) }
            return score == model.snapshot.score(measure, on: day) ? nil : .saveScore(day, measure, score)
        })
        dismiss()
    }
}
