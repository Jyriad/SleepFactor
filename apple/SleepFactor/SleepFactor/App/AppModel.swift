import Auth
import Foundation
import Observation
import SleepFactorKit

/// The app's state. Screens read `snapshot` and change it only through `perform`.
@MainActor @Observable
final class AppModel {
    enum Phase { case loading, needsSettings, signedOut, onboarding, ready }
    enum SyncState { case idle, working, offline }

    private(set) var phase: Phase = .loading
    private(set) var snapshot = Snapshot()
    private(set) var reports: [HabitReport] = []
    private(set) var syncState: SyncState = .idle
    private(set) var outbox = LocalStore.Outbox()
    private(set) var email: String?
    private(set) var today = Day(Date())
    /// True after someone opens the link in a password reset email.
    var isChoosingPassword = false
    /// Why a link from an email did not work.
    var linkProblem: String?

    var goal: SleepGoal {
        didSet { UserDefaults.standard.set(goal.rawValue, forKey: "sleepGoal") }
    }

    /// Whether the person has been through Apple's Health permission sheet.
    private(set) var usesHealth: Bool {
        didSet { UserDefaults.standard.set(usesHealth, forKey: "usesHealth") }
    }

    let backend: Backend?
    let region = DrinkRegion(locale: .current)
    private let health = HealthReader()
    private var store: LocalStore?
    private var userID: UUID?
    private var flushTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var reportTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    /// Changes made while a refresh is running, which its answer may not include.
    private var writesDuringRefresh: [PendingWrite]?

    init() {
        goal = UserDefaults.standard.string(forKey: "sleepGoal").flatMap(SleepGoal.init) ?? .sleepLonger
        usesHealth = UserDefaults.standard.bool(forKey: "usesHealth")
        backend = Backend()
    }

    // MARK: Starting and signing in

