import Testing
import UIKit
import Foundation
import SwiftData
@testable import Calories

// MARK: - Микронутриенты за день

/// Главное здесь — не арифметика, а честность про то, на какой части дня
/// число посчитано. Витаминов не будет ни у своей еды, ни у товаров из
/// Open Food Facts, и «железо 8 мг» при половине дня без данных читается как
/// дефицит, которого может не быть.
@MainActor
@Suite(.serialized)
struct MicronutrientDayTests {
    private let container: ModelContainer
    private let store: CalorieStore

    init() async throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
            BodyMeasurement.self, FastDay.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        store = CalorieStore(context: container.mainContext,
                             defaults: TestDefaults.make(), groupDefaults: nil)
        store.dailyGoal = 2000
    }

    /// Продукт из встроенной базы, у которого точно есть состав.
    private func spinach() -> FoodItem {
        FoodDatabase.items.first { !$0.micronutrients.isEmpty && $0.name == "Spinach" }
            ?? FoodDatabase.items.first { !$0.micronutrients.isEmpty }!
    }

    @Test func anEmptyDayHasNothingAndNoCoverage() {
        let day = store.micronutrients(on: Date())
        #expect(day.totals.isEmpty)
        #expect(day.coverage == 0)
        #expect(!day.isTrustworthy)
    }

    @Test func aKnownProductContributesItsNutrientsScaledByWeight() {
        let food = spinach()
        let ironPer100g = food.micronutrients[.iron]
        store.add(name: food.name, calories: 46, macros: food.macrosPer100g, grams: 200)

        let day = store.micronutrients(on: Date())
        #expect(day.coverage == 1)
        if let ironPer100g {
            // Двести грамм — двойная порция состава.
            #expect(abs((day.totals[.iron] ?? 0) - ironPer100g * 2) < 0.001)
        }
    }

    @Test func foodWeKnowNothingAboutLowersCoverageInsteadOfCountingAsZero() {
        // Своя еда состава не несёт. Прибавить ноль означало бы объявить
        // дефицит там, где данных просто нет.
        let food = spinach()
        store.add(name: food.name, calories: 100, macros: food.macrosPer100g, grams: 100)
        store.add(name: "Шаурма у дома", calories: 900, macros: .zero, grams: 400)

        let day = store.micronutrients(on: Date())
        #expect(day.totalCalories == 1000)
        #expect(day.coveredCalories == 100)
        #expect(abs(day.coverage - 0.1) < 0.001)
        #expect(!day.isTrustworthy, "На десятой части дня показывать число нельзя")
    }

    // MARK: - Блюда

    @Test func aDishTakesItsCompositionFromIngredients() {
        let food = spinach()
        let ironPer100g = food.micronutrients[.iron] ?? 0
        // Двести грамм известного и ничего больше: состав блюда на сто грамм
        // обязан совпасть с составом продукта на сто грамм.
        let profile = DishNutrients.profile(
            of: [DishIngredient(foodName: food.name,
                                caloriesPer100g: 23, macrosPer100g: .zero, grams: 200)],
            composition: { _ in food.micronutrients }
        )
        #expect(profile?.coverage == 1)
        #expect(abs((profile?.per100g[.iron] ?? 0) - ironPer100g) < 0.001)
    }

    @Test func anUnknownIngredientLowersDishCoverageWithoutInflatingIt() {
        let food = spinach()
        let ironPer100g = food.micronutrients[.iron] ?? 0
        let profile = DishNutrients.profile(
            of: [
                DishIngredient(foodName: food.name,
                               caloriesPer100g: 23, macrosPer100g: .zero, grams: 100),
                DishIngredient(foodName: "Бабушкин соус",
                               caloriesPer100g: 300, macrosPer100g: .zero, grams: 100)
            ],
            composition: { name in name == food.name ? food.micronutrients : nil }
        )
        #expect(abs((profile?.coverage ?? 0) - 0.5) < 0.001)
        // Половина блюда без состава не получает состав второй половины:
        // на сто грамм блюда железа ровно половина от продукта.
        #expect(abs((profile?.per100g[.iron] ?? 0) - ironPer100g / 2) < 0.001)
    }

    @Test func aDishOfOnlyUnknownFoodHasNoProfileAtAll() {
        let profile = DishNutrients.profile(
            of: [DishIngredient(foodName: "Соус", caloriesPer100g: 300,
                                macrosPer100g: .zero, grams: 100)],
            composition: { _ in nil }
        )
        #expect(profile == nil, "Пустой состав — это отсутствие данных, а не нули")
    }

    @Test func aHalfKnownDishCoversOnlyHalfOfItsCaloriesInTheDay() {
        let food = spinach()
        let dish = Dish(name: "Салат из непонятного", ingredients: [
            DishIngredient(foodName: food.name, caloriesPer100g: 23,
                           macrosPer100g: .zero, grams: 100),
            DishIngredient(foodName: "Бабушкин соус", caloriesPer100g: 300,
                           macrosPer100g: .zero, grams: 100)
        ])
        container.mainContext.insert(dish)
        store.refresh()

        store.add(name: dish.name, calories: 400, macros: .zero, grams: 200)
        let day = store.micronutrients(on: Date())
        #expect(day.totalCalories == 400)
        // Половина ингредиентов без состава — половина калорий записи остаётся
        // непокрытой, иначе день объявлен изученным сильнее, чем он изучен.
        #expect(day.coveredCalories == 200)
    }

    /// Состав, вписанный с упаковки, — измерение: день по нему посчитан целиком.
    @Test func aCompositionTypedFromThePackageCountsInFull() {
        store.addCustomFood(name: "Протеин мой", caloriesPer100g: 388,
                            protein: 78, fat: 5, carbs: 6, category: .dairy,
                            micronutrients: Micronutrients([.calcium: 400, .sodium: 300,
                                                            .vitaminB6: 0.8]))
        store.add(name: "Протеин мой", calories: 388, macros: Macros(protein: 78, fat: 5, carbs: 6),
                  grams: 100)

        let day = store.micronutrients(on: Date())
        #expect(day.coveredCalories == 388, "Этикетка — не оценка")
        #expect(!day.hasEstimates)
        #expect(day.totals[.calcium] == 400)
    }

    /// Перенесённый с похожей еды — оценка: он стоит шесть десятых дня, и день
    /// об этом говорит.
    @Test func aBorrowedCompositionCountsForLess() {
        store.addCustomFood(name: "Творог мой", caloriesPer100g: 121,
                            protein: 18, fat: 5, carbs: 3.4, category: .dairy,
                            micronutrients: Micronutrients([.calcium: 120, .vitaminB12: 0.4]),
                            catalogID: 1865964, micronutrientsAreEstimated: true)
        store.add(name: "Творог мой", calories: 121, macros: Macros(protein: 18, fat: 5, carbs: 3.4),
                  grams: 100)

        let day = store.micronutrients(on: Date())
        #expect(day.coveredCalories == Int((121 * NutrientProfile.estimateCoverage).rounded()))
        #expect(day.hasEstimates)
        #expect(day.estimatedCalories == 121)
    }

    @Test func fiberIsCountedOnItsOwnCoverageNotTheVitaminOne() {
        // Товар из Open Food Facts приносит одну клетчатку: витаминов там нет
        // и не будет. Раньше такой день прятал клетчатку вместе с витаминами,
        // хотя по ней он посчитан целиком.
        let yogurt = FoodItem(name: "Йогурт из магазина", caloriesPer100g: 60, protein: 5, fat: 2, carbs: 4)
        yogurt.micronutrients = Micronutrients([.fiber: 2])
        container.mainContext.insert(yogurt)
        store.refresh()
        store.add(name: yogurt.name, calories: 600, macros: .zero, grams: 1000)

        let day = store.micronutrients(on: Date())
        #expect(day.fiberCoverage == 1, "Клетчатка известна у всего съеденного")
        #expect(day.fiber == 20, "2 г на сто грамм при килограмме — двадцать грамм")
        #expect(!day.isTrustworthy, "Витаминов у такой еды нет, и день по ним не покрыт")
    }

    /// На тонком дне клетчатка не прячется, а говорит нижнюю границу.
    ///
    /// Раньше здесь ожидался `nil`: число на десятой части дня считалось
    /// выдумкой. Для витаминов это так и есть — неизвестная часть дня может
    /// сказать что угодно. Но клетчатка складывается: если в известной части
    /// её два грамма, то во всём дне её не меньше двух. Прятать это значило
    /// показывать прочерк, который человек читает как «ты её не ел», — а у
    /// человека с десятками своих продуктов порог не набирался никогда.
    @Test func fiberShowsALowerBoundOnAThinDay() {
        let yogurt = FoodItem(name: "Йогурт из магазина", caloriesPer100g: 60, protein: 5, fat: 2, carbs: 4)
        yogurt.micronutrients = Micronutrients([.fiber: 2])
        container.mainContext.insert(yogurt)
        store.refresh()
        store.add(name: yogurt.name, calories: 100, macros: .zero, grams: 100)
        store.add(name: "Шаурма у дома", calories: 900, macros: .zero, grams: 400)

        let day = store.micronutrients(on: Date())
        #expect(day.fiber == 2, "Столько её точно съедено")
        #expect(day.fiberIsPartial, "Про остальной день мы не знаем — это нижняя граница")
    }

    @Test func anEntryWithoutWeightCannotBeCounted() {
        // «Просто 300 ккал» — состав задан на сто грамм, а граммов нет.
        store.add(name: "Быстрая запись", calories: 300)
        let day = store.micronutrients(on: Date())
        #expect(day.coveredCalories == 0)
        #expect(day.totalCalories == 300)
    }

    @Test func theShareOfTheNormIsHiddenUntilTheDayIsCoveredEnough() {
        let food = spinach()
        store.add(name: food.name, calories: 50, macros: food.macrosPer100g, grams: 100)
        store.add(name: "Неизвестное", calories: 950, macros: .zero, grams: 300)
        #expect(store.shareOfDailyValue(.iron, on: Date()) == nil,
                "При покрытии 5% доля нормы — выдумка")

        store.add(name: food.name, calories: 2000, macros: food.macrosPer100g, grams: 100)
        let share = store.shareOfDailyValue(.iron, on: Date())
        #expect(share != nil, "Когда день покрыт, долю показывать можно")
    }

    @Test func aPortionIsMarkedOnlyForWhatItIsGenuinelyRichIn() {
        // Порог — пятая часть суточной нормы, привычная граница «хороший
        // источник». Ниже неё значки были бы на каждой строке: следовые
        // количества почти всего есть почти во всём.
        let nutrients = Micronutrients([.iron: 3.6, .zinc: 0.1])
        let marked = nutrients.notable(inGrams: 100)
        #expect(marked == [.iron], "3.6 мг железа — это 20% нормы, 0.1 мг цинка — меньше процента")
    }

    @Test func aBiggerPortionCrossesTheThresholdWhereASmallOneDoesNot() {
        // Значок относится к съеденному, а не к ста граммам: полбанки тунца и
        // ложка тунца — разные вещи.
        let nutrients = Micronutrients([.iron: 1.8])
        #expect(nutrients.notable(inGrams: 100).isEmpty)
        #expect(nutrients.notable(inGrams: 300) == [.iron])
    }

    @Test func theHeaviestContributionComesFirst() {
        // Показываем не больше трёх значков, поэтому порядок решает, какие
        // именно человек увидит.
        let nutrients = Micronutrients([.iron: 5.4, .calcium: 1300, .zinc: 2.2])
        let marked = nutrients.notable(inGrams: 100)
        #expect(marked.first == .calcium, "Кальций на сто процентов нормы, железо на тридцать")
        #expect(marked.count == 3)
    }

    @Test func nothingIsMarkedWhenCompositionIsUnknown() {
        #expect(Micronutrients().notable(inGrams: 200).isEmpty)
    }

    @Test func everyNutrientHasASymbolForTheBadge() {
        // Значок подписан символом, а не названием: «Ca» помещается в строку,
        // «Кальций» нет. Пустой символ оставил бы пустую капсулу.
        var seen = Set<String>()
        for nutrient in Micronutrient.allCases {
            #expect(!nutrient.symbol.isEmpty)
            #expect(nutrient.symbol.count <= 3)
            #expect(seen.insert(nutrient.symbol).inserted, "\(nutrient.symbol) повторяется")
        }
    }

    @Test func sodiumIsACeilingAndNotAGoal() {
        // Единственный нутриент в списке, который не надо «набирать». Если
        // показать его как недовыполненную норму, человек начнёт досаливать.
        #expect(Micronutrient.sodium.isCeiling)
        for nutrient in Micronutrient.allCases where nutrient != .sodium {
            #expect(!nutrient.isCeiling, "\(nutrient.rawValue) целью быть должен")
        }
    }

    @Test func everyNutrientHasANormToCompareWith() {
        for nutrient in Micronutrient.allCases {
            #expect(nutrient.dailyValue > 0, "\(nutrient.rawValue) не с чем сравнивать")
        }
    }
}

