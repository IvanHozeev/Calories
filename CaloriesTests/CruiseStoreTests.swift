import Testing
import Foundation
import SwiftData
@testable import Calories

/// Режим в хранилище: включение, предохранитель, подписка и резервная копия.
@MainActor
@Suite(.serialized)
struct CruiseStoreTests {
    private let container: ModelContainer
    private let defaults = TestDefaults.make()
    private let store: CalorieStore
    private let calendar = Calendar.current

    init() throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
            BodyMeasurement.self, FastDay.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        store = CalorieStore(context: container.mainContext, defaults: defaults, groupDefaults: nil)
        store.isPremium = true
    }
    private func ago(_ days: Int) -> Date {
        calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: Date()))!.addingTimeInterval(8 * 3600)
    }
    private func weigh(_ kg: Double, _ days: [Int]) { for d in days { store.addWeight(kg, date: ago(d)) } }
    private func start() { weigh(80, [20, 9, 6, 3, 0]); #expect(store.startCruise()) }

    @Test func startingRemembersTheMedian() {
        start()
        #expect(store.isCruising)
        #expect(store.cruise.anchor?.weightKg == 80)
    }
    @Test func summaryCarriesTheProteinTarget() {
        start()
        #expect(store.cruiseSummary != nil)
        #expect(store.cruiseSummary?.proteinTarget == nil)        // профиля нет
        store.updateProfile(UserProfile(weightKg: 80, heightCm: 180, age: 30, sex: .male,
                                        activityLevel: .moderate, goal: .maintenance, proteinPerKg: 2.0),
                            syncDailyGoal: false)
        #expect(store.cruiseSummary?.proteinTarget == 160)
    }
    @Test func driftTurnsItOffWithAMessage() {
        start()
        weigh(84, [2, 1]); #expect(store.isCruising)              // медиана ещё 80
        store.addWeight(84, date: ago(5)); store.addWeight(84, date: ago(4))
        #expect(!store.isCruising)
        #expect(store.cruise.pendingExit?.reason == .drift)
        #expect(store.cruise.anchor?.weightKg == 80)              // опора осталась
        #expect(store.cruiseBlocker() == .outsideCorridor(low: 78.5, high: 81.5))
    }
    @Test func offAndOnTheSameDayLeavesNoPeriod() {               // 19
        start(); store.stopCruise()
        #expect(store.cruise.periods.isEmpty)
        #expect(!store.isCruiseDay(Date()))
        #expect(store.cruise.pendingExit == nil)
        #expect(store.cruise.anchor != nil)
    }
    @Test func aPlanOfCutEndsItAndForgetsTheAnchor() {
        start()
        store.startPlan(Plan(startDate: Date(), startWeightKg: 80,
                             phases: [PlanPhase(intent: .cut, durationWeeks: 8, weeklyRatePercent: 0.5)]))
        #expect(!store.isCruising)
        #expect(store.cruise.pendingExit?.reason == .goalChanged)
        #expect(store.cruise.anchor == nil)
    }
    @Test func longAbsenceGivesOneExit() {
        start()
        let later = calendar.date(byAdding: .day, value: 60, to: Date())!
        store.evaluateCruise(now: later); store.evaluateCruise(now: later)
        #expect(store.cruise.periods.count == 1)
        #expect(store.cruise.pendingExit?.reason == .noWeighIns)
    }
    @Test func bundlePremiumIsReadBeforeJudgingSubscription() {
        let group = TestDefaults.make()
        group.set(true, forKey: "gym_is_bundle")
        let own = TestDefaults.make()                     // своей покупки нет
        let first = CalorieStore(context: container.mainContext, defaults: own, groupDefaults: group)
        first.refreshSharedEntitlements()
        for d in [20, 9, 6, 3, 0] { first.addWeight(80, date: ago(d)) }
        #expect(first.startCruise())

        let second = CalorieStore(context: container.mainContext, defaults: own, groupDefaults: group)
        #expect(second.isCruising)                        // права ещё не прочитаны
        second.refreshSharedEntitlements()
        #expect(second.isCruising)
        group.set(false, forKey: "gym_is_bundle")
        second.refreshSharedEntitlements()
        #expect(second.cruise.pendingExit?.reason == .subscription)
    }
    /// Пока права пары не прочитаны, приложение считает себя бесплатным и
    /// берёт цель из профиля. Режим из-за этого выключаться не должен.
    @Test func bundleUserWithACutProfileSurvivesLaunch() {
        let group = TestDefaults.make()
        group.set(true, forKey: "gym_is_bundle")
        let own = TestDefaults.make()
        let first = CalorieStore(context: container.mainContext, defaults: own, groupDefaults: group)
        first.refreshSharedEntitlements()
        for d in [20, 9, 6, 3, 0] { first.addWeight(80, date: ago(d)) }
        #expect(first.startCruise())
        first.updateProfile(UserProfile(weightKg: 80, heightCm: 180, age: 30, sex: .male,
                                        activityLevel: .moderate, goal: .fatLoss, proteinPerKg: 2.0),
                            syncDailyGoal: false)
        #expect(first.isCruising)

        let second = CalorieStore(context: container.mainContext, defaults: own, groupDefaults: group)
        #expect(second.isCruising)
        second.refreshSharedEntitlements()
        #expect(second.isCruising)
    }

    /// Права пропали, пока приложение было закрыто: сосед ни разу не отвечал
    /// «да» в этом запуске, а проверить всё равно надо.
    @Test func premiumLostBetweenLaunchesIsNoticed() {
        let group = TestDefaults.make()
        group.set(true, forKey: "gym_is_bundle")
        let own = TestDefaults.make()
        let first = CalorieStore(context: container.mainContext, defaults: own, groupDefaults: group)
        first.refreshSharedEntitlements()
        for d in [20, 9, 6, 3, 0] { first.addWeight(80, date: ago(d)) }
        #expect(first.startCruise())

        group.set(false, forKey: "gym_is_bundle")
        let second = CalorieStore(context: container.mainContext, defaults: own, groupDefaults: group)
        second.refreshSharedEntitlements()
        #expect(second.cruise.pendingExit?.reason == .subscription)
    }

    @Test func backupKeepsTheMode() {                             // 17
        start()
        let backup = store.makeBackup()
        store.stopCruise()
        store.restore(from: backup)
        #expect(store.cruise == backup.cruise)
    }
    @Test func oldBackupMeansNoMode() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(store.makeBackup())) as! [String: Any]
        json.removeValue(forKey: "cruise")
        let old = try JSONDecoder().decode(CaloriesBackup.self, from: JSONSerialization.data(withJSONObject: json))
        start()
        store.restore(from: old)
        #expect(!store.isCruising)
    }
}
