import Foundation
import SwiftData

// Дневник: что съели и сколько это весило. Макросы, записи, блюда,
// взвешивания и дневные сводки — всё, из чего складывается день.

/// Белки, жиры, углеводы одной величиной.
///
/// `nonisolated`, потому что макросы считает и то, что живёт вне главного
/// актора: состав записи (`EntryComponent`) и разбор ответов источников.
nonisolated struct Macros: Codable, Hashable {
    var protein: Double
    var fat: Double
    var carbs: Double

    static let zero = Macros(protein: 0, fat: 0, carbs: 0)

    static func + (lhs: Macros, rhs: Macros) -> Macros {
        Macros(
            protein: lhs.protein + rhs.protein,
            fat: lhs.fat + rhs.fat,
            carbs: lhs.carbs + rhs.carbs
        )
    }

    /// Макросы порции по составу на сто грамм.
    ///
    /// Имя обязано говорить про сотню: под «умножить на» здесь уже ошибались —
    /// множитель передавали как есть и получали порцию в сто раз больше.
    /// Умножение на число, не связанное с массой, называется `times(_:)`.
    func portion(grams: Double) -> Macros {
        times(grams / 100)
    }

    /// Просто умножить: когда значения уже абсолютные, а не на сто грамм.
    func times(_ factor: Double) -> Macros {
        Macros(protein: protein * factor, fat: fat * factor, carbs: carbs * factor)
    }

    /// Макрос, которым продукт богат, — если такой есть.
    ///
    /// Считается по доле калорий, а не граммов: 31 г жира и 58 г углеводов на
    /// граммах выглядят сопоставимо, хотя жир даёт вдвое больше энергии. Порог —
    /// больше половины калорий: ниже продукт смешанный, и красить его в чей-то
    /// цвет значит соврать.
    ///
    /// И второе условие — самого макроса должно быть хотя бы пять граммов. Иначе
    /// огурец выходит «углеводным»: девять десятых его шестнадцати калорий и
    /// правда углеводы, но богатым ими его не назовёшь.
    var leadingKind: MacroKind? {
        let kcal = [
            (MacroKind.protein, protein * MacroTargets.kcalPerProteinGram, protein),
            (MacroKind.fat, fat * MacroTargets.kcalPerFatGram, fat),
            (MacroKind.carbs, carbs * MacroTargets.kcalPerCarbGram, carbs)
        ]
        let total = kcal.reduce(0) { $0 + $1.1 }
        guard total > 0, let top = kcal.max(by: { $0.1 < $1.1 }) else { return nil }
        guard top.1 / total > Self.leadingShare, top.2 >= Self.leadingMinimumGrams else { return nil }
        return top.0
    }

    static let leadingShare = 0.5
    static let leadingMinimumGrams = 5.0
}

/// Единая точка для всех констант макронутриентов — расчётов и UI.
/// Сколько калорий даёт грамм каждого макроса и где проходят их границы.
///
/// `nonisolated` по той же причине, что и `Macros`: по этим числам считают и
/// вне главного актора.
nonisolated enum MacroTargets {
    static let fatPerKg: Double = 0.8
    /// Ниже — уже не диета, а ставка на гормоны. Жёсткая граница: меньше
    /// выставить нельзя.
    static let fatFloorPerKg: Double = 0.5
    /// Выше — жир вытесняет углеводы, а на них работают тренировки. Тоже
    /// жёсткая: для этой аудитории больше полутора граммов на кило не бывает
    /// осознанным выбором.
    static let fatCeilingPerKg: Double = 1.5
    /// Рабочий коридор. Вне его число не запрещено, но о нём говорится вслух.
    static let fatComfortRange: ClosedRange<Double> = 0.6...1.2
    static let carbsMinimum: Double = 130
    static let kcalPerProteinGram: Double = 4
    static let kcalPerFatGram: Double = 9
    static let kcalPerCarbGram: Double = 4
}

/// Категория макронутриента — для поповеров и навигации в MacrosCard.
enum MacroKind: String, Identifiable {
    case protein, fat, carbs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .protein: return String(localized: "Белки")
        case .fat: return String(localized: "Жиры")
        case .carbs: return String(localized: "Углеводы")
        }
    }

    /// Призыв добрать макрос — вместо названия в плитке, когда он отстаёт
    /// от темпа дня.
    ///
    /// Советы про белок и жиры раньше стояли отдельными строками в хвосте
    /// экрана: далеко от числа, из которого посчитаны, и с утра, когда
    /// добрать их ещё не с чего.
    var shortageTitle: String {
        switch self {
        case .protein: return String(localized: "Добавь белка")
        case .fat: return String(localized: "Добавь жиров")
        case .carbs: return String(localized: "Углеводы сверх нормы")
        }
    }
}