// MARK: - Связь своего продукта с каталогом

/// Свой продукт может занять витамины у строки каталога: с упаковки человек
/// переписывает калории и БЖУ, а витаминов там не бывает. Значения при этом
/// копируются, а не читаются по ссылке — иначе правка каталога молча меняла бы
/// историю дневника задним числом.
@MainActor
@Suite(.serialized)
struct CatalogLinkTests {
    private let container: ModelContainer
    private let store: CalorieStore

    init() async throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
            BodyMeasurement.self, FastDay.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        store = CalorieStore(context: container.mainContext,
                             defaults: TestDefaults.make(), groupDefaults: nil)
    }

    @Test func ownNumbersSurviveTakingVitaminsFromTheCatalog() {
        let source = FoodCatalog.all.first { !$0.micronutrients.isEmpty }!
        store.addCustomFood(name: "Творог мой", caloriesPer100g: 90,
                            protein: 17, fat: 1, carbs: 3, category: .dairy,
                            micronutrients: source.micronutrients, catalogID: source.id)

        let saved = store.customFoods.first!
        // Числа с упаковки точнее любого справочника — их не трогаем.
        #expect(saved.caloriesPer100g == 90)
        #expect(saved.protein == 17)
        #expect(!saved.micronutrients.isEmpty)
        #expect(saved.catalogID == source.id)
    }

    @Test func theLinkIsRememberedSoItCanBeShownAndUndone() {
        let source = FoodCatalog.all.first { !$0.micronutrients.isEmpty }!
        store.addCustomFood(name: "Своё", caloriesPer100g: 100, protein: 5, fat: 5, carbs: 5,
                            micronutrients: source.micronutrients, catalogID: source.id)
        let food = store.customFoods.first!

        store.updateCustomFood(food, name: "Своё", caloriesPer100g: 100,
                               protein: 5, fat: 5, carbs: 5,
                               micronutrients: Micronutrients(), catalogID: nil)
        #expect(store.customFoods.first?.micronutrients.isEmpty == true)
        #expect(store.customFoods.first?.catalogID == nil)
    }

    @Test func theLinkSurvivesABackupAndRestore() throws {
        let source = FoodCatalog.all.first { !$0.micronutrients.isEmpty }!
        store.addCustomFood(name: "Творог мой", caloriesPer100g: 90,
                            protein: 17, fat: 1, carbs: 3, category: .dairy,
                            micronutrients: source.micronutrients, catalogID: source.id)

        let backup = store.makeBackup()
        store.addCustomFood(name: "Лишний", caloriesPer100g: 1, protein: 0, fat: 0, carbs: 0)
        store.restore(from: backup)

        let restored = store.customFoods.first { $0.name == "Творог мой" }
        #expect(store.customFoods.count == 1)
        #expect(restored?.catalogID == source.id)
        #expect(restored?.micronutrients.isEmpty == false)
    }
}

