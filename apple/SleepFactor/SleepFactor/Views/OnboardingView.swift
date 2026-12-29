import SleepFactorKit
import SwiftUI

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var page = 0
    @State private var habits: Set<Starter> = [.caffeine, .alcohol, .exercise]
    @State private var measures: Set<String> = [MorningMeasure.refreshedSlug]
    @State private var wantsReminders = true
    @State private var evening = Day(Date()).time(hour: 21, minute: 0)
    @State private var morning = Day(Date()).time(hour: 8, minute: 0)
    @State private var isWorking = false

    enum Starter: String, CaseIterable, Identifiable {
        case caffeine = "Caffeine", alcohol = "Alcohol", exercise = "Exercise", lastMeal = "Last meal"
        case screens = "Screens in bed", reading = "Reading", nap = "Nap", stress = "Stressful day"
        var id: String { rawValue }

        func habit(order: Int) -> Habit {
            let now = Date()
            switch self {
            // The names, types and units match what existing accounts have.
            case .caffeine:
                return Habit(name: rawValue, kind: .drinks, unit: "mg", isCustom: false, priority: order, halfLifeHours: 5, thresholdPercent: 5, createdAt: now)
            case .alcohol:
                return Habit(name: rawValue, kind: .drinks, unit: "ml", isCustom: false, priority: order, thresholdPercent: 5, createdAt: now)
            case .lastMeal:
                return Habit(name: rawValue, kind: .time, priority: order, createdAt: now)
            default:
                return Habit(name: rawValue, kind: .yesNo, priority: order, createdAt: now)
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ProgressView(value: Double(page + 1), total: 5).padding(.horizontal, 24).padding(.top, 8)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) { content }
                        .padding(24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button(action: next) {
                    Group {
                        if isWorking { ProgressView() } else { Text(buttonTitle).fontWeight(.semibold) }
                    }
                    .frame(maxWidth: .infinity).frame(height: 36)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .disabled(isWorking)
                .padding(24)
                if page == 3 && HealthReader.isAvailable && !model.usesHealth {
                    Button("Not now") { page = 4 }.padding(.bottom, 16).disabled(isWorking)
                }
            }
            .background(Color.page)
            .toolbar {
                if page > 0 {
                    ToolbarItem(placement: .topBarLeading) { Button("Back", systemImage: "chevron.left") { page -= 1 } }
                }
            }
            .animation(.default, value: page)
        }
    }

    private var buttonTitle: String {
        switch page {
        case 3: HealthReader.isAvailable && !model.usesHealth ? "Connect Apple Health" : "Continue"
        case 4: "Start"
        default: "Continue"
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case 0:
            heading("What do you want most?", "This decides which patterns you see first. You can change it at any time.")
            ForEach(SleepGoal.allCases) { goal in
                ChoiceRow(title: goal.label, isOn: model.goal == goal) { model.goal = goal }
            }
        case 1:
            heading("What might affect your sleep?", "Pick a few to start. A few that you log every day work better than many that you forget.")
            ForEach(Starter.allCases) { starter in
                ChoiceRow(title: starter.rawValue, isOn: habits.contains(starter)) { habits.formSymmetricDifference([starter]) }
            }
        case 2:
            heading("A question for the morning?", "Sleep trackers cannot tell how you feel. A quick score from 1 to 10 fills that in.")
            ForEach(MorningMeasure.builtIns()) { measure in
                ChoiceRow(title: measure.label, subtitle: measure.hint, isOn: measures.contains(measure.slug)) {
                    measures.formSymmetricDifference([measure.slug])
                }
            }
        case 3:
            heading("Bring in your sleep", "SleepFactor reads your sleep and daily activity from Apple Health. It never writes to it.")
            Label("Sleep, with stages from an Apple Watch if you wear one", systemImage: "bed.double")
            Label("Steps, exercise, energy, daylight and resting heart rate", systemImage: "figure.walk")
            Label("Without it, you can add your sleep by hand", systemImage: "square.and.pencil")
        default:
            heading("A nudge at the right time", "Two reminders a day, on this phone only.")
            Card {
                Toggle("Remind me", isOn: $wantsReminders)
                if wantsReminders {
                    DatePicker("Log your day", selection: $evening, displayedComponents: .hourAndMinute)
                    if !measures.isEmpty {
                        DatePicker("Morning score", selection: $morning, displayedComponents: .hourAndMinute)
                    }
                }
            }
        }
    }

    private func heading(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(.title, design: .rounded, weight: .bold))
            Text(text).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func next() {
        if page == 3, HealthReader.isAvailable, !model.usesHealth {
            isWorking = true
            Task {
                await model.connectHealth()
                isWorking = false
                page = 4
            }
        } else if page == 4 {
            isWorking = true
            Task { await finish() }
        } else {
            page += 1
        }
    }

    private func finish() async {
        let reminders = wantsReminders ? await Reminders.askPermission() : false
        let existing = Set(model.snapshot.habits.values.map(\.name))
        let newHabits = Starter.allCases.filter { habits.contains($0) && !existing.contains($0.rawValue) }
            .enumerated().map { PendingWrite.saveHabit($1.habit(order: $0)) }
        let slugs = Set(model.snapshot.measures.values.map(\.slug))
        let newMeasures = MorningMeasure.builtIns().filter { measures.contains($0.slug) && !slugs.contains($0.slug) }
            .map(PendingWrite.saveMeasure)
        model.perform(newHabits + newMeasures)

        var profile = model.snapshot.profile
        if profile.firstName?.isEmpty ?? true { profile.firstName = UserDefaults.standard.string(forKey: "suggestedName") }
        profile.eveningReminder = reminders ? ClockTime(evening) : nil
        profile.morningReminder = reminders && !measures.isEmpty ? ClockTime(morning) : nil
        model.perform(.saveProfile(profile))
        await Reminders.schedule(evening: profile.eveningReminder, morning: profile.morningReminder)
        model.finishOnboarding()
    }
}

private struct ChoiceRow: View {
    let title: String
    var subtitle: String?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium).foregroundStyle(Color.primary)
                    if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading) }
                }
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(isOn ? Color.brand : .secondary)
            }
            .padding(16)
            .background(Color.card, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
