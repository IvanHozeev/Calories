import Testing
import Foundation
@testable import Calories

/// Напоминания режима: о нехватке взвешиваний вместо приёмов пищи.
@MainActor
@Suite struct CruiseNotificationTests {
    private let calendar = Calendar.current
    private func day(_ n: Int, _ hour: Int = 0) -> Date {
        let first = calendar.date(from: DateComponents(year: 2027, month: 3, day: 1))!
        let date = calendar.date(byAdding: .day, value: n - 1, to: first)!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date)!
    }
    private var weights: [Date: Double] {
        Dictionary(uniqueKeysWithValues: [1, 4, 8, 11].map { (day($0), 80.0) })
    }
    private var active: CruiseState {
        var state = CruiseState()
        state.periods = [.init(start: day(14), end: nil)]
        return state
    }
    private func planned(_ state: CruiseState, now: Date) -> [CruiseNotifications.Planned] {
        CruiseNotifications.planned(cruise: state, daily: weights, now: now,
                                    at: DateComponents(hour: 9, minute: 0), calendar: calendar)
    }

    @Test func bothRemindersAreSetAhead() {
        #expect(planned(active, now: day(14, 12)) == [
            .init(id: "cruise.silence", date: day(15, 9)),
            .init(id: "cruise.exit", date: day(22, 9)),
        ])
    }

    @Test func aPassedReminderIsNotSetAgain() {
        #expect(planned(active, now: day(16, 12)) == [.init(id: "cruise.exit", date: day(22, 9))])
    }

    @Test func nothingWhenTheModeIsOff() {
        #expect(planned(CruiseState(), now: day(14, 12)).isEmpty)
    }

    /// Режим мог выключиться, пока приложение было закрыто, — тогда
    /// напоминания возвращаются при запуске, а в обычный запуск их не трогают.
    @Test func remindersAreMovedOnlyWhenTheModeChanged() {
        let defaults = TestDefaults.make()
        #expect(!CruiseNotifications.takeModeChange(isActive: false, defaults: defaults))
        #expect(CruiseNotifications.takeModeChange(isActive: true, defaults: defaults))
        #expect(!CruiseNotifications.takeModeChange(isActive: true, defaults: defaults))
        #expect(CruiseNotifications.takeModeChange(isActive: false, defaults: defaults))
    }

    @Test func foodRemindersAreSilentWhileCruising() {
        let defaults = TestDefaults.make()
        defaults.set(true, forKey: "reminders_app_enabled")
        for id in ["breakfast", "lunch", "dinner"] { defaults.set(true, forKey: "reminder_\(id)_on") }
        #expect(ReminderStore(defaults: defaults).scheduledReminders.map(\.id)
                == ["breakfast", "lunch", "dinner"])
        active.save(to: defaults)
        #expect(ReminderStore(defaults: defaults).scheduledReminders.isEmpty)
    }
}