// MARK: - Недавнее

/// «Недавнее» — это и съеденное, и заведённое. И считается оно один раз на
/// изменение данных: вычисляемым свойством оно пробегало всю историю дневника
/// и создавало объекты SwiftData на каждую перерисовку, то есть на каждое
/// нажатие клавиши в поиске.
@MainActor
@Suite(.serialized)
struct RecentFoodTests {
    private let container: ModelContainer
    private let store: CalorieStore

    init() async throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
            BodyMeasurement.self, FastDay.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        store = CalorieStore(context: container.mainContext,
                             defaults: TestDefaults.make(), groupDefaults: nil)
    }

    @Test func itIsCachedRatherThanRebuiltOnEveryRead() {
        store.add(name: "Овсянка", calories: 300, grams: 250)
        let first = store.recentFoods.first
        let second = store.recentFoods.first
        #expect(first != nil)
        #expect(first === second,
                "Недавнее обязано быть кэшем: пересобираясь на каждое чтение, оно тормозит ввод")
    }

    @Test func aLongHistoryDoesNotProduceALongList() {
        // Раньше объект создавался на каждое уникальное название за всю историю.
        for index in 0..<200 {
            store.add(name: "Продукт \(index)", calories: 100, grams: 100,
                      date: Date().addingTimeInterval(-Double(index) * 3600))
        }
        #expect(store.recentFoods.count == CalorieStore.recentLimit)
    }

    @Test func aJustCreatedProductCountsAsRecent() {
        // Продукт заводят ровно тогда, когда собираются им пользоваться.
        store.addCustomFood(name: "Мой творог", caloriesPer100g: 90,
                            protein: 17, fat: 1, carbs: 3, category: .dairy)
        #expect(store.recentFoods.contains { $0.name == "Мой творог" })
    }

    @Test func eatenAndCreatedAreOrderedTogetherByRecency() {
        store.add(name: "Съеденное давно", calories: 200, grams: 100,
                  date: Date().addingTimeInterval(-86_400))
        store.addCustomFood(name: "Заведённое сейчас", caloriesPer100g: 100,
                            protein: 1, fat: 1, carbs: 1)
        #expect(store.recentFoods.first?.name == "Заведённое сейчас")
    }
}

// MARK: - Предложение витаминов

/// Метка «здесь есть что взять» на своём продукте. Важно не то, что она
/// появляется, а то, что она не появляется зря: позвать зайти туда, где брать
/// нечего или уже взято, — хуже, чем не звать вовсе.
@MainActor
@Suite(.serialized)
struct VitaminOfferTests {
    private let container: ModelContainer
    private let store: CalorieStore

    init() async throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
            BodyMeasurement.self, FastDay.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        store = CalorieStore(context: container.mainContext,
                             defaults: TestDefaults.make(), groupDefaults: nil)
    }

    @Test func aProductThatCouldBorrowVitaminsIsMarked() {
        // Название не совпадает с каталогом дословно, но поиск его находит.
        store.addCustomFood(name: "Spinach mine", caloriesPer100g: 23,
                            protein: 2.9, fat: 0.4, carbs: 3.6, category: .produce)
        let food = store.customFoods.first!
        #expect(store.foodsOfferedVitamins.contains(food.id))
    }

    @Test func aProductThatAlreadyHasVitaminsIsNotMarked() {
        let source = FoodCatalog.all.first { !$0.micronutrients.isEmpty }!
        store.addCustomFood(name: "Spinach mine", caloriesPer100g: 23,
                            protein: 2.9, fat: 0.4, carbs: 3.6, category: .produce,
                            micronutrients: source.micronutrients, catalogID: source.id)
        let food = store.customFoods.first!
        #expect(!store.foodsOfferedVitamins.contains(food.id))
    }

    @Test func aProductNamedExactlyLikeACatalogueRowIsNotMarked() {
        // Точное совпадение и так подтягивает состав по названию — звать
        // никуда не надо, брать уже нечего.
        let source = FoodCatalog.all.first { !$0.micronutrients.isEmpty }!
        store.addCustomFood(name: source.localizedName, caloriesPer100g: 50,
                            protein: 1, fat: 1, carbs: 1)
        let food = store.customFoods.first!
        #expect(!store.foodsOfferedVitamins.contains(food.id))
    }

    @Test func somethingWithNoCounterpartIsNotMarked() {
        // Раньше здесь была «Шаурма у Ашота»: у блюд каталога состава не было,
        // и предлагать им было нечего. Теперь он есть — считается по рецепту, —
        // и своя шаурма честно находит себе пару. Нужен пример, которого
        // в каталоге нет вовсе.
        store.addCustomFood(name: "Соус бабушкин", caloriesPer100g: 210,
                            protein: 12, fat: 10, carbs: 17)
        let food = store.customFoods.first!
        #expect(!store.foodsOfferedVitamins.contains(food.id))
    }

    @Test func everyDishInTheCatalogueKnowsItsComposition() {
        // Тридцать блюд каталога жили с макросами и без единого витамина, и день
        // из домашней еды показывал низкое покрытие, хотя ел человек ровно то,
        // про что каталог всё знает. Состав им считает сборщик по рецептам.
        let dishes = FoodCatalog.all.filter { $0.foodCategory == .dishes }
        #expect(dishes.count >= 25, "Блюда из каталога пропали")
        let without = dishes.filter { $0.micronutrients.isEmpty }
        #expect(without.isEmpty, "Без состава остались: \(without.map(\.en))")
    }

    @Test func aPartlyKnownDishSaysSoInsteadOfClaimingFullCoverage() {
        // У блюда, собранного из ингредиентов, часть которых без данных,
        // покрытие меньше единицы — и приложение по нему решает, показывать ли
        // значки. Заявить полное покрытие значило бы соврать умолчанием.
        let profiles = FoodCatalog.nutrientProfilesByName
        let partial = profiles.values.filter { $0.coverage < 0.999 }
        #expect(!partial.isEmpty, "Хотя бы у одного блюда покрытие неполное")
        #expect(profiles.values.allSatisfy { $0.coverage > 0 && $0.coverage <= 1 })
    }

    @Test func boiledPotatoIsNotASourceOfVitaminA() {
        // Автоподбор привязал картофель к сладкому картофелю, и варёная
        // картошка числилась с 961 мкг витамина A — то есть получала значок «A»
        // ни за что, а блюда с картошкой раздувались следом.
        let potato = FoodCatalog.all.first { $0.ru == "Картофель варёный" }
        let vitaminA = try! #require(potato).micronutrients[.vitaminA] ?? 0
        #expect(vitaminA < 10, "Витамина A в варёной картошке практически нет")
    }

    @Test func aDishFromTheCatalogueCanNowLendItsVitamins() {
        // Обратная сторона той же правки, и ради неё всё затевалось: домашняя
        // шаурма подтягивает состав у каталожной.
        store.addCustomFood(name: "Шаурма у Ашота", caloriesPer100g: 210,
                            protein: 12, fat: 10, carbs: 17)
        let food = store.customFoods.first!
        #expect(store.foodsOfferedVitamins.contains(food.id))
    }
}

// MARK: - Свойства продуктов

struct FoodTraitTests {

