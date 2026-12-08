import Foundation

/// Круиз-контроль («Интуитивное питание»): еда не записывается, пока вес
/// держится в коридоре вокруг веса, с которым режим включили.
///
/// Здесь только состояние и правила — чистые функции над взвешиваниями. Про
/// хранилище, экраны и уведомления они не знают, поэтому проверяются числами.

nonisolated enum CruiseExitReason: String, Codable, Equatable, Sendable {
    /// Вес ушёл из коридора.
    case drift
    /// Взвешиваний мало, и следить не по чему.
    case noWeighIns
    /// Началась сушка, набор или диет-брейк.
    case goalChanged
    /// Premium больше не действует.
    case subscription
}

/// Календарный день без часового пояса: тридцатое остаётся тридцатым и после
/// перелёта. Момент полуночи в другом поясе приходится на соседние сутки, и
/// режим терял бы крайний день.
nonisolated struct CruiseDay: Codable, Comparable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    init(_ date: Date, calendar: Calendar) {
        let parts = Self.gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        year = parts.year ?? 1
        month = parts.month ?? 1
        day = parts.day ?? 1
    }

    /// Начало этих суток в поясе календаря.
    func date(in calendar: Calendar) -> Date {
        let gregorian = Self.gregorian(calendar)
        // Полдень, а не полночь: в части поясов при переводе часов полуночи нет.
        let noon = DateComponents(year: year, month: month, day: day, hour: 12)
        return gregorian.startOfDay(for: gregorian.date(from: noon) ?? .distantPast)
    }

    static func < (left: CruiseDay, right: CruiseDay) -> Bool {
        (left.year, left.month, left.day) < (right.year, right.month, right.day)
    }

    /// Строка «2027-03-10». Числом приходил момент времени из первой сборки
    /// режима — он читается в нынешнем поясе.
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let instant = try? value.decode(Date.self) {
            self = CruiseDay(instant, calendar: .current)
            return
        }
        let text = try value.decode(String.self)
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Не день: \(text)")
        }
        (year, month, day) = (parts[0], parts[1], parts[2])
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(String(format: "%04d-%02d-%02d", year, month, day))
    }

    /// Григорианский независимо от настроек телефона: при еврейском или
    /// исламском календаре сохранённые числа значили бы другой день.
    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }
}

/// Всё, что режим помнит между запусками.
nonisolated struct CruiseState: Codable, Equatable, Sendable {
    /// Сутки, когда режим шёл. Оба конца входят в период.
    struct Period: Codable, Equatable, Sendable {
        let startDay: CruiseDay
        var endDay: CruiseDay?

        private enum CodingKeys: String, CodingKey {
            case startDay = "start"
            case endDay = "end"
        }

        init(start: Date, end: Date? = nil, calendar: Calendar = .current) {
            startDay = CruiseDay(start, calendar: calendar)
            endDay = end.map { CruiseDay($0, calendar: calendar) }
        }

        /// Начала крайних суток в нынешнем поясе.
        var start: Date { startDay.date(in: .current) }
        var end: Date? {
            get { endDay?.date(in: .current) }
            set { endDay = newValue.map { CruiseDay($0, calendar: .current) } }
        }
    }

    /// Вес, от которого меряется коридор, и поддержание, к которому он
    /// относится: новая фаза плана стирает опору.
    struct Anchor: Codable, Equatable, Sendable {
        let weightKg: Double
        let maintenanceStart: Date?
    }

    /// Сообщение о возврате подсчёта, которое человек ещё не видел.
    struct Exit: Codable, Equatable, Sendable {
        let reason: CruiseExitReason
        /// Насколько медиана ушла от опоры, со знаком. Только для `drift`.
        let deltaKg: Double?
        let date: Date
    }

    var periods: [Period] = []
    var anchor: Anchor? = nil
    var pendingExit: Exit? = nil

    var isActive: Bool { periods.last.map { $0.end == nil } ?? false }

    var activeSince: Date? { isActive ? periods.last?.start : nil }

    /// Был ли это день режима. Незакрытый период доходит до сегодня.
    func contains(_ day: Date, today: Date, calendar: Calendar) -> Bool {
        let day = CruiseDay(day, calendar: calendar)
        let today = CruiseDay(today, calendar: calendar)
        return periods.contains { day >= $0.startDay && day <= ($0.endDay ?? today) }
    }

    static let key = "cruise_state"

    static func load(from defaults: UserDefaults) -> CruiseState {
        defaults.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(CruiseState.self, from: $0) } ?? CruiseState()
    }

    func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

/// Почему режим нельзя включить.
nonisolated enum CruiseBlocker: Equatable, Sendable {
    case needsPremium
    case notMaintenance
    case tooEarly(until: Date)
    case fewWeighIns(Int)
    case outsideCorridor(low: Double, high: Double)
}

/// Где вес относительно стартового, с точностью до ста граммов.
nonisolated enum CruiseDirection: Equatable, Sendable {
    case above(Double)
    case below(Double)
    case atStart
}

