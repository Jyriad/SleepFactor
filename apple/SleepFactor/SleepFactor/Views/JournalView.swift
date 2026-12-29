import SleepFactorKit
import SwiftUI

struct JournalView: View {
    @Binding var requestedDay: Day?

    @Environment(AppModel.self) private var model
    @State private var day = Day(Date())
    @State private var newHabit = false
    @State private var arranges = false
    @FocusState private var typing: UUID?

    var body: some View {
        let habits = model.snapshot.journalHabits
        NavigationStack {
            List {
                Section {
                    DayStrip(day: $day, today: model.today, logged: model.snapshot.loggedDays())
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if habits.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing to log yet", systemImage: "checklist")
                    } description: {
                        Text("Add the habits you think might affect your sleep.")
                    } actions: {
                        Button("Add a habit") { newHabit = true }.buttonStyle(.borderedProminent)
                    }
                } else {
                    Section {
                        ForEach(habits) { habit in HabitRow(habit: habit, day: day, typing: $typing).id("\(habit.id) \(day)") }
                    } footer: {
                        Text("Log the day as it was. SleepFactor compares it with the night that follows.")
                    }
                }
            }
            .listSectionSpacing(12)
            .navigationTitle(day.title(today: model.today))
            .modifier(ProfileButton())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Habits", systemImage: "plus") {
                        Button("Add a habit", systemImage: "plus") { newHabit = true }
                        Button("Edit habits", systemImage: "slider.horizontal.3") { arranges = true }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { typing = nil }
                }
            }
            .sheet(isPresented: $newHabit) { HabitEditor(habit: nil) }
            .sheet(isPresented: $arranges) { NavigationStack { HabitsView(showsDone: true) } }
        }
        .onChange(of: requestedDay, initial: true) {
            if let requestedDay { day = requestedDay }
            requestedDay = nil
        }
        .onChange(of: model.today) { old, new in if day == old { day = new } }
    }
}

/// The last two weeks, with a dot under each logged day.
private struct DayStrip: View {
    @Binding var day: Day
    let today: Day
    let logged: Set<Day>

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach((0..<30).reversed(), id: \.self) { back in cell(today.adding(-back)) }
                }
                .padding(.horizontal, 4)
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(day.ordinal, anchor: .trailing) }
            .onChange(of: day) { withAnimation { proxy.scrollTo(day.ordinal, anchor: .center) } }
        }
        .sensoryFeedback(.selection, trigger: day)
    }

    private func cell(_ date: Day) -> some View {
        let isChosen = date == day
        return Button { day = date } label: {
            VStack(spacing: 4) {
                Text(date.noon.formatted(.dateTime.weekday(.narrow))).font(.caption2).opacity(0.7)
                Text("\(date.components.day)").font(.headline.monospacedDigit())
                Circle().frame(width: 5, height: 5).opacity(logged.contains(date) ? 1 : 0)
            }
            .frame(width: 44, height: 62)
            .foregroundStyle(isChosen ? .white : .primary)
            .background(isChosen ? Color(light: 0x2469B2, dark: 0x2469B2) : Color.card, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .id(date.ordinal)
        .accessibilityLabel(date.noon.formatted(date: .complete, time: .omitted))
        .accessibilityValue(logged.contains(date) ? "Logged" : "Not logged")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private struct HabitRow: View {
    let habit: Habit
    let day: Day
    var typing: FocusState<UUID?>.Binding

    @Environment(AppModel.self) private var model
    @State private var text = ""

    private var log: HabitLog? { model.snapshot.log(habit, on: day) }

    var body: some View {
        switch habit.kind {
        case .yesNo:
            row { YesNoButtons(answer: log.map(\.isYes)) { yes in
                if let yes { save(yes ? "yes" : "no") } else { clear() }
            } }
        case .number, .text:
            row {
                HStack(spacing: 6) {
                    TextField(habit.kind == .number ? "0" : "Note", text: $text)
                        .keyboardType(habit.kind == .number ? .decimalPad : .default)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: habit.kind == .number ? 80 : 180)
                        .focused(typing, equals: habit.id)
                        .onSubmit(commit)
                    if let unit = habit.unit, habit.kind == .number { Text(unit).foregroundStyle(.secondary) }
                }
            }
            .onChange(of: log, initial: true) { if typing.wrappedValue != habit.id { text = display } }
            .onChange(of: typing.wrappedValue) { old, new in if old == habit.id && new != habit.id { commit() } }
            // Each day has its own row, so a change of day saves to the day it was typed on.
            .onDisappear { if typing.wrappedValue == habit.id { commit() } }
        case .time:
            row {
                if let time = log?.value.flatMap(ClockTime.init) {
                    DatePicker("", selection: Binding {
                        day.time(hour: time.hour, minute: time.minute)
                    } set: { save(ClockTime($0).text) }, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                } else {
                    Button("Set time") { save(day == model.today ? ClockTime(Date()).text : "19:00") }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
            }
            .swipeActions { if log != nil { Button("Clear", role: .destructive, action: clear) } }
        case .drinks:
            NavigationLink { DrinksView(habit: habit, day: day) } label: {
                row { Text(drinksSummary).foregroundStyle(.secondary) }
            }
        }
    }

    private func row(@ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 12) {
            Image(systemName: habit.symbol).foregroundStyle(Color.brand).frame(width: 26).accessibilityHidden(true)
            Text(habit.name)
            Spacer(minLength: 8)
            control()
        }
        .frame(minHeight: 36)
    }

    private var drinksSummary: String {
        let drinks = model.snapshot.drinks(for: habit, on: day)
        if drinks.isEmpty { return "Add" }
        let real = drinks.filter { !$0.isNone }
        return real.isEmpty ? "None" : "\(real.count) drink\(real.count == 1 ? "" : "s")"
    }

    private var display: String {
        guard let log else { return "" }
        return habit.kind == .number ? log.amount.formatted(.number.grouping(.never)) : log.value ?? ""
    }

    private func save(_ value: String, number: Double? = nil) {
        model.perform(.saveLogs([HabitLog(habitID: habit.id, day: day, value: value, number: number)]))
    }

    private func clear() { model.perform(.deleteLog(LogKey(habitID: habit.id, day: day))) }

    private func commit() {
        let entry = text.trimmingCharacters(in: .whitespaces)
        guard entry != display else { return }
        if entry.isEmpty { return clear() }
        if habit.kind == .text { return save(entry) }
        // Reads the number the way this phone writes it, so "2,5" works where a comma is usual.
        guard let number = try? Double(entry, format: .number), number.isFinite else {
            text = display
            return
        }
        save(String(number), number: number)
    }
}

private struct YesNoButtons: View {
    let answer: Bool?
    /// Nil clears the answer.
    let choose: (Bool?) -> Void

    var body: some View {
        HStack(spacing: 8) {
            button("No", false)
            button("Yes", true)
        }
        .sensoryFeedback(.selection, trigger: answer)
    }

    private func button(_ title: String, _ value: Bool) -> some View {
        let isChosen = answer == value
        return Button { choose(isChosen ? nil : value) } label: {
            Text(title).font(.subheadline.weight(.semibold)).frame(minWidth: 34).padding(.horizontal, 10).padding(.vertical, 8)
                .foregroundStyle(isChosen ? .white : .primary)
                .background(isChosen ? Color(light: 0x2469B2, dark: 0x2469B2) : Color(uiColor: .tertiarySystemFill), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
