import Foundation

/// Всё, что экран добавления показывает по запросу, — одним снимком.
///
/// Раньше список собирался в два приёма: на букву перестраивались секции по источникам, а
/// через 150 мс сверху вырастали «Быстрое добавление» и «Совпадения», и те же строки внизу
/// пропадали. Глаз видел два скачка на каждую паузу, а за одну отрисовку поиск по базе
/// запускался по нескольку раз. Теперь снимок считается один раз на букву, вместе с самой
/// буквой, и экран только рисует готовое: каждая строка сразу на своём месте.
extension AddEntryView {
    /// Строка «Совпадений»: продукт или блюдо.
    enum TopMatch: Identifiable {
        case food(FoodItem, savable: Bool)
        case dish(Dish)

        var id: String {
            switch self {
            case .food(let food, _): return "food-\(food.id.uuidString)"
            case .dish(let dish):    return "dish-\(dish.id.uuidString)"
            }
        }
        var name: String {
            switch self {
            case .food(let food, _): return food.name
            case .dish(let dish):    return dish.name
            }
        }
        var isDish: Bool { if case .dish = self { return true } else { return false } }
    }

    /// Продукт и порция, найденные из фразы целиком. Один тап — и позиция в
    /// приёме, без экрана порции: количество человек уже назвал.
    struct QuickAdd: Identifiable {
        let food: FoodItem
        let grams: Double
        /// По какому названию его искали — для идентификатора строки, когда
        /// в одной фразе несколько продуктов.
        let queryName: String
        /// Жирность из запроса — для лога выборов (ранкер на признаках).
        let percent: Double?

        var id: String { "\(food.id.uuidString)-\(queryName)" }
    }

    /// Сохранённый приём с запрошенными граммами по частям.
    struct UsualMatch: Identifiable {
        let usual: UsualMeal.Suggestion
        /// Запрошенные граммы по имени продукта из запроса. nil — оставить медианные из истории.
        let requestedGrams: [String: Double]?

        var id: String { usual.id }
    }

    /// Недавнее блюдо с запрошенными граммами.
    struct DishMatch: Identifiable {
        let dish: Dish
        /// Запрошенные граммы из поиска. nil — порция по умолчанию блюда.
        let requestedGrams: Double?

        var id: String { dish.id.uuidString }
    }

    struct CategoryGroup: Identifiable {
        let category: FoodCategory
        let foods: [FoodItem]

        var id: FoodCategory { category }
    }

    struct SearchResults {
        /// Что набрано, без пробелов по краям. Пусто — поиска нет, и остальное не считалось.
        var query = ""
        /// По чему ищем продукты: без количества из фразы.
        var term = ""
        /// Разобранная фраза.
        var items: [FoodQuery.Item] = []
        var quickAdds: [QuickAdd] = []
        var usualMatches: [UsualMatch] = []
        var dishMatches: [DishMatch] = []
        var topMatches: [TopMatch] = []
        var recentFoods: [FoodItem] = []
        var recentDishes: [Dish] = []
        var dishes: [Dish] = []
        var customGroups: [CategoryGroup] = []
        var builtInGroups: [CategoryGroup] = []
        /// В базе по запросу нет ничего — до того, как убрали показанное выше.
        var builtInIsEmpty = true

        var isSearching: Bool { !query.isEmpty }

