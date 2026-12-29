import Foundation

public enum JSONValue: Codable, Hashable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let value = try? c.decode(Bool.self) { self = .bool(value) }
        else if let value = try? c.decode(Double.self) { self = .number(value) }
        else if let value = try? c.decode(String.self) { self = .string(value) }
        else if let value = try? c.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let value): try c.encode(value)
        case .number(let value):
            // Integer columns refuse "7.0".
            if value == value.rounded(), abs(value) < 1e15 { try c.encode(Int64(value)) } else { try c.encode(value) }
        case .string(let value): try c.encode(value)
        case .array(let value): try c.encode(value)
        case .object(let value): try c.encode(value)
        }
    }

    static func of(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
    static func of(_ value: Double?) -> JSONValue { value.map(JSONValue.number) ?? .null }
    static func of(_ value: Int?) -> JSONValue { value.map { .number(Double($0)) } ?? .null }
    static func of(_ value: Date?) -> JSONValue { value.map { .string(KitCoding.formatTimestamp($0)) } ?? .null }
    static func of(_ value: UUID?) -> JSONValue { value.map { .string($0.uuidString.lowercased()) } ?? .null }
    static func of(_ value: Day) -> JSONValue { .string(value.description) }

    /// Reuses a type's own JSON form, for the columns that hold JSON.
    static func encoding<T: Encodable>(_ value: T) -> JSONValue {
        guard let data = try? KitCoding.encoder().encode(value),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { return .null }
        return json
    }
}

/// One request to the database. Every kind can safely be sent twice.
public struct DatabaseCall: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case upsert(onConflict: String)
        /// Adds rows, leaving any that already exist untouched.
        case insertMissing(onConflict: String)
        case update
        case delete
    }

    public let table: String
    public let kind: Kind
    /// Columns that must equal these values. Always includes the person's own id.
    public var match: [String: String] = [:]
    public var rows: [[String: JSONValue]] = []
}

/// A change made on this phone. It is applied to the screen at once, saved to disk, and sent when there is a connection.
public enum PendingWrite: Codable, Sendable {
    case saveHabit(Habit)
    case deleteHabit(UUID)
    case saveLogs([HabitLog])
    case fillLogs([HabitLog])
    case deleteLog(LogKey)
    case saveDrink(DrinkEvent)
    case deleteDrink(UUID)
    case saveOption(DrinkOption)
    case saveNights([RecordedNight])
    case clearNight(Day)
    case excludeNight(Day, Bool)
    case saveMeasure(MorningMeasure)
    case saveScore(Day, MorningMeasure, Int?)
    case saveProfile(Profile)

    // MARK: On this phone

    public func apply(to snapshot: inout Snapshot) {
        switch self {
        case .saveHabit(let habit):
            snapshot.habits[habit.id] = habit
        case .deleteHabit(let id):
            snapshot.habits[id] = nil
            snapshot.logs = snapshot.logs.filter { $0.key.habitID != id }
            snapshot.drinks = snapshot.drinks.filter { $0.value.habitID != id }
        case .saveLogs(let logs):
            for var log in logs {
                let key = LogKey(habitID: log.habitID, day: log.day)
                log.isExcluded = snapshot.logs[key]?.isExcluded ?? false
                snapshot.logs[key] = log
            }
        case .fillLogs(let logs):
            for log in logs {
                let key = LogKey(habitID: log.habitID, day: log.day)
                if snapshot.logs[key] == nil { snapshot.logs[key] = log }
            }
        case .deleteLog(let key):
            snapshot.logs[key] = nil
        case .saveDrink(let event):
            snapshot.drinks[event.id] = event
        case .deleteDrink(let id):
            snapshot.drinks[id] = nil
        case .saveOption(let option):
            snapshot.options[option.id] = option
        case .saveNights(let records):
            for record in records {
                var night = record.night
                let old = snapshot.nights[night.day]
                night.refreshed = old?.refreshed
                night.dreams = old?.dreams
                night.isExcluded = old?.isExcluded ?? false
                snapshot.nights[night.day] = night
            }
        case .clearNight(let day):
            guard let old = snapshot.nights[day] else { return }
            snapshot.nights[day] = SleepNight(
                day: day, source: old.source, refreshed: old.refreshed, dreams: old.dreams, isExcluded: old.isExcluded)
        case .excludeNight(let day, let excluded):
            snapshot.nights[day]?.isExcluded = excluded
        case .saveMeasure(let measure):
            snapshot.measures[measure.id] = measure
        case .saveScore(let day, let measure, let score):
            switch measure.slug {
            case MorningMeasure.refreshedSlug:
                snapshot.nights[day, default: SleepNight(day: day, source: .manual)].refreshed = score
            case MorningMeasure.dreamsSlug:
                snapshot.nights[day, default: SleepNight(day: day, source: .manual)].dreams = score
            default:
                let key = ScoreKey(day: day, measureID: measure.id)
                snapshot.scores[key] = score.map { MorningScore(day: day, measureID: measure.id, score: $0) }
            }
        case .saveProfile(let profile):
            snapshot.profile = profile
        }
    }