/// Запись о приёме пищи. Модель SwiftData — хранится в настоящей базе данных на диске,
/// не сериализуется целиком при каждом изменении, в отличие от прежнего JSON+UserDefaults.
@Model
final class FoodEntry: Identifiable {
    var id: UUID
    var name: String
    var calories: Int
    var protein: Double
    var fat: Double
    var carbs: Double
    var grams: Double?
    var date: Date
    /// Из чего собран приём — по продуктам, как его собирали на экране.
    ///
    /// Приём из нескольких продуктов до этого хранился одной строкой со
    /// склеенным именем («Хала, Молоко, Whey Protein») и без веса, и
    /// восстановить по ней было нечего: ни «Недавнее» не видело протеина,
    /// съеденного двенадцать раз, ни разбор дня не знал, из каких категорий
    /// собран рацион, ни клетчатка не считалась.
    ///
    /// JSON в одном поле, а не связь SwiftData: состав — снимок на момент
    /// записи, он не должен меняться вслед за продуктом и не нужен запросам.
    /// Необязательное со значением по умолчанию — иначе уже сохранённые
    /// записи не смигрируют.
    var componentsData: Data?

    init(id: UUID = UUID(), name: String, calories: Int, macros: Macros = .zero, grams: Double? = nil,
         date: Date = Date(), components: [EntryComponent] = []) {
        self.id = id
        self.name = name
        self.calories = calories
        self.protein = macros.protein
        self.fat = macros.fat
        self.carbs = macros.carbs
        self.grams = grams
        self.date = date
        self.components = components
    }

    /// Состав приёма. Пусто — значит запись из одного продукта либо сделана
    /// до того, как состав начали хранить.
    var components: [EntryComponent] {
        get {
            guard let componentsData else { return [] }
            return ComponentsCache.shared.parts(for: self, data: componentsData)
        }
        set {
            componentsData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue)
        }
    }

    /// Состав приёма, даже если он не записан: запись из одного продукта —
    /// это он сам. Так считающему коду не приходится каждый раз разбирать
    /// два случая.
    var composition: [EntryComponent] {
        if !components.isEmpty { return components }
        return [EntryComponent(name: name, calories: calories, macros: macros, grams: grams)]
    }

    var macros: Macros {
        get { Macros(protein: protein, fat: fat, carbs: carbs) }
        set {
            protein = newValue.protein
            fat = newValue.fat
            carbs = newValue.carbs
        }
    }
}

/// Разобранный состав записей, чтобы не разбирать JSON на каждое обращение.
///
/// Состав читают подряд и много: «Как обычно» проходит по полугоду записей и трогает
/// каждую по несколько раз. Пока разбор шёл на каждое обращение, на 900 записях один такой
/// расчёт стоил 41 мс главного потока, а экран добавления еды делал их по два на отрисовку.
///
/// Не свойством модели: схему данных это не трогает, а запись в свойство `@Model` из
/// геттера во время отрисовки заставила бы SwiftUI перерисовывать экран по кругу.
/// Ключ — объект записи, а ответ принимается, только если байты те же: поменяли состав —
/// разбираем заново, а занял освободившийся адрес другой объект с теми же байтами — состав
/// у него тот же.
private nonisolated final class ComponentsCache: @unchecked Sendable {
    static let shared = ComponentsCache()

    private let lock = NSLock()
    private var cache: [ObjectIdentifier: (data: Data, parts: [EntryComponent])] = [:]

    func parts(for owner: AnyObject, data: Data) -> [EntryComponent] {
        let key = ObjectIdentifier(owner)
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[key], hit.data == data { return hit.parts }
        let parts = (try? JSONDecoder().decode([EntryComponent].self, from: data)) ?? []
        cache[key] = (data, parts)
        return parts
    }
}

/// Ингредиент блюда — снапшот БЖУ на момент добавления, чтобы при правке продукта блюдо не ломалось.
struct DishIngredient: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var foodName: String
    var caloriesPer100g: Int
    var macrosPer100g: Macros
    var grams: Double
    /// Вес — готового продукта, а не сухого. Числа на сто грамм у такого
    /// ингредиента уже пересчитаны на готовое. nil у всех записанных раньше.
    var cooked: Bool? = nil

    var calories: Int { Int((Double(caloriesPer100g) * grams / 100).rounded()) }
    var macros: Macros { macrosPer100g.portion(grams: grams) }
}

/// Пользовательское блюдо — собирается из нескольких продуктов. Модель SwiftData.
@Model
final class Dish: Identifiable {
    var id: UUID
    var name: String
    var ingredientsData: Data
    var createdAt: Date
    /// Когда блюдо последний раз правили. Необязательное: у блюд, заведённых
    /// до появления «Недавнего», его нет, и там сойдёт дата создания.
    var updatedAt: Date?