    private func traits(_ kcal: Int, p: Double, f: Double, c: Double, _ category: FoodCategory? = nil) -> [FoodTrait] {
        FoodTrait.traits(caloriesPer100g: kcal, macros: Macros(protein: p, fat: f, carbs: c), category: category)
    }

    @Test func cucumber_isAlmostNoCalories() {
        #expect(traits(15, p: 0.7, f: 0.1, c: 3.6) == [.almostNoCalories])
    }

    @Test func berries_eatALot() {
        #expect(traits(45, p: 1, f: 0.3, c: 10) == [.eatALot])
    }

    @Test func sweetSoda_isNotEatALot() {
        #expect(traits(42, p: 0, f: 0, c: 10.6, .drinks).isEmpty)
    }

    @Test func chickenBreast_hasThermicEffect() {
        #expect(traits(113, p: 23.6, f: 1.9, c: 0) == [.highThermicEffect])
    }

    @Test func cod_isBothLowCalorieAndThermic() {
        // Треска — 70 ккал: не «можно много», но белковая.
        #expect(traits(70, p: 16, f: 0.6, c: 0) == [.highThermicEffect])
    }

    @Test func chocolate_isEasyToOvereat() {
        #expect(traits(540, p: 6, f: 31, c: 58) == [.easyToOvereat])
    }

    @Test func nuts_areNotEasyToOvereat() {
        // Орехи почти один жир: легко переесть по калориям, но не то сочетание.
        #expect(!traits(650, p: 15, f: 60, c: 14).contains(.easyToOvereat))
    }

    @Test func rice_hasNoTraits() {
        #expect(traits(130, p: 2.7, f: 0.3, c: 28).isEmpty)
    }

    @Test func lowProteinWhiteFood_isNotThermic() {
        // Бульон: белок — больше половины калорий, но грамм слишком мало.
        #expect(!traits(15, p: 3, f: 0.2, c: 0).contains(.highThermicEffect))
    }
}

// MARK: - Разбор дня

struct DayAnalysisTests {

    private func input(protein: Double = 140, fat: Double = 60, carbs: Double = 300,
                       calories: Int = 2500, goal: Int = 2500, intent: PlanIntent = .cut,
                       isFast: Bool = false, inProgress: Bool = false) -> DayAnalysis.Input {
        .init(macros: Macros(protein: protein, fat: fat, carbs: carbs),
              calories: calories, goal: goal, intent: intent,
              proteinTarget: 136, fatTarget: 64, carbsTarget: 300,
              weightKg: 80, isFast: isFast, isInProgress: inProgress)
    }

    private func ids(_ advice: [DayAnalysis.Advice]) -> [String] { advice.map(\.id) }

    /// Белок закрыт и в норму попал — хвалим, а не молчим.
    @Test func aGoodDayIsCalledGood() {
        let result = DayAnalysis.advice(input())
        #expect(ids(result).contains("protein-ok"))
        #expect(ids(result).contains("calories-ok"))
        #expect(result.allSatisfy { $0.tone != .warning })
    }

    /// Один и тот же день на сушке и на поддержании читается по-разному.
    ///
    /// Тексты были написаны только для дефицита: на поддержании человек читал
    /// «на дефиците это главное» там, где дефицита нет, — то есть получал
    /// совет уйти от нормы, которую как раз выполняет. Проверяем сам текст, а
    /// не наличие ключа: ключ был и раньше.
    @Test func closedProteinIsWordedForThePhase() throws {
        let cut = try #require(DayAnalysis.advice(input(intent: .cut)).first { $0.id == "protein-ok" })
        let maintenance = try #require(DayAnalysis.advice(input(intent: .maintenance)).first { $0.id == "protein-ok" })
        #expect(cut.text != maintenance.text, "белок закрыт: текст одинаков на сушке и на поддержании")
    }

    @Test func lowProteinIsWordedForThePhase() throws {
        let cut = try #require(DayAnalysis.advice(input(protein: 90, intent: .cut)).first { $0.id == "protein-low" })
        let bulk = try #require(DayAnalysis.advice(input(protein: 90, intent: .bulk)).first { $0.id == "protein-low" })
        #expect(cut.text != bulk.text, "белок недобран: текст одинаков на сушке и на наборе")
    }

    @Test func anUndereatenDayIsWordedForThePhase() throws {
        let cut = try #require(DayAnalysis.advice(input(calories: 1800, intent: .cut)).first { $0.id == "calories-low" })
        let maintenance = try #require(DayAnalysis.advice(input(calories: 1800, intent: .maintenance)).first { $0.id == "calories-low" })
        #expect(cut.text != maintenance.text, "недобор калорий: текст одинаков на сушке и на поддержании")
    }

    /// Недобор белка на дефиците — главное предупреждение дня.
    @Test func lowProteinIsAWarning() {
        let result = DayAnalysis.advice(input(protein: 90))
        let protein = result.first { $0.id == "protein-low" }
        #expect(protein?.tone == .warning)
    }

    /// Чуть-чуть не хватило — это замечание, а не тревога.
    @Test func almostEnoughProteinIsJustANote() {
        let result = DayAnalysis.advice(input(protein: 125))
        #expect(result.first { $0.id == "protein-close" }?.tone == .info)
        #expect(!ids(result).contains("protein-low"))
    }

    /// Жир ниже 0.5 г/кг — про гормоны, и это предупреждение.
    @Test func fatBelowTheFloorWarnsAboutHormones() {
        let result = DayAnalysis.advice(input(fat: 30))
        #expect(result.first { $0.id == "fat-low" }?.tone == .warning)
    }

    /// Углеводы ниже RDA — предупреждение про мозг и тренировки.
    @Test func lowCarbsWarn() {
        #expect(ids(DayAnalysis.advice(input(carbs: 90))).contains("carbs-low"))
    }

    /// Недобор и перебор по калориям одинаково заметны.
    @Test func bothUnderAndOverEatingAreFlagged() {
        #expect(ids(DayAnalysis.advice(input(calories: 1800))).contains("calories-low"))
        #expect(ids(DayAnalysis.advice(input(calories: 3200))).contains("calories-high"))
    }

    /// Пока день идёт, выводов не делаем: недобор в обед — не недобор.
    @Test func anUnfinishedDayIsNotJudged() {
        let result = DayAnalysis.advice(input(protein: 20, carbs: 50, calories: 600, inProgress: true))
        #expect(!ids(result).contains("protein-low"))
        #expect(!ids(result).contains("calories-low"))
    }

    /// В день голодания разбирать нечего.
    @Test func aFastDayIsLeftAlone() {
        let result = DayAnalysis.advice(input(protein: 0, fat: 0, carbs: 0, calories: 0, isFast: true))
        #expect(ids(result) == ["fast"])
    }

    /// Пустой день молчит, а не жалуется.
    @Test func anEmptyDaySaysNothing() {
        #expect(DayAnalysis.advice(input(protein: 0, fat: 0, carbs: 0, calories: 0)).isEmpty)
    }

    /// Клетчатка: мало — замечание про сытость, достаточно — похвала.
    @Test func fiberIsJudgedWhenItIsKnown() {
        var low = input(); low.fiber = 12
        #expect(ids(DayAnalysis.advice(low)).contains("fiber-low"))
        var enough = input(); enough.fiber = 34
        #expect(ids(DayAnalysis.advice(enough)).contains("fiber-ok"))
    }

    /// Про клетчатку молчим, когда состав съеденного неизвестен: ноль там
    /// значит «не посчитали», а не «не ел».
    @Test func unknownFiberIsNotJudged() {
        let result = DayAnalysis.advice(input())
        #expect(!ids(result).contains("fiber-low"))
        #expect(!ids(result).contains("fiber-ok"))
    }

