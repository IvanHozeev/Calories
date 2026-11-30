import Foundation

/// То, что экран и виджет показывают во время режима.
nonisolated struct CruiseSummary: Equatable, Sendable {
    let anchorKg: Double
    /// Медиана окна; когда взвешиваний мало — последнее из них.
    let shownKg: Double
    /// Когда взвешивались последний раз. Не nil только при нехватке.
    let lastWeighIn: Date?
    let daysCount: Int
    /// День, в который режим выключится, если не взвешиваться.
    let silenceExit: Date?
    let since: Date
    /// Ориентир по белку: за ним режим не следит, только напоминает. nil —
    /// профиль не заполнен.
    var proteinTarget: Double? = nil
}

/// Круиз-контроль в дневнике: включение, предохранитель и дни режима.
///
/// Предохранитель проверяется на каждой перестройке кэшей — то есть после
/// каждого взвешивания, смены плана и при запуске, — поэтому отдельных
/// вызовов по экранам нет и забыть позвать его негде.
extension CalorieStore {

    var isCruising: Bool { cruise.isActive }

    func isCruiseDay(_ date: Date) -> Bool {
        cruise.contains(date, today: Date(), calendar: .current)
    }

    /// Записи дня для расчётов. В день режима их нет, даже если что-то
    /// записано: неполный день читался бы как настоящий.
    func diaryEntries(on date: Date) -> [FoodEntry] {
        guard !isCruiseDay(date) else { return [] }
        return entriesByDay[Calendar.current.startOfDay(for: date)] ?? []
    }

    /// Измерен ли расход: есть свежая оценка — или круиз-контроль оставил
    /// замершую. Без второго профиль в режиме и неделю после него показывал бы
    /// формулу, хотя норма считается от замершего значения.
    var hasMeasuredExpenditure: Bool {
        if adaptiveTDEE != nil { return true }
        guard smoothedTDEE != nil, let period = cruise.periods.last else { return false }
        guard let end = period.end else { return true }
        // Две недели — окно оценки: если и за них она не набралась, дело уже
        // не в режиме.
        return CruiseRules.days(from: end, to: Date(), .current) <= CruiseRules.windowDays
    }

    // MARK: - Включение и выключение

    func cruiseBlocker(now: Date = Date()) -> CruiseBlocker? {
        CruiseRules.blocker(isPremium: isPremium,
                            intent: planIntent(on: now),
                            isDietBreak: plan?.phase(on: now)?.isDietBreak ?? false,
                            maintenanceStart: cruiseMaintenanceStart(on: now),
                            daily: cruiseDailyWeights,
                            anchor: validAnchor(on: now)?.weightKg,
                            today: now,
                            calendar: .current)
    }

    @discardableResult
    func startCruise(now: Date = Date()) -> Bool {
        guard !isCruising, cruiseBlocker(now: now) == nil else { return false }
        let calendar = Calendar.current
        let window = CruiseRules.window(cruiseDailyWeights, on: now, calendar: calendar)
        guard let median = CruiseRules.median(window) else { return false }
        var state = cruise
        state.anchor = validAnchor(on: now)
            ?? .init(weightKg: median, maintenanceStart: cruisePhaseStart(on: now))
        state.periods.append(.init(start: calendar.startOfDay(for: now), end: nil))
        state.pendingExit = nil
        cruise = state
        rebuildCaches()
        return true
    }

    /// Выключить руками. В день включения периода не остаётся вовсе: человек
    /// передумал, и день не должен выпасть из расчётов.
    func stopCruise(now: Date = Date()) {
        guard let since = cruise.activeSince else { return }
        let today = Calendar.current.startOfDay(for: now)
        var state = cruise
        if since >= today {
            state.periods.removeLast()
        } else {
            state.periods[state.periods.count - 1].end = today
        }
        state.pendingExit = nil
        cruise = state
        rebuildCaches()
    }

    func acknowledgeCruiseExit() {
        cruise.pendingExit = nil
    }

    // MARK: - Предохранитель

    func evaluateCruise(now: Date = Date(), checksSubscription: Bool = false) {
        if judgeCruise(now: now, checksSubscription: checksSubscription) { rebuildCaches() }
    }