    init(id: UUID = UUID(), name: String, ingredients: [DishIngredient] = [], createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.ingredientsData = (try? JSONEncoder().encode(ingredients)) ?? Data()
        self.createdAt = createdAt
    }

    var ingredients: [DishIngredient] {
        get { (try? JSONDecoder().decode([DishIngredient].self, from: ingredientsData)) ?? [] }
        set { ingredientsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var totalCalories: Int { ingredients.reduce(0) { $0 + $1.calories } }
    var totalMacros: Macros { ingredients.reduce(Macros.zero) { $0 + $1.macros } }
    var totalGrams: Double { ingredients.reduce(0) { $0 + $1.grams } }

    /// Что это за рецепт: салат, суп, горячее, десерт, напиток.
    ///
    /// Значение по умолчанию обязательно: без него SwiftData не смигрирует
    /// уже заведённые рецепты. «Другое» у старых — честный ответ: вид у них
    /// никто не спрашивал, и выдумывать его за человека нельзя.
    var kind: String = DishKind.other.rawValue

    var dishKind: DishKind {
        get { DishKind(rawValue: kind) ?? .other }
        set { kind = newValue.rawValue }
    }

    /// Когда сварили эту кастрюлю. nil — блюдо заведено как рецепт, и
    /// партии у него сейчас нет.
    ///
    /// Значение по умолчанию обязательно: без него SwiftData не смигрирует
    /// уже заведённые блюда.
    var cookedAt: Date?

    /// Сколько сварено в этой партии, граммов. Ноль — партии нет.
    var batchGrams: Double = 0

    /// Порция по умолчанию. Ноль означает «вся кастрюля»: столько блюдо весит
    /// целиком. Своя порция нужна потому, что готовят обычно на несколько раз,
    /// и каждый раз отматывать от общего веса — лишняя работа.
    var defaultServingGrams: Double = 0

    /// Сколько подставлять в поле массы при добавлении.
    var servingGrams: Double {
        if defaultServingGrams > 0 { return defaultServingGrams }
        return totalGrams > 0 ? totalGrams : 100
    }

    var caloriesPer100g: Int {
        guard totalGrams > 0 else { return 0 }
        return Int((Double(totalCalories) / totalGrams * 100).rounded())
    }

    var macrosPer100g: Macros {
        guard totalGrams > 0 else { return .zero }
        return Macros(
            protein: totalMacros.protein / totalGrams * 100,
            fat: totalMacros.fat / totalGrams * 100,
            carbs: totalMacros.carbs / totalGrams * 100
        )
    }

    /// Калории на порцию по умолчанию (servingGrams). Если порция не задана,
    /// возвращает калории всей кастрюли.
    var servingCalories: Int {
        guard totalGrams > 0 else { return totalCalories }
        return Int((Double(totalCalories) * servingGrams / totalGrams).rounded())
    }

    /// Макросы на порцию по умолчанию (servingGrams). Если порция не задана,
    /// возвращает макросы всей кастрюли.
    var servingMacros: Macros {
        guard totalGrams > 0 else { return totalMacros }
        return totalMacros.times(servingGrams / totalGrams)
    }
}

/// Один продукт внутри записи дневника: снимок на момент записи.
nonisolated struct EntryComponent: Codable, Equatable, Hashable {
    var name: String
    var calories: Int
    var protein: Double
    var fat: Double
    var carbs: Double
    var grams: Double?
    /// Сколько штук — у продукта «на штуку», чей вес неизвестен: шейк, у
    /// которого на бутылке КБЖУ всей бутылки. Граммов тогда нет, и выдумывать
    /// их нельзя. Необязательное: старые записи и копии читаются без него.
    var pieces: Double?

    init(name: String, calories: Int, macros: Macros = .zero, grams: Double? = nil, pieces: Double? = nil) {
        self.name = name
        self.calories = calories
        self.protein = macros.protein
        self.fat = macros.fat
        self.carbs = macros.carbs
        self.grams = grams
        self.pieces = pieces
    }

    var macros: Macros { Macros(protein: protein, fat: fat, carbs: carbs) }

    /// Та же еда, но другого веса: калории и макросы пересчитаны пропорционально.
    ///
    /// Нужна, когда правят съеденное: «творога было не 200, а 150». Считается
    /// от исходных чисел этой части, а не от чисел всего приёма, — иначе
    /// правка одного продукта растаскивала бы остальные.
    ///
    /// Без граммов пересчитывать нечего: у записанного порцией или
    /// распознанного по фото веса нет, и выдумывать его нельзя.
    func scaled(toGrams newGrams: Double) -> EntryComponent {
        guard let grams, grams > 0, newGrams > 0 else { return self }
        let factor = newGrams / grams
        var copy = self
        copy.calories = Int((Double(calories) * factor).rounded())
        copy.protein = protein * factor
        copy.fat = fat * factor
        copy.carbs = carbs * factor
        copy.grams = newGrams
        return copy
    }

    /// Та же еда, умноженная на `factor`: «как мой обычный ужин, только в
    /// полтора раза больше». Множатся и калории с макросами, и вес или штуки.
    func times(_ factor: Double) -> EntryComponent {
        guard factor > 0 else { return self }
        var copy = self
        copy.calories = Int((Double(calories) * factor).rounded())
        copy.protein = protein * factor
        copy.fat = fat * factor
        copy.carbs = carbs * factor
        copy.grams = grams.map { $0 * factor }
        copy.pieces = pieces.map { $0 * factor }
        return copy
    }

    /// Множители для «как обычно, только больше или меньше» — еда вне дома:
    /// в кафе порция редко совпадает с домашней, а собирать её заново по
    /// продуктам ради одного ужина никто не станет.
    static let usualMultipliers: [Double] = [0.5, 1.5, 2]

    /// Подпись множителя: «×½», «×1½», «×2».
    static func multiplierTitle(_ factor: Double) -> String {
        switch factor {
        case 0.5: return "×½"
        case 1.5: return "×1½"
        default: return "×" + factor.formatted(.number.precision(.fractionLength(0...1)))
        }
    }

    /// То же для продукта «на штуку»: другое число штук.
    func scaled(toPieces newPieces: Double) -> EntryComponent {
        guard let pieces, pieces > 0, newPieces > 0 else { return self }
        let factor = newPieces / pieces
        var copy = self
        copy.calories = Int((Double(calories) * factor).rounded())
        copy.protein = protein * factor
        copy.fat = fat * factor
        copy.carbs = carbs * factor
        copy.pieces = newPieces
        return copy
    }
}

/// Одна позиция в черновике приёма пищи — до нажатия «Сохранить» нигде не хранится.
struct MealItem: Identifiable {
    let id = UUID()
    var name: String
    var calories: Int
    var macros: Macros
    var grams: Double? = nil
    /// Штуки — у продукта «на штуку»; граммов тогда нет.
    var pieces: Double? = nil
}

/// Как подписать количество: граммы или штуки. nil — не известно ни то ни другое.
enum PortionLabel {
    static func text(grams: Double?, pieces: Double?) -> String? {
        if let pieces, pieces > 0 {
            let number = pieces.rounded() == pieces ? String(format: "%.0f", pieces)
                                                    : pieces.formatted(.number.precision(.fractionLength(0...1)))
            return String(format: String(localized: "%@ шт"), number)
        }
        if let grams, grams > 0 { return String(format: "%.0f \(String(localized: "г"))", grams) }
        return nil
    }
}

/// Запись взвешивания. Модель SwiftData.
@Model
final class WeightEntry: Identifiable {
    var id: UUID
    var weightKg: Double
    var date: Date

    init(id: UUID = UUID(), weightKg: Double, date: Date = Date()) {
        self.id = id
        self.weightKg = weightKg
        self.date = date
    }
}

/// Зафиксированная цель по калориям на конкретный (уже прошедший) день. Как только день
/// перестаёт быть сегодняшним, для него один раз записывается снапшот — дальше правки
/// профиля/плана/цикла на него уже не влияют. Модель SwiftData.
@Model
final class GoalRecord: Identifiable {
    var id: UUID
    var date: Date
    var goal: Int

    init(id: UUID = UUID(), date: Date, goal: Int) {
        self.id = id
        self.date = date
        self.goal = goal
    }
}

/// Сводка по одному дню — вычисляется на лету из записей, не хранится отдельно.
/// Один день недели глазами макросов: что съедено против того, что было целью.
struct MacroDay: Identifiable {
    let date: Date
    let macros: Macros
    let proteinTarget: Double
    let fatTarget: Double
    let carbsTarget: Double
    let hasEntries: Bool

    var id: Date { date }

    /// Белок засчитан только когда набран целиком: недобор белка на дефиците —
    /// это съеденные мышцы, и «почти» здесь не считается.
    var hitProtein: Bool { hasEntries && macros.protein >= proteinTarget }
}

struct DaySummary: Identifiable {
    let date: Date
    let entries: [FoodEntry]
    let goal: Int
    /// День круиз-контроля: записи, если есть, видны, но в расчёты не идут.
    var isCruise: Bool = false

    var id: Date { date }

    var totalCalories: Int {
        entries.reduce(0) { $0 + $1.calories }
    }

    var totalMacros: Macros {
        entries.reduce(Macros.zero) { $0 + $1.macros }
    }

    var difference: Int {
        totalCalories - goal
    }
}
