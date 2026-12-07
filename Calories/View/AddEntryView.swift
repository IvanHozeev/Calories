import SwiftUI

struct AddEntryView: View {
    var store: CalorieStore
    /// Запись, которую дополняем. Приём пищи хранится одной строкой с итогами —
    /// разобрать его обратно на продукты нельзя, поэтому он идёт первой строкой
    /// черновика, а всё добавленное досыпается к нему.
    private let appendingTo: FoodEntry?
    @Environment(\.dismiss) private var dismiss

    @State private var selectedDate: Date
    @State private var searchText = ""
    /// Что показано по запросу: считается вместе с буквой, см. `SearchResults`.
    @State private var results = SearchResults()
    @State private var usualMeals = UsualMealsCache()
    /// Номер захода в поиск для журнала: меняется, когда строка начинается
    /// с пустой, и общий у всех показов и выбора этого захода.
    @State private var searchSession = UUID()
    @State private var draftItems: [MealItem] = []
    /// Спрашиваем, отбросить ли набранный приём: «Отмена» в полосе черновика
    /// стирает его целиком, и случайный тап не должен стоить собранного.
    /// То же, но с закрытием листа: крестик отбрасывает набранное и уходит.

    /// Трогали ли время руками. Пока нет — на экране о нём ни строки: еда почти
    /// всегда записывается тогда же, когда съедена. Как только время сдвинули,
    /// про это надо сказать, иначе приём пищи молча уедет в чужой день.
    @State private var timeAdjusted = false
    /// Активна ли строка поиска — стоит ли в ней курсор. Дату убираем уже по этому,
    /// не дожидаясь первой буквы: человек начал искать продукт, и всё остальное
    /// на экране ему сейчас мешает.
    @State private var searchFocused = false
    /// Счётчик запросов «прокрутить наверх». Прокрутка живёт внутри
    /// `ScrollViewReader`, а решение о ней принимается снаружи — счётчик их
    /// связывает. Именно счётчик, а не флаг: два добавления подряд должны
    /// сработать оба, а `false → true` во второй раз уже не случится.
    @State private var scrollToTopTicket = 0
    /// Имена продуктов из разобранной фразы, уже положенные в приём.
    /// Нужно, чтобы не скроллить после каждого продукта из «молоко 300 протеин 40»:
    /// скроллим только когда последний из них добавлен.
    @State private var consumedQueryNames: Set<String> = []
    @State private var showingScanner: Bool
    @State private var editingFood: FoodItem? = nil
    @State private var editingDish: Dish? = nil
    /// «Как обычно» — предложение usualMeal, показанное при открытии экрана из подсказки «Пора есть».
    private let initialUsualMeal: UsualMeal.Suggestion?
    @State private var showingUsualMeal: Bool = false

    @State private var offResults: [FoodItem] = []
    @State private var isSearchingOFF = false
    @State private var noNetwork = false
    /// Почему внешний поиск ничего не дал. Пустой список без объяснения читается
    /// как «такого продукта нет», хотя на деле источник недоступен или не настроен.
    @State private var searchFailure: String?
    @State private var serving: ServingTarget?
    /// Откуда взята каждая позиция приёма: по этому экран веса открывает выбор порции
    /// для блюда и предлагает забрать продукт из базы в свои. У позиций из подсказок
    /// и из дополняемой записи источника может не быть — тогда вес правится по ним самим.
    @State private var draftSources: [UUID: DraftSource] = [:]
    /// Запрошен ли внешний поиск для текущего запроса. Сбрасывается при его смене:
    /// сеть дёргаем только когда о ней попросили, а не на каждую букву.
    @State private var wantsOnlineSearch = false

    /// Привычные порции продуктов по истории — считаются один раз при
    /// открытии: история за время листа не меняется, а строк продуктов
    /// в базе сотни, и считать для каждой заново было бы дорого.
    @State private var usualPortions: [String: Double] = [:]
    /// Что ели вчера около этого часа — первой строкой листа.
    @State private var yesterdayEntry: FoodEntry?

    /// Экран веса позиции, уже лежащей в приёме.
    ///
    /// Переходом внутри этого стека, а не листом поверх него: на сохранении листы уезжали
    /// бы по очереди, и запись еды выглядела бы медленной.
    struct ServingTarget: Identifiable, Hashable {
        let itemID: UUID

        var id: UUID { itemID }
    }

    private enum DraftSource {
        case food(FoodItem, savable: Bool)
        case dish(Dish)

        /// Как источник называется в журнале поиска.
        var logName: String {
            switch self {
            case .food: return "food"
            case .dish: return "dish"
            }
        }
    }


    /// Как закрыть экран после сохранения. Передаёт тот, кто его открыл:
    /// снять лист без анимации можно только через его собственный флаг,
    /// `dismiss()` анимирует всегда.
    private let onFinish: (() -> Void)?

    init(store: CalorieStore,
         initialDate: Date = Date(),
         initialAction: QuickAction? = nil,
         initialUsualMeal: UsualMeal.Suggestion? = nil,
         appendingTo entry: FoodEntry? = nil,
         onFinish: (() -> Void)? = nil) {
        self.store = store
        self.appendingTo = entry
        self.onFinish = onFinish
        self.initialUsualMeal = initialUsualMeal
        if let entry {
            _draftItems = State(initialValue: [
                MealItem(name: entry.name, calories: entry.calories, macros: entry.macros, grams: entry.grams)
            ])
        }
        // Камера и сканер поднимаются начальным состоянием экрана, а не записью
        // после его появления: на холодном старте такая запись успевает прийти,
        // пока экран ещё выезжает, и система её молча теряет.
        _showingScanner = State(initialValue: initialAction == .scanner)
        _showingUsualMeal = State(initialValue: initialUsualMeal != nil)
        // Открываем на дне, который просили, но со временем «сейчас»: для сегодняшней
        // записи это привычное поведение, а для прошедшего дня — разумная отправная точка.
        let calendar = Calendar.current
        var parts = calendar.dateComponents([.year, .month, .day], from: entry?.date ?? initialDate)
        let now = calendar.dateComponents([.hour, .minute], from: Date())
        parts.hour = now.hour
        parts.minute = now.minute
        // У дополняемой записи время своё: обед не должен переехать на «сейчас»
        // только потому, что к нему добавили компот.
        _selectedDate = State(initialValue: entry?.date ?? (calendar.date(from: parts) ?? initialDate))
    }

    private var draftTotalCalories: Int {
        draftItems.reduce(0) { $0 + $1.calories }
    }

    private var draftTotalMacros: Macros {
        draftItems.reduce(Macros.zero) { $0 + $1.macros }
    }

    /// Имя итоговой записи — из названий добавленных продуктов.
    private var mealName: String {
        joinedName(draftItems)
    }

    /// Без обрезки по длине.
    ///
    /// Шестьдесят знаков резали имя в самой записи, а не на экране: в базу
    /// уезжало «…», и строка дневника показывала обрез как данность —
    /// починить его было нечем, потому что чинить нечего, так записано.
    /// Сколько имени поместится, решает строка, которая его рисует.
    ///
    /// Заодно это чинит разбор состава по имени: последний продукт
    /// обрезанного имени не совпадал ни с чем и просто терялся.
    private func joinedName(_ items: [MealItem]) -> String {
        items.map(\.name).joined(separator: ", ")
    }

    private var isSearching: Bool { results.isSearching }

    /// Недавнее, продукты и рецепты вперемешку по дате; при поиске — только то, что
    /// оставил в нём снимок.
    private var shownRecent: [RecentItem] {
        guard isSearching else { return store.recentItems }
        let kept = Set(results.recentFoods.map(\.id) + results.recentDishes.map(\.id))
        return store.recentItems.filter { kept.contains($0.id) }
    }

