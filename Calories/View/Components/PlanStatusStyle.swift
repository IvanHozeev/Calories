import SwiftUI

/// Оформление статуса плана — одно на все экраны (карточка в профиле и секция «Как идёт план»).
extension PlanStatus {
    var title: String {
        switch self {
        case .insufficientData: return String(localized: "Собираем данные")
        case .onTrack: return String(localized: "Идёшь по графику")
        case .ahead: return String(localized: "Опережаешь график")
        case .behind: return String(localized: "Отстаёшь от графика")
        case .gainingFast: return String(localized: "Набор быстрее плана")
        }
    }

    var icon: String {
        switch self {
        case .insufficientData: return "clock"
        case .onTrack: return "checkmark.circle.fill"
        case .ahead, .gainingFast: return "arrow.up.circle.fill"
        case .behind: return "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .insufficientData: return .secondary
        case .onTrack: return Palette.good
        case .ahead: return Palette.tint
        case .gainingFast: return Palette.over
        case .behind: return Palette.over
        }
    }
}
