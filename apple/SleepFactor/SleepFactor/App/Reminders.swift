import SleepFactorKit
import UserNotifications

/// Two optional daily reminders, scheduled on the phone itself.
enum Reminders {
    private static let evening = "evening"
    private static let morning = "morning"

    static func askPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func schedule(evening eveningTime: ClockTime?, morning morningTime: ClockTime?) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [evening, morning])
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        if let eveningTime {
            await add(evening, at: eveningTime, title: "How was today?", body: "Log your habits while you remember them.")
        }
        if let morningTime {
            await add(morning, at: morningTime, title: "Good morning", body: "How did you sleep?")
        }
    }

    private static func add(_ id: String, at time: ClockTime, title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: DateComponents(hour: time.hour, minute: time.minute), repeats: true)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
