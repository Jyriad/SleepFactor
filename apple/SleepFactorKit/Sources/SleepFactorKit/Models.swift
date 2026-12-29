import Foundation

// Rows as the database stores them. Only the columns the app uses are here.

public struct Habit: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case yesNo = "binary"
        case number = "numeric"
        case time
        case drinks = "quick_consumption"
        /// Free-text habits, and any type this version does not know. Kept, but never analysed.
        case text

        public init(from decoder: any Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = raw == "drug" ? .drinks : Kind(rawValue: raw) ?? .text
        }
    }

    public let id: UUID
    public var name: String
    public var kind: Kind
    public var unit: String?
    public var isCustom: Bool
    public var isActive: Bool
    public var isPinned: Bool
    public var priority: Int
    public var halfLifeHours: Double?
    public var thresholdPercent: Double?
    public var logsNoByDefault: Bool
    public var createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, name, unit, priority
        case kind = "type"
        case isCustom = "is_custom"
        case isActive = "is_active"
        case isPinned = "is_pinned"
        case halfLifeHours = "half_life_hours"
        case thresholdPercent = "drug_threshold_percent"
        case logsNoByDefault = "log_as_no_by_default"
        case createdAt = "created_at"
    }

    public init(
        id: UUID = UUID(), name: String, kind: Kind, unit: String? = nil, isCustom: Bool = true,
        isActive: Bool = true, isPinned: Bool = false, priority: Int = 0, halfLifeHours: Double? = nil,
        thresholdPercent: Double? = nil, logsNoByDefault: Bool = false, createdAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.unit = unit
        self.isCustom = isCustom
        self.isActive = isActive
        self.isPinned = isPinned
        self.priority = priority
        self.halfLifeHours = halfLifeHours
        self.thresholdPercent = thresholdPercent
        self.logsNoByDefault = logsNoByDefault
        self.createdAt = createdAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(Kind.self, forKey: .kind)
        unit = try c.decodeIfPresent(String.self, forKey: .unit)
        isCustom = try c.decodeIfPresent(Bool.self, forKey: .isCustom) ?? true
        isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        halfLifeHours = try c.decodeIfPresent(Double.self, forKey: .halfLifeHours)
        thresholdPercent = try c.decodeIfPresent(Double.self, forKey: .thresholdPercent)
        logsNoByDefault = try c.decodeIfPresent(Bool.self, forKey: .logsNoByDefault) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
    }

    public var isAlcohol: Bool { kind == .drinks && name.lowercased().contains("alcohol") }

    public var isCaffeine: Bool {
        let name = name.lowercased()
        return kind == .drinks && (name.contains("caffeine") || name.contains("coffee"))
    }
}

public struct HabitLog: Codable, Hashable, Sendable {
    /// Who wrote the row. Matches the database's check constraint.
    public enum Source: String, Codable, Sendable {
        case manual
        case defaultNo = "default_no"
        case health = "health_metric_sync"
        case derived
    }

    public var habitID: UUID
    public var day: Day
    public var value: String?
    public var number: Double?
    public var source: Source?
    public var isExcluded: Bool

    enum CodingKeys: String, CodingKey {
        case habitID = "habit_id"
        case day = "date"
        case value
        case number = "numeric_value"
        case source
        case isExcluded = "exclude_from_insights"
    }

    public init(
        habitID: UUID, day: Day, value: String?, number: Double? = nil,
        source: Source? = .manual, isExcluded: Bool = false
    ) {
        self.habitID = habitID
        self.day = day
        self.value = value
        self.number = number
        self.source = source
        self.isExcluded = isExcluded
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        habitID = try c.decode(UUID.self, forKey: .habitID)
        day = try c.decode(Day.self, forKey: .day)
        value = try c.decodeIfPresent(String.self, forKey: .value)
        number = try c.decodeIfPresent(Double.self, forKey: .number)
        source = try c.decodeIfPresent(String.self, forKey: .source).flatMap(Source.init)
        isExcluded = try c.decodeIfPresent(Bool.self, forKey: .isExcluded) ?? false
    }

    public var isYes: Bool {
        guard let value = value?.lowercased() else { return false }
        return value == "yes" || value == "1" || value == "true"
    }

    /// The logged amount for a numeric habit. Older rows only have text. Text that is not a number counts as 0.
    public var amount: Double {
        if let number { return number.isFinite ? number : 0 }
        let parsed = Double((value ?? "").trimmingCharacters(in: .whitespaces)) ?? 0
        return parsed.isFinite ? parsed : 0
    }
}

/// One drink, or a note that there were none that day.
public struct DrinkEvent: Codable, Hashable, Identifiable, Sendable {
    public static let noneType = "none"