    /// Состав считается в калориях: жир весит девять на грамм.
    @Test func compositionCountsCalories() throws {
        let parts = DayAnalysis.composition(Macros(protein: 100, fat: 100, carbs: 100))
        let fat = try #require(parts.first { $0.kind == .fat })
        let protein = try #require(parts.first { $0.kind == .protein })
        #expect(fat.share > protein.share)
        #expect(abs(parts.reduce(0) { $0 + $1.share } - 1) < 0.001)
        #expect(DayAnalysis.composition(.zero).isEmpty)
    }
}

// MARK: - Разбор ответов Open Food Facts

/// Ответы источника разбираются чистыми функциями, отдельно от запроса:
/// сетевой метод тестом не проверить, а разбор — единственное место, где
/// теряются данные. Клетчатка именно так и терялась: текстовый поиск её брал,
/// а ответ по штрихкоду — нет, хотя лежала она и там.
struct OpenFoodParsingTests {

    private func data(_ json: String) -> Data { Data(json.utf8) }

    @Test func aScannedProductCarriesItsFiber() {
        let product = OpenFoodService.parseProduct(data("""
        {"status": 1, "product": {"product_name": "Хлеб цельнозерновой",
         "nutriments": {"energy-kcal_100g": 247, "proteins_100g": 9.5,
                        "fat_100g": 3.2, "carbohydrates_100g": 41, "fiber_100g": 6.8}}}
        """), barcode: "7290000000001")

        #expect(product?.name == "Хлеб цельнозерновой")
        #expect(product?.caloriesPer100g == 247)
        #expect(product?.micronutrients[.fiber] == 6.8,
                "Клетчатка из ответа по штрихкоду должна доезжать до продукта")
    }

    @Test func aScannedProductWithoutFiberKeepsAnEmptyComposition() {
        let product = OpenFoodService.parseProduct(data("""
        {"status": 1, "product": {"product_name": "Кола",
         "nutriments": {"energy-kcal_100g": 42, "carbohydrates_100g": 10.6}}}
        """), barcode: "5449000000996")

        #expect(product?.micronutrients.isEmpty == true,
                "Нуля клетчатки в ответе не было — значит, и утверждать нечего")
    }

    @Test func aProductWithoutCaloriesIsNotAProduct() {
        let product = OpenFoodService.parseProduct(data("""
        {"status": 1, "product": {"product_name": "Вода", "nutriments": {}}}
        """), barcode: "1")
        #expect(product == nil, "Дневник считает калории: без них запись бессмысленна")
    }

    @Test func anUnnamedProductIsNamedByItsBarcode() {
        let product = OpenFoodService.parseProduct(data("""
        {"status": 1, "product": {"product_name": "", "nutriments": {"energy-kcal_100g": 100}}}
        """), barcode: "7290000000001")
        #expect(product?.name.contains("7290000000001") == true)
    }

    @Test func aScannedProductKeepsItsBrand() {
        let product = OpenFoodService.parseProduct(data("""
        {"status": 1, "product": {"product_name": "Пармезан", "brands": "Golden",
         "nutriments": {"energy-kcal_100g": 393, "proteins_100g": 32, "fat_100g": 29}}}
        """), barcode: "7290000000002")

        #expect(product?.producer == "Golden")
    }

    /// В `brands` их бывает несколько через запятую. Берём головную: остальные
    /// обычно её линейки, и «Danone,活性乳酸菌, Actimel» в поле марки — это
    /// не марка, а список.
    @Test func severalBrandsCollapseToTheFirst() {
        let product = OpenFoodService.parseProduct(data("""
        {"status": 1, "product": {"product_name": "Йогурт", "brands": "Danone, Actimel",
         "nutriments": {"energy-kcal_100g": 70}}}
        """), barcode: "3")
        #expect(product?.producer == "Danone")
    }

    @Test func noBrandIsNoProducer() {
        let product = OpenFoodService.parseProduct(data("""
        {"status": 1, "product": {"product_name": "Яблоко", "brands": "  ",
         "nutriments": {"energy-kcal_100g": 52}}}
        """), barcode: "4")
        #expect(product?.producer == nil, "Пустая марка — это «нет марки», а не пустая строка")
    }

    @Test func aMissingProductIsNil() {
        #expect(OpenFoodService.parseProduct(data("{\"status\": 0}"), barcode: "1") == nil)
        #expect(OpenFoodService.parseProduct(data("<html>503</html>"), barcode: "1") == nil,
                "База иногда отвечает HTML — это не продукт, а сбой")
    }

    @Test func searchResultsCarryFiberAndSkipTheUnusable() throws {
        let items = try OpenFoodService.parseSearch(data("""
        {"products": [
          {"product_name": "Овсянка", "nutriments": {"energy-kcal_100g": 370, "proteins_100g": 13,
                                                     "fat_100g": 7, "carbohydrates_100g": 60, "fiber_100g": 10}},
          {"product_name": "", "nutriments": {"energy-kcal_100g": 100}},
          {"product_name": "Без калорий", "nutriments": {"proteins_100g": 5}}
        ]}
        """))

        #expect(items.count == 1, "Без имени или без калорий продукт в список не идёт")
        #expect(items.first?.micronutrients[.fiber] == 10)
    }

    /// С этикетки забираем всё, что производитель указал, а не одну клетчатку:
    /// натрий, кальций, железо и витамины на упаковке пишут по закону.
    @Test func theWholeLabelCompositionIsTakenNotJustFiber() {
        let product = OpenFoodService.parseProduct(data("""
        {"status": 1, "product": {"product_name": "Молоко овсяное",
         "nutriments": {"energy-kcal_100g": 52, "proteins_100g": 1, "fat_100g": 1.5,
                        "carbohydrates_100g": 8, "calcium_100g": 0.12,
                        "vitamin-d_100g": 0.0000015, "vitamin-b12_100g": 0.00000038,
                        "sodium_100g": 0.0428}}}
        """), barcode: "7290000000002")

        // Open Food Facts отдаёт состав в граммах: 0.12 г кальция — это 120 мг,
        // а 1.5 мкг витамина D приезжают как 0.0000015 г.
        #expect(product?.micronutrients[.calcium] == 120)
        #expect(abs((product?.micronutrients[.vitaminD] ?? 0) - 1.5) < 0.001)
        #expect(abs((product?.micronutrients[.sodium] ?? 0) - 42.8) < 0.001)
        #expect(abs((product?.micronutrients[.vitaminB12] ?? 0) - 0.38) < 0.001)
    }

    /// Соль на упаковке пишут чаще натрия — это одно и то же вещество.
    @Test func saltStandsInForSodium() {
        let product = OpenFoodService.parseProduct(data("""
        {"status": 1, "product": {"product_name": "Хумус",
         "nutriments": {"energy-kcal_100g": 185, "salt_100g": 1.25}}}
        """), barcode: "3")
        #expect(abs((product?.micronutrients[.sodium] ?? 0) - 500) < 0.001)
    }

    /// Ноль в Open Food Facts чаще значит «импортёр заполнил поле», а не «в
    /// продукте этого нет»: у томатного соуса витамин A стоит нулём, хотя
    /// каротин там есть. На нуле день насчитал бы дефицит из ничего.
    @Test func zerosFromTheImporterAreNotData() {
        let product = OpenFoodService.parseProduct(data("""
        {"status": 1, "product": {"product_name": "Соус",
         "nutriments": {"energy-kcal_100g": 90, "vitamin-a_100g": 0, "iron_100g": 0,
                        "sodium_100g": 0.384}}}
        """), barcode: "4")
        #expect(product?.micronutrients[.vitaminA] == nil)
        #expect(product?.micronutrients[.iron] == nil)
        #expect(product?.micronutrients[.sodium] != nil)
    }

    /// Перепутанная единица приезжает как правда: кальций на порцию, вписанный
    /// в поле «на сто грамм», даёт сорок граммов кальция.
    @Test func anImpossibleAmountIsRefused() {
        let product = OpenFoodService.parseProduct(data("""
        {"status": 1, "product": {"product_name": "Добавка",
         "nutriments": {"energy-kcal_100g": 300, "calcium_100g": 40}}}
        """), barcode: "5")
        #expect(product?.micronutrients[.calcium] == nil, "40 г кальция на сто грамм не бывает")
    }

    /// Соль и кальций с этикетки — не витамины: день по ним не считается
    /// изученным, иначе приложение сказало бы, что витаминов в еде нет.
    @Test func mineralsAloneDoNotDeclareTheDayStudied() {
        let minerals = NutrientProfile(per100g: Micronutrients([.sodium: 400, .calcium: 120]))
        #expect(!minerals.hasVitamins)
        let withVitamin = NutrientProfile(per100g: Micronutrients([.sodium: 400, .vitaminD: 1.5]))
        #expect(withVitamin.hasVitamins)
    }
}

