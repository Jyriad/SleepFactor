import Foundation
import Testing
@testable import SleepFactorKit

@Suite struct SnapshotTests {
    let utc = calendar("UTC")
    let user = UUID()
    let now = at("2026-05-10T09:00:00Z")
    let day = Day("2026-05-10")!

    @Test func survivesBeingSavedAndLoaded() throws {
        let habit = Habit(name: "Reading", kind: .yesNo, createdAt: now)
        var snapshot = Snapshot(
            profile: Profile(firstName: "Sam", eveningReminder: ClockTime(hour: 21, minute: 30)),
            habits: [habit], logs: [HabitLog(habitID: habit.id, day: day, value: "yes")],
            nights: [SleepNight(day: day, total: 400, stages: [StageSpan(stage: .deep, start: now, end: now.addingTimeInterval(600))])],
            measures: MorningMeasure.builtIns())
        PendingWrite.saveDrink(DrinkEvent(habitID: habit.id, time: now, amount: 95.5, drinkType: "x")).apply(to: &snapshot)
        let copy = try KitCoding.decoder().decode(Snapshot.self, from: KitCoding.encoder().encode(snapshot))
        #expect(copy.profile == snapshot.profile)
        #expect(copy.habits == snapshot.habits)
        #expect(copy.logs == snapshot.logs)
        #expect(copy.drinks == snapshot.drinks)
        #expect(copy.nights == snapshot.nights)
        #expect(copy.measures == snapshot.measures)
    }

    @Test func aSyncNeverErasesScoresOrExclusions() throws {
        var snapshot = Snapshot(nights: [SleepNight(day: day, source: .manual, refreshed: 7, dreams: 3, isExcluded: true)])
        let write = PendingWrite.saveNights([RecordedNight(night: SleepNight(day: day, total: 420, awakenings: 2), sessions: [])])
        write.apply(to: &snapshot)
        let night = try #require(snapshot.nights[day])
        #expect(night.total == 420)
        #expect(night.refreshed == 7)
        #expect(night.dreams == 3)
        #expect(night.isExcluded)
        let row = try #require(write.calls(userID: user, now: now).first?.rows.first)
        #expect(row["tiredness_score"] == nil)
        #expect(row["dream_vividness_score"] == nil)
        #expect(row["exclude_from_insights"] == nil)
        #expect(row["total_sleep_minutes"] == .number(420))
        // Sent as an explicit null, so a corrected night does not keep old minutes.
        #expect(row["deep_sleep_minutes"] == .null)
    }

    @Test func scoringANightWithoutSleepKeepsAnyRowThatExists() {
        let refreshed = MorningMeasure.builtIns()[0]
        let calls = PendingWrite.saveScore(day, refreshed, 8).calls(userID: user, now: now)
        #expect(calls.map(\.kind) == [.insertMissing(onConflict: "user_id,date"), .update])
        #expect(calls[1].match == ["user_id": user.uuidString.lowercased(), "date": "2026-05-10"])
        #expect(calls[1].rows[0]["tiredness_score"] == .number(8))
        #expect(calls[1].rows[0]["source"] == nil)
    }

    @Test func otherScoresHaveTheirOwnRow() {
        let ease = MorningMeasure.builtIns()[2]
        var snapshot = Snapshot(measures: [ease])
        PendingWrite.saveScore(day, ease, 4).apply(to: &snapshot)
        #expect(snapshot.score(ease, on: day) == 4)
        #expect(snapshot.nights.isEmpty)
        PendingWrite.saveScore(day, ease, nil).apply(to: &snapshot)
        #expect(snapshot.score(ease, on: day) == nil)
        #expect(PendingWrite.saveScore(day, ease, nil).calls(userID: user, now: now).map(\.kind) == [.delete])
    }

