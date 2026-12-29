import Foundation

/// Which country's usual glass and cup sizes to offer.
public enum DrinkRegion: String, Codable, Sendable, CaseIterable {
    case us = "US"
    case uk = "UK"
    case metric

    public init(locale: Locale) {
        switch locale.region?.identifier {
        case "US": self = .us
        case "GB", "IE": self = .uk
        default: self = .metric
        }
    }
}

public enum Drinks {
    public static let mlPerFluidOunce = 29.5735

    private static func oz(_ value: Double) -> Double { jsRound(value * mlPerFluidOunce) }

    private static func coffeeSizes(_ region: DrinkRegion) -> [Serving] {
        region == .us
            ? [Serving("small", "Small", oz(8)), Serving("medium", "Medium", oz(12), isDefault: true), Serving("large", "Large", oz(16))]
            : [Serving("small", "Small", 200), Serving("regular", "Regular", 250, isDefault: true), Serving("large", "Large", 350)]
    }

    private static func sodaSizes(_ region: DrinkRegion) -> [Serving] {
        region == .us
            ? [Serving("can", "Can", oz(12), isDefault: true), Serving("bottle", "Bottle", oz(20))]
            : [Serving("can", "Can", 330, isDefault: true), Serving("bottle", "Bottle", 500)]
    }

    /// Sizes for the built-in drinks. The ids are stored with each drink, so they must not change.
    static func catalog(_ name: String, alcohol: Bool, region: DrinkRegion) -> [Serving] {
        if !alcohol {
            switch name {
            case "Espresso":
                return region == .us
                    ? [Serving("single", "Single", 44, isDefault: true), Serving("double", "Double", 88)]
                    : [Serving("single", "Single", 30, isDefault: true), Serving("double", "Double", 60)]
            case "Drip Coffee", "Instant Coffee", "Black Tea", "Green Tea":
                return coffeeSizes(region)
            case "Energy Drink":
                return region == .us
                    ? [Serving("small", "Small", oz(8)), Serving("standard", "Standard", oz(16), isDefault: true)]
                    : [Serving("small", "Small", 250), Serving("standard", "Standard", 500, isDefault: true)]
            case "Cola", "Soft Drink":
                return sodaSizes(region)
            default:
                return []
            }
        }
        switch (name, region) {
        case ("Beer", .us):
            return [
                Serving("bottle_12oz", "12 fl oz", oz(12), isDefault: true),
                Serving("pint_16oz", "16 fl oz pint", oz(16)),
                Serving("large_22oz", "22 fl oz", oz(22)),
            ]
        case ("Beer", .uk):
            return [Serving("half_pint", "Half pint", 284), Serving("pint", "Pint", 568, isDefault: true), Serving("can", "Can", 330)]
        case ("Beer", .metric):
            return [Serving("can", "Can", 330, isDefault: true), Serving("bottle", "Bottle", 500)]
        case ("Wine", .us):
            return [
                Serving("glass_5oz", "5 fl oz", oz(5), isDefault: true),
                Serving("glass_6oz", "6 fl oz", oz(6)),
                Serving("glass_9oz", "9 fl oz", oz(9)),
            ]
        case ("Wine", _):
            return [
                Serving("small", "Small glass", 125),
                Serving("standard", "Standard glass", 175, isDefault: true),
                Serving("large", "Large glass", 250),
            ]
        case ("Liquor", .us):
            return [Serving("shot_1_5oz", "1.5 fl oz shot", oz(1.5), isDefault: true), Serving("shot_2oz", "2 fl oz", oz(2))]
        case ("Liquor", .uk):
            return [Serving("single", "Single", 25, isDefault: true), Serving("double", "Double", 50)]
        case ("Liquor", .metric):
            return [Serving("single", "Single shot", 30, isDefault: true), Serving("double", "Double shot", 40)]
        case ("Cocktail", .us):
            return [Serving("standard", "Standard (~6 fl oz)", oz(6), isDefault: true), Serving("large", "Large (~9 fl oz)", oz(9))]
        case ("Cocktail", .uk):
            return [Serving("standard", "Standard glass", 200, isDefault: true), Serving("large", "Large glass", 250)]
        case ("Cocktail", .metric):
            return [Serving("standard", "Standard glass", 150, isDefault: true), Serving("large", "Large glass", 200)]
        default:
            return []
        }
    }

    public static func servings(for option: DrinkOption, habit: Habit, region: DrinkRegion) -> [Serving] {
        let own = (option.servings ?? []).filter { $0.volumeMl > 0 || ($0.servingCount ?? 0) > 0 }
        if !own.isEmpty { return own }
        let known = catalog(option.name, alcohol: habit.isAlcohol, region: region)
        if !known.isEmpty { return known }
        if option.basis == .servings {
            let count = option.referenceServings
            let unit = option.servingUnit ?? "serving"
            return [Serving("default", "\(count.formatted()) \(unit)", 0, isDefault: true, servingCount: count)]
        }
        guard let volume = option.referenceVolume(habit: habit, region: region) else { return [] }
        return [Serving("default", "Standard", volume, isDefault: true)]
    }