// MARK: - Разбор ответов USDA

/// У USDA берут ради витаминов и минералов: их нет больше нигде. Разбор —
/// единственное место, где они могут потеряться по дороге, и проверяется он
/// без сети, на куске настоящего ответа.
struct FoodDataCentralParsingTests {

    private func food(_ json: String) throws -> FoodDataCentralService.SearchResponse.Food {
        try JSONDecoder().decode(FoodDataCentralService.SearchResponse.Food.self, from: Data(json.utf8))
    }

    @Test func aFoodBringsItsMacrosAndMicronutrients() throws {
        // 1008 — калории, 1003/1004/1005 — белки, жиры, углеводы,
        // 1079 — клетчатка, 1089 — железо.
        let item = FoodDataCentralService.item(from: try food("""
        {"description": "Spinach, raw", "foodNutrients": [
          {"nutrientId": 1008, "value": 23}, {"nutrientId": 1003, "value": 2.86},
          {"nutrientId": 1004, "value": 0.39}, {"nutrientId": 1005, "value": 3.63},
          {"nutrientId": 1079, "value": 2.2}, {"nutrientId": 1089, "value": 2.71}]}
        """))

        #expect(item?.caloriesPer100g == 23)
        #expect(item?.protein == 2.86)
        #expect(item?.micronutrients[.fiber] == 2.2)
        #expect(item?.micronutrients[.iron] == 2.71)
    }

    @Test func aFoodWithoutCaloriesIsSkipped() throws {
        let item = FoodDataCentralService.item(from: try food("""
        {"description": "Water", "foodNutrients": [{"nutrientId": 1089, "value": 0.1}]}
        """))
        #expect(item == nil, "Дневник считает калории: без них запись не нужна")
    }

    @Test func anUnnamedFoodIsSkipped() throws {
        let item = FoodDataCentralService.item(from: try food("""
        {"description": "   ", "foodNutrients": [{"nutrientId": 1008, "value": 100}]}
        """))
        #expect(item == nil)
    }

    @Test func nutrientsThatAreNotThereStayUnknown() throws {
        let item = FoodDataCentralService.item(from: try food("""
        {"description": "Sugar", "foodNutrients": [{"nutrientId": 1008, "value": 387}]}
        """))
        #expect(item?.micronutrients[.iron] == nil,
                "Отсутствие данных — это не ноль: ноль утверждал бы дефицит")
    }
}

// MARK: - Обстоятельства дня

/// Цифры дневника отвечают, что человек съел. Почему день получился таким —
/// не отвечают вовсе, и человек сам сопоставляет оранжевый день с тем, что в
/// ту ночь не спал. Чаще не сопоставляет и решает, что сорвался.
struct DayContextTests {

    private func ids(_ advice: [DayAnalysis.Advice]) -> [String] { advice.map(\.id) }

    /// Норма выше не «в подарок», а потому что человек наработал.
    @Test func aBusyDayExplainsItsHigherTarget() {
        let result = DayAnalysis.context(.init(activityAdjustment: 290, steps: 20_000, usualSteps: 10_000))
        #expect(ids(result).contains("activity"))
        #expect(try! #require(result.first).text.contains("20"))
    }

    /// Мелкая поправка — шум: о ней молчим.
    @Test func aTinyAdjustmentIsNotWorthAWord() {
        let result = DayAnalysis.context(.init(activityAdjustment: 40, steps: 11_000, usualSteps: 10_000))
        #expect(!ids(result).contains("activity"))
    }

    /// Калории тренировки уже посчитаны браслетом — надо сказать об этом
    /// прямо, иначе человек прибавит их второй раз руками.
    @Test func aWorkoutIsNamedButNotAddedTwice() {
        let result = DayAnalysis.context(.init(workoutTitle: "Баскетбол", workoutMinutes: 70))
        #expect(ids(result).contains("workout"))
    }

    /// Короткая ночь объясняет и голод, и вес — такой день честнее считать
    /// обычным, а не сорванным.
    @Test func aShortNightExplainsTheDay() {
        let result = DayAnalysis.context(.init(sleepHours: 5.2, sleepShortfall: 2.1))
        #expect(ids(result).contains("sleep-short"))
    }

    @Test func aFullNightIsWorthAGoodWord() {
        let result = DayAnalysis.context(.init(sleepHours: 7.8, sleepShortfall: 0))
        #expect(ids(result).contains("sleep-ok"))
    }

    /// Неделя с высоким пульсом покоя — повод отдохнуть, а не резать калории.
    @Test func aRaisedRestingPulseIsSaidOutLoud() {
        #expect(ids(DayAnalysis.context(.init(restingPulseRise: 5))).contains("pulse"))
        // Пара ударов — погрешность датчика.
        #expect(!ids(DayAnalysis.context(.init(restingPulseRise: 2))).contains("pulse"))
    }

    /// Вес выше тренда после короткой ночи — вода, а не жир, и сказать надо
    /// именно это.
    @Test func aWeightSpikeAfterAShortNightIsExplainedByTheNight() throws {
        let afterShortNight = try #require(DayAnalysis.context(
            .init(sleepHours: 5, sleepShortfall: 2, weightKg: 77.4, weightAboveTrend: 0.9))
            .first { $0.id == "weight-spike" })
        let afterNormalNight = try #require(DayAnalysis.context(
            .init(sleepHours: 8, sleepShortfall: 0, weightKg: 77.4, weightAboveTrend: 0.9))
            .first { $0.id == "weight-spike" })
        // Сравниваем не слова, а то, что объяснение разное: набор идёт на
        // английской локали, и русский литерал в нём не найдётся.
        #expect(afterShortNight.text != afterNormalNight.text)
    }

    /// А ровный вес объяснять нечем — и молчать об этом правильно.
    @Test func aWeightOnTrendIsNotMentioned() {
        let result = DayAnalysis.context(.init(weightKg: 76, weightAboveTrend: 0.1))
        #expect(!ids(result).contains("weight-spike"))
    }

    /// Недобор белка называем: на дефиците это единственный макрос, который
    /// тело возьмёт из мышц, если его не дать.
    @Test func aProteinShortfallIsNamed() {
        let result = DayAnalysis.context(.init(proteinGrams: 96, proteinTarget: 143))
        #expect(ids(result).contains("protein-short"))
    }

    /// А норму, недобранную на пару граммов, называть недобором нельзя: это
    /// придирка к точности весов, а не к еде.
    @Test func aProteinNormHitIsNotCalledAShortfall() {
        let result = DayAnalysis.context(.init(proteinGrams: 140, proteinTarget: 143))
        #expect(!ids(result).contains("protein-short"))
    }

    /// На коротком уровне мысль та же, а слов меньше — иначе это был бы
    /// другой текст, а не тот же, сжатый.
    @Test func theBriefLevelSaysTheSameThingShorter() throws {
        let input = DayAnalysis.Context(activityAdjustment: 290, steps: 20_000, usualSteps: 10_000,
                                        sleepHours: 5, sleepShortfall: 2, restingPulseRise: 5)
        let detailed = DayAnalysis.context(input)
        let brief = DayAnalysis.context(input, brief: true)
        #expect(detailed.map(\.id) == brief.map(\.id))
        for (full, short) in zip(detailed, brief) {
            #expect(short.text.count < full.text.count, "«\(full.id)» не стал короче")
        }
    }

    /// День без данных не должен выдавать пустые строки.
    @Test func aDayWithoutDataSaysNothing() {
        #expect(DayAnalysis.context(.init()).isEmpty)
    }
}