    @Test func everyChangeAndDeletionIsLimitedToThePerson() {
        let habit = Habit(name: "Reading", kind: .yesNo)
        let log = HabitLog(habitID: habit.id, day: day, value: "yes")
        let writes: [PendingWrite] = [
            .saveHabit(habit), .deleteHabit(habit.id), .saveLogs([log]), .fillLogs([log]),
            .deleteLog(LogKey(habitID: habit.id, day: day)), .saveDrink(.none(habitID: habit.id, day: day, calendar: utc)),
            .deleteDrink(UUID()), .saveOption(DrinkOption(habitID: habit.id, name: "Mate", drugAmount: 80)),
            .saveNights([RecordedNight(night: SleepNight(day: day, total: 1), sessions: [])]), .clearNight(day),
            .excludeNight(day, true), .saveMeasure(MorningMeasure.builtIns()[0]),
            .saveScore(day, MorningMeasure.builtIns()[0], 5), .saveScore(day, MorningMeasure.builtIns()[2], 5),
            .saveScore(day, MorningMeasure.builtIns()[2], nil), .saveProfile(Profile(firstName: "Sam")),
        ]
        let id = user.uuidString.lowercased()
        for call in writes.flatMap({ $0.calls(userID: user, now: now) }) {
            switch call.kind {
            case .update, .delete:
                #expect((call.match["user_id"] ?? call.match["id"]) == id, "\(call)")
                if call.table != "users" { #expect(call.match.count >= 2, "\(call)") }
            case .upsert, .insertMissing:
                #expect(call.rows.allSatisfy { $0["user_id"] == .string(id) }, "\(call)")
            }
        }
    }

    @Test func wholeNumbersAreSentWithoutADecimalPoint() throws {
        let data = try JSONEncoder().encode(JSONValue.array([.number(7), .number(12.5), .null]))
        #expect(String(decoding: data, as: UTF8.self) == "[7,12.5,null]")
    }

    @Test func fillsInNoOnlyForPastDaysOfTheHabit() {
        let habit = Habit(name: "Nap", kind: .yesNo, logsNoByDefault: true, createdAt: at("2026-05-06T10:00:00Z"))
        var snapshot = Snapshot(habits: [habit], logs: [HabitLog(habitID: habit.id, day: Day("2026-05-08")!, value: "yes")])
        let missing = snapshot.missingDefaultNos(today: day, calendar: utc)
        #expect(missing.map(\.day.description) == ["2026-05-06", "2026-05-07", "2026-05-09"])
        #expect(missing.allSatisfy { $0.value == "no" && $0.source == .defaultNo })
        PendingWrite.fillLogs(missing + [HabitLog(habitID: habit.id, day: Day("2026-05-08")!, value: "no")]).apply(to: &snapshot)
        #expect(snapshot.log(habit, on: Day("2026-05-08")!)?.isYes == true)
        #expect(snapshot.missingDefaultNos(today: day, calendar: utc).isEmpty)
    }

    @Test func streakWaitsForTodayToEnd() {
        let days: Set = [day.adding(-1), day.adding(-2), day.adding(-4)]
        #expect(Snapshot.streak(days, today: day) == 2)
        #expect(Snapshot.streak(days.union([day]), today: day) == 3)
        #expect(Snapshot.streak([], today: day) == 0)
    }

    @Test func usualBedtimeCanBeEitherSideOfMidnight() {
        func snapshot(_ times: [String]) -> Snapshot {
            Snapshot(nights: times.enumerated().map { index, time in
                SleepNight(day: day.adding(-index), total: 400, start: at("\(day.adding(-index - (time > "12" ? 1 : 0)))T\(time):00Z"))
            })
        }
        #expect(snapshot(["23:00", "23:30", "22:30"]).usualBedtimeOffset(before: day, calendar: utc) == -60)
        #expect(snapshot(["00:40", "00:20", "23:50"]).usualBedtimeOffset(before: day, calendar: utc) == 20)
        #expect(snapshot(["23:00"]).usualBedtimeOffset(before: day, calendar: utc) == nil)
    }

    @Test func readsRowsWithMissingAndUnknownValues() throws {
        let json = """
        [{"id":"6F9619FF-8B86-4011-B42D-00C04FC964FF","name":"Old","type":"drug","unit":null,"is_custom":null,"created_at":"2026-01-01T00:00:00+00:00"},
         {"id":"6F9619FF-8B86-4011-B42D-00C04FC964FE","name":"New","type":"hologram"}]
        """
        let habits = try KitCoding.decoder().decode([Habit].self, from: Data(json.utf8))
        #expect(habits.map(\.kind) == [.drinks, .text])
        #expect(habits.allSatisfy { $0.isActive && $0.isCustom })
    }

    @Test func hidesAutomaticHabitsFromTheJournal() {
        let steps = Habit(name: "Daily Steps", kind: .number, isCustom: false)
        let own = Habit(name: "Daily Steps goal", kind: .yesNo)
        let caffeine = Habit(name: "Caffeine", kind: .drinks, isCustom: false)
        #expect(Set(Snapshot(habits: [steps, own, caffeine]).journalHabits.map(\.name)) == ["Daily Steps goal", "Caffeine"])
    }

    @Test func offersEachBuiltInDrinkOnceAndThenTheirOwn() {
        let caffeine = Habit(name: "Caffeine", kind: .drinks, isCustom: false)
        let options = [
            DrinkOption(scope: "caffeine", name: "Espresso", drugAmount: 64), DrinkOption(scope: "caffeine", name: "Espresso", drugAmount: 64),
            DrinkOption(scope: "alcohol", name: "Beer", drugAmount: 12.7), DrinkOption(habitID: caffeine.id, name: "Aero", drugAmount: 80),
            DrinkOption(habitID: UUID(), name: "Someone else's", drugAmount: 80), DrinkOption(scope: "caffeine", name: "None", drugAmount: 0),
        ]
        #expect(Snapshot(habits: [caffeine], options: options).options(for: caffeine).map(\.name) == ["Espresso", "Aero"])
    }
}
