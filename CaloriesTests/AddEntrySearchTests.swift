import Testing
import SwiftData
import Foundation
@testable import Calories

/// Снимок результатов экрана добавления: всё, что показано по запросу, считается разом.
@MainActor
@Suite(.serialized)
struct AddEntrySearchTests {
    private let container: ModelContainer
    private let store: CalorieStore

    init() throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
                BodyMeasurement.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        store = CalorieStore(context: container.mainContext, defaults: TestDefaults.make(), groupDefaults: nil)
    }

    private func results(_ text: String) -> AddEntryView.SearchResults {
        AddEntryView.SearchResults.make(text: text, store: store) { [] }
    }

    @Test func anEmptyQueryComputesNothing() {
        var asked = false
        let empty = AddEntryView.SearchResults.make(text: "   ", store: store) { asked = true; return [] }
        #expect(!empty.isSearching)
        #expect(empty.topMatches.isEmpty && empty.builtInGroups.isEmpty && empty.quickAdds.isEmpty)
        // Сохранённые приёмы считаются по дневнику — без поиска их не спрашивают.
        #expect(!asked)
    }

    @Test func theAmountLeavesTheSearchTermAndFillsQuickAdds() {
        let found = results("milk 300")
        #expect(found.term == "milk")
        #expect(!found.quickAdds.isEmpty)
        #expect(found.quickAdds.allSatisfy { $0.grams == 300 })
    }

    @Test func whatStandsOnTopIsNotRepeatedBelow() {
        let found = results("milk")
        #expect(!found.topMatches.isEmpty)
        let top = Set(found.topMatches.map { $0.name.lowercased() })
        let below = found.builtInGroups.flatMap(\.foods).map { $0.name.lowercased() }
        #expect(below.allSatisfy { !top.contains($0) })
        // В базе при этом есть что искать: «ничего не найдено» не показывается.
        #expect(!found.builtInIsEmpty)
    }

    @Test func nonsenseFindsNothing() {
        let found = results("qqqqzzzz")
        #expect(found.isSearching)
        #expect(found.topMatches.isEmpty && found.builtInGroups.isEmpty)
        #expect(found.builtInIsEmpty)
    }
}