/// Правка своего продукта расходится по дереву: блюда с ним и записи дневника
/// с ними пересчитываются сами.
///
/// Копия цифр в блюде и в записи нужна истории — но не тогда, когда человек
/// исправляет ошибку в собственном продукте. Поправил калорийность тунца —
/// значит в банке был другой тунец, и всё, что из него собрано, считалось
/// неверно.
@MainActor
@Suite(.serialized)
struct EditPropagationTests {
    private let container: ModelContainer
    private let store: CalorieStore

    init() async throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
            BodyMeasurement.self, FastDay.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        store = CalorieStore(context: container.mainContext,
                             defaults: TestDefaults.make(), groupDefaults: nil)
    }

    private func tuna() throws -> FoodItem {
        try #require(store.customFoods.first { $0.name == "Тунец" })
    }

    private func addTuna(calories: Int = 200) {
        store.addCustomFood(name: "Тунец", caloriesPer100g: calories,
                            protein: 25, fat: 10, carbs: 0, category: .fish)
    }

    @Test func fixingAProductFixesTheDishMadeOfIt() throws {
        addTuna()
        let food = try tuna()
        store.addDish(name: "Салат с тунцом", ingredients: [
            DishIngredient(foodName: "Тунец", caloriesPer100g: food.caloriesPer100g,
                           macrosPer100g: food.macrosPer100g, grams: 200)
        ])
        #expect(store.dishes.first?.totalCalories == 400)

        store.updateCustomFood(food, name: "Тунец", caloriesPer100g: 100,
                               protein: 25, fat: 2, carbs: 0, category: .fish)

        let dish = try #require(store.dishes.first)
        #expect(dish.totalCalories == 200, "Блюдо считает по старым цифрам продукта")
        #expect(dish.totalMacros.fat == 4)
    }

    @Test func fixingAProductFixesTheMealItIsIn() throws {
        addTuna()
        let food = try tuna()
        store.add(name: "Тунец", calories: 400, macros: Macros(protein: 50, fat: 20, carbs: 0), grams: 200)

        store.updateCustomFood(food, name: "Тунец", caloriesPer100g: 100,
                               protein: 25, fat: 2, carbs: 0, category: .fish)

        let entry = try #require(store.entries.first)
        #expect(entry.calories == 200)
        #expect(entry.macros.fat == 4)
    }

    /// Самый частый случай: приём собран из нескольких продуктов, и поправить
    /// надо один из них.
    @Test func fixingAProductFixesTheMealItIsPartOf() throws {
        addTuna()
        let food = try tuna()
        store.add(name: "Тунец, рис", calories: 600, macros: Macros(protein: 55, fat: 20, carbs: 45),
                  grams: 400, components: [
                    EntryComponent(name: "Тунец", calories: 400,
                                   macros: Macros(protein: 50, fat: 20, carbs: 0), grams: 200),
                    EntryComponent(name: "Рис", calories: 200,
                                   macros: Macros(protein: 5, fat: 0, carbs: 45), grams: 200),
                  ])

        store.updateCustomFood(food, name: "Тунец", caloriesPer100g: 100,
                               protein: 25, fat: 2, carbs: 0, category: .fish)

        let entry = try #require(store.entries.first)
        #expect(entry.calories == 400, "Тунец пересчитан, рис остался как был")
        #expect(entry.components.first?.calories == 200)
        #expect(entry.components.last?.calories == 200)
    }

    /// Блюдо в дневнике тоже: поправил продукт — поменялось блюдо, а за ним и
    /// съеденная порция.
    @Test func fixingAProductReachesTheMealThroughTheDish() throws {
        addTuna()
        let food = try tuna()
        store.addDish(name: "Салат с тунцом", ingredients: [
            DishIngredient(foodName: "Тунец", caloriesPer100g: 200,
                           macrosPer100g: Macros(protein: 25, fat: 10, carbs: 0), grams: 200)
        ])
        // Съели половину кастрюли.
        store.add(name: "Салат с тунцом", calories: 200,
                  macros: Macros(protein: 25, fat: 10, carbs: 0), grams: 100)

        store.updateCustomFood(food, name: "Тунец", caloriesPer100g: 100,
                               protein: 25, fat: 2, carbs: 0, category: .fish)

        let entry = try #require(store.entries.first)
        #expect(entry.calories == 100, "Порция блюда считается по свежим цифрам")
    }

    /// Переименование связь не рвёт.
    @Test func renamingKeepsTheLink() throws {
        addTuna()
        let food = try tuna()
        store.addDish(name: "Салат", ingredients: [
            DishIngredient(foodName: "Тунец", caloriesPer100g: 200,
                           macrosPer100g: Macros(protein: 25, fat: 10, carbs: 0), grams: 100)
        ])
        store.updateCustomFood(food, name: "Тунец в масле", caloriesPer100g: 300,
                               protein: 25, fat: 20, carbs: 0, category: .fish)

        let dish = try #require(store.dishes.first)
        #expect(dish.ingredients.first?.foodName == "Тунец в масле")
        #expect(dish.totalCalories == 300)
    }

    /// Записи без граммов пересчитывать не из чего — их не трогаем.
    @Test func anEntryWithoutWeightIsLeftAlone() throws {
        addTuna()
        let food = try tuna()
        store.add(name: "Тунец", calories: 350)

        store.updateCustomFood(food, name: "Тунец", caloriesPer100g: 100,
                               protein: 25, fat: 2, carbs: 0, category: .fish)

        #expect(store.entries.first?.calories == 350)
    }
}

// MARK: - Удаление блюда

/// Съеденное блюдо связано с рецептом по имени: по нему запись берёт витамины,
/// категории и свежие цифры. Удаление рецепта рвало эту связь, и запись
/// оставалась числом без состава — борщ, съеденный в мае, терял и овощи, и мясо.
@MainActor
struct DishDeletionTests {
    let container: ModelContainer
    let store: CalorieStore

