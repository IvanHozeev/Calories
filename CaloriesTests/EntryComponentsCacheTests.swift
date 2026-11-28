import Testing
import Foundation
@testable import Calories

/// Состав записи разбирается один раз, но не имеет права отставать от записанного.
@MainActor
struct EntryComponentsCacheTests {
    private func part(_ name: String) -> EntryComponent {
        EntryComponent(name: name, calories: 100, grams: 100)
    }

    @Test func compositionFollowsEveryWrite() {
        let entry = FoodEntry(name: "Rice", calories: 100, macros: .zero, grams: 100, date: Date(),
                              components: [part("Rice")])
        #expect(entry.components.map(\.name) == ["Rice"])
        entry.components = [part("Rice"), part("Egg")]
        #expect(entry.components.map(\.name) == ["Rice", "Egg"])
        entry.components = []
        #expect(entry.components.isEmpty)
    }

    @Test func rawDataWritesAreSeenToo() throws {
        // Копия из бэкапа пишет сразу байты, минуя сеттер.
        let entry = FoodEntry(name: "Rice", calories: 100, macros: .zero, grams: 100, date: Date(),
                              components: [part("Rice")])
        _ = entry.components
        entry.componentsData = try JSONEncoder().encode([part("Milk")])
        #expect(entry.components.map(\.name) == ["Milk"])
    }

    @Test func entriesDoNotShareCompositions() {
        let a = FoodEntry(name: "A", calories: 1, macros: .zero, grams: 1, date: Date(), components: [part("A")])
        let b = FoodEntry(name: "B", calories: 1, macros: .zero, grams: 1, date: Date(), components: [part("B")])
        #expect(a.components.map(\.name) == ["A"])
        #expect(b.components.map(\.name) == ["B"])
        #expect(a.components.map(\.name) == ["A"])
    }
}