    public var id: UUID
    public var habitID: UUID
    public var time: Date
    /// Milligrams of caffeine, or millilitres of pure alcohol.
    public var amount: Double
    /// The drink option's id as lowercase text, or `none`.
    public var drinkType: String?
    public var volume: Double?
    public var basis: DrinkOption.Basis?
    public var volumeML: Double?
    public var servingCount: Double?
    public var servingID: String?
    public var abv: Double?

    enum CodingKeys: String, CodingKey {
        case id, amount, volume
        case habitID = "habit_id"
        case time = "consumed_at"
        case drinkType = "drink_type"
        case basis = "logged_intake_basis"
        case volumeML = "logged_volume_ml"
        case servingCount = "logged_serving_count"
        case servingID = "logged_serving_profile_id"
        case abv = "logged_abv_percent"
    }

    public init(
        id: UUID = UUID(), habitID: UUID, time: Date, amount: Double, drinkType: String?,
        volume: Double? = nil, basis: DrinkOption.Basis? = nil, volumeML: Double? = nil,
        servingCount: Double? = nil, servingID: String? = nil, abv: Double? = nil
    ) {
        self.id = id
        self.habitID = habitID
        self.time = time
        self.amount = amount
        self.drinkType = drinkType
        self.volume = volume
        self.basis = basis
        self.volumeML = volumeML
        self.servingCount = servingCount
        self.servingID = servingID
        self.abv = abv
    }

    public var isNone: Bool { drinkType == Self.noneType }

    /// Midday keeps the note on the right day even if the person later changes time zone by a few hours.
    public static func none(habitID: UUID, day: Day, calendar: Calendar = .current) -> DrinkEvent {
        DrinkEvent(habitID: habitID, time: day.time(hour: 12, minute: 0, in: calendar), amount: 0, drinkType: noneType)
    }
}

/// A kind of drink, either built in (no habit) or added by the person.
public struct DrinkOption: Codable, Hashable, Identifiable, Sendable {
    public enum Basis: String, Codable, Sendable {
        case volume = "volume_ml"
        case servings = "serving_count"
        case direct = "direct_amount"
    }

    public var id: UUID
    public var habitID: UUID?
    public var scope: String?
    public var name: String
    public var drugAmount: Double
    public var defaultVolume: Double?
    public var servingUnit: String?
    public var drugUnit: String?
    public var icon: String?
    public var isActive: Bool
    public var storedBasis: Basis?
    public var referenceVolumeML: Double?
    public var referenceServingCount: Double?
    public var servings: [Serving]?
    public var defaultABV: Double?

    enum CodingKeys: String, CodingKey {
        case id, name, icon
        case habitID = "habit_id"
        case scope = "preset_scope"
        case drugAmount = "drug_amount"
        case defaultVolume = "default_volume"
        case servingUnit = "serving_unit"
        case drugUnit = "drug_unit"
        case isActive = "is_active"
        case storedBasis = "intake_basis"
        case referenceVolumeML = "reference_volume_ml"
        case referenceServingCount = "reference_serving_count"
        case servings = "serving_profiles"
        case defaultABV = "default_abv_percent"
    }

    public init(
        id: UUID = UUID(), habitID: UUID? = nil, scope: String? = nil, name: String, drugAmount: Double,
        defaultVolume: Double? = nil, servingUnit: String? = "ml", drugUnit: String? = nil, icon: String? = nil,
        isActive: Bool = true, storedBasis: Basis? = .volume, referenceVolumeML: Double? = nil,
        referenceServingCount: Double? = nil, servings: [Serving]? = nil, defaultABV: Double? = nil
    ) {
        self.id = id
        self.habitID = habitID
        self.scope = scope
        self.name = name
        self.drugAmount = drugAmount
        self.defaultVolume = defaultVolume
        self.servingUnit = servingUnit
        self.drugUnit = drugUnit
        self.icon = icon
        self.isActive = isActive
        self.storedBasis = storedBasis
        self.referenceVolumeML = referenceVolumeML
        self.referenceServingCount = referenceServingCount
        self.servings = servings
        self.defaultABV = defaultABV
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        habitID = try c.decodeIfPresent(UUID.self, forKey: .habitID)
        scope = try c.decodeIfPresent(String.self, forKey: .scope)
        name = try c.decode(String.self, forKey: .name)
        drugAmount = try c.decodeIfPresent(Double.self, forKey: .drugAmount) ?? 0
        defaultVolume = try c.decodeIfPresent(Double.self, forKey: .defaultVolume)
        servingUnit = try c.decodeIfPresent(String.self, forKey: .servingUnit)
        drugUnit = try c.decodeIfPresent(String.self, forKey: .drugUnit)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        storedBasis = try c.decodeIfPresent(String.self, forKey: .storedBasis).flatMap(Basis.init)
        referenceVolumeML = try c.decodeIfPresent(Double.self, forKey: .referenceVolumeML)
        referenceServingCount = try c.decodeIfPresent(Double.self, forKey: .referenceServingCount)
        // Free-form JSON. An odd value in one drink must not stop every drink from loading.
        servings = try? c.decodeIfPresent([Serving].self, forKey: .servings)
        defaultABV = try c.decodeIfPresent(Double.self, forKey: .defaultABV)
    }
}