    // MARK: In the database

    public func calls(userID: UUID, now: Date) -> [DatabaseCall] {
        let user = userID.uuidString.lowercased()
        let mine = ["user_id": user]
        let stamp = JSONValue.of(now)

        func owned(_ row: [String: JSONValue]) -> [String: JSONValue] {
            row.merging(["user_id": .string(user)]) { $1 }
        }
        func logRow(_ log: HabitLog) -> [String: JSONValue] {
            owned([
                "habit_id": .of(log.habitID), "date": .of(log.day), "value": .of(log.value),
                "numeric_value": .of(log.number), "source": .of(log.source?.rawValue), "updated_at": stamp,
            ])
        }

        switch self {
        case .saveHabit(let habit):
            var row: [String: JSONValue] = [
                "id": .of(habit.id), "name": .string(habit.name), "type": .string(habit.kind.rawValue),
                "unit": .of(habit.unit), "is_custom": .bool(habit.isCustom), "is_active": .bool(habit.isActive),
                "is_pinned": .bool(habit.isPinned), "priority": .of(habit.priority),
                "half_life_hours": .of(habit.halfLifeHours), "log_as_no_by_default": .bool(habit.logsNoByDefault),
                "updated_at": stamp,
            ]
            if let threshold = habit.thresholdPercent { row["drug_threshold_percent"] = .number(threshold) }
            if let created = habit.createdAt { row["created_at"] = .of(created) }
            return [DatabaseCall(table: "habits", kind: .upsert(onConflict: "id"), rows: [owned(row)])]

        case .deleteHabit(let id):
            return [DatabaseCall(table: "habits", kind: .delete, match: mine.merging(["id": id.uuidString.lowercased()]) { $1 })]

        case .saveLogs(let logs):
            return [DatabaseCall(table: "habit_logs", kind: .upsert(onConflict: "user_id,habit_id,date"), rows: logs.map(logRow))]

        case .fillLogs(let logs):
            return [DatabaseCall(table: "habit_logs", kind: .insertMissing(onConflict: "user_id,habit_id,date"), rows: logs.map(logRow))]

        case .deleteLog(let key):
            return [DatabaseCall(table: "habit_logs", kind: .delete, match: mine.merging([
                "habit_id": key.habitID.uuidString.lowercased(), "date": key.day.description,
            ]) { $1 })]

        case .saveDrink(let event):
            return [DatabaseCall(table: "habit_consumption_events", kind: .upsert(onConflict: "id"), rows: [owned([
                "id": .of(event.id), "habit_id": .of(event.habitID), "consumed_at": .of(event.time),
                "amount": .number(event.amount), "drink_type": .of(event.drinkType), "volume": .of(event.volume),
                "logged_intake_basis": .of(event.basis?.rawValue), "logged_volume_ml": .of(event.volumeML),
                "logged_serving_count": .of(event.servingCount), "logged_serving_profile_id": .of(event.servingID),
                "logged_abv_percent": .of(event.abv),
            ])])]

        case .deleteDrink(let id):
            return [DatabaseCall(table: "habit_consumption_events", kind: .delete, match: mine.merging(["id": id.uuidString.lowercased()]) { $1 })]

        case .saveOption(let option):
            return [DatabaseCall(table: "consumption_options", kind: .upsert(onConflict: "id"), rows: [owned([
                "id": .of(option.id), "habit_id": .of(option.habitID), "name": .string(option.name),
                "drug_amount": .number(option.drugAmount), "default_volume": .of(option.defaultVolume),
                "serving_unit": .of(option.servingUnit), "drug_unit": .of(option.drugUnit), "icon": .of(option.icon),
                "is_custom": .bool(true), "is_active": .bool(option.isActive),
                "intake_basis": .string(option.basis.rawValue), "reference_volume_ml": .of(option.referenceVolumeML),
                "reference_serving_count": .of(option.referenceServingCount),
                "serving_profiles": option.servings.map(JSONValue.encoding) ?? .null,
                "default_abv_percent": .of(option.defaultABV),
            ])])]

        case .saveNights(let records):
            // Leaves out the scores and the exclusion, so a re-sync can never erase them.
            return [DatabaseCall(table: "sleep_data", kind: .upsert(onConflict: "user_id,date"), rows: records.map { record in
                let night = record.night
                return owned([
                    "date": .of(night.day), "total_sleep_minutes": .of(night.total), "deep_sleep_minutes": .of(night.deep),
                    "light_sleep_minutes": .of(night.light), "rem_sleep_minutes": .of(night.rem),
                    "awake_minutes": .of(night.awake), "awakenings_count": .of(night.awakenings ?? 0),
                    "source": .string(night.source.rawValue), "sleep_start_time": .of(night.start),
                    "sleep_end_time": .of(night.end), "sleep_stages": night.stages.map(JSONValue.encoding) ?? .null,
                    "sleep_sessions": .encoding(record.sessions), "updated_at": stamp,
                ])
            })]

        case .clearNight(let day):
            var row = Dictionary(uniqueKeysWithValues: [
                "total_sleep_minutes", "deep_sleep_minutes", "light_sleep_minutes", "rem_sleep_minutes", "awake_minutes",
                "sleep_start_time", "sleep_end_time", "sleep_stages", "sleep_sessions",
            ].map { ($0, JSONValue.null) })
            row["awakenings_count"] = .number(0)
            row["updated_at"] = stamp
            return [DatabaseCall(table: "sleep_data", kind: .update, match: mine.merging(["date": day.description]) { $1 }, rows: [row])]

        case .excludeNight(let day, let excluded):
            return [DatabaseCall(
                table: "sleep_data", kind: .update, match: mine.merging(["date": day.description]) { $1 },
                rows: [["exclude_from_insights": .bool(excluded), "updated_at": stamp]])]

        case .saveMeasure(let measure):
            return [DatabaseCall(table: "user_subjective_measures", kind: .upsert(onConflict: "id"), rows: [owned([
                "id": .of(measure.id), "slug": .string(measure.slug), "label": .string(measure.label),
                "hint": .of(measure.hint), "left_label": .string(measure.leftLabel),
                "right_label": .string(measure.rightLabel), "sort_order": .of(measure.sortOrder),
                "enabled": .bool(measure.isEnabled), "is_builtin": .bool(measure.isBuiltIn), "updated_at": stamp,
            ])])]

        case .saveScore(let day, let measure, let score) where measure.isStoredOnNight:
            // The night may not have a row yet. Add an empty one without touching an existing one, then set the score.
            let column = measure.slug == MorningMeasure.refreshedSlug ? "tiredness_score" : "dream_vividness_score"
            return [
                DatabaseCall(table: "sleep_data", kind: .insertMissing(onConflict: "user_id,date"), rows: [
                    owned(["date": .of(day), "source": .string(SleepNight.Source.manual.rawValue)]),
                ]),
                DatabaseCall(
                    table: "sleep_data", kind: .update, match: mine.merging(["date": day.description]) { $1 },
                    rows: [[column: .of(score), "updated_at": stamp]]),
            ]

        case .saveScore(let day, let measure, let score):
            guard let score else {
                return [DatabaseCall(table: "subjective_score_entries", kind: .delete, match: mine.merging([
                    "sleep_date": day.description, "measure_id": measure.id.uuidString.lowercased(),
                ]) { $1 })]
            }
            return [DatabaseCall(
                table: "subjective_score_entries", kind: .upsert(onConflict: "user_id,sleep_date,measure_id"),
                rows: [owned([
                    "sleep_date": .of(day), "measure_id": .of(measure.id), "score": .of(score), "updated_at": stamp,
                ])])]

        case .saveProfile(let profile):
            return [DatabaseCall(table: "users", kind: .update, match: ["id": user], rows: [[
                "First_name": .of(profile.firstName),
                "notification_time": .of(profile.eveningReminder.map { $0.text + ":00" }),
                "morning_checkin_time": .of(profile.morningReminder.map { $0.text + ":00" }),
                "onboarding_completed_at": .of(profile.onboardedAt),
            ]])]
        }
    }
}
