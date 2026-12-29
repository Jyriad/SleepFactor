import SleepFactorKit
import SwiftUI

struct HabitsView: View {
    var showsDone = false

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Habit?
    @State private var addsNew = false

    var body: some View {
        let hidden = model.snapshot.habits.values.filter { !$0.isActive && !$0.isAutomatic }.sorted { $0.name < $1.name }
        List {
            Section {
                ForEach(model.snapshot.journalHabits) { habit in
                    Button { editing = habit } label: { Label(habit.name, systemImage: habit.symbol) }.foregroundStyle(.primary)
                }
                .onMove(perform: move)
                Button("Add a habit", systemImage: "plus") { addsNew = true }
            } header: {
                Text("In your journal")
            } footer: {
                Text("Hold and drag to change the order.")
            }
            if !model.snapshot.automaticHabits.isEmpty {
                Section {
                    ForEach(model.snapshot.automaticHabits) { Label($0.name, systemImage: $0.symbol) }
                } header: {
                    Text("From Apple Health")
                } footer: {
                    Text("These fill themselves in.")
                }
            }
            if !hidden.isEmpty {
                Section("Hidden") {
                    ForEach(hidden) { habit in
                        HStack {
                            Text(habit.name)
                            Spacer()
                            Button("Bring back") {
                                var shown = habit
                                shown.isActive = true
                                model.perform(.saveHabit(shown))
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Habits")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if showsDone { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
        .sheet(item: $editing) { HabitEditor(habit: $0) }
        .sheet(isPresented: $addsNew) { HabitEditor(habit: nil) }
    }

    private func move(from: IndexSet, to: Int) {
        var habits = model.snapshot.journalHabits
        habits.move(fromOffsets: from, toOffset: to)
        model.perform(habits.enumerated().compactMap { index, habit in
            guard habit.priority != index || habit.isPinned else { return nil }
            var moved = habit
            moved.priority = index
            // Pinned habits always came first in the previous app, which would undo the new order.
            moved.isPinned = false
            return .saveHabit(moved)
        })
    }
}

struct HabitEditor: View {
    let habit: Habit?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind = Habit.Kind.yesNo
    @State private var unit = ""
    @State private var logsNo = false
    @State private var asksToDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name).disabled(isBuiltIn)
                    if habit == nil {
                        Picker("Answer with", selection: $kind) {
                            Text("Yes or no").tag(Habit.Kind.yesNo)
                            Text("A number").tag(Habit.Kind.number)
                            Text("A time").tag(Habit.Kind.time)
                        }
                    }
                    if kind == .number { TextField("Unit, such as cups", text: $unit).textInputAutocapitalization(.never) }
                } footer: {
                    if isNameTaken { Text("You already have a habit with this name.").foregroundStyle(Color.hurts) }
                    else if habit == nil { Text(hint) }
                }
                if kind == .yesNo {
                    Section {
                        Toggle("Count a blank day as no", isOn: $logsNo)
                    } footer: {
                        Text("Good for rare things. The next day, SleepFactor fills in “no” if you did not answer.")
                    }
                }
                if habit != nil {
                    Section {
                        Button("Hide from journal") { hide() }
                        if !isBuiltIn { Button("Delete habit and its history", role: .destructive) { asksToDelete = true } }
                    } footer: {
                        Text("Hiding keeps the history, so you can bring it back.")
                    }
                }
            }
            .navigationTitle(habit == nil ? "New habit" : "Edit habit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(trimmed.isEmpty || isNameTaken) }
            }
            .confirmationDialog("Delete \(name)?", isPresented: $asksToDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let habit { model.perform(.deleteHabit(habit.id)) }
                    dismiss()
                }
            } message: {
                Text("Every entry for it is deleted too. This cannot be undone.")
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            guard let habit else { return }
            name = habit.name
            kind = habit.kind
            unit = habit.unit ?? ""
            logsNo = habit.logsNoByDefault
        }
    }

    private var hint: String {
        switch kind {
        case .number: "For amounts, such as glasses of water."
        case .time: "For when something happened, such as your last meal. SleepFactor works out how long before bed it was."
        default: "For things you did or did not do."
        }
    }

    private var isBuiltIn: Bool { habit.map { !$0.isCustom } ?? false }
    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private var isNameTaken: Bool {
        model.snapshot.habits.values.contains { $0.id != habit?.id && $0.name.lowercased() == trimmed.lowercased() }
    }

    private func save() {
        var saved = habit ?? Habit(
            name: trimmed, kind: kind, priority: (model.snapshot.journalHabits.map(\.priority).max() ?? -1) + 1, createdAt: Date())
        saved.name = trimmed
        if kind == .number { saved.unit = unit.isEmpty ? nil : unit }
        saved.logsNoByDefault = kind == .yesNo && logsNo
        model.perform(.saveHabit(saved))
        dismiss()
    }

    private func hide() {
        if var habit {
            habit.isActive = false
            model.perform(.saveHabit(habit))
        }
        dismiss()
    }
}