/// A named size of a drink, such as a pint. Stored as camel-case JSON.
public struct Serving: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var volumeMl: Double
    public var kind: String
    public var servingCount: Double?
    public var isDefault: Bool

    public init(_ id: String, _ label: String, _ volumeMl: Double, isDefault: Bool = false, servingCount: Double? = nil) {
        self.id = id
        self.label = label
        self.volumeMl = volumeMl
        self.kind = servingCount == nil ? DrinkOption.Basis.volume.rawValue : DrinkOption.Basis.servings.rawValue
        self.servingCount = servingCount
        self.isDefault = isDefault
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decode(String.self, forKey: .label)
        volumeMl = try c.decodeIfPresent(Double.self, forKey: .volumeMl) ?? 0
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? DrinkOption.Basis.volume.rawValue
        servingCount = try c.decodeIfPresent(Double.self, forKey: .servingCount)
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
    }
}

public enum SleepStage: String, Codable, Sendable, CaseIterable {
    case deep, light, rem, awake
}

public struct StageSpan: Codable, Hashable, Sendable {
    public var stage: SleepStage
    public var start: Date
    public var end: Date

    enum CodingKeys: String, CodingKey {
        case stage, durationMinutes
        case start = "startTime"
        case end = "endTime"
    }

    public init(stage: SleepStage, start: Date, end: Date) {
        self.stage = stage
        self.start = start
        self.end = end
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stage = try c.decode(SleepStage.self, forKey: .stage)
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decode(Date.self, forKey: .end)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(stage, forKey: .stage)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encode(Int(minutes.rounded()), forKey: .durationMinutes)
    }

    public var minutes: Double { end.timeIntervalSince(start) / 60 }
}

/// One uninterrupted stretch of sleep. A night can have more than one.
public struct SleepSession: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var totalMinutes: Int
    public var stages: [StageSpan]

    enum CodingKeys: String, CodingKey {
        case totalMinutes
        case start = "startTime"
        case end = "endTime"
        case stages = "sleep_stages"
    }

    public init(start: Date, end: Date, totalMinutes: Int, stages: [StageSpan]) {
        self.start = start
        self.end = end
        self.totalMinutes = totalMinutes
        self.stages = stages
    }
}

/// Sleep for one night, filed under the day the person woke up.
public struct SleepNight: Codable, Hashable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable {
        case healthkit, manual
        case healthConnect = "health_connect"
    }

    public var day: Day
    public var total: Int?
    public var deep: Int?
    public var light: Int?
    public var rem: Int?
    public var awake: Int?
    public var awakenings: Int?
    public var source: Source
    public var start: Date?
    public var end: Date?
    public var refreshed: Int?
    public var dreams: Int?
    public var isExcluded: Bool
    /// Only loaded for recent nights, and on demand for older ones.
    public var stages: [StageSpan]?

    public var id: Day { day }

    enum CodingKeys: String, CodingKey {
        case source
        case day = "date"
        case total = "total_sleep_minutes"
        case deep = "deep_sleep_minutes"
        case light = "light_sleep_minutes"
        case rem = "rem_sleep_minutes"
        case awake = "awake_minutes"
        case awakenings = "awakenings_count"
        case start = "sleep_start_time"
        case end = "sleep_end_time"
        case refreshed = "tiredness_score"
        case dreams = "dream_vividness_score"
        case isExcluded = "exclude_from_insights"
        case stages = "sleep_stages"
    }

    public init(
        day: Day, total: Int? = nil, deep: Int? = nil, light: Int? = nil, rem: Int? = nil, awake: Int? = nil,
        awakenings: Int? = nil, source: Source = .healthkit, start: Date? = nil, end: Date? = nil,
        refreshed: Int? = nil, dreams: Int? = nil, isExcluded: Bool = false, stages: [StageSpan]? = nil
    ) {
        self.day = day
        self.total = total
        self.deep = deep
        self.light = light
        self.rem = rem
        self.awake = awake
        self.awakenings = awakenings
        self.source = source
        self.start = start
        self.end = end
        self.refreshed = refreshed
        self.dreams = dreams
        self.isExcluded = isExcluded
        self.stages = stages
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decode(Day.self, forKey: .day)
        total = try c.decodeIfPresent(Int.self, forKey: .total)
        deep = try c.decodeIfPresent(Int.self, forKey: .deep)
        light = try c.decodeIfPresent(Int.self, forKey: .light)
        rem = try c.decodeIfPresent(Int.self, forKey: .rem)
        awake = try c.decodeIfPresent(Int.self, forKey: .awake)
        awakenings = try c.decodeIfPresent(Int.self, forKey: .awakenings)
        source = try c.decode(Source.self, forKey: .source)
        start = try c.decodeIfPresent(Date.self, forKey: .start)
        end = try c.decodeIfPresent(Date.self, forKey: .end)
        refreshed = try c.decodeIfPresent(Int.self, forKey: .refreshed)
        dreams = try c.decodeIfPresent(Int.self, forKey: .dreams)
        isExcluded = try c.decodeIfPresent(Bool.self, forKey: .isExcluded) ?? false
        stages = try? c.decodeIfPresent([StageSpan].self, forKey: .stages)
    }

    /// False for a row that only holds a morning score.
    public var hasSleep: Bool { (total ?? 0) > 0 }

    public var hasStages: Bool { (deep ?? 0) + (rem ?? 0) > 0 }
}

