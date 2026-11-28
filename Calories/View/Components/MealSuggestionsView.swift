import SwiftUI

/// Подсказки еды под черновиком приёма пищи: «Как обычно», пока приём пуст,
/// и «Обычно вместе», когда в нём что-то есть.
///
/// Вынесен из AddEntryView: не зависит от состояния экрана, кроме черновика
/// и выбранных продуктов.
struct MealSuggestionsView: View {
    let store: CalorieStore
    @Binding var draftItems: [MealItem]
    /// Кладёт продукты в черновик — для «как обычно» и подбора к остатку.
    var onAdd: ([MealItem]) -> Void
    /// Открывает экран порции для пары «обычно вместе».
    var onOpenPair: (MealPairs.Suggestion) -> Void
    /// Прокрутить список наверх после добавления.
    var onScrollToTop: () -> Void

    /// Посчитанное по дневнику — один раз, пока не изменилось то, от чего оно зависит.
    /// Экран перерисовывается от каждого касания, а полгода записей от этого не меняются.
    @State private var memo = Memo()

    /// Приёмы, которые человек собирает снова и снова, — целиком.
    private var usual: [UsualMeal.Suggestion] {
        let period = nextMealPeriod ?? MealPeriod.period(for: Date())
        return memo.usual(key: "\(period)|\(store.entries.count)|\(store.dishes.count)") {
            store.usualMeals(period: period)
        }
    }

    /// Что человек обычно кладёт вместе с тем, что уже в приёме.
    private var pairs: [MealPairs.Suggestion] {
        let draft = draftItems.map(\.name)
        return memo.pairs(key: "\(draft.joined(separator: "\u{1F}"))|\(store.entries.count)") {
            store.pairSuggestions(draft: draft)
        }
    }

    /// Коробкой-классом: пишется из отрисовки, а состоянием быть не должна.
    private final class Memo {
        private var usualCache: (key: String, value: [UsualMeal.Suggestion])?
        private var pairsCache: (key: String, value: [MealPairs.Suggestion])?

        func usual(key: String, _ make: () -> [UsualMeal.Suggestion]) -> [UsualMeal.Suggestion] {
            if let usualCache, usualCache.key == key { return usualCache.value }
            let value = make()
            usualCache = (key, value)
            return value
        }

        func pairs(key: String, _ make: () -> [MealPairs.Suggestion]) -> [MealPairs.Suggestion] {
            if let pairsCache, pairsCache.key == key { return pairsCache.value }
            let value = make()
            pairsCache = (key, value)
            return value
        }
    }

    /// Какой приём сейчас ближайший — его именем и подписаны подсказки.
    private var nextMealPeriod: MealPeriod? {
        guard MealScheduleSettings.shared.isEnabled else { return nil }
        return MealSchedule.nextSlot(store.todaySlots)?.period
    }

    /// Стоит ли сказать, что в приёме мясное с молочным.
    private var showsMixingWarning: Bool {
        let settings = KosherSettings.shared
        guard settings.isEnabled, settings.warnsMixing else { return false }
        return store.isKosherMixed(draft: draftItems)
    }

    var body: some View {
        // Подбора к остатку приёма («Полдник: 162 ккал») здесь больше нет.
        // Он показывался, только когда в приёме уже что-то есть, — и ровно
        // тогда спорил с «Обычно вместе»: два списка догадок о том, что
        // доложить, а нужен один, построенный на том, что уже в тарелке.
        // Пока приём пуст — целиком из «как обычно».
        if draftItems.isEmpty, !usual.isEmpty {
            Section {
                ForEach(usual) { item in
                    usualRow(item)
                        .contentShape(Rectangle())
                        .onTapGesture { addUsual(item) }
                        // «Как обычно, только больше» — по долгому нажатию:
                        // еда вне дома, где порция другая, а состав тот же.
                        .contextMenu {
                            ForEach(EntryComponent.usualMultipliers, id: \.self) { factor in
                                Button {
                                    addUsual(item, times: factor)
                                } label: {
                                    Text(verbatim: String(format: String(localized: "Как обычно %@"),
                                                          EntryComponent.multiplierTitle(factor)))
                                }
                            }
                        }
                }
            } header: {
                Text("Как обычно").listSectionTitle()
            }
        }

        // Обычно вместе — только если в приёме уже что-то есть.
        if !draftItems.isEmpty, !pairs.isEmpty {
            Section {
                ForEach(pairs) { item in
                    pairRow(item)
                        .contentShape(Rectangle())
                        .onTapGesture { openPair(item) }
                }
            } header: {
                Text("Обычно вместе").listSectionTitle()
            }
        }

        // Предупреждение о смешивании мясного с молочным.
        if showsMixingWarning {
            Label("Мясное с молочным в одной тарелке", systemImage: "exclamationmark.triangle")
                .font(.app(.caption))
                .foregroundStyle(.orange)
                .padding(.vertical, 2)
                .accessibilityIdentifier("kosherMixing")
        }
    }

    /// Кладёт в черновик то, что обычно идёт вместе.
    private func addUsual(_ item: UsualMeal.Suggestion, times factor: Double = 1) {
        draftItems.append(contentsOf: item.parts.map { $0.times(factor) }.map {
            MealItem(name: $0.name, calories: $0.calories,
                     macros: Macros(protein: $0.protein, fat: $0.fat, carbs: $0.carbs),
                     grams: $0.grams, pieces: $0.pieces)
        })
        onScrollToTop()
    }

    /// Строка «как обычно»: состав перечислен, цена — общая.
    /// Каждая часть приёма красится в цвет своего доминирующего макроса.
    private func usualRow(_ item: UsualMeal.Suggestion) -> some View {
        FoodRow(name: item.parts.map(\.name).joined(separator: ", "),
                calories: item.calories,
                portion: String(format: String(localized: "%lld позиции"), item.parts.count),
                macros: item.macros,
                detail: String(format: String(localized: "%lld раз"), item.times),
                micros: store.notableMicronutrients(forParts: item.parts.map { ($0.name, $0.grams) }),
                offersVitamins: store.offersVitamins(named: item.parts.map(\.name)),
                parts: item.parts.map {
                    .init(name: $0.name,
                          macros: Macros(protein: $0.protein, fat: $0.fat, carbs: $0.carbs),
                          grams: $0.grams,
                          traits: store.foodNamed($0.name)?.traits ?? [])
                })
    }

    /// Открывает подсказку экраном порции — тем же, каким открывается любой
    /// продукт.
    private func openPair(_ item: MealPairs.Suggestion) {
        onOpenPair(item)
    }

    /// Строка «обычно вместе» — та же FoodRow, что и везде.
    private func pairRow(_ item: MealPairs.Suggestion) -> some View {
        let grams = item.grams ?? 100
        return FoodRow(
            name: item.name,
            calories: item.calories,
            portion: String(format: "%.0f \(String(localized: "г"))", grams),
            macros: item.macros,
            micros: store.notableMicronutrients(forFoodNamed: item.name, grams: grams),
            traits: store.foodNamed(item.name)?.traits ?? []
        )
    }


}
