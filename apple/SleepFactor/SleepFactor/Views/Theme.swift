import SleepFactorKit
import SwiftUI

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    static let brand = Color(light: 0x2469B2, dark: 0x7FB2EA)
    static let page = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let helps = Color(light: 0x0B7A55, dark: 0x4ADE9F)
    static let hurts = Color(light: 0xB4501E, dark: 0xFB9A6A)
}

extension SleepStage {
    var color: Color {
        switch self {
        case .deep: Color(light: 0x2456A6, dark: 0x2F6BD0)
        case .light: Color(light: 0x3E9BE0, dark: 0x3FA6E0)
        case .rem: Color(light: 0x8E44C8, dark: 0xB05FDC)
        case .awake: Color(light: 0xCF6A12, dark: 0xD97B2E)
        }
    }

    var label: String {
        switch self {
        case .deep: "Deep"
        case .light: "Light"
        case .rem: "REM"
        case .awake: "Awake"
        }
    }

    static let chartOrder: [SleepStage] = [.awake, .rem, .light, .deep]
}

extension Insight.Effect {
    var color: Color {
        switch self {
        case .helps: .helps
        case .hurts: .hurts
        case .unclear: .secondary
        }
    }

    var symbol: String {
        switch self {
        case .helps: "arrow.up.heart"
        case .hurts: "exclamationmark.triangle"
        case .unclear: "questionmark.circle"
        }
    }

    var label: String {
        switch self {
        case .helps: "Goes with better sleep"
        case .hurts: "Goes with worse sleep"
        case .unclear: "Unclear"
        }
    }
}

extension Habit {
    var symbol: String {
        if isAlcohol { return "wineglass" }
        if isCaffeine { return "cup.and.saucer" }
        switch HealthMetric(rawValue: name) {
        case .steps: return "figure.walk"
        case .activeEnergy: return "flame"
        case .exercise: return "figure.run"
        case .restingHeartRate: return "heart"
        case .daylight: return "sun.max"
        case nil: break
        }
        switch kind {
        case .yesNo: return "checkmark.circle"
        case .number: return "number"
        case .time: return "clock"
        case .drinks: return "cup.and.saucer"
        case .text: return "text.alignleft"
        }
    }

    /// Shown after an amount. Alcohol is stored as millilitres of pure alcohol.
    var levelUnit: String { isAlcohol ? "ml pure alcohol" : unit ?? "mg" }
}

extension DrinkOption {
    var symbol: String {
        switch icon {
        case "leaf": "leaf"
        case "flash": "bolt"
        case "beer": "mug"
        case "wine": "wineglass"
        case "flask": "flask"
        case "water": "takeoutbag.and.cup.and.straw"
        default: "cup.and.saucer"
        }
    }
}

extension Day {
    /// "Today", "Yesterday" or "Tue 4 Mar", in the person's own language and order.
    func title(today: Day) -> String {
        if self == today { return "Today" }
        if self == today.previous { return "Yesterday" }
        return time(hour: 12, minute: 0).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    var noon: Date { time(hour: 12, minute: 0) }
}

extension Date {
    var clock: String { formatted(date: .omitted, time: .shortened) }
}

/// A rounded panel with an optional heading.
struct Card<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title { Text(title).font(.headline) }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.card, in: .rect(cornerRadius: 20))
    }
}

/// Shows minutes as "7h 24m".
struct MinutesText: View {
    let minutes: Int?

    var body: some View {
        Text(minutes.map { Insight.minutes(Double($0)) } ?? "–").monospacedDigit()
    }
}

struct ProfileButton: ViewModifier {
    @State private var isOpen = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "person.crop.circle") { isOpen = true }
                }
            }
            .sheet(isPresented: $isOpen) { SettingsView() }
    }
}