/// A morning question answered from 1 to 10.
public struct MorningMeasure: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var slug: String
    public var label: String
    public var hint: String?
    public var leftLabel: String
    public var rightLabel: String
    public var sortOrder: Int
    public var isEnabled: Bool
    public var isBuiltIn: Bool

    enum CodingKeys: String, CodingKey {
        case id, slug, label, hint
        case leftLabel = "left_label"
        case rightLabel = "right_label"
        case sortOrder = "sort_order"
        case isEnabled = "enabled"
        case isBuiltIn = "is_builtin"
    }

    public init(
        id: UUID = UUID(), slug: String, label: String, hint: String?, leftLabel: String, rightLabel: String,
        sortOrder: Int, isEnabled: Bool = true, isBuiltIn: Bool
    ) {
        self.id = id
        self.slug = slug
        self.label = label
        self.hint = hint
        self.leftLabel = leftLabel
        self.rightLabel = rightLabel
        self.sortOrder = sortOrder
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
    }

    public static let refreshedSlug = "tiredness"
    public static let dreamsSlug = "dream_vividness"

    /// The three questions every account can turn on.
    public static func builtIns() -> [MorningMeasure] {
        [
            MorningMeasure(
                slug: refreshedSlug, label: "Refreshed feeling",
                hint: "How refreshed did you feel when you first woke up?",
                leftLabel: "Not refreshed", rightLabel: "Very refreshed", sortOrder: 0, isBuiltIn: true),
            MorningMeasure(
                slug: dreamsSlug, label: "Dream strength",
                hint: "How strong or vivid did your dreams feel?",
                leftLabel: "No memory", rightLabel: "Very strong", sortOrder: 1, isBuiltIn: true),
            MorningMeasure(
                slug: "ease_sleep", label: "Easily fell asleep",
                hint: "How easily did you fall asleep?",
                leftLabel: "Very difficult", rightLabel: "Very easily", sortOrder: 2, isBuiltIn: true),
        ]
    }

    /// Two built-in scores live on the night itself. Every other score has its own row.
    public var isStoredOnNight: Bool { slug == Self.refreshedSlug || slug == Self.dreamsSlug }
}

public struct MorningScore: Codable, Hashable, Sendable {
    public var day: Day
    public var measureID: UUID
    public var score: Int

    enum CodingKeys: String, CodingKey {
        case score
        case day = "sleep_date"
        case measureID = "measure_id"
    }

    public init(day: Day, measureID: UUID, score: Int) {
        self.day = day
        self.measureID = measureID
        self.score = score
    }
}

public struct Profile: Codable, Hashable, Sendable {
    public var firstName: String?
    public var eveningReminder: ClockTime?
    public var morningReminder: ClockTime?
    public var onboardedAt: Date?

    enum CodingKeys: String, CodingKey {
        case firstName = "First_name"
        case eveningReminder = "notification_time"
        case morningReminder = "morning_checkin_time"
        case onboardedAt = "onboarding_completed_at"
    }

    public init(
        firstName: String? = nil, eveningReminder: ClockTime? = nil,
        morningReminder: ClockTime? = nil, onboardedAt: Date? = nil
    ) {
        self.firstName = firstName
        self.eveningReminder = eveningReminder
        self.morningReminder = morningReminder
        self.onboardedAt = onboardedAt
    }
}
