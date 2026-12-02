import Testing
import Foundation
@testable import Calories

/// Строка продукта: из чего калории (полоска долей) и порция по «+».
struct MacroShareBarTests {
    @Test func noMacrosNoBar() {
        #expect(MacroShareBar.shares(.zero).isEmpty)
    }

    /// Доли идут в порядке «белки, жиры, углеводы» и складываются в единицу.
    @Test func sharesAreInOrderAndSumToOne() {
        let shares = MacroShareBar.shares(Macros(protein: 20, fat: 10, carbs: 30))
        #expect(shares.map(\.kind) == [.protein, .fat, .carbs])
        #expect(abs(shares.reduce(0) { $0 + $1.share } - 1) < 1e-9)
    }

    /// По калориям, а не по граммам: десять граммов жира весят как двадцать
    /// два с половиной белка — иначе масло выглядело бы почти нейтральным.
    @Test func fatCountsNineKilocaloriesPerGram() {
        let shares = MacroShareBar.shares(Macros(protein: 10, fat: 10, carbs: 0))
        let fat = shares.first { $0.kind == .fat }?.share ?? 0
        #expect(abs(fat - 90.0 / 130.0) < 1e-9)
    }

    /// Нулевые макросы отрезка не дают: белок без жира и углеводов — один отрезок.
    @Test func zeroMacrosAreSkipped() {
        let shares = MacroShareBar.shares(Macros(protein: 25, fat: 0, carbs: 0))
        #expect(shares.count == 1)
        #expect(shares.first?.kind == .protein)
    }
}

struct QuickAddItemTests {
    private func food(kcal: Int = 110, defaultGrams: Double = 100) -> FoodItem {
        FoodItem(name: "Курица", caloriesPer100g: kcal, protein: 23, fat: 2, carbs: 0,
                 defaultGrams: defaultGrams)
    }

    /// Обычная порция главнее порции продукта: человек ест её, а не ту, что
    /// записана в каталоге.
    @Test func theUsualPortionComesFirst() {
        let item = AddEntryView.quickItem(for: food(defaultGrams: 150), usualGrams: 180)
        #expect(item.grams == 180)
        #expect(item.calories == 198)
        #expect(item.pieces == nil)
    }

    @Test func withoutAUsualPortionTheFoodsOwnIsUsed() {
        let item = AddEntryView.quickItem(for: food(defaultGrams: 150), usualGrams: nil)
        #expect(item.grams == 150)
        #expect(item.calories == 165)
    }

    @Test func withoutAnyPortionItIsAHundredGrams() {
        let item = AddEntryView.quickItem(for: food(defaultGrams: 0), usualGrams: nil)
        #expect(item.grams == 100)
        #expect(item.calories == 110)
    }

    @Test func theMacrosFollowTheGrams() {
        let item = AddEntryView.quickItem(for: food(), usualGrams: 200)
        #expect(abs(item.macros.protein - 46) < 1e-9)
    }

    /// Продукт «на штуку»: одна штука, граммов нет, числа — на штуку.
    @Test func aPerPieceFoodIsOnePiece() {
        let shake = food(kcal: 320)
        shake.isPerUnit = true
        let item = AddEntryView.quickItem(for: shake, usualGrams: 150)
        #expect(item.pieces == 1)
        #expect(item.grams == nil)
        #expect(item.calories == 320)
    }
}

/// Меню веса прямо в строке: что предлагается и что кладётся в приём.
struct PortionMenuTests {
    private func food(kcal: Int = 110) -> FoodItem {
        FoodItem(name: "Курица", caloriesPer100g: kcal, protein: 23, fat: 2, carbs: 0)
    }

    /// Своя и обычная порции стоят среди круглых весов по порядку и без повторов.
    @Test func choicesAreSortedAndUnique() {
        #expect(AddEntryView.portionChoices(usual: 180, standard: 100)
                == [50, 100, 150, 180, 200, 250, 300])
        #expect(AddEntryView.portionChoices(usual: nil, standard: 330)
                == [50, 100, 150, 200, 250, 300, 330])
    }

    @Test func theChosenGramsAreAdded() {
        let item = AddEntryView.item(for: food(), amount: 200)
        #expect(item.grams == 200)
        #expect(item.pieces == nil)
        #expect(item.calories == 220)
        #expect(abs(item.macros.protein - 46) < 1e-9)
    }

    @Test func aPerPieceFoodTakesPieces() {
        let shake = food(kcal: 320)
        shake.isPerUnit = true
        let item = AddEntryView.item(for: shake, amount: 2)
        #expect(item.pieces == 2)
        #expect(item.grams == nil)
        #expect(item.calories == 640)
        #expect(abs(item.macros.protein - 46) < 1e-9)
    }
}

