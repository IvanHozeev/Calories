import Foundation

/// Не слишком ли быстро растёт вес на наборе.
///
/// Пэйвол обещает: «если темп уйдёт за половину процента в неделю, приложение
/// предупредит». Быстрее этого мышцы не растут, и излишек прироста уходит в жир.
nonisolated enum GainPace {
    /// Порог темпа, процентов веса в неделю.
    static let limitPercentPerWeek = 0.5
    /// Окно, по которому судим о темпе.
    static let windowDays = 14
    /// На сколько дней должны растянуться взвешивания: три утра подряд про темп
    /// за две недели ничего не говорят.
    static let minimumSpanDays = 10.0

    /// Темп в процентах веса в неделю, если он заведомо быстрее порога, иначе nil.
    ///
    /// Сравнивается не сам наклон, а его нижняя граница (наклон минус ошибка): один
    /// солёный ужин в конце двух ровных недель даёт крутую прямую с большим разбросом,
    /// и предупреждать по ней значило бы пугать водой.
    ///
    /// - Parameter since: раньше этой даты взвешивания не берутся — начало идущей фазы,
    ///   чтобы вода прошлого режима не считалась набором.
    static func fastRate(_ weighIns: [(date: Date, kg: Double)], since: Date, now: Date) -> Double? {
        let windowStart = max(since, now.addingTimeInterval(-Double(windowDays) * 86_400))
        let points = weighIns.filter { $0.date >= windowStart && $0.date <= now }
        guard let first = points.map(\.date).min(), let last = points.map(\.date).max(),
              last.timeIntervalSince(first) >= minimumSpanDays * 86_400,
              let fit = WeightTrendFit.fit(points)
        else { return nil }
        let mean = points.reduce(0) { $0 + $1.kg } / Double(points.count)
        guard mean > 0, fit.range.lowerBound / mean * 100 > limitPercentPerWeek else { return nil }
        return fit.weeklyRateKg / mean * 100
    }
}