    /// Follows sign-in and sign-out for as long as the app runs.
    func run() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demo") { return startDemo() }
        #endif
        guard let backend else {
            phase = .needsSettings
            return
        }
        for await (event, session) in backend.auth.authStateChanges {
            switch event {
            case .initialSession, .signedIn, .passwordRecovery:
                if let user = session?.user { open(user) } else { phase = .signedOut }
            case .signedOut, .userDeleted:
                close()
            default:
                break
            }
        }
    }

    private func open(_ user: User) {
        guard userID != user.id else { return }
        close()
        let store = LocalStore(userID: user.id)
        self.store = store
        userID = user.id
        email = user.email
        outbox = store.loadOutbox()
        if let saved = store.loadSnapshot() {
            snapshot = saved
            phase = needsOnboarding ? .onboarding : .ready
            recalculate()
        } else {
            phase = .loading
        }
        refresh()
    }

    /// Early accounts never recorded that they finished, but they have habits.
    private var needsOnboarding: Bool {
        snapshot.profile.onboardedAt == nil && snapshot.habits.values.allSatisfy(\.isAutomatic)
    }

    private func close() {
        flushTask?.cancel()
        refreshTask?.cancel()
        reportTask?.cancel()
        saveTask?.cancel()
        flushTask = nil
        refreshTask = nil
        writesDuringRefresh = nil
        store = nil
        userID = nil
        email = nil
        snapshot = Snapshot()
        outbox = LocalStore.Outbox()
        reports = []
        syncState = .idle
        phase = .signedOut
    }

    func signOut() async {
        let store = store
        if let backend { try? await backend.auth.signOut(scope: .local) }
        close()
        store?.erase()
        await Reminders.schedule(evening: nil, morning: nil)
    }

    func deleteAccount() async throws {
        try await backend?.deleteAccount()
        await signOut()
    }

    func handle(_ url: URL) async {
        guard let backend else { return }
        let isReset = url.host() == Backend.resetCallback.host()
        do {
            _ = try await backend.auth.session(from: url)
            if isReset { isChoosingPassword = true }
        } catch {
            linkProblem = isReset
                ? "This link has expired, or it was asked for on another phone. Ask for a new one here."
                : "This link could not sign you in. If you have just confirmed your email, sign in with your password."
        }
    }

    // MARK: Changing data

    /// Applies a change to the screen at once, then saves and sends it.
    func perform(_ writes: PendingWrite...) { perform(writes) }

    func perform(_ writes: [PendingWrite]) {
        guard !writes.isEmpty else { return }
        for write in writes { write.apply(to: &snapshot) }
        writesDuringRefresh?.append(contentsOf: writes)
        recalculate()
        saveSoon()
        guard let store else { return }
        outbox.writes += writes
        store.save(outbox)
        flush()
    }

    func dismissRefusals() {
        outbox.refusals = []
        store?.save(outbox)
    }

    /// Only one sender runs at a time, so changes always arrive in the order they were made.
    private func flush() {
        guard flushTask == nil, !outbox.writes.isEmpty else { return }
        flushTask = Task {
            let gotThrough = await sendOutbox()
            guard !Task.isCancelled else { return }
            flushTask = nil
            if gotThrough { flush() }
        }
    }

    /// Sends waiting changes in order. Stops at the first one that cannot get through.
    private func sendOutbox() async -> Bool {
        guard let backend, let store, let userID else { return false }
        while let write = outbox.writes.first {
            do {
                for call in write.calls(userID: userID, now: Date()) { try await backend.send(call) }
                guard self.userID == userID else { return false }
                syncState = refreshTask == nil ? .idle : .working
            } catch Backend.Failure.refused(let reason) {
                guard self.userID == userID else { return false }
                outbox.refusals.append(.init(summary: write.summary, reason: reason, date: Date()))
            } catch {
                if self.userID == userID { syncState = .offline }
                return false
            }
            outbox.writes.removeFirst()
            store.save(outbox)
        }
        return true
    }

    // MARK: Refreshing

    /// Called when the app comes to the front, and when someone pulls to refresh.
    func refresh() {
        today = Day(Date())
        guard refreshTask == nil, let backend, let userID else { return }
        refreshTask = Task {
            await reload(from: backend, userID: userID)
            if self.userID == userID { refreshTask = nil }
        }
    }

    func refreshAndWait() async {
        refresh()
        await refreshTask?.value
    }

    private func reload(from backend: Backend, userID: UUID) async {
        syncState = .working
        flush()
        await flushTask?.value
        guard !Task.isCancelled, self.userID == userID else { return }

        // Whatever is still waiting, and whatever is done from here on, is put back on top of the server's answer.
        writesDuringRefresh = outbox.writes
        defer { if self.userID == userID { writesDuringRefresh = nil } }
        do {
            var fresh = try await load(from: backend, userID: userID)
            guard !Task.isCancelled, self.userID == userID else { return }
            for write in writesDuringRefresh ?? [] { write.apply(to: &fresh) }
            snapshot = fresh
            syncState = .idle
        } catch {
            guard !Task.isCancelled, self.userID == userID else { return }
            syncState = .offline
            if phase == .loading { return }
        }
        if phase == .loading { phase = needsOnboarding ? .onboarding : .ready }
        perform([.fillLogs(snapshot.missingDefaultNos(today: today))].filter { !$0.isEmpty })
        await Reminders.schedule(evening: snapshot.profile.eveningReminder, morning: snapshot.profile.morningReminder)
        if usesHealth { await syncHealth() }
        recalculate()
        saveSoon()
    }

    private func load(from backend: Backend, userID: UUID) async throws -> Snapshot {
        let since = today.adding(-731)
        async let profile: [Profile] = backend.read(.profile, userID: userID)
        async let habits: [Habit] = backend.read(.habits, userID: userID)
        async let logs: [HabitLog] = backend.read(.logs, userID: userID, since: since)
        async let drinks: [DrinkEvent] = backend.read(.drinks, userID: userID, since: since)
        async let options: [DrinkOption] = backend.read(.options, userID: userID)
        async let nights: [SleepNight] = backend.read(.nights, userID: userID, since: since)
        async let stages: [SleepNight] = backend.read(.stages, userID: userID, since: today.adding(-14))
        async let measures: [MorningMeasure] = backend.read(.measures, userID: userID)
        async let scores: [MorningScore] = backend.read(.scores, userID: userID, since: since)

        guard let profile = try await profile.first else { throw Backend.Failure.unreachable }
        var result = try await Snapshot(
            profile: profile, habits: habits, logs: logs, drinks: drinks, options: options,
            nights: nights, measures: measures, scores: scores)
        for night in try await stages { result.nights[night.day]?.stages = night.stages }
        return result
    }

    /// Loads the sleep stages of an older night when it is opened.
    func loadStages(for day: Day) async {
        guard let backend, let userID, snapshot.nights[day]?.stages == nil else { return }
        let rows: [SleepNight]? = try? await backend.read(.stages, userID: userID, since: day, until: day)
        if let stages = rows?.first?.stages { snapshot.nights[day]?.stages = stages }
    }

    // MARK: Apple Health

    func connectHealth() async {
        guard HealthReader.isAvailable, (try? await health.requestAccess()) != nil else { return }
        usesHealth = true
        await syncHealth()
    }

    /// Recalculates the last two weeks, and fills any gaps in the two years before that.
    ///
    /// Older nights that already exist are left alone, so history from the previous app stays as it was.
    private func syncHealth() async {
        let userID = userID
        let recent = today.adding(-14)
        let hasFilledGaps = UserDefaults.standard.string(forKey: "healthHistoryFor") == userID?.uuidString
        let firstDay = hasFilledGaps ? recent : today.adding(-730)

        // The phone refuses to read Health while it is locked. The next time the app opens will do.
        guard let nights = try? await health.nights(from: firstDay), self.userID == userID else { return }
        let changed = nights.filter { record in
            guard let old = snapshot.nights[record.night.day], old.hasSleep else { return true }
            return old.source != .manual && record.night.day >= recent && !record.night.hasSameSleep(as: old)
        }
        perform(changed.chunked(by: 100).map(PendingWrite.saveNights))

        for metric in HealthMetric.allCases {
            guard let values = try? await health.dailyValues(metric, from: firstDay, before: today),
                  self.userID == userID, !values.isEmpty else { continue }
            let habit = snapshot.habits.values.first { $0.name == metric.rawValue }
                ?? Habit(name: metric.rawValue, kind: .number, unit: metric.unit, isCustom: false, createdAt: Date())
            guard habit.isAutomatic, habit.isActive else { continue }
            if snapshot.habits[habit.id] == nil { perform(.saveHabit(habit)) }
            let logs = values.compactMap { day, value -> HabitLog? in
                let old = snapshot.log(habit, on: day)
                guard old == nil || (day >= recent && old?.amount != value) else { return nil }
                return HabitLog(habitID: habit.id, day: day, value: String(Int(value)), number: value, source: .health)
            }.sorted { $0.day < $1.day }
            perform(logs.chunked(by: 500).map(PendingWrite.saveLogs))
        }
        UserDefaults.standard.set(userID?.uuidString, forKey: "healthHistoryFor")
    }

    // MARK: Working things out

    /// Insights take a moment with years of data, so they are worked out away from the main thread.
    private func recalculate() {
        reportTask?.cancel()
        let snapshot = snapshot
        let today = today
        reportTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let reports = await Task.detached(priority: .userInitiated) {
                InsightEngine.reports(for: snapshot, today: today)
            }.value
            if !Task.isCancelled { self.reports = reports }
        }
    }

    private func saveSoon() {
        guard let store else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            let snapshot = snapshot
            await Task.detached(priority: .utility) { store.save(snapshot) }.value
        }
    }

    #if DEBUG
    /// Fills the app with made-up data. Nothing is saved or sent.
    func startDemo() {
        snapshot = DemoData.snapshot(today: today)
        email = "sam@example.com"
        usesHealth = true
        reports = InsightEngine.reports(for: snapshot, today: today)
        phase = ProcessInfo.processInfo.arguments.contains("-onboarding") ? .onboarding : .ready
        if ProcessInfo.processInfo.arguments.contains("-welcome") { phase = .signedOut }
    }
    #endif

    func finishOnboarding() {
        var profile = snapshot.profile
        profile.onboardedAt = Date()
        perform(.saveProfile(profile))
        phase = .ready
    }
}

