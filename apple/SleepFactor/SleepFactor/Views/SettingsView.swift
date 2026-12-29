import SleepFactorKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var asksToSignOut = false
    @State private var asksToDelete = false
    @State private var isDeleting = false
    @State private var problem: String?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                if !model.outbox.refusals.isEmpty {
                    Section("Could not be saved") {
                        ForEach(model.outbox.refusals) { refusal in
                            VStack(alignment: .leading) {
                                Text(refusal.summary)
                                Text(refusal.reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Button("Dismiss") { model.dismissRefusals() }
                    }
                }
                Section {
                    TextField("First name", text: $name).textContentType(.givenName).onSubmit(saveName)
                    Picker("Sleep goal", selection: $model.goal) { ForEach(SleepGoal.allCases) { Text($0.label).tag($0) } }
                    NavigationLink("Habits") { HabitsView() }
                    NavigationLink("Morning questions") { MeasuresView() }
                }
                Section("Reminders") {
                    ReminderRow(title: "Log your day", usual: ClockTime(hour: 21, minute: 0), time: reminder(\.eveningReminder))
                    ReminderRow(title: "Morning score", usual: ClockTime(hour: 8, minute: 0), time: reminder(\.morningReminder))
                }
                if HealthReader.isAvailable {
                    Section {
                        if model.usesHealth { LabeledContent("Apple Health", value: "Connected") }
                        else { Button("Connect Apple Health") { Task { await model.connectHealth() } } }
                    } footer: {
                        Text("To change what SleepFactor can read, open the Health app, tap your picture, then Apps.")
                    }
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                } footer: {
                    Text("SleepFactor shows patterns in your own data. It is not medical advice.")
                }
                Section {
                    Button("Sign out") { if model.outbox.writes.isEmpty { signOut() } else { asksToSignOut = true } }
                    Button("Delete account", role: .destructive) { asksToDelete = true }.disabled(isDeleting)
                } footer: {
                    if let email = model.email { Text("Signed in as \(email)") }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { saveName(); dismiss() } } }
            .confirmationDialog("Sign out and lose changes?", isPresented: $asksToSignOut, titleVisibility: .visible) {
                Button("Sign out anyway", role: .destructive, action: signOut)
            } message: {
                Text("\(model.outbox.writes.count) changes have not been sent yet. Connect to the internet first to keep them.")
            }
            .confirmationDialog("Delete your account?", isPresented: $asksToDelete, titleVisibility: .visible) {
                Button("Delete everything", role: .destructive, action: deleteAccount)
            } message: {
                Text("Your habits, sleep history and insights are deleted for good. Apple Health is not affected.")
            }
            .alert("Could not delete the account", isPresented: .constant(problem != nil), presenting: problem) { _ in
                Button("OK") { problem = nil }
            } message: { Text($0) }
        }
        .onAppear { name = model.snapshot.profile.firstName ?? "" }
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard trimmed != model.snapshot.profile.firstName ?? "" else { return }
        var profile = model.snapshot.profile
        profile.firstName = trimmed.isEmpty ? nil : trimmed
        model.perform(.saveProfile(profile))
    }

    private func reminder(_ path: WritableKeyPath<Profile, ClockTime?>) -> Binding<ClockTime?> {
        Binding { model.snapshot.profile[keyPath: path] } set: { time in
            var profile = model.snapshot.profile
            profile[keyPath: path] = time
            model.perform(.saveProfile(profile))
            Task {
                if time != nil, await !Reminders.askPermission() { return }
                await Reminders.schedule(evening: profile.eveningReminder, morning: profile.morningReminder)
            }
        }
    }

    private func signOut() {
        dismiss()
        Task { await model.signOut() }
    }

    private func deleteAccount() {
        isDeleting = true
        Task {
            do {
                try await model.deleteAccount()
                dismiss()
            } catch {
                problem = "Nothing was deleted. Check your connection and try again."
            }
            isDeleting = false
        }
    }
}

private struct ReminderRow: View {
    let title: String
    let usual: ClockTime
    @Binding var time: ClockTime?

    var body: some View {
        Toggle(title, isOn: Binding { time != nil } set: { time = $0 ? usual : nil })
        if let time {
            DatePicker("At", selection: Binding {
                Day(Date()).time(hour: time.hour, minute: time.minute)
            } set: { self.time = ClockTime($0) }, displayedComponents: .hourAndMinute)
        }
    }
}

/// Turns the morning questions on and off, and adds the person's own.
private struct MeasuresView: View {
    @Environment(AppModel.self) private var model
    @State private var newLabel = ""

    var body: some View {
        let existing = model.snapshot.measures.values.sorted { ($0.sortOrder, $0.label) < ($1.sortOrder, $1.label) }
        let slugs = Set(existing.map(\.slug))
        Form {
            Section {
                ForEach(existing + MorningMeasure.builtIns().filter { !slugs.contains($0.slug) }.map { var off = $0; off.isEnabled = false; return off }, id: \.slug) { measure in
                    Toggle(isOn: Binding { measure.isEnabled } set: { isOn in
                        var changed = measure
                        changed.isEnabled = isOn
                        model.perform(.saveMeasure(changed))
                    }) {
                        Text(measure.label)
                        if let hint = measure.hint { Text(hint) }
                    }
                }
            } footer: {
                Text("Turning a question off keeps its past scores.")
            }
            Section("Add your own") {
                TextField("Such as “Calm”", text: $newLabel)
                Button("Add") {
                    model.perform(.saveMeasure(MorningMeasure(
                        slug: "custom_\(UUID().uuidString.lowercased())", label: newLabel.trimmingCharacters(in: .whitespaces), hint: nil,
                        leftLabel: "Low", rightLabel: "High", sortOrder: 100, isBuiltIn: false)))
                    newLabel = ""
                }
                .disabled(newLabel.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .navigationTitle("Morning questions")
        .navigationBarTitleDisplayMode(.inline)
    }
}