        /// Позиции фразы, у которых названо количество: только они идут в быстрое добавление.
        var itemsWithQuantity: [FoodQuery.Item] {
            items.filter { $0.hasQuantity && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
        }

        /// - Parameter usualMeals: сохранённые приёмы за полгода. Замыканием: считаются по
        ///   дневнику, и экран держит их посчитанными один раз, а без поиска они не нужны.
        static func make(text: String, store: CalorieStore,
                         usualMeals: () -> [UsualMeal.Suggestion]) -> SearchResults {
            var results = SearchResults()
            results.query = text.trimmingCharacters(in: .whitespaces)
            guard results.isSearching else { return results }

            results.items = FoodQuery.parse(text)
            // Количество из запроса убираем: продукт называется «Творог 5%», а не
            // «Творог 5% 180». Процент остаётся — он часть названия и различает продукты.
            if let first = results.items.first, first.hasQuantity,
               !first.name.trimmingCharacters(in: .whitespaces).isEmpty {
                results.term = first.name
            } else {
                results.term = results.query
            }
            let term = results.term

            let custom = store.customFoods.filter { $0.matches(term) }
            let builtIn = FoodDatabase.search(term)
            let dishes = store.dishes.filter { $0.name.localizedCaseInsensitiveContains(term) }
            let recentFoods = store.recentFoods.filter { $0.matches(term) }
            let recentDishes = store.recentDishes.filter { $0.name.localizedCaseInsensitiveContains(term) }

            results.topMatches = topMatches(term: term, builtIn: builtIn, custom: custom,
                                            recentFoods: recentFoods, dishes: dishes,
                                            recentDishes: recentDishes)

            // Что уже стоит сверху, ниже не повторяем.
            let top = Set(results.topMatches.map { $0.name.lowercased() })
            results.recentFoods = recentFoods.filter { !top.contains($0.name.lowercased()) }
            results.recentDishes = recentDishes.filter { !top.contains($0.name.lowercased()) }
            // И что стоит в «Недавнем», в категориях второй раз тоже: «Принив хамуциет»
            // в «Недавнем» и тут же в «Напитках» читался как два разных продукта.
            let above = top.union((results.recentFoods.map(\.name) + results.recentDishes.map(\.name))
                .map { $0.lowercased() })
            results.dishes = dishes.filter { !above.contains($0.name.lowercased()) }
            results.customGroups = grouped(custom.filter { !above.contains($0.name.lowercased()) })
            results.builtInGroups = grouped(builtIn.filter { !above.contains($0.name.lowercased()) })
            results.builtInIsEmpty = builtIn.isEmpty

            results.quickAdds = quickAdds(for: results.itemsWithQuantity, store: store)
            results.usualMatches = matchingUsualMeals(results.items, in: usualMeals)
            results.dishMatches = matchingDishes(results.items, in: store.dishes)
            return results
        }

        private static func grouped(_ foods: [FoodItem]) -> [CategoryGroup] {
            FoodCategory.grouped(foods).map { CategoryGroup(category: $0.0, foods: $0.1) }
        }

        // MARK: - Лучшие совпадения

        /// Насколько название совпадает с запросом: 0 — целиком, 1 — начинается
        /// с него, 2 — с него начинается одно из слов. Остальное — не совпадение.
        private static func matchRank(_ name: String, _ query: String) -> Int? {
            let name = name.lowercased(), query = query.lowercased()
            if name == query { return 0 }
            if name.hasPrefix(query) { return 1 }
            if name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(query) }) { return 2 }
            return nil
        }

        /// Совпадения по названию — поверх секций по источникам.
        ///
        /// Раньше на «Хумус» первым шло «Недавнее» с «Хумус туна тирас», потом
        /// «Мои блюда» с тем же, а сам хумус из базы — только после прокрутки:
        /// секции шли по источникам, а не по тому, насколько похоже название.
        /// Сверху теперь то, что названо ровно так или начинается с запроса;
        /// продукты раньше блюд, короткие названия раньше длинных.
        private static func topMatches(term: String, builtIn: [FoodItem], custom: [FoodItem],
                                       recentFoods: [FoodItem], dishes: [Dish],
                                       recentDishes: [Dish]) -> [TopMatch] {
            guard !term.isEmpty else { return [] }
            var seen = Set<String>()
            var candidates: [(TopMatch, Int)] = []
            func consider(_ match: TopMatch) {
                guard let rank = matchRank(match.name, term), rank <= 1 else { return }
                guard seen.insert(match.name.lowercased()).inserted else { return }
                candidates.append((match, rank))
            }
            builtIn.forEach { consider(.food($0, savable: true)) }
            custom.forEach { consider(.food($0, savable: false)) }
            recentFoods.forEach { consider(.food($0, savable: false)) }
            dishes.forEach { consider(.dish($0)) }
            recentDishes.forEach { consider(.dish($0)) }
            return candidates
                .sorted {
                    if $0.1 != $1.1 { return $0.1 < $1.1 }
                    if $0.0.isDish != $1.0.isDish { return !$0.0.isDish }
                    return $0.0.name.count < $1.0.name.count
                }
                .prefix(6)
                .map(\.0)
        }

