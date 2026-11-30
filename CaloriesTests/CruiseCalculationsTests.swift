import Testing
import Foundation
import SwiftData
@testable import Calories

/// Дни режима не участвуют ни в одном расчёте по дневнику, но записи в них
/// видны.
@MainActor
@Suite(.serialized)
struct CruiseCalculationsTests {
    private let container: ModelContainer
    private let store: CalorieStore
    private let calendar = Calendar.current

    init() throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
            BodyMeasurement.self, FastDay.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        store = CalorieStore(context: container.mainContext, defaults: TestDefaults.make(), groupDefaults: nil)
        store.isPremium = true
    }

    private func ago(_ days: Int) -> Date {
        calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: Date()))!.addingTimeInterval(8 * 3600)
    }
    private func weigh(_ kg: Double, _ days: [Int]) { for d in days { store.addWeight(kg, date: ago(d)) } }

    private func cruise(from: Int, to: Int) {
        store.cruise.periods = [.init(start: calendar.startOfDay(for: ago(from)), end: calendar.startOfDay(for: ago(to)))]
        store.rebuildCaches()
    }
    private func eat(_ kcal: Int, _ day: Int) {
        store.add(name: "Еда", calories: kcal, macros: .zero, grams: 300, date: ago(day))
    }

    @Test func streakCrossesTheCruise() {                    // 11
        for d in 16...20 { eat(1800, d) }
        eat(1800, 0)
        cruise(from: 15, to: 1)
        #expect(store.streak == 6)
        #expect(store.bestStreak == 6)
        #expect(store.loggingStreak == 6)
    }
    @Test func calorieBankSkipsCruiseDays() {                // 12
        let today = calendar.startOfDay(for: Date())
        let back = (calendar.component(.weekday, from: today) - calendar.firstWeekday + 7) % 7
        let weekStart = calendar.date(byAdding: .day, value: -back - 7, to: today)!
        func at(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: weekStart)! }
        store.add(name: "Еда", calories: 300, macros: .zero, grams: 100, date: at(0).addingTimeInterval(43_200))
        store.cruise.periods = [.init(start: at(0), end: at(2))]
        store.rebuildCaches()
        #expect(store.adaptedGoal(for: at(3)) == store.effectiveGoal(for: at(3)))
    }
    @Test func expenditureFreezes() {                        // 13
        for d in 1...14 { eat(2500, d) }
        weigh(80, [20, 12, 9, 6, 3, 0]); #expect(store.startCruise())
        let frozen = store.smoothedTDEE
        #expect(frozen != nil)
        weigh(81, [2, 1])
        #expect(store.smoothedTDEE == frozen)
        #expect(store.computeAdaptiveTDEE() == nil)
    }
    /// Замерший расход остаётся измеренным и на экранах: иначе профиль
    /// показывал бы формулу, а норма считалась бы по факту.
    @Test func frozenExpenditureStillReadsAsMeasured() {
        for d in 1...14 { eat(2500, d) }
        weigh(80, [20, 12, 9, 6, 3, 0]); #expect(store.startCruise())
        #expect(store.hasMeasuredExpenditure)
        #expect(store.stallInput().usesMeasuredTDEE)
        // Режим кончился вчера, свежей недели записей ещё нет.
        cruise(from: 12, to: 1)
        #expect(store.computeAdaptiveTDEE() == nil)
        #expect(store.hasMeasuredExpenditure)
        #expect(store.stallInput().usesMeasuredTDEE)
    }
    /// Без круиз-контроля всё как было: нет свежей оценки — нет и «по факту».
    @Test func withoutTheCruiseAnOldEstimateIsNotCalledMeasured() {
        for d in 1...14 { eat(2500, d) }
        weigh(80, [20, 12, 9, 6, 3, 0])
        #expect(store.hasMeasuredExpenditure)
        for entry in store.weightEntries { store.deleteWeight(entry) }
        #expect(store.smoothedTDEE != nil)
        #expect(!store.hasMeasuredExpenditure)
    }
    @Test func expenditureRestartsAfterTheCruise() {
        for d in 3...20 { eat(2500, d) }
        cruise(from: 2, to: 1)
        #expect(store.adaptiveDays().allSatisfy { $0.date > calendar.startOfDay(for: ago(1)) })
    }
    @Test func reviewsIgnoreCruiseDays() {
        for d in 1...7 { eat(1000, d) }
        cruise(from: 7, to: 1)
        #expect(store.weekReviewInput().loggedDays == 0)
        #expect(store.stallInput().loggedDays == 0)
        #expect(store.intakeSummary(from: ago(7), to: ago(1)) == nil)
        #expect(store.goalHistory(days: 8).filter(\.isCruise).count == 7)
    }

    @Test func proteinStreakCrossesTheCruise() {
        store.updateProfile(UserProfile(weightKg: 80, heightCm: 180, age: 30, sex: .male,
                                        activityLevel: .moderate, goal: .maintenance, proteinPerKg: 2.0),
                            syncDailyGoal: false)
        for d in [0, 16, 17] {
            store.add(name: "Еда", calories: 1800, macros: Macros(protein: 200, fat: 60, carbs: 100),
                      grams: 300, date: ago(d))
        }
        cruise(from: 15, to: 1)
        #expect(store.proteinStreak == 3)
    }
    @Test func habitsAndWeekBarsIgnoreCruiseDays() {
        store.updateProfile(UserProfile(weightKg: 80, heightCm: 180, age: 30, sex: .male,
                                        activityLevel: .moderate, goal: .maintenance, proteinPerKg: 2.0),
                            syncDailyGoal: false)
        for d in 1...6 { eat(1800, d) }
        cruise(from: 6, to: 1)
        let schedule = MealScheduleSettings(defaults: TestDefaults.make())
        schedule.isEnabled = true
        #expect(store.adherenceDays(schedule: schedule).isEmpty)
        #expect(store.macroWeek.allSatisfy { !$0.hasEntries })
        #expect(store.lastSevenDays.filter(\.isCruise).count == 6)
        #expect(store.summary(for: ago(1)).isCruise)
        #expect(store.summary(for: ago(1)).entries.count == 1)
    }
}