    /// Проверка без перестройки кэшей — для самой перестройки.
    ///
    /// Подписку смотрим только по просьбе: при запуске права пары с GymLogger
    /// ещё не прочитаны. По той же причине без Premium не судим и смену цели —
    /// бесплатному приложению цель задаёт профиль, и он выключил бы режим
    /// раньше, чем права успели прочитаться.
    @discardableResult
    func judgeCruise(now: Date, checksSubscription: Bool) -> Bool {
        let before = cruise
        if checksSubscription, isCruising, !isPremium {
            endCruise(.subscription, deltaKg: nil, now: now)
        }
        if isPremium {
            let isDietBreak = plan?.phase(on: now)?.isDietBreak ?? false
            if planIntent(on: now) != .maintenance || isDietBreak {
                if isCruising { endCruise(.goalChanged, deltaKg: nil, now: now) }
                if cruise.anchor != nil { cruise.anchor = nil }
            } else if !isCruising, cruise.anchor != nil, validAnchor(on: now) == nil {
                cruise.anchor = nil
            }
        }
        if let since = cruise.activeSince, let anchor = cruise.anchor {
            let daily = cruiseDailyWeights
            let calendar = Calendar.current
            if let reason = CruiseRules.exit(daily: daily, anchor: anchor.weightKg, since: since,
                                             today: now, calendar: calendar) {
                let window = CruiseRules.window(daily, on: now, calendar: calendar)
                let delta = reason == .drift
                    ? CruiseRules.median(window).map { $0 - anchor.weightKg } : nil
                endCruise(reason, deltaKg: delta, now: now)
            }
        }
        return cruise != before
    }

    private func endCruise(_ reason: CruiseExitReason, deltaKg: Double?, now: Date) {
        guard isCruising else { return }
        var state = cruise
        state.periods[state.periods.count - 1].end = Calendar.current.startOfDay(for: now)
        state.pendingExit = .init(reason: reason, deltaKg: deltaKg, date: now)
        cruise = state
    }

    // MARK: - Сводка

    var cruiseSummary: CruiseSummary? {
        guard let since = cruise.activeSince, let anchor = cruise.anchor else { return nil }
        let calendar = Calendar.current
        let now = Date()
        let daily = cruiseDailyWeights
        let window = CruiseRules.window(daily, on: now, calendar: calendar)
        if window.count >= CruiseRules.minimumDays, let median = CruiseRules.median(window) {
            return CruiseSummary(anchorKg: anchor.weightKg, shownKg: median, lastWeighIn: nil,
                                 daysCount: window.count, silenceExit: nil, since: since,
                                 proteinTarget: proteinTarget)
        }
        let today = calendar.startOfDay(for: now)
        let last = daily.keys.filter { $0 <= today }.max()
        let silent = CruiseRules.silenceStart(daily, on: now, since: since, calendar: calendar)
        return CruiseSummary(
            anchorKg: anchor.weightKg,
            shownKg: last.flatMap { daily[$0] } ?? anchor.weightKg,
            lastWeighIn: last,
            daysCount: window.count,
            silenceExit: silent.flatMap {
                calendar.date(byAdding: .day, value: CruiseRules.silenceDays, to: $0)
            },
            since: since,
            proteinTarget: proteinTarget)
    }

    /// Веса по дням за две недели, от давнего к свежему, — для графика в
    /// сообщении о возврате.
    var cruiseRecentWeights: [Double] {
        let calendar = Calendar.current
        return Array(CruiseRules.window(cruiseDailyWeights, on: Date(), calendar: calendar).reversed())
    }

    /// Медиана за две недели — когда взвешиваний хватает, чтобы ей верить.
    var cruiseWindowMedian: Double? {
        let window = CruiseRules.window(cruiseDailyWeights, on: Date(), calendar: .current)
        guard window.count >= CruiseRules.minimumDays else { return nil }
        return CruiseRules.median(window)
    }

    /// От какого веса пойдёт коридор: идущая опора, прежняя для этого
    /// поддержания или медиана окна.
    var cruisePlannedAnchor: Double? {
        let current = isCruising ? cruise.anchor : validAnchor(on: Date())
        return current?.weightKg ?? cruiseWindowMedian
    }

    // MARK: - Опора

    /// Вес по дням в том виде, в каком его читают правила режима.
    var cruiseDailyWeights: [Date: Double] {
        CruiseRules.dailyWeights(weightEntries.map { (date: $0.date, kg: $0.weightKg) },
                                 excluding: fastDates, calendar: .current)
    }

    /// С какого дня идёт нынешнее поддержание — для правила «не раньше двух
    /// недель».
    func cruiseMaintenanceStart(on date: Date) -> Date? {
        cruisePhaseStart(on: date) ?? maintenanceSince
    }

    /// Начало фазы плана или конец прошлой — то, смена чего стирает опору.
    /// Дата первой записи сюда не входит: запись задним числом не должна
    /// сдвигать коридор.
    private func cruisePhaseStart(on date: Date) -> Date? {
        if isPremium, let plan {
            let index = plan.phaseIndex(on: date)
                ?? (date >= plan.startDate ? plan.timeline.count - 1 : nil)
            guard let index, index >= 0 else { return nil }
            return plan.startDate(ofPhaseAt: index)
        }
        return phaseHistory.max { $0.endDate < $1.endDate }?.endDate
    }

    private func validAnchor(on date: Date) -> CruiseState.Anchor? {
        guard let anchor = cruise.anchor,
              anchor.maintenanceStart == cruisePhaseStart(on: date) else { return nil }
        return anchor
    }
}