/// Значок встаёт рядом с последним словом названия — а значит, последнее слово
/// должно быть настоящим, даже если в имени лишние пробелы.
struct FoodNameSplitTests {
    @Test func splitsOffTheLastWord() {
        let split = FoodRow.splitName("Протеин со вкусом печенья")
        #expect(split.head == "Протеин со вкусом")
        #expect(split.last == "печенья")
    }

    /// Пробел на конце раньше давал пустое последнее слово, и значок
    /// оставался один на отдельной строке.
    @Test func trailingAndDoubledSpacesDoNotMakeEmptyWords() {
        let split = FoodRow.splitName("Корнишоны  маринованные ")
        #expect(split.head == "Корнишоны")
        #expect(split.last == "маринованные")
    }

    @Test func aSingleWordHasNoHead() {
        let split = FoodRow.splitName("Пармезан")
        #expect(split.head.isEmpty)
        #expect(split.last == "Пармезан")
    }
}

/// Фильтр «богато» в «Рационе»: макрос — по доминирующему, клетчатка — по
/// содержанию.
struct RichFilterTests {
    private func food(_ name: String, kcal: Int, p: Double, f: Double, c: Double) -> FoodItem {
        FoodItem(name: name, caloriesPer100g: kcal, protein: p, fat: f, carbs: c)
    }

    @Test func aMacroIsMatchedByTheLeadingOne() {
        let chicken = food("Курица", kcal: 110, p: 23, f: 1.2, c: 0)
        let oil = food("Масло", kcal: 880, p: 0, f: 99, c: 0)
        let rice = food("Рис", kcal: 340, p: 7, f: 1, c: 75)
        #expect(PantryView.Rich.protein.matches(chicken))
        #expect(!PantryView.Rich.protein.matches(rice))
        #expect(PantryView.Rich.fat.matches(oil))
        #expect(PantryView.Rich.carbs.matches(rice))
        #expect(!PantryView.Rich.carbs.matches(oil))
    }

    @Test func aFoodWithoutFibreIsNotHighInFibre() {
        #expect(!PantryView.Rich.fiber.matches(food("Масло", kcal: 880, p: 0, f: 99, c: 0)))
    }
}

/// Граммы набираются без нулей в начале.
struct AmountTextTests {
    @Test func leadingZerosAreDropped() {
        #expect(AmountText.clean("000") == "")
        #expect(AmountText.clean("05") == "5")
        #expect(AmountText.clean("0") == "")
    }

    @Test func zerosInsideStay() {
        #expect(AmountText.clean("100") == "100")
        #expect(AmountText.clean("1005") == "1005")
    }

    @Test func nonDigitsAreDropped() {
        #expect(AmountText.clean("1a2") == "12")
        #expect(AmountText.clean("") == "")
    }
}

/// Блюдо в приём первым касанием: та же порция, что предложил бы экран порции.
@MainActor
struct QuickDishItemTests {
    private func dish(serving: Double = 300) -> Dish {
        let dish = Dish(name: "Борщ", ingredients: [
            DishIngredient(foodName: "Картофель", caloriesPer100g: 80,
                           macrosPer100g: Macros(protein: 2, fat: 0, carbs: 18), grams: 600),
        ])
        dish.defaultServingGrams = serving
        return dish
    }

    @Test func theUsualServingIsAdded() {
        let item = AddEntryView.quickItem(for: dish(), remainingGrams: nil)
        #expect(item.grams == 300)
        #expect(item.calories == 240)
        #expect(abs(item.macros.carbs - 54) < 1e-9)
    }

    /// В кастрюле меньше порции — кладётся остаток, а не то, чего нет.
    @Test func aSmallerRemainderIsAddedWhole() {
        let item = AddEntryView.quickItem(for: dish(), remainingGrams: 150)
        #expect(item.grams == 150)
        #expect(item.calories == 120)
    }

    @Test func aLargerRemainderStillGivesOneServing() {
        #expect(AddEntryView.quickItem(for: dish(), remainingGrams: 900).grams == 300)
    }
}
