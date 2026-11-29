import Foundation
import UserNotifications

/// Уведомления круиз-контроля о нехватке взвешиваний.
///
/// Оба ставятся заранее: предохранитель срабатывает по датам, а приложение в
/// это время могут не открывать вовсе. Даты считаются из уже сделанных
/// взвешиваний, поэтому после каждого нового переставляются.
nonisolated enum CruiseNotifications {
    static let silenceID = "cruise.silence"
    static let exitID = "cruise.exit"

    /// Сменился ли режим с тех пор, как напоминания переставляли в прошлый
    /// раз. Отвечает «да» один раз на каждую смену — в том числе на ту, что
    /// случилась, пока приложение было закрыто.
    static func takeModeChange(isActive: Bool, defaults: UserDefaults = .standard) -> Bool {
        let key = "cruise_reminders_applied"
        guard defaults.bool(forKey: key) != isActive else { return false }
        defaults.set(isActive, forKey: key)
        return true
    }

    struct Planned: Equatable, Sendable {
        let id: String
        let date: Date
    }

    /// Что и когда напомнить, если больше не взвешиваться.
    static func planned(cruise: CruiseState, daily: [Date: Double], now: Date,
                        at time: DateComponents, calendar: Calendar) -> [Planned] {
        guard let since = cruise.activeSince else { return [] }
        let silence = CruiseRules.silenceStart(daily, on: now, since: since, calendar: calendar)
            ?? CruiseRules.silenceForecast(daily, from: now, calendar: calendar)
        guard let exit = calendar.date(byAdding: .day, value: CruiseRules.silenceDays, to: silence)
        else { return [] }
        func at(_ day: Date) -> Date? {
            calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: day)
        }
        return [(silenceID, silence), (exitID, exit)].compactMap { id, day in
            guard let date = at(day), date > now else { return nil }
            return Planned(id: id, date: date)
        }
    }

    /// Снять прежние и поставить нынешние. Без разрешения на уведомления
    /// система их молча не примет — тогда остаётся сообщение внутри
    /// приложения.
    @MainActor
    static func reschedule(store: CalorieStore, center: UNUserNotificationCenter = .current()) {
        center.removePendingNotificationRequests(withIdentifiers: [silenceID, exitID])
        let calendar = Calendar.current
        let schedule = MealScheduleSettings.shared
        let time = calendar.dateComponents([.hour, .minute], from: schedule.today(schedule.weighIn))
        let plan = planned(cruise: store.cruise, daily: store.cruiseDailyWeights, now: Date(),
                           at: time, calendar: calendar)
        // День выключения известен, даже когда первое напоминание уже прошло.
        let exitDate = plan.first { $0.id == exitID }?.date
        for item in plan {
            let content = UNMutableNotificationContent()
            content.sound = .default
            if item.id == silenceID, let exitDate {
                content.title = String(localized: "Взвеситься бы сегодня")
                content.body = String(
                    format: String(localized: "Нужно 4 взвешивания за 2 недели, иначе %@ вернётся подсчёт."),
                    CruiseText.day(exitDate))
            } else {
                content.title = String(localized: "Подсчёт снова включён")
                content.body = String(localized: "Взвешиваний за две недели мало, и следить за весом не по чему. Записывай еду, как раньше. Режим можно включить снова после четырёх взвешиваний.")
            }
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: item.date)
            center.add(UNNotificationRequest(
                identifier: item.id, content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }
}