    /// Всё, что меняется вместе с набранной буквой, меняется одним разом: снимок
    /// считается здесь же, и экран перерисовывается один раз, с готовым списком.
    private func setQuery(_ text: String) {
        guard text != searchText else { return }
        // Сетевой поиск ходит в сеть только по просьбе: новый запрос её отменяет.
        wantsOnlineSearch = false
        if searchText.trimmingCharacters(in: .whitespaces).isEmpty,
           !text.trimmingCharacters(in: .whitespaces).isEmpty {
            searchSession = UUID()
        }
        // Пустая строка — новый контекст: забываем, что добавлено из прошлой фразы.
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            consumedQueryNames.removeAll()
        }
        searchText = text
        refreshResults()
    }

    /// Пересчитать показанное: после буквы, а также когда продукт сохранили, поправили
    /// или удалили, не меняя запроса.
    private func refreshResults() {
        results = SearchResults.make(text: searchText, store: store) { usualMeals.all(store) }
    }

    /// Записать в журнал поиска, что показали, — после паузы в наборе, а не на букву:
    /// иначе каждый продукт под первой буквой считался бы показанным и невыбранным.
    private func logShown() async {
        guard results.isSearching else { return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        if !results.itemsWithQuantity.isEmpty {
            SearchEventLog.shared.log(SearchEvent(
                id: UUID(), query: results.term,
                shown: results.quickAdds.map { ShownItem(name: $0.food.name, percent: $0.percent, source: "catalog", rank: nil) },
                selected: nil, selectedGrams: nil, timestamp: Date(), session: searchSession))
        }
        SearchEventLog.shared.log(SearchEvent(
            id: UUID(), query: results.term,
            shown: results.topMatches.map { ShownItem(name: $0.name, percent: nil, source: $0.isDish ? "dish" : "food", rank: nil) },
            selected: nil, selectedGrams: nil, timestamp: Date(), session: searchSession))
    }

    @ViewBuilder
    private var usualMealSection: some View {
        if let usual = initialUsualMeal {
            Section("Как обычно") {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(partsName(usual))
                            .font(.app(.callout, weight: .semibold))
                        Text("\(usual.times) раз, в последний раз \(usual.lastEaten.formatted(date: .omitted, time: .shortened))")
                            .font(.app(.caption))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(usual.calories) ккал")
                        .font(.app(.subheadline, weight: .semibold))
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    addUsualMeal(usual)
                }
                // «Как обычно, только больше» — по долгому нажатию.
                .contextMenu {
                    ForEach(EntryComponent.usualMultipliers, id: \.self) { factor in
                        Button {
                            addUsualMeal(usual, times: factor)
                        } label: {
                            Text(verbatim: String(format: String(localized: "Как обычно %@"),
                                                  EntryComponent.multiplierTitle(factor)))
                        }
                    }
                }
            }
        }
    }

    private func partsName(_ usual: UsualMeal.Suggestion) -> String {
        usual.parts.map(\.name).joined(separator: ", ")
    }

    /// Запрошенные граммы для части приёма: ищем по вхождению имени части в термин запроса
    /// или термина в имя части — иначе «молоко» из запроса не найдёт «Молоко 3%» в приёме.
    private func requestedGrams(for part: EntryComponent, in requested: [String: Double]?) -> Double? {
        guard let requested else { return nil }
        let partName = part.name.trimmingCharacters(in: .whitespaces).lowercased()
        // Сначала точное совпадение ключа.
        if let g = requested[partName] { return g }
        // Потом по вхождению в любую сторону.
        for (term, grams) in requested where partName.contains(term) || term.contains(partName) {
            return grams
        }
        return nil
    }

    /// Части приёма с наложенными запрошенными граммами.
    private func scaledParts(for match: UsualMatch) -> [MealItem] {
        match.usual.parts.map { part in
            let g = requestedGrams(for: part, in: match.requestedGrams) ?? part.grams
            let scale = (g ?? part.grams ?? 100) / (part.grams ?? 100)
            return MealItem(
                name: part.name,
                calories: Int((Double(part.calories) * scale).rounded()),
                macros: Macros(protein: part.protein * scale,
                               fat: part.fat * scale,
                               carbs: part.carbs * scale),
                grams: g ?? part.grams
            )
        }
    }

    @ViewBuilder
    private var quickAddSection: some View {
        let adds = results.quickAdds
        let usuals = results.usualMatches
        let dishes = results.dishMatches
        // Только то, что секция и правда рисует. Сюда входили ещё совпадения
        // приёмов и записей, которых в секции давно нет, — и при них
        // заголовок «Быстрое добавление» стоял над пустотой.
        let hasResults = !usuals.isEmpty || !dishes.isEmpty || !adds.isEmpty

        if isSearching && hasResults {
            Section("Быстрое добавление") {
                quickAddSectionBody(usuals: usuals, dishes: dishes, adds: adds)
            }
        }
    }

    /// Внутри секции «Быстрое добавление» — вынесено отдельно, чтобы
    /// компилятор не ломался на сложном условии с множеством ForEach.
    @ViewBuilder
    private func quickAddSectionBody(
        usuals: [UsualMatch],
        dishes: [DishMatch],
        adds: [QuickAdd]
    ) -> some View {
        if !usuals.isEmpty {
            ForEach(Array(usuals.enumerated()), id: \.element.id) { index, match in
                quickUsualRow(match)
                    .contentShape(Rectangle())
                    .onTapGesture { addQuickUsualMeal(match) }
                    .accessibilityIdentifier("quickUsualRow\(index)")
            }
        }

        quickDishSection(dishes: dishes)

        if !adds.isEmpty {
            ForEach(Array(adds.enumerated()), id: \.element.id) { index, add in
                quickAddRow(add)
                    .contentShape(Rectangle())
                    .onTapGesture { quickAdd(add) }
                    .accessibilityIdentifier("quickAddRow\(index)")
            }
        }
    }

    /// Блюда из недавнего в быстром добавлении.
    private func quickDishSection(dishes: [DishMatch]) -> some View {
        ForEach(Array(dishes.enumerated()), id: \.element.id) { index, match in
            quickDishRow(match)
                .contentShape(Rectangle())
                .onTapGesture { addQuickDish(match) }
                .accessibilityIdentifier("quickDishRow\(index)")
        }
    }

    /// Строка недавнего блюда в быстром добавлении.
    ///
    /// Если в запросе были граммы — показываем их с пересчитанными калориями и
    /// макросами. Иначе — порция по умолчанию блюда.
    private func quickDishRow(_ match: DishMatch) -> some View {
        let shown = draftItem(named: match.dish.name)
            ?? Self.item(for: match.dish, grams: match.requestedGrams ?? match.dish.servingGrams)
        let grams = shown.grams ?? match.dish.servingGrams
        return FoodRow(
            name: match.dish.name,
            calories: shown.calories,
            caloriesPer100g: match.dish.totalGrams > 0 ? match.dish.caloriesPer100g : nil,
            portion: "",
            macros: shown.macros,
            micros: store.notableMicronutrients(forFoodNamed: match.dish.name, grams: grams),
            remove: removal(of: match.dish.name),
            portionMenu: portionMenu(for: match.dish, shown: shown)
        )
    }

    /// Строка недавней записи дневника в быстром добавлении.
    private func quickMealRow(_ entry: FoodEntry) -> some View {
        let portions = entry.components.compactMap { part in
            PortionLabel.text(grams: part.grams, pieces: part.pieces)
        }
        return FoodRow(
            name: entry.name,
            calories: entry.calories,
            caloriesPer100g: nil,
            portion: portions.joined(separator: " · "),
            macros: Macros(protein: entry.protein, fat: entry.fat, carbs: entry.carbs),
            detail: entry.components.isEmpty ? nil : String(format: String(localized: "%lld позиции"), entry.components.count),
            micros: store.notableMicronutrients(for: entry),
            offersVitamins: store.offersVitamins(named: entry.composition.map(\.name)),
            parts: entry.components.map {
                .init(name: $0.name,
                      macros: Macros(protein: $0.protein, fat: $0.fat, carbs: $0.carbs),
                      grams: $0.grams,
                      traits: store.foodNamed($0.name)?.traits ?? [])
            },
            // Калории под названием, вес справа — как в «Недавнем» и в приёме.
            // Только когда вес один: перечень из нескольких не уместится справа.
            portionOnTrailing: portions.count <= 1
        )
    }

    /// Добавить недавнее блюдо в черновик — один тап.
    ///
    /// Если в запросе были граммы — пересчитываем под них, иначе порция
    /// по умолчанию блюда. Доля считается от общего веса блюда.
    private func addQuickDish(_ match: DishMatch) {
        logChoice(match.dish.name, source: "dish", grams: match.requestedGrams)
        let grams = match.requestedGrams ?? match.dish.servingGrams
        let totalGrams = match.dish.totalGrams
        let factor = totalGrams > 0 ? grams / totalGrams : 0
        let item = MealItem(
            name: match.dish.name,
            calories: Int((Double(match.dish.totalCalories) * factor).rounded()),
            macros: Macros(
                protein: match.dish.totalMacros.protein * factor,
                fat: match.dish.totalMacros.fat * factor,
                carbs: match.dish.totalMacros.carbs * factor
            ),
            grams: grams
        )
        appendToDraft([item])
        draftSources[item.id] = .dish(match.dish)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        scrollToTopTicket += 1
        Task { @MainActor in
            setQuery("")
            consumedQueryNames.removeAll()
        }
    }

    /// Добавить недавнюю запись дневника в черновик — один тап.
    private func addQuickMeal(_ entry: FoodEntry) {
        logChoice(entry.name, source: "meal")
        appendToDraft(entry.components.map {
            MealItem(name: $0.name, calories: $0.calories,
                     macros: Macros(protein: $0.protein, fat: $0.fat, carbs: $0.carbs),
                     grams: $0.grams, pieces: $0.pieces)
        })
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        scrollToTopTicket += 1
        Task { @MainActor in
            setQuery("")
            consumedQueryNames.removeAll()
        }
    }

    /// Строка сохранённого приёма в быстром добавлении.
    ///
    /// Каждая часть приёма — «Молоко», «Протеин шоколадный» — красится в цвет
    /// своего доминирующего макроса, а не вся строка одним цветом.
    private func quickUsualRow(_ match: UsualMatch) -> some View {
        let items = scaledParts(for: match)
        let totalCalories = items.reduce(0) { $0 + $1.calories }

        return Button {
            addQuickUsualMeal(match)
        } label: {
            FoodRow(
                name: match.usual.parts.map(\.name).joined(separator: ", "),
                calories: totalCalories,
                portion: String(format: String(localized: "%lld позиции"), match.usual.parts.count),
                macros: items.reduce(Macros.zero) { $0 + $1.macros },
                detail: String(format: String(localized: "%lld раз"), match.usual.times),
                micros: store.notableMicronutrients(forParts: items.map { ($0.name, $0.grams) }),
                offersVitamins: store.offersVitamins(named: items.map(\.name)),
                parts: items.map {
                    .init(name: $0.name,
                          macros: $0.macros,
                          grams: $0.grams,
                          traits: store.foodNamed($0.name)?.traits ?? [])
                }
            )
        }
        .buttonStyle(.plain)
    }

    /// Положить весь сохранённый приём в черновик — один тап, без экрана порции.
    /// Запрошенные граммы применяются к частям приёма по совпадению имён.
    private func addQuickUsualMeal(_ match: UsualMatch) {
        logChoice(partsName(match.usual), source: "usual")
        appendToDraft(scaledParts(for: match))
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        // Весь приём добавлен разом — фраза закончена, чистим поиск и скроллим к черновику.
        scrollToTopTicket += 1
        Task { @MainActor in
            setQuery("")
            consumedQueryNames.removeAll()
        }
    }

    private func quickAddRow(_ add: QuickAdd) -> some View {
        let shown = draftItem(named: add.food.name)
            ?? Self.item(for: add.food, amount: add.food.isPerUnit ? 1 : add.grams)
        return FoodRow(
            name: add.food.name,
            calories: shown.calories,
            caloriesPer100g: add.food.isPerUnit ? nil : add.food.caloriesPer100g,
            portion: "",
            macros: shown.macros,
            micros: shown.grams.map {
                store.notableMicronutrients(forFoodNamed: add.food.name, grams: $0)
            } ?? [],
            offersVitamins: store.foodsOfferedVitamins.contains(add.food.id),
            traits: add.food.traits,
            // Приём при поиске лежит под результатами, поэтому добавленное видно
            // прямо в строке; «−» убирает его обратно.
            remove: removal(of: add.food.name, query: add.queryName),
            portionMenu: portionMenu(for: add.food, shown: shown,
                                     source: .food(add.food, savable: false))
        )
    }

    /// «−» у строки, которая уже в приёме; у остальных — ничего.
    private func removal(of name: String, query: String? = nil) -> (() -> Void)? {
        guard draftItems.contains(where: { $0.name == name }) else { return nil }
        return {
            guard let index = draftItems.lastIndex(where: { $0.name == name }) else { return }
            draftItems.remove(at: index)
            if let query { consumedQueryNames.remove(query) }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    /// Тап по быстрой строке. В черновик, а не в дневник: приём ещё собирают,
    /// и сохранение остаётся тем же одним движением, что и раньше.
    private func quickAdd(_ add: QuickAdd) {
        guard !draftItems.contains(where: { $0.name == add.food.name }) else { return }
        let item = MealItem(
            name: add.food.name,
            calories: Int((Double(add.food.caloriesPer100g) * add.grams / 100).rounded()),
            macros: add.food.macrosPer100g.portion(grams: add.grams),
            grams: add.grams
        )
        appendToDraft([item])
        draftSources[item.id] = .food(add.food, savable: false)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        // Логируем выбор для ранкера на признаках.
        SearchEventLog.shared.log(SearchEvent(
            id: UUID(),
            query: results.term,
            shown: [],
            selected: ShownItem(name: add.food.name, percent: add.percent, source: "catalog", rank: nil),
            selectedGrams: add.grams,
            timestamp: Date(),
            session: searchSession
        ))

        consumedQueryNames.insert(add.queryName)
        // Продукты из разобранной фразы, которые ещё предстоит добавить.
        let pending = results.itemsWithQuantity.filter { !consumedQueryNames.contains($0.name) }
        if pending.isEmpty {
            // Все продукты фразы добавлены — скроллим кверху, показываем приём,
            // чистим поиск.
            scrollToTopTicket += 1
            Task { @MainActor in
                setQuery("")
                consumedQueryNames.removeAll()
            }
        }
        // Иначе не скроллим: человек ещё добавляет остальные продукты фразы,
        // и черновик — над результатами, он их видит без листования.
    }

    /// Добавить всё из «Как обычно» в черновик.
    private func addUsualMeal(_ usual: UsualMeal.Suggestion, times factor: Double = 1) {
        appendToDraft(usual.parts.map { $0.times(factor) }.map {
            MealItem(name: $0.name, calories: $0.calories, macros: $0.macros,
                     grams: $0.grams, pieces: $0.pieces)
        })
        showingUsualMeal = false
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        scrollToTopTicket += 1
    }

    @ViewBuilder
    private var topMatchesSection: some View {
        let matches = results.topMatches
        if !matches.isEmpty {
            Section("Совпадения") {
                ForEach(matches) { match in
                    switch match {
                    case .food(let food, let savable):
                        foodRow(food)
                            .contentShape(Rectangle())
                            .onTapGesture { add(food, savable: savable) }
                    case .dish(let dish):
                        dishRow(dish)
                            .contentShape(Rectangle())
                            .onTapGesture { add(dish) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var offSearchSection: some View {
        Section("Глобальный поиск") {
            if isSearchingOFF {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Ищем в базе данных...")
                        .foregroundStyle(.secondary)
                        .font(.app(.subheadline))
                }
                .padding(.vertical, 2)
            } else if noNetwork {
                Label("Нет подключения к интернету", systemImage: "wifi.slash")
                    .font(.app(.subheadline))
                    .foregroundStyle(.secondary)
            } else if let searchFailure {
                Label(searchFailure, systemImage: "exclamationmark.triangle")
                    .font(.app(.subheadline))
                    .foregroundStyle(.secondary)
            } else if offResults.isEmpty {
                Text("Ничего не найдено")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(offResults) { food in
                    // Тап ловим по всей строке: у .plain-кнопки в списке
                    // «живыми» остаются только сами буквы, и первый тап
                    // по пустому месту строки пропадает впустую.
                    foodRow(food)
                        .contentShape(Rectangle())
                        .onTapGesture { add(food, savable: true) }
                }
            }
        }
    }

    /// Якорь для прокрутки: секция набранного приёма пищи. После добавления она
    /// заведомо непустая и стоит первой — секция со сдвинутым временем в это
    /// время спрятана раскрытым поиском.
    private static let draftAnchor = "draft"

    var body: some View {
        NavigationStack {
            // Список внутри не сдвинут на уровень вложенности намеренно: обёртка
            // добавлена ради одной прокрутки, и переливать из-за неё сто семьдесят
            // строк в диф — хуже, чем этот отступ.
            ScrollViewReader { scroll in
            List {
                // Время приёма — на самом экране, а не за переходом.
                //
                // Оно жило в отдельном листе, потому что «меняют это редко»:
                // еда обычно записывается тогда же, когда съедена. Но редко —
                // не значит никогда, а за переходом его не видно вовсе, и
                // человек замечал ошибку уже в дневнике. Строка занимает одну
                // высоту и молчит, пока время сегодняшнее; сдвинутое время
                // подсвечивается оранжевым — это уже предупреждение.

                // Набранные продукты всегда сверху — и при пустом поиске, и при
                // активном. Тогда после «молоко 300» не нужно листать вниз за
                // следующим продуктом: он остаётся на экране над результатами.
                // Пока в поиске что-то набрано, он главный: результаты первыми, а приём
                // уезжает под них. Очистили строку (в том числе добавив продукт) —
                // приём снова наверху.
                if isSearching {
                    browseSections
                    draftSection
                } else {
                    draftSection
                    browseSections
                }
            }
            .onChange(of: scrollToTopTicket) { _, _ in
                withAnimation(.snappy) { scroll.scrollTo(Self.draftAnchor, anchor: .top) }
            }
            // Первое добавление в приём — наверх: карточка дня и состав только что
            // появились, и из середины списка их не видно. Со следующего тика: в этот
            // их секций в списке ещё нет.
            .onChange(of: draftItems.isEmpty) { wasEmpty, isEmpty in
                guard wasEmpty, !isEmpty else { return }
                Task { @MainActor in scrollToTopTicket += 1 }
            }
            .glassRow()
            // Первый блок сразу под шапкой: системный отступ над списком оставлял
            // пустую полосу в палец высотой.
            .contentMargins(.top, 8, for: .scrollContent)
            // И между блоками тесно: без этого первый заголовок («Вчера в это время»,
            // «Быстрое добавление») отступал от шапки на пол-ладони.
            .listSectionSpacing(.compact)
            // Своя подложка вместо системной: при раскрытии строки поиска система
            // подкладывает под список контейнер результатов со своим фоном, и он
            // на светлой теме просвечивает белым сквозь матовые строки.
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
            // Про курсор в системной строке поиска можно узнать только изнутри
            // самого searchable-контейнера, поэтому состояние забирает отсюда
            // невидимая подложка.
            .background(SearchActivityReader(isActive: $searchFocused))
            // Размещение выбирает система: на iOS 26 она сама кладёт строку
            // вниз, к большому пальцу, — туда, где к ней и возвращаются после
            // каждого добавленного продукта.
            .searchable(text: Binding(get: { searchText }, set: { setQuery($0) }),
                        prompt: "Поиск еды")
            // Шапку при поиске не прятать. По умолчанию система убирает её на
            // время поиска — вместе с названием «Приём пищи», временем и
            // крестиком, — и над составом оставалась пустая полоса, а экран
            // переставал говорить, что это за экран.
            .searchPresentationToolbarBehavior(.avoidHidingContent)
            .task(id: results.query) { await logShown() }
            .task(id: "\(wantsOnlineSearch)|\(searchText)") {
                await searchOnlineIfNeeded()
            }
            .task {
                usualPortions = store.usualPortions()
                yesterdayEntry = store.entryYesterdayAtThisTime()
            }
            .scrollDismissesKeyboard(.interactively)
            // Строка поиска внизу, у большого пальца: собирая приём, к ней
            // возвращаются после каждого добавленного продукта.
            .toolbar { whenToolbar }
            // Справа — время и крестик одной капсулой, она шире двух кнопок:
            // при резерве на две система сворачивала её в меню «…».
            //
            // Между названием и кнопками — «После этого приёма»: так карточка
            // дня видна и при поиске, и не занимает первую строку списка.
            //
            // Название — приём, который записывается: «Обед», «Ужин». По
            // времени, как и подпись кнопки «Сохранить»: сдвинул часы — и
            // название сменилось вместе с ней.
            .topBarTitle(String(localized: String.LocalizationValue(MealPeriod.period(for: selectedDate).rawValue)),
                         trailingRoom: 124,
                         hidesTitle: searchFocused) {
                if let toolbarImpact {
                    MealImpactBar(impact: toolbarImpact, showsCaption: !draftItems.isEmpty)
                }
            }
            // Лист закрывался смахиванием, и набранный приём пропадал молча:
            // жест не отличить от случайного. Пока в приёме есть набранное,
            // смахнуть лист нельзя — выйти можно «Сохранить» или «Отмена».
            .interactiveDismissDisabled(MealDraftGuard.hasUnsavedWork(count: draftItems.count,
                                                                       appending: appendingTo != nil))
            .safeAreaBar(edge: .bottom) { draftBar }
            .navigationDestination(item: $serving) { target in
                servingScreen(target)
            }
            .sheet(isPresented: $showingScanner) {
                BarcodeScannerSheet(store: store) { item in
                    appendToDraft([item])
                }
                .presentationDetents([.medium])
            }
            .onChange(of: selectedDate) { _, _ in timeAdjusted = true }
            .sheet(item: $editingFood) { food in
                NewFoodSheet(store: store, editingFood: food)
                    .presentationDetents([.medium])
            }
            .sheet(item: $editingDish) { dish in
                NewDishSheet(store: store, editingDish: dish)
            }
            // Продукт или рецепт поправили или завели — запрос тот же, а список другой.
            .onChange(of: editingFood == nil && editingDish == nil && !showingScanner) { _, closed in
                if closed { refreshResults() }
            }
            } // ScrollViewReader
        }
    }

    /// Набранный приём пищи.

    /// Источник еды — меню, а не полоса сегментов над списком: четыре подписи в
    /// сегментах обрезались, а строку экрана занимали всегда, хотя источник
    /// переключают редко.
    /// Когда ел — в тулбаре, на месте прежнего выбора источника.
    ///
    /// Выбор источника убран: поиск и так идёт сразу по недавнему, своим
    /// продуктам, блюдам и базе, а внешняя база открывается кнопкой в
    /// результатах. Кнопка, которая ничего не меняет, занимала верх экрана, а
    /// время приёма — то, что правят по-настоящему, — лежало строкой в списке.
    @ToolbarContentBuilder
    private var whenToolbar: some ToolbarContent {
        // Строка поиска и «когда» — одной нижней полосой. Место поиска среди
        // пунктов тулбара приходится назвать явно: иначе система показывает
        // либо поиск, либо пункты, и один из них пропадает.
        DefaultToolbarItem(kind: .search, placement: .bottomBar)
        // Сканер справа от строки поиска, а не часы: штрихкод — способ найти
        // еду, как и поиск, и стоит рядом с ним. Отдельной кнопкой, а не
        // полем внутри той же капсулы.
        ToolbarSpacer(.fixed, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            Button {
                showingScanner = true
            } label: {
                Label("Сканировать штрихкод", systemImage: "barcode.viewfinder")
            }
            .accessibilityIdentifier("scanBarcode")
        }

        // Время приёма — сверху, справа: его правят редко и по ошибке, а
        // внизу, рядом с поиском, оно занимало место, нужное тому, чем
        // пользуются каждый раз. Показано числом, чтобы сдвинутое время
        // читалось сразу, без нажатия.
        // Время и крестик — одним пунктом, а не двумя.
        //
        // Два пункта подряд система сворачивала в меню «…», и ни время, ни
        // крестик с первого взгляда видно не было: приходилось сперва
        // нажать на три точки. Один пункт с двумя кнопками внутри не
        // сворачивается и стоит капсулой, как и задумано.
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 14) {
                MealTimeButton(date: $selectedDate)

                Button {
                    closeSheet()
                } label: {
                    Image(systemName: "xmark")
                        .font(.app(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Закрыть")
                .accessibilityIdentifier("closeMealSheet")
            }
            // Крестику справа отступ побольше: у самой кромки капсулы он
            // читался прижатым.
            .padding(.leading, 4)
            .padding(.trailing, 10)
            // Каждая кнопка — своим элементом: без этого система склеивала
            // пункт тулбара в один, и ни время, ни крестик не находились
            // по имени.
            .accessibilityElement(children: .contain)
            // Пока ищут, кнопок справа нет: шапка остаётся одному итогу.
            // Не убраны, а прозрачны: пустой пункт тулбара на iOS 26.5 роняет лист.
            .opacity(searchFocused ? 0 : 1)
            .disabled(searchFocused)
            .accessibilityHidden(searchFocused)
        }
        .sharedBackground(hidden: searchFocused)
    }

    /// Закрыть лист: крестик справа от времени.
    ///
    /// Лист закрывался только смахиванием, а смахнуть его нельзя, пока в приёме
    /// есть набранное, — и выйти можно было лишь через «Отмену» внизу. Крестик
    /// стоит там, где его ищут, и закрывает лист сразу, без вопроса: нажатие
    /// на него — осознанное, в отличие от случайного смахивания, которое
    /// по-прежнему заблокировано, пока в приёме есть набранное.
    private func closeSheet() {
        finish()
    }

    /// Отмена и сохранение — полосой над строкой поиска.
    ///
    /// Не пунктами нижнего тулбара: там уже стоит системная строка поиска, и
    /// система показывает что-то одно — при первом же добавленном продукте
    /// поиск подменялся кнопками, а искать дальше было нечем. Полоса в
    /// безопасной области — штатное для этого место: она встаёт над строкой
    /// поиска, со своим стеклом, и обе остаются на экране.
    ///
    /// Отмена здесь — отмена набранного, а не выход с экрана: человек собирает
    /// приём и передумал про то, что набрал. Лист смахивается, как только приём
    /// опустел; пока он есть, смахивание заблокировано.
    @ViewBuilder
    private var draftBar: some View {
        if !draftItems.isEmpty, !isSearching {
            HStack(spacing: 12) {
                Button("Отмена") {
                    draftItems.removeAll()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier("cancelMeal")

                Button {
                    saveDraft()
                } label: {
                    Text(verbatim: "\(MealPeriod.period(for: selectedDate).saveTitle) · \(draftTotalCalories) \(String(localized: "ккал"))")
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .contentTransition(.numericText(value: Double(draftTotalCalories)))
                        .animation(.snappy, value: draftTotalCalories)
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.onBrand)
                }
                .buttonStyle(.glassProminent)
                // Цвет говорит, что станет с нормой: см. `DayState.buttonColor`.
                // Не акцент приложения: он настраивается и значил бы другое.
                .tint((mealImpact?.dayState ?? .room).buttonColor)
                .accessibilityIdentifier("saveMeal")
            }
            // Стекло и крупный размер — те же, что у кнопок в тулбаре: полоса
            // переехала из тулбара, и выглядеть она должна так же, а не
            // плоскими кнопками вполовину ниже.
            .controlSize(.large)
            // По краям строки поиска под ней, а не по краям экрана: иначе
            // кнопки вылезают за неё и строка смотрится вставленной криво.
            .padding(.horizontal, 28)
        }
    }

    /// Поиск в сети — только на своей вкладке и только после паузы в наборе.
    ///
    /// В сеть ходим не на каждое нажатие клавиши: раньше запрос уходил даже
    /// когда искали в своих продуктах. Отмену задачи новым вводом ошибкой не
    /// считаем — это обычный ход событий, а не сбой, и показывать по ней
    /// «нет сети» нельзя.
    private func searchOnlineIfNeeded() async {
        guard wantsOnlineSearch else {
            isSearchingOFF = false
            return
        }
        guard !searchText.isEmpty else {
            offResults = []
            noNetwork = false
            isSearchingOFF = false
            return
        }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        isSearchingOFF = true
        offResults = []
        do {
            let results = try await FoodSearch.search(query: searchText)
            guard !Task.isCancelled else { isSearchingOFF = false; return }
            offResults = results
            noNetwork = false
            searchFailure = nil
        } catch let urlError as URLError where
            urlError.code == .notConnectedToInternet ||
            urlError.code == .networkConnectionLost ||
            urlError.code == .timedOut ||
            urlError.code == .cannotFindHost ||
            urlError.code == .cannotConnectToHost {
            noNetwork = true
        } catch is CancellationError {
            // Запрос отменили новым вводом
        } catch {
            searchFailure = error.localizedDescription
        }
        isSearchingOFF = false
    }

    /// Рецепт, на который похоже собранное. Считается от имён черновика:
    /// пока в нём меньше двух позиций одного рецепта, здесь пусто.
    private var recipeHint: RecipeHint.Match? {
        store.recipeHint(for: draftItems.map(\.name))
    }

    /// Что приём сделает с днём — над составом. Только для записи за сегодня: норма и
    /// остаток известны на сегодня.
    private var mealImpact: MealImpact? {
        guard !draftItems.isEmpty, let base = impactBase() else { return nil }
        return MealImpact(day: base.day, thisCalories: draftTotalCalories, thisMacros: draftTotalMacros)
    }

    /// То же для шапки, но и при пустом приёме: кольцо и остаток дня стоят на
    /// месте с первой секунды, а набранное лишь сдвигает их и добавляет подпись.
    /// От `mealImpact` отдельно: цвет кнопки сохранения считается только по набранному.
    private var toolbarImpact: MealImpact? {
        guard let base = impactBase() else { return nil }
        return MealImpact(day: base.day, thisCalories: draftTotalCalories, thisMacros: draftTotalMacros)
    }

    @ViewBuilder
    private var draftSection: some View {
        if !draftItems.isEmpty {
            Section {
                // Догадка — над составом, а не под ним: она про то, что
                // человек собирает прямо сейчас, и увидеть её он должен,
                // пока собирает, а не дособрав.
                if let hint = recipeHint {
                    RecipeHintRow(match: hint,
                                  missing: RecipeHint.missing(from: hint.dish, draft: draftItems.map(\.name)).map(\.foodName)) {
                        appendToDraft(RecipeHint.missing(from: hint.dish, draft: draftItems.map(\.name)).map {
                            MealItem(name: $0.foodName, calories: $0.calories,
                                     macros: $0.macros, grams: $0.grams)
                        })
                    }
                }
                ForEach(draftItems) { item in
                    FoodRow(
                        name: item.name,
                        calories: item.calories,
                        portion: PortionLabel.text(grams: item.grams, pieces: item.pieces)
                            ?? String(localized: "порция"),
                        macros: item.macros,
                        // Как и в списке выбора: калории под названием, вес справа.
                        portionOnTrailing: true
                    )
                    // Правка — по нажатию на строку, как везде в приложении.
                    // За свайпом её не искали: человек видит неверный вес и
                    // тыкает в него, а не пробует жесты.
                    //
                    // Вес без граммов не поправить: у распознанного по фото
                    // или записанного порцией менять нечего — такая строка
                    // просто не отзывается.
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard item.grams != nil || item.pieces != nil else { return }
                        serving = ServingTarget(itemID: item.id)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            draftItems.removeAll { $0.id == item.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("Удалить")
                    }
                }

                // Мясное с молочным — до того, как приём записан.
                //
                // Здесь, в черновике, а не строкой в дневнике: после записи
                // остаётся только согласиться, а сейчас набранное ещё можно
                // разложить по двум приёмам. Не запрет и не блокировка
                // сохранения: приложение говорит, что видит, а решает человек.
                // Одной строкой: слово, БЖУ и калории. Двумя строками с
                // крупным числом итог занимал высоту целого продукта, а это
                // подпись под составом, а не ещё одна его строка.
                HStack(spacing: 10) {
                    Text("Итого")
                        .font(.app(.subheadline, weight: .semibold))
                    MacroTags(macros: draftItems.reduce(Macros.zero) { $0 + $1.macros }, compact: true)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 8)
                    Text(verbatim: "\(draftTotalCalories) \(String(localized: "ккал"))")
                        .font(.app(.headline, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            }
            // Наверх прокручивают к самому приёму: карточка дня переехала в шапку.
            .id(Self.draftAnchor)
        }
    }





    /// Всё, из чего выбирают продукт: переключатель источника и секции с ними.
    @ViewBuilder
    private var browseSections: some View {
        if isSearching {
            quickAddSection
            topMatchesSection
        }

        // Вчерашний приём в этот же час — первой строкой, одним касанием в
        // черновик. День повторяет день чаще, чем кажется, и в такой день
        // поиск не нужен вовсе.
        // Только пока приём пуст: начатый приём уже не «как вчера», и
        // дальше под ним нужны «Обычно вместе» и «Недавнее».
        if !isSearching, draftItems.isEmpty, let entry = yesterdayEntry {
            Section {
                quickMealRow(entry)
                    .contentShape(Rectangle())
                    .onTapGesture { addQuickMeal(entry) }
                    .accessibilityIdentifier("yesterdayAtThisTime")
            } header: {
                Text("Вчера в это время").listSectionTitle()
            }
        }

        // «Как обычно» — обычное блюдо для этого приёма, предложенное при
        // открытии экрана из строки «Пора есть».
        usualMealSection

        // Подсказки еды: «как обычно», «обычно вместе» и подбор к остатку.
        // При поиске их не показываем: человек ищет конкретный продукт, а не
        // выбирает из привычек — и лишний пересчёт истории только лагает.
        if !isSearching {
            MealSuggestionsView(store: store,
                                draftItems: $draftItems,
                                onAdd: { items in
                                    appendToDraft(items)
                                    scrollToTopTicket += 1
                                },
                                onAddPair: { pair in
                                    add(pair)
                                },
                                onScrollToTop: {
                                    scrollToTopTicket += 1
                                })
        }

        if !shownRecent.isEmpty {
            Section {
                ForEach(shownRecent) { recent in
                    switch recent {
                    case .food(let food):
                        foodRow(food)
                            .contentShape(Rectangle())
                            .onTapGesture { add(food, savable: false) }
                    case .dish(let dish):
                        dishRow(dish)
                            .contentShape(Rectangle())
                            .onTapGesture { add(dish) }
                    }
                }
            } header: {
                Text("Недавнее").listSectionTitle()
            }
        }

        if isSearching, !results.dishes.isEmpty {
            Section {
                ForEach(results.dishes) { dish in
                    dishRow(dish)
                        .contentShape(Rectangle())
                        .onTapGesture { add(dish) }
                        // Как у своих продуктов. Отдельной вкладки «Еда», где
                        // блюда правили и удаляли, больше нет — всё здесь.
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.deleteDish(dish)
                                refreshResults()
                            } label: {
                                Image(systemName: "trash")
                            }
                            .accessibilityLabel("Удалить")
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                editingDish = dish
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .tint(.blue)
                            .accessibilityLabel("Изменить")
                        }
                }
            } header: {
                Text("Рецепты").listSectionTitle()
            }
        }

        // Свои продукты тоже разложены по категориям: их накапливается
        // не меньше, чем в базе. «Недавнее» намеренно оставлено плоским —
        // там порядок и есть смысл: сверху последнее съеденное, и
        // группировка сломала бы именно то, ради чего туда заходят.
        if isSearching {
            ForEach(results.customGroups) { group in
                Section {
                    ForEach(group.foods) { food in
                        foodRow(food)
                            .contentShape(Rectangle())
                            .onTapGesture { add(food, savable: false) }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.deleteCustomFood(food)
                                refreshResults()
                            } label: {
                                Image(systemName: "trash")
                            }
                            .accessibilityLabel("Удалить")
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                editingFood = food
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .tint(.blue)
                            .accessibilityLabel("Изменить")
                        }
                    }
                } header: {
                    Label(group.category.title, systemImage: group.category.icon)
                }
            }
        }

        if isSearching, wantsOnlineSearch {
            offSearchSection
        }

        // Кнопки «Искать в базе USDA» здесь больше нет — её убрал владелец.
        // Состояние `wantsOnlineSearch` и секция `offSearchSection` остались:
        // если внешний поиск понадобится снова, достаточно вернуть вход.

        if isSearching {
            if results.builtInIsEmpty {
                Section("База продуктов") {
                    Text("Ничего не найдено")
                        .foregroundStyle(.secondary)
                }
            } else {
                // База разложена по категориям, а не идёт одним списком из
                // шести десятков строк. Отдельного контрола для этого не нужно:
                // заголовки секций сами работают навигацией.
                ForEach(results.builtInGroups) { group in
                    Section {
                        ForEach(group.foods) { food in
                            foodRow(food)
                                .contentShape(Rectangle())
                                .onTapGesture { add(food, savable: true) }
                        }
                    } header: {
                        Label(group.category.title, systemImage: group.category.icon)
                    }
                }
            }
        }
    }

    /// Пикер теперь хранит и время, поэтому подменять его текущим больше не нужно.
    private var entryDate: Date { selectedDate }

    /// Вынесено из модификатора: со switch внутри ViewBuilder компилятор
    /// не укладывается в разумное время на проверке типов.
    @ViewBuilder
    private func servingScreen(_ target: ServingTarget) -> some View {
        let itemID = target.itemID
        if let item = draftItems.first(where: { $0.id == itemID }) {
            if case .dish(let dish) = draftSources[itemID], let grams = item.grams {
                DishQuantityView(dish: dish, grams: grams, addTitle: "Добавить",
                                 onAddAndSave: { edited in
                                     apply(edited, to: itemID)
                                     saveDraft()
                                 },
                                 remainingGrams: store.batchState(of: dish)?.remainingGrams,
                                 impactBase: impactBase(excluding: itemID),
                                 restOfMealCalories: restOfMeal(excluding: itemID),
                                 isPushed: true, mealTime: $selectedDate) { edited in
                    apply(edited, to: itemID)
                    serving = nil
                }
            } else if let amount = item.pieces.map({ $0 * 100 }) ?? item.grams, amount > 0 {
                FoodQuantityView(food: per100g(item, grams: amount, perUnit: item.pieces != nil), grams: amount,
                                 addTitle: "Добавить",
                                 onSave: saveAction(for: itemID),
                                 onAddAndSave: { edited in
                                     apply(edited, to: itemID)
                                     saveDraft()
                                 },
                                 impactBase: impactBase(excluding: itemID),
                                 restOfMealCalories: restOfMeal(excluding: itemID),
                                 isPushed: true, mealTime: $selectedDate) { edited in
                    apply(edited, to: itemID)
                    // Закрываем сами: экран показан из этого состояния, убрать его надо
                    // тем же, чем открыли.
                    serving = nil
                }
            }
        }
    }

    /// Калории остального приёма — чтобы кнопка на экране веса называла весь приём.
    private func restOfMeal(excluding itemID: UUID) -> Int {
        draftItems.filter { $0.id != itemID }.reduce(0) { $0 + $1.calories }
    }

    /// Новый вес — в ту же позицию.
    ///
    /// Правим поля на месте, а не подменяем элемент целиком: у нового `MealItem` новый
    /// идентификатор, экран веса открыт по старому — и после «Готово» он оставался
    /// показанным, но уже ничего не находил: чёрный экран с одной стрелкой назад.
    private func apply(_ edited: MealItem, to itemID: UUID) {
        guard let index = draftItems.firstIndex(where: { $0.id == itemID }) else { return }
        draftItems[index].name = edited.name
        draftItems[index].calories = edited.calories
        draftItems[index].macros = edited.macros
        draftItems[index].grams = edited.grams
        draftItems[index].pieces = edited.pieces
    }


    /// Добавленный продукт обратно в «на 100 г», чтобы править вес тем же экраном
    /// порции. Сам продукт в приёме пищи не хранится — там уже посчитанное.
    ///
    /// Продукт «на штуку» возвращается «на одну штуку»: `grams` для него —
    /// штуки, переведённые в сотни.
    /// День и набранный приём — для «после этого приёма» на экране порции.
    ///
    /// Только за сегодня: норма и съеденное известны на сегодня, а запись
    /// задним числом сравнивать с сегодняшним остатком — вводить в
    /// заблуждение. Дополняя приём, его запись уже в «съедено» и одновременно
    /// в черновике, поэтому из дня она вычитается: иначе посчитали бы дважды.
    ///
    /// - Parameter excluding: правка уже набранного — сама эта строка не в
    ///   чёрновике, её заменяет выбираемая порция.
    private func impactBase(excluding itemID: UUID? = nil) -> MealImpact.Base? {
        let calendar = Calendar.current
        guard calendar.isDateInToday(selectedDate), store.adaptedTodayGoal > 0 else { return nil }
        var consumed = store.consumedToday
        var macros = store.macrosToday
        if let entry = appendingTo, calendar.isDateInToday(entry.date) {
            consumed -= entry.calories
            macros = Macros(protein: macros.protein - entry.macros.protein,
                            fat: macros.fat - entry.macros.fat,
                            carbs: macros.carbs - entry.macros.carbs)
        }
        let draft = draftItems.filter { $0.id != itemID }
        return MealImpact.Base(
            day: MealImpact.Day(goal: store.adaptedTodayGoal,
                                consumed: max(0, consumed),
                                macros: macros,
                                proteinTarget: store.proteinTarget,
                                fatTarget: store.fatTarget,
                                carbsTarget: store.carbsTarget),
            draftCalories: draft.reduce(0) { $0 + $1.calories },
            draftMacros: draft.reduce(Macros.zero) { $0 + $1.macros })
    }

    private func per100g(_ item: MealItem, grams: Double, perUnit: Bool = false) -> FoodItem {
        let factor = 100 / grams
        let food = FoodItem(name: item.name,
                            caloriesPer100g: Int((Double(item.calories) * factor).rounded()),
                            protein: item.macros.protein * factor,
                            fat: item.macros.fat * factor,
                            carbs: item.macros.carbs * factor)
        food.isPerUnit = perUnit
        return food
    }

    /// «В мои продукты» на экране веса — для продукта из базы, которого там ещё нет.
    /// Сохраняется сам продукт, а не пересчитанная позиция: у него витамины и порция.
    private func saveAction(for itemID: UUID) -> (() -> Void)? {
        guard case .food(let food, savable: true) = draftSources[itemID], !isSaved(food) else { return nil }
        return { saveToMyFoods(food) }
    }

    // MARK: - Добавить в приём одним касанием

    /// Всё, что ложится в приём, ложится с движением: без него состав появлялся
    /// рывком, и было не видно, что тап сработал. Поиск и списки неподвижны —
    /// анимируется только эта запись в черновик.
    private func appendToDraft(_ items: [MealItem]) {
        withAnimation(.snappy) { draftItems.append(contentsOf: items) }
    }

    /// Тап по строке кладёт её в приём с той порцией, что в строке. Вес правят потом,
    /// нажав на позицию уже в приёме.
    ///
    /// Уже лежащее второй раз не добавляется: две порции — это вес позиции, а не две
    /// одинаковые строки.
    private func add(_ item: MealItem, source: DraftSource?) {
        if !draftItems.contains(where: { $0.name == item.name }) {
            appendToDraft([item])
            draftSources[item.id] = source
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        guard isSearching else { return }
        // Найденное добавлено — следующий продукт ищут с чистого листа, и приём
        // возвращается наверх. Со следующего тика: сброс строки в момент нажатия
        // пересобирал бы список под пальцем.
        Task { @MainActor in
            setQuery("")
            scrollToTopTicket += 1
        }
    }

    private func add(_ food: FoodItem, savable: Bool) {
        let item = Self.quickItem(for: food, usualGrams: usualGrams(food))
        logChoice(food.name, source: "food", grams: item.grams)
        add(item, source: .food(food, savable: savable))
    }

    private func add(_ dish: Dish) {
        let item = Self.quickItem(for: dish, remainingGrams: store.batchState(of: dish)?.remainingGrams)
        logChoice(dish.name, source: "dish", grams: item.grams)
        add(item, source: .dish(dish))
    }

    /// «Обычно вместе»: с тем весом, с которым это обычно кладут.
    private func add(_ pair: MealPairs.Suggestion) {
        let item = MealItem(name: pair.name, calories: pair.calories, macros: pair.macros,
                            grams: pair.grams ?? 100)
        logChoice(pair.name, source: "pair", grams: item.grams)
        add(item, source: store.foodNamed(pair.name).map { .food($0, savable: false) })
    }

    /// Записать в журнал поиска, что выбрали.
    ///
    /// Раньше выбор писался только из быстрого добавления, и нажатия на
    /// «Совпадения», базу или «Недавнее» для журнала не существовали — то есть
    /// большая часть того, что человек на самом деле выбирал. Пишем только
    /// во время поиска: выбор без запроса ничего не говорит о сортировке.
    private func logChoice(_ name: String, percent: Double? = nil, source: String, grams: Double? = nil) {
        let query = results.term
        guard !query.isEmpty else { return }
        SearchEventLog.shared.log(SearchEvent(
            id: UUID(),
            query: query,
            shown: [],
            selected: ShownItem(name: name, percent: percent, source: source, rank: nil),
            selectedGrams: grams,
            timestamp: Date(),
            session: searchSession
        ))
    }

    /// Кладём черновик в дневник: новой записью или поверх дополняемой.
    private func saveDraft() {
        guard !draftItems.isEmpty else { return }
        let grams = draftItems.count == 1 ? draftItems[0].grams : nil
        // Состав кладём всегда: по склеенному имени приём потом не разобрать,
        // и всё, что считается по продуктам — «Недавнее», категории рациона,
        // клетчатка, — теряет из виду половину съеденного.
        let components = draftItems.map {
            EntryComponent(name: $0.name, calories: $0.calories, macros: $0.macros,
                           grams: $0.grams, pieces: $0.pieces)
        }
        if let entry = appendingTo {
            store.updateEntry(entry, name: mealName, calories: draftTotalCalories,
                              macros: draftTotalMacros, grams: grams, date: entryDate,
                              components: components)
        } else {
            store.add(name: mealName, calories: draftTotalCalories,
                      macros: draftTotalMacros, grams: grams, date: entryDate,
                      components: components)
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        finish()
    }

    private func isSaved(_ food: FoodItem) -> Bool {
        store.isInMyFoods(food)
    }

    private func saveToMyFoods(_ food: FoodItem) {
        store.saveToMyFoods(food)
        refreshResults()
    }

    /// Закрывает экран после сохранения — одним движением.
    ///
    /// Экран добавления открыт поверх «Сегодня», а порция и «только калории» —
    /// внутри него. Раньше на сохранении они уезжали по очереди: сначала порция,
    /// потом сам экран, две анимации подряд, и запись еды выглядела медленной.
    /// Потом снимали всё без анимации — быстро, но «Сегодня» появлялось рывком.
    ///
    /// Теперь уезжает только сам экран, одной системной анимацией, а порцию
    /// и лист калорий не трогаем: они уходят вместе с ним, как есть. Закрой их
    /// отдельно — и снова получатся две анимации, одна за другой.
    private func finish() {
        if let onFinish {
            onFinish()
        } else {
            dismiss()
        }
    }

    /// Сколько этого продукта человек обычно кладёт — или nil, если привычки нет.
    private func usualGrams(_ food: FoodItem) -> Double? {
        usualPortions[food.name.lowercased()]
    }

    /// Строка продукта: с привычной порцией, если она есть.
    ///
    /// «100 г» у творога — единица измерения, а не то, сколько его едят.
    /// Своя порция показывает калории той тарелки, которую человек на самом
    /// деле положит, и открывает экран порции уже с ней.
    private func foodRow(_ food: FoodItem) -> some View {
        // Лежащее в приёме показывает свой вес там, остальное — тот, с которым
        // ляжет по тапу.
        let shown = draftItem(named: food.name)
            ?? Self.quickItem(for: food, usualGrams: usualGrams(food))
        return FoodRow(
            name: food.name,
            calories: shown.calories,
            // Плотность на 100 г у продукта «на штуку» неизвестна: его число —
            // на штуку, и по нему строка изобразила бы плотность, которой нет.
            caloriesPer100g: food.isPerUnit ? nil : food.caloriesPer100g,
            portion: "",
            macros: shown.macros,
            micros: shown.grams.map {
                store.notableMicronutrients(forFoodNamed: food.name, grams: $0)
            } ?? [],
            offersVitamins: store.foodsOfferedVitamins.contains(food.id),
            traits: food.traits,
            remove: removal(of: food.name),
            portionMenu: portionMenu(for: food, shown: shown,
                                     source: .food(food, savable: true))
        )
    }

    /// Что кладётся в приём тапом по строке: обычная порция, иначе порция продукта,
    /// иначе сто граммов. Продукту «на штуку» — одна штука.
    static func quickItem(for food: FoodItem, usualGrams: Double?) -> MealItem {
        if food.isPerUnit {
            return MealItem(name: food.name, calories: food.caloriesPer100g,
                            macros: food.macrosPer100g, grams: nil, pieces: 1)
        }
        let grams = usualGrams ?? (food.defaultGrams > 0 ? food.defaultGrams : 100)
        return MealItem(name: food.name,
                        calories: Int((Double(food.caloriesPer100g) * grams / 100).rounded()),
                        macros: food.macrosPer100g.portion(grams: grams),
                        grams: grams, pieces: nil)
    }

    /// Веса в меню строки: круглые, порция самого продукта и обычная — по
    /// порядку и без повторов.
    static func portionChoices(usual: Double?, standard: Double) -> [Double] {
        let all = [50, 100, 150, 200, 250, 300, standard] + [usual].compactMap { $0 }
        return Set(all.map { $0.rounded() }.filter { $0 > 0 }).sorted()
    }

    /// Позиция приёма с выбранным количеством: граммы, а у продукта «на штуку»
    /// — штуки.
    static func item(for food: FoodItem, amount: Double) -> MealItem {
        let factor = food.isPerUnit ? amount : amount / 100
        return MealItem(name: food.name,
                        calories: Int((Double(food.caloriesPer100g) * factor).rounded()),
                        macros: food.macrosPer100g.portion(grams: factor * 100),
                        grams: food.isPerUnit ? nil : amount,
                        pieces: food.isPerUnit ? amount : nil)
    }

    static func item(for dish: Dish, grams: Double) -> MealItem {
        MealItem(name: dish.name,
                 calories: Int((Double(dish.caloriesPer100g) * grams / 100).rounded()),
                 macros: dish.macrosPer100g.portion(grams: grams),
                 grams: grams)
    }

    // MARK: - Вес прямо в строке

    /// Позиция приёма с этим названием — её вес и показывает строка.
    private func draftItem(named name: String) -> MealItem? {
        draftItems.last { $0.name == name }
    }

    /// Выбранный вес кладёт продукт в приём, а у лежащего там — меняет.
    private func choose(_ item: MealItem, source: DraftSource) {
        if let existing = draftItem(named: item.name) {
            apply(item, to: existing.id)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else {
            logChoice(item.name, source: source.logName, grams: item.grams)
            add(item, source: source)
        }
    }

    /// «Другой вес…»: экран граммовки открывается по позиции приёма, поэтому
    /// сначала продукт кладётся туда с тем весом, что стоит в строке.
    private func chooseOther(_ item: MealItem, source: DraftSource) {
        if draftItem(named: item.name) == nil { choose(item, source: source) }
        if let added = draftItem(named: item.name) { serving = ServingTarget(itemID: added.id) }
    }

    private func portionMenu(for food: FoodItem, shown: MealItem,
                             source: DraftSource) -> FoodRow.PortionMenu {
        let usual = food.isPerUnit ? nil : usualGrams(food)
        let standard = food.defaultGrams > 0 ? food.defaultGrams : 100
        let amounts: [Double] = food.isPerUnit ? [1, 2, 3, 4]
            : Self.portionChoices(usual: usual, standard: standard)
        return FoodRow.PortionMenu(
            label: PortionLabel.text(grams: shown.grams, pieces: shown.pieces) ?? "",
            options: amounts.map { amount in
                let item = Self.item(for: food, amount: amount)
                let weight = PortionLabel.text(grams: item.grams, pieces: item.pieces) ?? ""
                let title = amount == usual?.rounded()
                    ? String(format: String(localized: "обычно %@"), weight) : weight
                return .init(title: title) { choose(item, source: source) }
            },
            other: { chooseOther(shown, source: source) })
    }

    private func portionMenu(for dish: Dish, shown: MealItem) -> FoodRow.PortionMenu {
        FoodRow.PortionMenu(
            label: PortionLabel.text(grams: shown.grams, pieces: shown.pieces) ?? "",
            options: Self.portionChoices(usual: nil, standard: dish.servingGrams).map { grams in
                let item = Self.item(for: dish, grams: grams)
                return .init(title: PortionLabel.text(grams: grams, pieces: nil) ?? "") {
                    choose(item, source: .dish(dish))
                }
            },
            other: { chooseOther(shown, source: .dish(dish)) })
    }

    /// Блюдо в приём одним касанием: порция по умолчанию, а если в кастрюле осталось
    /// меньше — остаток. То же число, что предложил бы экран порции.
    static func quickItem(for dish: Dish, remainingGrams: Double?) -> MealItem {
        let grams: Double
        if let remainingGrams, remainingGrams > 0, remainingGrams < dish.servingGrams {
            grams = remainingGrams
        } else {
            grams = dish.servingGrams
        }
        return MealItem(name: dish.name,
                        calories: Int((Double(dish.caloriesPer100g) * grams / 100).rounded()),
                        macros: dish.macrosPer100g.portion(grams: grams),
                        grams: grams)
    }

    private func dishRow(_ dish: Dish) -> some View {
        let shown = draftItem(named: dish.name)
            ?? Self.quickItem(for: dish, remainingGrams: store.batchState(of: dish)?.remainingGrams)
        return FoodRow(
            name: dish.name,
            calories: shown.calories,
            caloriesPer100g: dish.caloriesPer100g,
            portion: "",
            macros: shown.macros,
            micros: store.notableMicronutrients(forFoodNamed: dish.name,
                                                grams: shown.grams ?? dish.servingGrams),
            traits: dish.traits,
            remove: removal(of: dish.name),
            portionMenu: portionMenu(for: dish, shown: shown)
        )
    }
}

/// Когда набранный приём нельзя терять от случайного смахивания.
///
/// Вынесено из экрана, чтобы правило проверялось тестом: на самом листе
/// смахивание не нажать из юнит-теста. Кнопки «Отмена» и крестик спрашивать
/// не должны — их нажимают нарочно.
nonisolated enum MealDraftGuard {
    /// Есть ли набранное, чего нет в дневнике. При дополнении записи первой
    /// строкой черновика идёт она сама, и это не набранное: открыл, ничего
    /// не добавил — закрыть можно как обычно.
    static func hasUnsavedWork(count: Int, appending: Bool) -> Bool {
        count > (appending ? 1 : 0)
    }
}

/// Пробрасывает наружу `\.isSearching`: снаружи `.searchable` это окружение
/// уже недоступно, а внутри списка — доступно.
private struct SearchActivityReader: View {
    @Environment(\.isSearching) private var isSearching
    @Binding var isActive: Bool

    var body: some View {
        Color.clear
            .onChange(of: isSearching) { _, newValue in
                // Без анимации: список перестраивается вместе с раскрытием строки
                // поиска, и на анимированном исчезновении секций сквозь них
                // просвечивала светлая подложка.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { isActive = newValue }
            }
    }
}
