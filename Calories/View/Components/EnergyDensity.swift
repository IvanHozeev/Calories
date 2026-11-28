import SwiftUI
import UIKit

/// Цвет и вес числа калорий по тому, насколько плотны сто граммов: чем
/// плотнее еда, тем глубже синий и жирнее цифра: у лёгкой он небесно-голубой.
///
/// Это величина, а не оценка. Тёмные 654 ккал у грецкого ореха говорят «тут
/// много энергии», а не «ты сделал что-то не то», — поэтому шкала в одном
/// тоне, а не светофором. Синий, а не индиго: индиго в приложении значит
/// «сверх нормы», и плотность с ним путалась. Про то, чего можно съесть
/// много, в строке говорят значки свойств, и числу эту роль брать не нужно.
///
/// Цвет и вес идут в одну сторону — это страховка, а не повтор: при
/// дальтонизме и беглом взгляде оттенок теряется, а вес виден всегда.
enum EnergyDensity {
    /// Ниже этого на сто граммов — самый лёгкий конец шкалы.
    static let lightest = 40.0
    /// Выше этого — самый плотный.
    static let densest = 500.0

    /// Место на шкале: 0 — почти без калорий, 1 — плотнее некуда.
    static func intensity(caloriesPer100g kcal: Int) -> Double {
        max(0, min(1, (Double(kcal) - lightest) / (densest - lightest)))
    }

    /// Цвет числа. Без калорийности ста граммов — обычный: не знаем, значит
    /// не красим.
    static func tint(_ caloriesPer100g: Int?) -> Color {
        guard let kcal = caloriesPer100g else { return .primary }
        let t = intensity(caloriesPer100g: kcal)
        func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> UIColor {
            UIColor(red: (a.0 + (b.0 - a.0) * t) / 255,
                    green: (a.1 + (b.1 - a.1) * t) / 255,
                    blue: (a.2 + (b.2 - a.2) * t) / 255,
                    alpha: 1)
        }
        // От небесно-голубого к глубокому. На тёмном фоне глубокий конец
        // светлее: совсем тёмно-синий там не читается.
        let light = mix((60, 170, 238), (8, 38, 105))
        let dark = mix((160, 222, 255), (48, 116, 238))
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// Вес по той же шкале. Ступенями: весов у шрифта конечное число.
    static func weight(_ caloriesPer100g: Int?) -> Font.Weight {
        guard let kcal = caloriesPer100g else { return .semibold }
        switch intensity(caloriesPer100g: kcal) {
        case ..<0.25: return .semibold
        case ..<0.55: return .bold
        case ..<0.80: return .heavy
        default:      return .black
        }
    }
}