nonisolated enum CruiseRules {
    /// Полуширина коридора. Выход — только **дальше** этого.
    static let corridorKg = 1.5
    /// Окно, по медиане которого судят: этот день и тринадцать до него.
    static let windowDays = 14
    /// Меньше дней с весом в окне — судить не по чему.
    static let minimumDays = 4
    /// Сколько дней подряд можно не набирать взвешиваний.
    static let silenceDays = 7
    /// Раньше этого на поддержании вес прыгает от воды и гликогена.
    static let minimumMaintenanceDays = 14

    /// Вес по дням: первое взвешивание дня — вечернее тяжелее от еды и воды.
    /// Дни поста не считаются вовсе: пост двигает вес на килограммы водой.
    static func dailyWeights(_ weighIns: [(date: Date, kg: Double)], excluding fastDays: Set<Date>,
                             calendar: Calendar) -> [Date: Double] {
        var result: [Date: Double] = [:]
        for weighIn in weighIns.sorted(by: { $0.date < $1.date }) {
            let day = calendar.startOfDay(for: weighIn.date)
            guard result[day] == nil, !fastDays.contains(day) else { continue }
            result[day] = weighIn.kg
        }
        return result
    }

    static func window(_ daily: [Date: Double], on day: Date, calendar: Calendar) -> [Double] {
        let last = calendar.startOfDay(for: day)
        return (0..<windowDays).compactMap { daily[shifted(last, by: -$0, calendar)] }
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// Вес уходит от плана: сдвинулся от опоры на полкоридора и стоит с той
    /// стороны от плана, куда движется. Тогда стоит предложить вернуть подсчёт,
    /// не дожидаясь края коридора.
    ///
    /// Судим по движению, а не по расхождению с планом: вес при включении мог
    /// уже стоять на килограмм от плана, и предлагать подсчёт в первый же день
    /// значило бы упрекать в том, чего человек не делал. И вес, идущий к плану,
    /// хорош, как бы далеко от опоры ни ушёл.
    static func driftsAwayFromPlan(trendKg: Double, anchorKg: Double, planKg: Double) -> Bool {
        let move = trendKg - anchorKg
        return abs(move) >= corridorKg / 2 - 1e-9 && move * (trendKg - planKg) > 0
    }

    static func isDrift(median: Double, anchor: Double) -> Bool {
        abs(median - anchor) > corridorKg + 1e-9
    }

    /// Первый день идущей сейчас полосы без взвешиваний; nil — их хватает.
    static func silenceStart(_ daily: [Date: Double], on day: Date, since start: Date,
                             calendar: Calendar) -> Date? {
        func isQuiet(_ day: Date) -> Bool {
            window(daily, on: day, calendar: calendar).count < minimumDays
        }
        var first = calendar.startOfDay(for: day)
        guard isQuiet(first) else { return nil }
        let start = calendar.startOfDay(for: start)
        while first > start {
            let previous = shifted(first, by: -1, calendar)
            guard isQuiet(previous) else { break }
            first = previous
        }
        return first
    }

    /// Первый день, начиная с `day`, когда взвешиваний станет мало, если
    /// больше не взвешиваться.
    static func silenceForecast(_ daily: [Date: Double], from day: Date, calendar: Calendar) -> Date {
        var day = calendar.startOfDay(for: day)
        while window(daily, on: day, calendar: calendar).count >= minimumDays {
            day = shifted(day, by: 1, calendar)
        }
        return day
    }

    /// Пора ли выключить режим по весу.
    static func exit(daily: [Date: Double], anchor: Double, since start: Date, today: Date,
                     calendar: Calendar) -> CruiseExitReason? {
        let values = window(daily, on: today, calendar: calendar)
        if values.count >= minimumDays, let median = median(values),
           isDrift(median: median, anchor: anchor) {
            return .drift
        }
        if let silent = silenceStart(daily, on: today, since: start, calendar: calendar),
           days(from: silent, to: today, calendar) >= silenceDays {
            return .noWeighIns
        }
        return nil
    }

    /// Что мешает включить режим. Порядок — от того, что решается покупкой и
    /// планом, к тому, что решается весами.
    static func blocker(isPremium: Bool, intent: PlanIntent, isDietBreak: Bool, maintenanceStart: Date?,
                        daily: [Date: Double], anchor: Double?, today: Date,
                        calendar: Calendar) -> CruiseBlocker? {
        guard isPremium else { return .needsPremium }
        guard case .maintenance = intent, !isDietBreak else { return .notMaintenance }
        if let maintenanceStart {
            let until = shifted(calendar.startOfDay(for: maintenanceStart),
                                by: minimumMaintenanceDays, calendar)
            if calendar.startOfDay(for: today) < until { return .tooEarly(until: until) }
        }
        let values = window(daily, on: today, calendar: calendar)
        guard values.count >= minimumDays, let median = median(values) else {
            return .fewWeighIns(values.count)
        }
        if let anchor, isDrift(median: median, anchor: anchor) {
            return .outsideCorridor(low: anchor - corridorKg, high: anchor + corridorKg)
        }
        return nil
    }

    /// Место веса на дуге: 0 — низ коридора, 1 — верх.
    static func position(kg: Double, anchor: Double) -> Double {
        min(max((kg - (anchor - corridorKg)) / (corridorKg * 2), 0), 1)
    }

    static func direction(kg: Double, anchor: Double) -> CruiseDirection {
        let delta = ((kg - anchor) * 10).rounded() / 10
        if delta == 0 { return .atStart }
        return delta > 0 ? .above(delta) : .below(-delta)
    }

    static func days(from start: Date, to end: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                to: calendar.startOfDay(for: end)).day ?? 0
    }

    private static func shifted(_ day: Date, by offset: Int, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: offset, to: day) ?? day
    }
}