    init() async throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
                BodyMeasurement.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        store = CalorieStore(context: container.mainContext, defaults: TestDefaults.make(), groupDefaults: nil)
    }

    /// Борщ на килограмм: 600 г свёклы по 43 и 400 г говядины по 250.
    private func borsch() throws -> Dish {
        store.addDish(name: "Борщ", ingredients: [
            DishIngredient(foodName: "Свёкла", caloriesPer100g: 43,
                           macrosPer100g: Macros(protein: 1.6, fat: 0.2, carbs: 9.6), grams: 600),
            DishIngredient(foodName: "Говядина", caloriesPer100g: 250,
                           macrosPer100g: Macros(protein: 26, fat: 16, carbs: 0), grams: 400),
        ])
        return try #require(store.dishes.first)
    }

    @Test func deletingADishLeavesItsCompositionInTheDiary() throws {
        let dish = try borsch()
        store.add(name: dish.name, calories: dish.totalCalories, macros: dish.totalMacros, grams: 1000)
        store.deleteDish(dish)

        let entry = try #require(store.entries.first)
        #expect(entry.components.map(\.name) == ["Свёкла", "Говядина"])
        #expect(entry.components.first?.grams == 600)
        #expect(entry.calories == 258 + 1000)
    }

    @Test func halfAPortionKeepsHalfOfEachIngredient() throws {
        let dish = try borsch()
        store.add(name: dish.name, calories: 629, macros: dish.macrosPer100g.portion(grams: 500), grams: 500)
        store.deleteDish(dish)

        let entry = try #require(store.entries.first)
        #expect(entry.components.count == 2)
        #expect(entry.components[0].grams == 300)
        #expect(entry.components[1].grams == 200)
        #expect(entry.calories == 129 + 500)
    }

    /// Удалённый рецепт не становится «Как обычно».
    ///
    /// После удаления блюдо лежит в записях своими ингредиентами, и три
    /// съеденных борща выглядели как приём «свёкла, говядина», который
    /// человек будто бы собирает сам. Обычный составной приём при этом
    /// предлагается, как и раньше.
    @Test func aDeletedRecipeIsNotOfferedAsAUsualMeal() throws {
        let dish = try borsch()
        let morning = Calendar.current.date(bySettingHour: 13, minute: 0, second: 0, of: Date()) ?? Date()
        for day in 1...3 {
            let date = Calendar.current.date(byAdding: .day, value: -day, to: morning) ?? morning
            store.add(name: dish.name, calories: 629, macros: dish.macrosPer100g.portion(grams: 500),
                      grams: 500, date: date)
            store.add(name: "Хлеб, Сыр", calories: 240, macros: Macros(protein: 12, fat: 9, carbs: 28),
                      date: date.addingTimeInterval(3600), components: [
                EntryComponent(name: "Хлеб", calories: 140, macros: Macros(protein: 4, fat: 1, carbs: 28), grams: 50),
                EntryComponent(name: "Сыр", calories: 100, macros: Macros(protein: 8, fat: 8, carbs: 0), grams: 30),
            ])
        }
        store.deleteDish(dish)

        let usual = store.usualMeals(period: nil)
        #expect(usual.map { Set($0.parts.map(\.name)) } == [["Хлеб", "Сыр"]])
    }

    /// Обрезанное многоточием имя не выдаёт запись за удалённое блюдо:
    /// последний кусок неполный и ни с чем не совпадёт.
    @Test func aTruncatedMealNameIsNotADeletedDish() {
        #expect(!CalorieStore.nameHasPartMissing("Хлеб, Сыр, Огур…", from: ["Хлеб", "Сыр", "Огурец"]))
        #expect(CalorieStore.nameHasPartMissing("Борщ", from: ["Свёкла", "Говядина"]))
        #expect(!CalorieStore.nameHasPartMissing("Хлеб, Сыр", from: ["Хлеб", "Сыр"]))
    }

    /// Блюдо внутри приёма из нескольких частей разворачивается на своём месте,
    /// а соседи остаются как были.
    @Test func aDishInsideAMealIsExpandedInPlace() throws {
        let dish = try borsch()
        store.add(name: "Обед", calories: 0, macros: .zero, components: [
            EntryComponent(name: "Хлеб", calories: 140, macros: Macros(protein: 4, fat: 1, carbs: 28), grams: 50),
            EntryComponent(name: dish.name, calories: 629, macros: dish.macrosPer100g.portion(grams: 500), grams: 500),
        ])
        store.deleteDish(dish)

        let entry = try #require(store.entries.first)
        #expect(entry.components.map(\.name) == ["Хлеб", "Свёкла", "Говядина"])
        #expect(entry.calories == 140 + 129 + 500)
    }

    /// Записанному без граммов пересчитывать нечего — и трогать его нельзя.
    @Test func anEntryWithoutWeightIsLeftAlone() throws {
        let dish = try borsch()
        store.add(name: dish.name, calories: 300, macros: .zero)
        store.deleteDish(dish)

        let entry = try #require(store.entries.first)
        #expect(entry.components.isEmpty)
        #expect(entry.calories == 300)
    }
}

// MARK: - Пара под остаток

/// Готовый приём под остаток находится не всегда: такого ужина человек мог
/// никогда не есть. Зато из его же продуктов пара собирается почти всегда — и
/// собирается точно, потому что двух продуктов хватает, чтобы попасть сразу в
/// калории и в белок.
struct MealPairTests {
    private let cottage = MealSuggestions.Food(name: "Творог 5%", caloriesPer100g: 121,
                                               macrosPer100g: Macros(protein: 17, fat: 5, carbs: 3),
                                               timesEaten: 20)
    private let oats = MealSuggestions.Food(name: "Овсянка", caloriesPer100g: 370,
                                            macrosPer100g: Macros(protein: 12, fat: 7, carbs: 62),
                                            timesEaten: 15)
    private let banana = MealSuggestions.Food(name: "Банан", caloriesPer100g: 89,
                                              macrosPer100g: Macros(protein: 1, fat: 0, carbs: 23),
                                              timesEaten: 10)

    @Test func aPairHitsBothTheCaloriesAndTheProtein() throws {
        let pairs = MealSuggestions.pair(remaining: 500, protein: 40, from: [cottage, oats, banana])
        let best = try #require(pairs.first)
        #expect(abs(Double(best.calories) - 500) / 500 <= MealSuggestions.pairCalorieTolerance,
                "Калории должны сойтись: \(best.calories)")
        #expect(abs(best.macros.protein - 40) / 40 <= MealSuggestions.pairProteinTolerance,
                "И белок тоже: \(best.macros.protein)")
    }

    /// Порции должны быть едой, а не расчётом: ни пяти граммов, ни килограмма.
    @Test func portionsStayWithinWhatAPersonActuallyEats() throws {
        let pairs = MealSuggestions.pair(remaining: 500, protein: 40, from: [cottage, oats, banana])
        for part in try #require(pairs.first).parts {
            let grams = try #require(part.grams)
            #expect(MealSuggestions.portionRange.contains(grams), "\(part.name): \(grams) г")
            #expect(grams.truncatingRemainder(dividingBy: 5) == 0, "Округляем до пятёрки")
        }
    }

    /// Два продукта с одинаковым отношением белка к калориям вторым уравнением
    /// не решаются — это, по сути, один и тот же продукт.
    @Test func twinFoodsDoNotPretendToSolveTwoEquations() {
        let twin = MealSuggestions.Food(name: "Творог другой", caloriesPer100g: 242,
                                        macrosPer100g: Macros(protein: 34, fat: 10, carbs: 6),
                                        timesEaten: 5)
        #expect(MealSuggestions.pair(remaining: 500, protein: 40, from: [cottage, twin]).isEmpty)
    }

    /// Невозможного не обещаем: сорок граммов белка в двести килокалорий из
    /// творога с бананом не положить.
    @Test func animpossibleAskReturnsNothing() {
        #expect(MealSuggestions.pair(remaining: 200, protein: 40, from: [banana, oats]).isEmpty)
    }

    /// Один и тот же продукт не должен занимать все подсказки.
    @Test func suggestionsDoNotRepeatTheSameFood() {
        let foods = [cottage, oats, banana,
                     MealSuggestions.Food(name: "Рис", caloriesPer100g: 130,
                                          macrosPer100g: Macros(protein: 3, fat: 0, carbs: 28), timesEaten: 8)]
        let pairs = MealSuggestions.pair(remaining: 500, protein: 40, from: foods, limit: 2)
        let names = pairs.flatMap { $0.parts.map(\.name) }
        #expect(Set(names).count == names.count, "Продукты в подсказках не повторяются")
    }
}
