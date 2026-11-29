import Testing
import Foundation
import SwiftData
@testable import Calories

/// Что видят виджеты и GymLogger, пока еду не записывают.
@MainActor
@Suite(.serialized)
struct CruiseSharedTests {
    private let container: ModelContainer
    private let group = TestDefaults.make()
    private let store: CalorieStore
    private let calendar = Calendar.current

    private let dayKeys = ["shared_balance_today", "widget_goal_today",
                           "last_meal_at", "last_meal_calories"]

    init() throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
            BodyMeasurement.self, FastDay.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        store = CalorieStore(context: container.mainContext, defaults: TestDefaults.make(),
                             groupDefaults: group)
        store.isPremium = true
        store.add(name: "Еда", calories: 500, macros: .zero, grams: 200, date: Date())
        for back in [20, 9, 6, 3, 0] {
            let date = calendar.date(byAdding: .day, value: -back,
                                     to: calendar.startOfDay(for: Date()))!
            store.addWeight(80, date: date.addingTimeInterval(8 * 3600))
        }
    }

    /// Пустой дневник не должен читаться соседом как голодный день.
    @Test func cruisingHidesTheDayAndShowsTheCorridor() {
        #expect(CruiseSnapshot.read(group) == nil)
        #expect(group.object(forKey: "shared_balance_today") != nil)
        // Запись только что — с ней перерыв в две недели уже не нужен.
        store.cruise.periods = [.init(start: calendar.startOfDay(for: Date()), end: nil)]
        store.cruise.anchor = .init(weightKg: 80, maintenanceStart: nil)
        store.rebuildCaches()

        let snapshot = CruiseSnapshot.read(group)
        #expect(snapshot?.anchorKg == 80)
        #expect(snapshot?.shownKg == 80)
        #expect(snapshot?.position == 0.5)
        #expect(snapshot?.isStale(at: Date()) == false)
        for key in dayKeys + ["widget_meals"] {
            #expect(group.object(forKey: key) == nil, "Остался ключ \(key)")
        }
    }

    @Test func leavingTheModeBringsTheDayBack() {
        store.cruise.periods = [.init(start: calendar.startOfDay(for: Date()), end: nil)]
        store.cruise.anchor = .init(weightKg: 80, maintenanceStart: nil)
        store.rebuildCaches()
        store.stopCruise()

        #expect(CruiseSnapshot.read(group) == nil)
        for key in dayKeys {
            #expect(group.object(forKey: key) != nil, "Не вернулся ключ \(key)")
        }
    }

    /// Приложение могли не открывать: виджет сам сереет, когда взвешиваний
    /// перестаёт хватать.
    @Test func theSnapshotGoesStaleOnItsOwn() {
        store.cruise.periods = [.init(start: calendar.startOfDay(for: Date()), end: nil)]
        store.cruise.anchor = .init(weightKg: 80, maintenanceStart: nil)
        store.rebuildCaches()
        let later = calendar.date(byAdding: .day, value: 30, to: Date())!
        #expect(CruiseSnapshot.read(group)?.isStale(at: later) == true)
    }
}
