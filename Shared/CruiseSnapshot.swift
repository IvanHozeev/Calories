import Foundation

/// Круиз-контроль глазами виджета: готовые числа из общих настроек группы.
///
/// Виджеты живут в своих процессах и до дневника не дотягиваются, поэтому
/// приложение кладёт им ответ. Есть этот ключ — идёт режим, и калорий виджет
/// не показывает.
nonisolated struct CruiseSnapshot: Codable, Equatable, Sendable {
    let shownKg: Double
    let anchorKg: Double
    /// Полуширина коридора.
    let corridorKg: Double
    let since: Date
    /// С этого дня взвешиваний мало. Приложение могут не открывать, и виджет
    /// должен посереть сам.
    let staleFrom: Date
    let imperial: Bool

    static let key = "widget_cruise"

    static func read(_ defaults: UserDefaults?) -> CruiseSnapshot? {
        defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(CruiseSnapshot.self, from: $0) }
    }

    /// Место веса на дуге: 0 — низ коридора, 1 — верх.
    var position: Double {
        guard corridorKg > 0 else { return 0.5 }
        return min(max((shownKg - (anchorKg - corridorKg)) / (corridorKg * 2), 0), 1)
    }

    func isStale(at date: Date) -> Bool { date >= staleFrom }
}