        // MARK: - Быстрое добавление

        private static func quickAdds(for items: [FoodQuery.Item], store: CalorieStore) -> [QuickAdd] {
            guard !items.isEmpty else { return [] }
            let customFoods = store.customFoods
            let recentFoods = store.recentFoods
            var adds: [QuickAdd] = []

            for item in items {
                // Собираем всех подходящих кандидатов из всех источников,
                // а не только одного «лучшего». Тогда при «молоко 300»
                // покажем все три процента с граммовкой 300, а пользователь
                // выберет нужное самим тапом.
                var candidates: [(food: FoodItem, source: Int, rank: Int, length: Int, updatedAt: Date?)] = []

                // Свои продукты первыми (0), недавние следующими (1).
                for (source, foods) in [customFoods, recentFoods].enumerated() {
                    for food in foods {
                        if let percent = item.percent {
                            let names = [food.name, food.producer ?? ""]
                            if !FoodQuery.nameContainsPercent(names, percent: percent) { continue }
                        }
                        guard let rank = FoodQuery.rank(query: item.name, name: food.name,
                                                        producer: food.producer)
                        else { continue }
                        candidates.append((food, source, rank, food.name.count, food.updatedAt))
                    }
                }
                // Каталог — в последнюю очередь.
                if let catalog = bestCatalogMatch(for: item), let food = FoodDatabase.item(for: catalog),
                   item.percent.map({ FoodQuery.nameContainsPercent(catalogNames(catalog), percent: $0) }) ?? true {
                    candidates.append((food, 2, catalogRank(item.name, catalog) ?? 0,
                                       catalog.localizedName.count, nil))
                }

                // Сортируем: свой первым, потом по точности совпадения,
                // потом по популярности (выбирали чаще — выше), потом по свежести
                // (недавнее выше — иначе старое блюдо с накопленной популярностью
                // вытесняет то, что ели вчера), потом по длине.
                candidates.sort {
                    if $0.source != $1.source { return $0.source < $1.source }
                    if $0.rank != $1.rank { return $0.rank < $1.rank }
                    let popA = SearchEventLog.shared.popularityScore(for: $0.food.name)
                    let popB = SearchEventLog.shared.popularityScore(for: $1.food.name)
                    if popA != popB { return popA > popB }
                    switch ($0.updatedAt, $1.updatedAt) {
                    case let (dA?, dB?):
                        if dA != dB { return dA > dB }
                    case (nil, _?):
                        return false
                    case (_?, nil):
                        return true
                    default: break
                    }
                    return $0.length < $1.length
                }

                // Если первый кандидат — точное совпадение, показываем только его,
                // а не все продукты, в названии которых есть слово из запроса.
                if let first = candidates.first, first.rank == 0 {
                    if let grams = item.grams(defaultGrams: first.food.defaultGrams) {
                        adds.append(QuickAdd(food: first.food, grams: grams,
                                             queryName: item.name, percent: item.percent))
                    }
                } else {
                    // Берём до трёх уникальных вариантов для выбора.
                    var added = 0
                    var itemSeen = Set<String>()
                    for cand in candidates where added < 3 {
                        guard let grams = item.grams(defaultGrams: cand.food.defaultGrams),
                              itemSeen.insert(cand.food.name.lowercased()).inserted
                        else { continue }
                        adds.append(QuickAdd(food: cand.food, grams: grams,
                                             queryName: item.name, percent: item.percent))
                        added += 1
                    }
                }
            }
            return adds
        }