extension Array {
    func chunked(by size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

extension PendingWrite {
    var isEmpty: Bool {
        switch self {
        case .saveLogs(let logs), .fillLogs(let logs): logs.isEmpty
        case .saveNights(let nights): nights.isEmpty
        default: false
        }
    }

    /// What the person would call this change.
    var summary: String {
        switch self {
        case .saveHabit(let habit): "Habit \(habit.name)"
        case .deleteHabit: "Deleting a habit"
        case .saveLogs(let logs), .fillLogs(let logs): "\(logs.count) habit \(logs.count == 1 ? "entry" : "entries")"
        case .deleteLog: "Clearing a habit entry"
        case .saveDrink: "A drink"
        case .deleteDrink: "Deleting a drink"
        case .saveOption(let option): "Drink \(option.name)"
        case .saveNights(let nights): "\(nights.count) night\(nights.count == 1 ? "" : "s") of sleep"
        case .clearNight, .excludeNight: "A change to a night"
        case .saveMeasure(let measure): "Question \(measure.label)"
        case .saveScore: "A morning score"
        case .saveProfile: "Your settings"
        }
    }
}

extension SleepNight {
    /// Ignores scores, and differences of under a minute that come from storing whole milliseconds.
    func hasSameSleep(as other: SleepNight) -> Bool {
        func same(_ a: Date?, _ b: Date?) -> Bool {
            guard let a, let b else { return a == nil && b == nil }
            return abs(a.timeIntervalSince(b)) < 60
        }
        return total == other.total && deep == other.deep && light == other.light && rem == other.rem
            && awake == other.awake && awakenings == other.awakenings && same(start, other.start) && same(end, other.end)
    }
}
