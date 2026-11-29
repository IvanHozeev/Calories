import Foundation
import UserNotifications
import Observation

struct ReminderItem: Identifiable {
    let id: String
    let title: String
    let notificationBody: String
    var isEnabled: Bool
    var time: Date
}

@Observable
@MainActor
final class ReminderStore {
    var reminders: [ReminderItem]
    var authStatus: UNAuthorizationStatus = .notDetermined
    /// Текст последней ошибки запроса разрешения. Раньше ошибка глоталась пустым catch,
    /// и тумблер просто не срабатывал — без единого намёка, почему.
    var authError: String?
    var appEnabled: Bool {
        didSet { defaults.set(appEnabled, forKey: "reminders_app_enabled") }
    }

    private let center = UNUserNotificationCenter.current()
    /// См. комментарий в CalorieStore: тесты живут в процессе приложения, `.standard` там боевой.
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appEnabled = defaults.object(forKey: "reminders_app_enabled") as? Bool ?? false
        reminders = [
            ReminderItem(
                id: "breakfast",
                title: "Завтрак",
                notificationBody: "Не забудь записать завтрак 🌅",
                isEnabled: defaults.bool(forKey: "reminder_breakfast_on"),
                time: Self.loadTime(from: defaults, key: "reminder_breakfast_time", hour: 8, minute: 0)
            ),
            ReminderItem(
                id: "lunch",
                title: "Обед",
                notificationBody: "Время занести обед 🍽️",
                isEnabled: defaults.bool(forKey: "reminder_lunch_on"),
                time: Self.loadTime(from: defaults, key: "reminder_lunch_time", hour: 13, minute: 0)
            ),
            ReminderItem(
                id: "dinner",
                title: "Ужин",
                notificationBody: "Не забудь внести ужин и закрыть день 🌙",
                isEnabled: defaults.bool(forKey: "reminder_dinner_on"),
                time: Self.loadTime(from: defaults, key: "reminder_dinner_time", hour: 19, minute: 0)
            ),
        ]
        Task { await refreshAuthStatus() }
    }

    private static func loadTime(from defaults: UserDefaults, key: String, hour: Int, minute: Int) -> Date {
        if let interval = defaults.object(forKey: key) as? TimeInterval {
            return Date(timeIntervalSince1970: interval)
        }
        var comps = DateComponents()
        comps.hour = hour
        comps.minute = minute
        return Calendar.current.date(from: comps) ?? Date()
    }

    func enableNotifications() async {
        switch authStatus {
        case .notDetermined:
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .sound])
                authStatus = granted ? .authorized : .denied
                if granted {
                    appEnabled = true
                    rescheduleAll()
                }
            } catch {
                authError = error.localizedDescription
            }
        case .authorized:
            appEnabled = true
            rescheduleAll()
        default:
            break
        }
    }

    func disableNotifications() {
        appEnabled = false
        center.removePendingNotificationRequests(withIdentifiers: reminders.map(\.id))
    }

    func refreshAuthStatus() async {
        let settings = await center.notificationSettings()
        authStatus = settings.authorizationStatus
    }

    func saveAndReschedule() {
        for reminder in reminders {
            defaults.set(reminder.isEnabled, forKey: "reminder_\(reminder.id)_on")
            defaults.set(reminder.time.timeIntervalSince1970, forKey: "reminder_\(reminder.id)_time")
        }
        rescheduleAll()
    }

    /// Что из напоминаний должно стоять сейчас. Во время круиз-контроля —
    /// ничего: все три зовут записать еду.
    var scheduledReminders: [ReminderItem] {
        guard appEnabled, !CruiseState.load(from: defaults).isActive else { return [] }
        return reminders.filter(\.isEnabled)
    }

    func rescheduleAll() {
        center.removePendingNotificationRequests(withIdentifiers: reminders.map(\.id))
        for reminder in scheduledReminders {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.notificationBody
            content.sound = .default
            let comps = Calendar.current.dateComponents([.hour, .minute], from: reminder.time)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
            center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
        }
    }
}