        /// Лучший каталоговый продукт под запрос.
        private static func bestCatalogMatch(for item: FoodQuery.Item) -> CatalogFood? {
            var best: (food: CatalogFood, rank: Int)?
            for catalog in FoodCatalog.search(item.name, limit: 10) {
                // Процент — жёсткое ограничение: «молоко 3%» не должно показать
                // «молоко 1.5%».
                if let percent = item.percent,
                   !FoodQuery.nameContainsPercent(catalogNames(catalog), percent: percent) { continue }
                guard let rank = catalogRank(item.name, catalog) else { continue }
                if best == nil || rank < best!.rank { best = (catalog, rank) }
            }
            return best?.food
        }

        /// Все названия продукта каталога: поиск базы знает русские и английские названия
        /// и синонимы, поэтому «творог 5» находится и при английском интерфейсе.
        private static func catalogNames(_ food: CatalogFood) -> [String] {
            [food.en, food.localizedName] + (food.ru.map { [$0] } ?? []) + (food.aliases ?? [])
        }

        private static func catalogRank(_ query: String, _ food: CatalogFood) -> Int? {
            FoodQuery.rank(query: query, names: catalogNames(food))
        }

        // MARK: - Приёмы и блюда

        private static func terms(_ items: [FoodQuery.Item]) -> [String] {
            items.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        }

        private static func matchingUsualMeals(_ items: [FoodQuery.Item],
                                               in usualMeals: () -> [UsualMeal.Suggestion]) -> [UsualMatch] {
            let terms = terms(items)
            guard !terms.isEmpty else { return [] }
            // Запрошенные граммы по имени продукта из запроса.
            let requested: [String: Double] = Dictionary(
                items.compactMap { item in
                    guard let g = item.grams(defaultGrams: 100), g > 0 else { return nil }
                    return (item.name.trimmingCharacters(in: .whitespaces).lowercased(), g)
                },
                uniquingKeysWith: { $1 })
            return usualMeals()
                .filter { meal in
                    meal.parts.contains { part in
                        let name = part.name.lowercased()
                        return terms.contains { name.contains($0) }
                    }
                }
                .map { UsualMatch(usual: $0, requestedGrams: requested.isEmpty ? nil : requested) }
                // Недавнее выше: если ели вчера или сегодня — важнее накопленного счёта.
                // Старое блюдо со 100 повторов не должно вытеснять то, что ели второй день подряд.
                .sorted {
                    if $0.usual.lastEaten != $1.usual.lastEaten {
                        return $0.usual.lastEaten > $1.usual.lastEaten
                    }
                    return $0.usual.times > $1.usual.times
                }
                .prefix(3)
                .map { $0 }
        }

        private static func matchingDishes(_ items: [FoodQuery.Item], in dishes: [Dish]) -> [DishMatch] {
            let terms = terms(items)
            guard !terms.isEmpty else { return [] }
            // Запрошенные граммы из запроса (первые, если их несколько).
            let requested: Double? = items.compactMap { $0.grams(defaultGrams: 100) }.first
            return dishes
                // Все слова запроса должны быть в имени блюда, а не хотя бы одно.
                .filter { dish in
                    let name = dish.name.lowercased()
                    return terms.allSatisfy { name.contains($0) }
                }
                .sorted { ($0.updatedAt ?? $0.createdAt) > ($1.updatedAt ?? $1.createdAt) }
                .prefix(3)
                .map { DishMatch(dish: $0, requestedGrams: requested) }
        }
    }
}

/// Сохранённые приёмы за полгода, посчитанные один раз, пока дневник не изменился.
///
/// Коробкой-классом, а не `@State`-значением: спрашивают их из отрисовки, а запись в
/// состояние во время отрисовки SwiftUI считает неопределённым поведением.
@MainActor
final class UsualMealsCache {
    private var key: [Int]?
    private var meals: [UsualMeal.Suggestion] = []

    func all(_ store: CalorieStore) -> [UsualMeal.Suggestion] {
        let current = [store.entries.count, store.dishes.count]
        if key != current {
            key = current
            meals = store.usualMeals(period: nil, days: 180)
        }
        return meals
    }
}
