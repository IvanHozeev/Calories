import SwiftUI

/// Цвет кнопки «Сохранить приём»: говорит, что станет с нормой, ещё до нажатия.
///
/// Чёрная (в тёмной теме белая), пока есть запас; мятная, когда норма закрыта; индиго,
/// когда сверх нормы — те же цвета, что у кольца. Для записи не за сегодня норма
/// неизвестна, и кнопка остаётся обычной. Подпись на ней — `Palette.onBrand`: белая на
/// тёмных цветах светлой темы и чёрная на светлых цветах тёмной.
extension MealImpact.DayState {
    var buttonColor: Color {
        switch self {
        case .room: return Palette.brand
        case .closed: return Color(light: 0x007F6C, dark: 0x35D6AE)
        case .over: return Palette.over
        }
    }
}