    /// Alcohol by volume, for a drink that does not say.
    public static func defaultABV(for option: DrinkOption) -> Double {
        if let abv = option.defaultABV, abv > 0 { return abv }
        switch option.name {
        case "Wine": return 12
        case "Liquor": return 40
        case "Cocktail": return 15
        default: return 4.5
        }
    }

    public static func abvRange(for option: DrinkOption) -> ClosedRange<Double> {
        switch option.name {
        case "Beer": return 0...10
        case "Wine": return 5...18
        case "Liquor": return 30...55
        case "Cocktail": return 5...35
        default:
            let abv = defaultABV(for: option)
            let span = max(abv * 0.5, 2)
            return max(0, roundToTenth(abv - span))...min(100, roundToTenth(abv + span))
        }
    }

    public static func pureAlcohol(volume: Double, abv: Double) -> Double {
        volume > 0 && abv > 0 ? roundToTenth(volume * abv / 100) : 0
    }

    /// Milligrams of caffeine or millilitres of pure alcohol in a serving.
    public static func amount(
        of option: DrinkOption, serving: Serving, habit: Habit, region: DrinkRegion, abv: Double? = nil
    ) -> Double {
        if habit.isAlcohol {
            return pureAlcohol(volume: serving.volumeMl, abv: abv ?? defaultABV(for: option))
        }
        if option.basis == .servings || serving.kind == DrinkOption.Basis.servings.rawValue {
            return roundToTenth((serving.servingCount ?? serving.volumeMl) / option.referenceServings * option.drugAmount)
        }
        guard let reference = option.referenceVolume(habit: habit, region: region) else { return roundToTenth(option.drugAmount) }
        return roundToTenth(serving.volumeMl / reference * option.drugAmount)
    }

    /// Builds the row to store for one drink.
    public static func event(
        id: UUID = UUID(), option: DrinkOption, serving: Serving, habit: Habit, region: DrinkRegion,
        time: Date, abv: Double? = nil
    ) -> DrinkEvent {
        let strength = habit.isAlcohol ? abv ?? defaultABV(for: option) : nil
        let byCount = !habit.isAlcohol && (option.basis == .servings || serving.kind == DrinkOption.Basis.servings.rawValue)
        let volume = byCount || serving.volumeMl <= 0 ? nil : serving.volumeMl
        return DrinkEvent(
            id: id,
            habitID: habit.id,
            time: time,
            amount: amount(of: option, serving: serving, habit: habit, region: region, abv: strength),
            drinkType: option.id.uuidString.lowercased(),
            volume: volume,
            basis: byCount ? .servings : .volume,
            volumeML: volume,
            servingCount: byCount ? serving.servingCount ?? serving.volumeMl : nil,
            servingID: serving.id == Serving.customID ? nil : serving.id,
            abv: strength
        )
    }
}

extension Serving {
    public static let customID = "custom"
}

extension DrinkOption {
    /// How the drink's amount scales. Older rows do not say, so it is read from the unit.
    public var basis: Basis {
        if let storedBasis { return storedBasis }
        let unit = (servingUnit ?? "").lowercased().filter { !$0.isWhitespace }
        return ["", "ml", "floz", "ounces", "oz"].contains(unit) ? .volume : .servings
    }

    var referenceServings: Double {
        for value in [referenceServingCount, defaultVolume] {
            if let value, value > 0 { return value }
        }
        return 1
    }

    func referenceVolume(habit: Habit, region: DrinkRegion) -> Double? {
        guard basis == .volume else { return nil }
        for value in [referenceVolumeML, defaultVolume] {
            if let value, value > 0 { return value }
        }
        return Drinks.regionVolume(name, alcohol: habit.isAlcohol, region: region)
    }
}

extension Drinks {
    /// The volume that a built-in drink's `drug_amount` refers to.
    static func regionVolume(_ name: String, alcohol: Bool, region: DrinkRegion) -> Double? {
        let us = region == .us
        switch (alcohol, name) {
        case (false, "Espresso"): return us ? 44 : 30
        case (false, "Drip Coffee"), (false, "Instant Coffee"), (false, "Black Tea"), (false, "Green Tea"): return us ? 237 : 250
        case (false, "Energy Drink"): return us ? 473 : 500
        case (false, "Cola"), (false, "Soft Drink"): return us ? 355 : 330
        case (true, "Beer"): return us ? 355 : region == .uk ? 568 : 330
        case (true, "Wine"): return us ? 148 : region == .uk ? 175 : 125
        case (true, "Liquor"): return us ? 44 : region == .uk ? 25 : 30
        case (true, "Cocktail"): return us ? 177 : region == .uk ? 200 : 150
        default: return nil
        }
    }
}
