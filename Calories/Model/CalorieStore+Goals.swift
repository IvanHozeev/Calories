import Foundation
import os
import SwiftData

/// Производные величины: цели, серии, достижения и соответствие плану.
/// Всё только читает состояние — записи здесь нет.
// Часть методов ниже объявлена без private: их вызывает rebuildCaches() из основного
// файла, а private в Swift ограничен файлом. Это чистые вычисления без побочных эффектов.
extension CalorieStore {

    /// Уложился ли день в норму.
    ///
    /// С допуском, а не впритык: перебор на десяток калорий — это не срыв, а
    /// округление веса порции. В реальных днях так и выходило — 3317 против
    /// 3304, и день красился оранжевым, хотя человек попал в норму с точностью
    /// до трети процента.
    ///
    /// Два процента или пятьдесят калорий, что больше: процент держит допуск
    /// соразмерным норме, а нижняя граница спасает маленькие цели вроде дня
    /// с рефидом наоборот.
    func isWithinGoal(total: Int, goal: Int) -> Bool {
        total <= goal + max(50, Int((Double(goal) * 0.02).rounded()))
    }

    func goalHistory(days: Int) -> [DayMark] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (0..<days).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let dayGoal = goal(for: date)
            // Голодание — день с «записью» и в норме, как и для серии: пустой
            // кружок в неделе и в истории читался бы как забытый дневник.
            let isToday = calendar.isDateInToday(date)
            if isCruiseDay(date) {
                return DayMark(date: date, hasEntries: false, onGoal: false, goal: dayGoal,
                               consumed: 0, isToday: isToday, isCruise: true)
            }
            if isFastDay(date) {
                return DayMark(date: date, hasEntries: true, onGoal: true, goal: dayGoal,
                               consumed: dayGoal, isToday: isToday)
            }
            let dayTotal = (entriesByDay[date] ?? []).reduce(0) { $0 + $1.calories }
            return DayMark(date: date, hasEntries: dayTotal > 0,
                           onGoal: dayTotal > 0 && isWithinGoal(total: dayTotal, goal: dayGoal),
                           goal: dayGoal, consumed: dayTotal, isToday: isToday)
        }
    }

    /// Недели для полоски на «Сегодня», от давней к текущей: окна по семь
    /// дней, последнее заканчивается сегодня.
    ///
    /// Назад — не глубже первого дня с записями, чтобы новичок не листал пустые
    /// страницы, и не больше `maxWeeks`: двенадцать недель — это одна фаза
    /// сушки или набора целиком, а старше открывается календарём.
    func weekStripWeeks(maxWeeks: Int = 12) -> [[DayMark]] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let firstDay = entriesByDay.keys.min() ?? today
        let daysBack = max(0, calendar.dateComponents([.day], from: firstDay, to: today).day ?? 0)
        let weeks = min(daysBack / 7 + 1, maxWeeks)
        let history = goalHistory(days: weeks * 7)
        return stride(from: 0, to: history.count, by: 7).map { Array(history[$0..<$0 + 7]) }
    }

    /// История для расчёта расхода по факту: съеденное за день и взвешивание.
    ///
    /// День без записей — это nil, а не ноль: забытый дневник и голодание
    /// выглядят одинаково только для того, кто не спрашивал. Голодание
    /// отмечено явно и идёт настоящим нулём.
    func adaptiveDays(window: Int = 28) -> [AdaptiveTDEE.Day] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        // Последнее взвешивание за день: утреннее и вечернее в один день —
        // это одно и то же измерение с разной водой.
        var weightByDay: [Date: Double] = [:]
        for entry in weightEntries.sorted(by: { $0.date < $1.date }) {
            weightByDay[calendar.startOfDay(for: entry.date)] = entry.weightKg
        }
        // После круиз-контроля окно начинается заново: старая еда рядом с
        // весом за дни без записей дала бы расход, которого не было.
        let resumed = cruise.periods.last?.end
        return (0..<window).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            if let resumed, date <= resumed { return nil }
            // День поста в расчёт не идёт вовсе — ни едой, ни весом.
            //
            // Он не говорит о привычном расходе: съедено почти ничего, а вес в
            // эти сутки живёт своей жизнью. Настоящий случай — Йом Кипур: вес
            // накануне 79.0 при обычных 75–76, потому что перед постом едят
            // плотно и солено, а к вечеру следующего дня 75.0. Три килограмма
            // воды туда-обратно ломают наклон, по которому считается расход, а
            // пустой день тянул вниз ещё и среднее съеденное: сразу после
            // поста оценка падала на шестьсот килокалорий и не возвращалась
            // неделю — ровно то, что человек видит как «оно каждый день
            // срезает мне норму».
            guard !isFastDay(date) else { return nil }
            let entries = entriesByDay[date] ?? []
            let calories: Int? = entries.isEmpty ? nil : entries.reduce(0) { $0 + $1.calories }
            return AdaptiveTDEE.Day(date: date, weightKg: weightByDay[date], calories: calories)
        }
    }

    func computeAdaptiveTDEE() -> AdaptiveTDEE.Result? {
        // В режиме расход замирает на последнем значении: считать его не по чему.
        guard !isCruising else { return nil }
        return AdaptiveTDEE.estimate(adaptiveDays())
    }

    /// Сколько дней подряд закрыта норма белка. Историческая норма нигде не фиксируется,
    /// поэтому берём текущую из профиля — при смене веса или множителя прошлые дни
    /// пересчитаются под новую планку. Для достижения этого достаточно.
    func computeProteinStreak() -> Int {
        guard let target = proteinTarget, target > 0 else { return 0 }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        func hit(_ day: Date) -> Bool {
            let entries = entriesByDay[day] ?? []
            guard !entries.isEmpty else { return false }
            return entries.reduce(0) { $0 + $1.protein } >= target
        }

        var streak = !isCruiseDay(today) && hit(today) ? 1 : 0
        var date = today
        while let previous = calendar.date(byAdding: .day, value: -1, to: date) {
            date = previous
            if isCruiseDay(date) { continue }
            guard hit(date) else { break }
            streak += 1
        }
        return streak
    }

    /// Удержан ли день: попал в норму или был отмечен голоданием.
    ///
    /// Голодание засчитывается, потому что человек сделал именно то, что собирался.
    /// Без этого один Йом Кипур обнулял серию в тридцать дней.
    func isDayKept(_ date: Date) -> Bool {
        if isFastDay(date) { return true }
        let day = Calendar.current.startOfDay(for: date)
        let total = (entriesByDay[day] ?? []).reduce(0) { $0 + $1.calories }
        guard total > 0 else { return false }
        return isWithinGoal(total: total, goal: goalsByDay[day] ?? effectiveGoal(for: day))
    }

    /// Есть ли за день записи — или он отмечен голоданием, что тоже ведение дневника.
    func isDayLogged(_ date: Date) -> Bool {
        if isFastDay(date) { return true }
        let day = Calendar.current.startOfDay(for: date)
        return (entriesByDay[day] ?? []).reduce(0) { $0 + $1.calories } > 0
    }

    func computeStreak() -> (current: Int, best: Int, logging: Int) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        // On-goal streak (логирование + попадание в калории)
        let currentStreak = runEnding(on: today, isCounted: isDayKept)

        var best = 0
        var run = 0
        var prevDate: Date? = nil
        let pastDays = Set(entriesByDay.keys).union(fastDates)
            .filter { !calendar.isDateInToday($0) && !isCruiseDay($0) }
            .sorted()
        for date in pastDays {
            if isDayKept(date) {
                let consecutive = prevDate.map { follows(date, after: $0) } ?? false
                run = consecutive ? run + 1 : 1
                prevDate = date
                best = max(best, run)
            } else {
                prevDate = nil
                run = 0
            }
        }

        // Logging streak (просто есть записи за день)
        let loggingStreak = runEnding(on: today, isCounted: isDayLogged)

        return (currentStreak, max(best, currentStreak), loggingStreak)
    }

    /// Сколько зачтённых дней подряд заканчивается на `today`. Сегодня ещё
    /// идёт, поэтому незачтённое серию не рвёт. Дни круиз-контроля не растят
    /// её и не рвут: счёт идёт через них.
    private func runEnding(on today: Date, isCounted: (Date) -> Bool) -> Int {
        let calendar = Calendar.current
        var count = !isCruiseDay(today) && isCounted(today) ? 1 : 0
        var date = today
        while let previous = calendar.date(byAdding: .day, value: -1, to: date) {
            date = previous
            if isCruiseDay(date) { continue }
            guard isCounted(date) else { break }
            count += 1
        }
        return count
    }

    /// Идёт ли `date` сразу за `previous`, если между ними только дни режима.
    private func follows(_ date: Date, after previous: Date) -> Bool {
        let calendar = Calendar.current
        var next = calendar.date(byAdding: .day, value: 1, to: previous)
        while let day = next, day < date, isCruiseDay(day) {
            next = calendar.date(byAdding: .day, value: 1, to: day)
        }
        return next == date
    }

    /// Эффективная цель на конкретную дату: если активен план с недельным циклом — берём
    /// цифру из цикла на этот день недели, иначе — обычный dailyGoal.
    /// Норма на дату.
    ///
    /// При включённом цикле считается по формуле плана: она зависит от дня недели,
    /// хранить её числом негде. Без цикла норма зависит только от TDEE, поэтому
    /// берётся из `dailyGoal` — но он теперь пересчитывается на каждое изменение
    /// профиля, так что за падающим весом следуют оба пути одинаково.
    ///
    /// Из `dailyGoal`, а не из формулы, ещё по одной причине: кнопка «замедлить»
    /// в разборе плана пишет туда пересчитанное число, и живая формула молча
    /// затирала бы её на следующем же чтении.
    /// Канун отмеченного голодания: завтра не едят, а сегодня заправляются.
    ///
    /// Пост до темноты кануном не делает: вечером едят, и гликоген за световой
    /// день не кончается — поднимать норму накануне незачем.
    func isFastEve(_ date: Date) -> Bool {
        let calendar = Calendar.current
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)),
              let fast = fastDay(on: tomorrow) else { return false }
        return fast.kind != .daytime
    }

    /// Насколько поднимается норма накануне голодания.
    ///
    /// В пост держит печёночный гликоген — около 100 г, то есть примерно
    /// 400 ккал, и уходит он за первые 12–24 часа. Заправить его можно за один
    /// день, фаза истощения для этого не нужна. Прибавка сама уходит в углеводы:
    /// белок и жир заданы телом, углеводы — остаток нормы.
    static let fastEveBoost = 1.15
    /// Минимальное число взвешиваний, чтобы статус плана («отстаёшь» /
    /// «опережаешь») был надёжным. Меньше — и вес шумит сильнее, чем движется:
    /// утренняя вода, вчерашняя соль, непрошёлший десерт — и приложение уже
    /// обвиняет в отставании, хотя дело не в плане.
    static let minimumWeighInsForStatus = 3

    func effectiveGoal(for date: Date) -> Int {
        let base = baseGoal(for: date)
        guard isFastEve(date) else { return base }
        return Int((Double(base) * Self.fastEveBoost / 10).rounded() * 10)
    }

    func baseGoal(for date: Date) -> Int {
        // Расход берём тот, что действовал в этот день: пересчитывать прошлое
        // сегодняшним числом значит задним числом менять норму, по которой
        // человек уже ел.
        let tdee = expenditure(on: date) ?? workingTDEE
        if let plan, plan.cyclingEnabled, profile != nil {
            return plan.calorieTarget(for: date, tdee: tdee)
        }
        // Число действует в фазе, под которую записано. В другой фазе, в том
        // числе в неделю брейка, — формула плана, см. `dailyGoalPhaseID`.
        if let plan, profile != nil, let phase = plan.phase(on: date), phase.id != dailyGoalPhaseID {
            return plan.dailyCalorieTarget(for: date, tdee: tdee)
        }
        // Без плана норма — записанное число, и расход в неё не входит. Но
        // активность этого дня входить обязана: иначе суббота с залом и
        // баскетболом судится по той же мерке, что вторник за столом.
        // В ветках с планом поправка уже сидит внутри `tdee`.
        return dailyGoal + Int(activityAdjustment(on: date).rounded())
    }

    /// Зафиксированная цель на дату (из снапшота) — иначе живой расчёт. O(1) через goalsByDay.
    ///
    /// Сегодня — исключение: его снапшот пишется по ходу дня и к вечеру
    /// устарел бы, а норма сегодняшнего дня обязана идти за шагами и расходом
    /// до самой полуночи. Читаем живое значение, а в снапшот оно попадает
    /// следом.
    func goal(for date: Date) -> Int {
        let day = Calendar.current.startOfDay(for: date)
        if Calendar.current.isDateInToday(day) { return adaptedTodayGoal }
        return goalsByDay[day] ?? effectiveGoal(for: day)
    }

    /// Достижения на текущий момент. Прогресс берётся из лучшего результата:
    /// один раз собранная серия не должна пропадать из-за одного сорванного дня.
    var achievements: [Achievement] {
        [
            Achievement(kind: .firstWeek, current: max(streak, bestStreak), target: 7),
            Achievement(kind: .disciplineMaster, current: max(streak, bestStreak), target: 14),
            Achievement(kind: .proteinMaster, current: proteinStreak, target: 5),
            Achievement(kind: .ironWill, current: loggingStreak, target: 30)
        ]
    }

    /// Куда сейчас ведёт режим: фаза плана, а без плана — цель профиля.
    var planIntent: PlanIntent { planIntent(on: Date()) }

    /// Темп набора в процентах веса в неделю, если он заведомо быстрее половины
    /// процента, иначе nil. Только на наборе; по взвешиваниям идущей фазы и не раньше,
    /// чем улеглась вода после подъёма калорий.
    func fastGainPercent(now: Date = Date()) -> Double? {
        guard planIntent(on: now) == .bulk else { return nil }
        var since = Date.distantPast
        if isPremium, let plan, let index = plan.phaseIndex(on: now) {
            guard !plan.isSettling(on: now) else { return nil }
            since = plan.startDate(ofPhaseAt: index)
        }
        return GainPace.fastRate(weightEntries.map { (date: $0.date, kg: $0.weightKg) }, since: since, now: now)
    }

    /// Куда вёл режим в этот день.
    ///
    /// Для разбора прошлого дня нужна фаза того дня, а не сегодняшняя: неделю
    /// назад могла идти сушка, а сейчас набор, и совет «недобор белка уходит в
    /// мышцы» на прошлой неделе значил другое.
    ///
    /// Норму задаёт план только при подписке: без неё работает цель профиля,
    /// а премиум без плана держит поддержание. До старта плана — тоже цель
    /// профиля, потому что план ещё не диктует норму. После финиша остаётся
    /// последняя фаза, как и в `Plan.currentPhase`.
    func planIntent(on date: Date) -> PlanIntent {
        guard isPremium else { return profilePlanIntent }
        guard let plan else { return .maintenance }
        if let phase = plan.phase(on: date) { return phase.intent }
        if date < plan.startDate { return profilePlanIntent }
        return plan.timeline.last?.intent ?? .maintenance
    }

    /// Режим из цели профиля — когда план норму не задаёт.
    private var profilePlanIntent: PlanIntent {
        switch profile?.goal {
        case .fatLoss: return .cut
        case .muscleGain: return .bulk
        case .maintenance, .none: return .maintenance
        }
    }

    /// Целевой белок в граммах — nil, если профиль ещё не заполнен.
    var proteinTarget: Double? {
        profile?.proteinTargetGrams(from: latestMeasurement)
    }

    /// Сколько калорий забирают белок и жир — то, что съесть обязан.
    var lockedMacroCalories: Double? {
        guard let p = proteinTarget, let f = fatTarget else { return nil }
        return p * MacroTargets.kcalPerProteinGram + f * MacroTargets.kcalPerFatGram
    }

    /// Углеводы — остаток дневной нормы после белка и жира.
    ///
    /// Именно поэтому в высокий день циклирования и при возврате из банка калорий
    /// вырастают только они: белок и жир заданы телом, углеводы — то, чем реально
    /// управляешь. Ноль означает «не помещается», см. `macrosOverflow`.
    var carbsTarget: Double? {
        guard let locked = lockedMacroCalories, adaptedTodayGoal > 0 else { return nil }
        let left = Double(adaptedTodayGoal) - locked
        return left > 0 ? left / MacroTargets.kcalPerCarbGram : 0
    }

    /// Насколько белок с жиром не влезают в норму, в килокалориях. nil — влезают.
    /// На глубоком дефиците это обычное дело, и молчать об этом нельзя: человек
    /// иначе каждый день недобирает вслепую.
    var macrosOverflow: Int? {
        guard let locked = lockedMacroCalories, adaptedTodayGoal > 0 else { return nil }
        let over = locked - Double(adaptedTodayGoal)
        return over > 0 ? Int(over.rounded()) : nil
    }

    /// Текущий вес — трендовый, а не последнее взвешивание.
    ///
    /// Дневной вес почти целиком шум: соль, углеводы, гликоген и вода дают
    /// колебания больше килограмма, а натурал в дефиците теряет граммов
    /// семьдесят в день. Норма плана, цели по макросам и вердикт по составу
    /// тела шли за последним числом на весах — то есть за водой.
    var weightKg: Double? {
        weightTrend(on: Date()) ?? profile?.weightKg
    }

    /// Дневная норма жиров. Из профиля, если он есть: с недавних пор её задают
    /// руками, и на глубоком дефиците её опускают.
    var fatTarget: Double? {
        guard let weight = weightKg else { return nil }
        return weight * (profile?.fatPerKg ?? MacroTargets.fatPerKg)
    }

    /// Последние семь дней в разрезе макросов.
    ///
    /// Цель по белку и жиру одна на все дни — её задаёт тело. По углеводам своя на
    /// каждый день, потому что это остаток нормы, а норма при циклировании ходит
    /// вверх-вниз. Ради этого разбор и нужен: видно, что в высокий день выросли
    /// именно углеводы, а обязательства остались теми же.
    var macroWeek: [MacroDay] {
        guard let protein = proteinTarget, let fat = fatTarget, protein > 0 else { return [] }
        let locked = protein * MacroTargets.kcalPerProteinGram + fat * MacroTargets.kcalPerFatGram
        return lastSevenDays.map { day in
            MacroDay(
                date: day.date,
                macros: day.totalMacros,
                proteinTarget: protein,
                fatTarget: fat,
                carbsTarget: max(0, (Double(day.goal) - locked) / MacroTargets.kcalPerCarbGram),
                hasEntries: !day.entries.isEmpty && !day.isCruise
            )
        }
    }

    /// Подсказка что добрать на оставшиеся калории: белок → жиры → углеводы.
    var macroSuggestion: String? {
        guard remaining > 0, profile != nil else { return nil }
        let m = macrosToday
        if let pt = proteinTarget, pt > 0, m.protein < pt {
            let canEat = Int(min(Double(remaining) / MacroTargets.kcalPerProteinGram, pt - m.protein).rounded())
            guard canEat > 0 else { return nil }
            return "Добери ещё \(canEat) г белка"
        }
        if let ft = fatTarget, ft > 0, m.fat < ft {
            let canEat = Int(min(Double(remaining) / MacroTargets.kcalPerFatGram, ft - m.fat).rounded())
            guard canEat > 0 else { return nil }
            return "Добери ещё \(canEat) г жиров"
        }
        let carbsGoal = carbsTarget ?? MacroTargets.carbsMinimum
        if m.carbs < carbsGoal {
            let canEat = Int(min(Double(remaining) / MacroTargets.kcalPerCarbGram, carbsGoal - m.carbs).rounded())
            guard canEat > 0 else { return nil }
            return "Добери ещё \(canEat) г углеводов"
        }
        return nil
    }

    /// Базовая цель на сегодня без поправки банка.
    var todayGoal: Int {
        effectiveGoal(for: Date())
    }

    var remaining: Int {
        adaptedTodayGoal - consumedToday
    }

    var progress: Double {
        guard adaptedTodayGoal > 0 else { return 0 }
        return min(Double(consumedToday) / Double(adaptedTodayGoal), 1.0)
    }

    
    func adaptedGoal(for date: Date) -> Int {
        // С планом норму на каждый день задаёт схема — фазы, рефиды, брейки, —
        // и банк сдвигал бы её мимо замысла: недобор в начале недели раздувал
        // день дефицита на сотни калорий. Банк — для тех, кто считает без плана.
        guard isPremium, plan == nil else { return effectiveGoal(for: date) }
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: date)
        // Respect locale's first weekday (Sun=1 for IL/US, Mon=2 for Europe)
        let daysFromFirst = (weekday - calendar.firstWeekday + 7) % 7

        guard daysFromFirst > 0,
              let weekStart = calendar.date(byAdding: .day, value: -daysFromFirst, to: date) else {
            return effectiveGoal(for: date)
        }

        let remainingDays = 7 - daysFromFirst
        var weeklyGoalPast = 0
        var weeklyConsumedPast = 0

        for offset in 0..<daysFromFirst {
            guard let date = calendar.date(byAdding: .day, value: offset, to: weekStart) else { continue }
            guard !isCruiseDay(date) else { continue }
            let dayEntries = entriesByDay[date] ?? []
            // Пустой день пропускаем: забытый день не должен изображать нулевую
            // еду и раздувать банк. Отмеченное голодание — другое дело, там ноль
            // настоящий, и в недельное среднее он входит на общих основаниях.
            guard !dayEntries.isEmpty || isFastDay(date) else { continue }
            weeklyGoalPast += goal(for: date)
            weeklyConsumedPast += dayEntries.reduce(0) { $0 + $1.calories }
        }

        let bank = weeklyGoalPast - weeklyConsumedPast
        let baseGoal = effectiveGoal(for: date)
        let bankPerDay = bank / remainingDays
        let cappedBonus = min(bankPerDay, 500)
        return max(baseGoal + cappedBonus, 1000)
    }
    
    /// Адаптированная цель на сегодня — частный случай adaptedGoal(for:).
    /// Тело было скопировано дословно, разошлись бы при первой же правке одного из них.
    func computeAdaptedTodayGoal() -> Int { adaptedGoal(for: Date()) }

    /// Сводка за конкретный день — O(1) через entriesByDay.
    func summary(for date: Date) -> DaySummary {
        let day = Calendar.current.startOfDay(for: date)
        return DaySummary(date: day, entries: entriesByDay[day] ?? [], goal: goal(for: day),
                          isCruise: isCruiseDay(day))
    }

    /// Что съедено за период: в среднем за день с записями, и сколько таких дней.
    ///
    /// Пустые дни не считаем: забытый дневник не значит, что человек не ел, и
    /// среднее по ним было бы занижено.
    func intakeSummary(from start: Date, to end: Date) -> (days: Int, calories: Double, protein: Double)? {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        var days = 0
        var calories = 0.0
        var protein = 0.0
        while day <= last {
            let summary = summary(for: day)
            if !summary.isCruise, !summary.entries.isEmpty {
                days += 1
                calories += Double(summary.totalCalories)
                protein += summary.totalMacros.protein
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        guard days > 0 else { return nil }
        return (days, calories / Double(days), protein / Double(days))
    }

    /// На сколько в среднем день с записями расходился с нормой того дня:
    /// плюс — ели больше, минус — меньше. nil — дней с записями и нормой нет.
    func averageGoalGap(from start: Date, to end: Date) -> Int? {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        var gaps: [Int] = []
        while day <= last {
            let summary = summary(for: day)
            if !summary.isCruise, !summary.entries.isEmpty, summary.goal > 0 {
                gaps.append(summary.totalCalories - summary.goal)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        guard !gaps.isEmpty else { return nil }
        return Int((Double(gaps.reduce(0, +)) / Double(gaps.count)).rounded())
    }

    /// Последние N дней (включая сегодня), от старого к новому — для графиков.
    func lastDays(_ count: Int) -> [DaySummary] {
        let calendar = Calendar.current
        return (0..<count).reversed().map { offset in
            let date = calendar.date(byAdding: .day, value: -offset, to: Date()) ?? Date()
            return summary(for: date)
        }
    }

    /// Сверяет факт с линейным прогнозом плана. Возвращает кэшированный результат из adherence.
    func planAdherence() -> PlanAdherence? { adherence }

    /// Из чего складывалось изменение веса за время плана.
    ///
    /// Нужны два сеанса замеров с поясом и шеей: без них процент жира считается
    /// по ИМТ, а он не отличает 77 кг мышц от 77 кг с животом — то есть ровно то,
    /// ради чего этот расчёт и делается.
    var planCompositionChange: CompositionChange? {
        guard let plan, let profile else { return nil }
        // Считаем от начала идущей фазы, а не всего плана. У цепочки
        // «сушка — набор» состав за план целиком складывает противоположные
        // куски: потерянный жир гасится набранным, и вердикт выходит про
        // ничто. У плана из одной фазы это ровно то же самое, что было.
        let phaseStart = plan.startDate(ofPhaseAt: plan.phaseIndex(on: Date()) ?? 0)
        let usable = measurements
            .filter { $0.date >= phaseStart && profile.navyBodyFat(from: $0) != nil }
            .sorted { $0.date < $1.date }
        guard let first = usable.first, let last = usable.last, first.id != last.id else { return nil }

        // По тренду, а не по одному взвешиванию: вердикт «ушла сухая масса»
        // на разнице двух случайных дней — это вердикт по воде.
        guard let startWeight = weightTrend(on: first.date),
              let endWeight = weightTrend(on: last.date) else { return nil }

        // Процент жира считаем от веса на ту дату, а не от текущего: профиль
        // хранит один вес, и без подмены оба замера получили бы сегодняшний.
        var atStart = profile
        atStart.weightKg = startWeight
        var atEnd = profile
        atEnd.weightKg = endWeight

        guard let startFat = atStart.navyBodyFat(from: first),
              let endFat = atEnd.navyBodyFat(from: last) else { return nil }

        return CompositionChange(
            fromDate: first.date,
            toDate: last.date,
            startWeightKg: startWeight,
            endWeightKg: endWeight,
            startFatPercent: startFat,
            endFatPercent: endFat
        )
    }

    /// Трендовый вес на дату — среднее взвешиваний в окне вокруг неё.
    ///
    /// Окно по времени, а не по числу взвешиваний: человек встаёт на весы не
    /// каждый день, и «последние семь записей» у него могут растянуться на
    /// месяц, а у соседа уложиться в неделю. Семь дней — привычный для этой
    /// аудитории размер: короче не гасит недельный цикл соли и углеводов,
    /// длиннее начинает запаздывать за настоящим изменением.
    ///
    /// Если в окне пусто, отдаём ближайшее взвешивание — это не хуже того,
    /// что было до тренда, и лучше, чем не показать ничего.
    func weightTrend(on date: Date, days: Int = 7) -> Double? {
        let half = Double(days) / 2 * 86_400
        let window = weightEntries.filter { abs($0.date.timeIntervalSince(date)) <= half }
        guard !window.isEmpty else { return weight(nearest: date) }
        return window.reduce(0) { $0 + $1.weightKg } / Double(window.count)
    }

    /// Тренд веса за последние недели для мини-графика в профиле: по точке
    /// раз в шесть дней, от давней к свежей. Дни без данных пропускаются.
    func weightTrendSeries(weeks: Int = 6, now: Date = Date()) -> [Double] {
        guard !weightEntries.isEmpty else { return [] }
        let calendar = Calendar.current
        return stride(from: -weeks * 7, through: 0, by: 6).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: now).flatMap { weightTrend(on: $0) }
        }
    }

    /// Окна приёмов за день по дневнику: и сегодняшние, и прожитые.
    ///
    /// Норму берём ту, что была в силе: на сегодня — с поправкой на активность,
    /// на прошедший день — сохранённую, иначе разбор дня считал бы вчерашний
    /// перебор по сегодняшней цифре.
    func slots(on date: Date = Date(), schedule: MealScheduleSettings,
               now: Date = Date(), appliesOffsets: Bool = true) -> [MealSchedule.Slot] {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        // Прожитый день разбираем целиком: «сейчас» для него — последняя минута.
        let moment = calendar.isDateInToday(day) ? now : day.addingTimeInterval(86_399)
        return MealSchedule.slots(
            settings: schedule,
            entries: (entriesByDay[day] ?? []).map { (date: $0.date, calories: $0.calories) },
            // День без сохранённой нормы берёт сегодняшнюю: окна строятся
            // только при положительной норме, и без неё прожитый день выпадал
            // из сверки расписания целиком.
            dailyGoal: calendar.isDateInToday(day) ? adaptedTodayGoal
                : (goal(for: day) > 0 ? goal(for: day) : adaptedTodayGoal),
            now: moment,
            appliesOffsets: appliesOffsets)
    }

    /// План против факта за прошедшие дни.
    ///
    /// Сегодня не берём: день ещё идёт, и половина окон пуста просто потому,
    /// что до них не дошло время. Пустой день — тоже не берём: забытый
    /// дневник не значит пропущенные приёмы, а в выводах он выглядел бы
    /// ровно так же.
    func adherenceDays(back days: Int = 21,
                       schedule: MealScheduleSettings,
                       now: Date = Date()) -> [MealAdherence.Day] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        return (1...max(days, 1)).compactMap { offset -> MealAdherence.Day? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let entries = diaryEntries(on: date).map { (date: $0.date, calories: $0.calories) }
            guard !entries.isEmpty else { return nil }
            // Окна — без личных сдвигов приёмов.
            //
            // Со сдвигами каждое нажатие «Сдвинуть окно» двигало границы
            // соседних окон, и поздний завтрак перетекал в обеденное окно:
            // у обеда «первая запись» вдруг оказывалась в десять утра,
            // обеду предлагали уехать на два часа назад, а завтраку — снова
            // вперёд, и так по кругу. Без сдвигов запись всегда принадлежит
            // одному и тому же приёму, а сдвиг привычки — это сколько
            // нужно поставить, а не сколько ещё осталось.
            return MealAdherence.day(date,
                                     slots: slots(on: date, schedule: schedule, now: now,
                                                  appliesOffsets: false),
                                     entries: entries)
        }
    }

    /// Приёмы сегодняшнего дня по общим настройкам расписания.
    @MainActor
    var todaySlots: [MealSchedule.Slot] {
        slots(schedule: MealScheduleSettings.shared)
    }

    /// Данные для итога недели: семь полных дней до сегодняшнего.
    ///
    /// Неделя, а не «с понедельника»: разбор открывают в любой день, и
    /// обрезанная неделя показывала бы в понедельник один день и ноль выводов.
    ///
    /// Без сегодня: день ещё идёт, и утром в нём завтрак, а не норма. Пока он
    /// входил в неделю, среднее съеденное занижалось на долю недоеденного
    /// сегодня, а «записано 7 из 7» считало день, которого ещё нет.
    func weekReviewInput(now: Date = Date()) -> WeekReview.Input {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var input = WeekReview.Input()
        var days: [Date] = []
        for offset in (1...7).reversed() {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            days.append(date)
        }

        for date in days {
            let entries = diaryEntries(on: date)
            // Пустой день в среднее не идёт: забытый дневник — не голодание.
            guard !entries.isEmpty else { continue }
            input.eaten.append(entries.reduce(0) { $0 + $1.calories })
            input.goals.append(goal(for: date))
        }
        input.loggedDays = input.eaten.count

        input.weightStart = days.first.flatMap { weightTrend(on: $0) }
        input.weightEnd = days.last.flatMap { weightTrend(on: $0) }
        // План этих семи дней, а не сегодняшней фазы: неделю брейка судили
        // по темпу сушки, которая началась только сегодня, и писали
        // «медленнее плана» про неделю, где плана сбрасывать не было вовсе.
        // По прогнозу плана брейк и поддержание стоят на месте, и неделя,
        // захватившая их частью, получает ровно свою долю темпа.
        if let plan, let first = days.first {
            let planned = plan.projectedWeight(on: first) - plan.projectedWeight(on: today)
            if planned > 0.01 { input.plannedWeeklyKg = planned }
        }

        // Расход недели без поправки на шаги отдельного дня: конец недели —
        // сглаженный расход, и начало должно быть таким же, иначе разница
        // меряет не неделю, а то, сколько человек прошёл в её первый день.
        input.expenditureStart = days.first.flatMap { baseExpenditure(on: $0) }
        input.expenditureEnd = smoothedTDEE

        let nights = days.compactMap { sleep(on: $0)?.hours }
        if !nights.isEmpty { input.sleepHours = nights.reduce(0, +) / Double(nights.count) }
        let walked = days.compactMap { activity(on: $0)?.steps }.filter { $0 > 0 }
        if !walked.isEmpty { input.steps = walked.reduce(0, +) / walked.count }
        if let pulse = restingPulse(now: now) {
            input.restingPulse = pulse.value
            input.pulseRise = pulse.rise
        }
        // Вторая половина расхода — работа в зале. Приходит из соседнего
        // приложения; его нет или оно молчит — неделя разбирается как раньше.
        input.gymSets = GymBridge.weeklySets(gymState, now: now)
        input.gymTopMuscles = GymBridge.topMuscles(gymState, limit: 2, now: now).map(\.muscle)
        input.gymDeload = GymBridge.isDeload(gymState, now: now)
        return input
    }

    /// Не пора ли подъесть: признаки того, что дефицит перестал работать.
    ///
    /// Собирается здесь, потому что нужны все четыре угла картины сразу —
    /// план, весы, пульс и сон, — а лежат они в разных местах.
    func recoveryInput(now: Date = Date()) -> RecoverySignal.Input {
        var input = RecoverySignal.Input()
        guard let plan, let index = plan.phaseIndex(on: now), index < plan.timeline.count else { return input }
        let phase = plan.timeline[index]
        input.isCutting = phase.intent == .cut && !phase.isDietBreak
        guard input.isCutting else { return input }

        let calendar = Calendar.current
        // Недели подряд в дефиците: считаем назад по цепочке, пока идут
        // фазы дефицита, — брейк посередине счёт обнуляет.
        var weeks = calendar.dateComponents([.day], from: plan.startDate(ofPhaseAt: index), to: now).day ?? 0
        weeks /= 7
        var cursor = index - 1
        while cursor >= 0, plan.timeline[cursor].intent == .cut, !plan.timeline[cursor].isDietBreak {
            weeks += plan.timeline[cursor].durationWeeks
            cursor -= 1
        }
        input.weeksInDeficit = max(0, weeks)
        if cursor >= 0, plan.timeline[cursor].isDietBreak {
            let ended = plan.startDate(ofPhaseAt: cursor + 1)
            input.weeksSinceBreak = max(0, (calendar.dateComponents([.day], from: ended, to: now).day ?? 0) / 7)
        }

        // Откуда идёт нынешний дефицит: после брейка, поддержания или с
        // начала плана. Все окна ниже меряются только внутри него.
        //
        // До этого окна захватывали неделю брейка, а на поддержании вес и
        // должен стоять, а расход — плясать вместе с гликогеном. В первый же
        // день после брейка выходило «вес стоит три недели, расход упал на
        // 22 %, сдвинь рефид» — человеку, который неделю ел на поддержании.
        let deficitStart = calendar.startOfDay(for: plan.startDate(ofPhaseAt: cursor + 1))

        // Движется ли вес: тренд сегодня против тренда неделю назад. Тренд, а
        // не два взвешивания: одно утро ничего не значит.
        if let today = weightTrend(on: now),
           let weekAgoDate = calendar.date(byAdding: .day, value: -7, to: now),
           calendar.startOfDay(for: weekAgoDate) >= deficitStart,
           let weekAgo = weightTrend(on: weekAgoDate) {
            input.weeklyChangeKg = today - weekAgo
        }
        input.plannedWeeklyKg = plan.weight(atStartOfPhaseAt: index) * phase.weeklyRatePercent / 100
        input.weeklyRatePercent = phase.weeklyRatePercent
        input.stallWeeks = stallWeeks(now: now, plannedWeeklyKg: input.plannedWeeklyKg, since: deficitStart)
        input.tdeeDropPercent = tdeeDropPercent(now: now, since: deficitStart)

        input.pulseRise = restingPulse(now: now)?.rise
        // Недосып берём средний за неделю: одна короткая ночь бывает у всех.
        let week = (0..<7).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: now).flatMap { sleep(on: $0)?.shortfall }
        }
        if !week.isEmpty { input.sleepShortfall = week.reduce(0, +) / Double(week.count) }
        // Что происходит в зале. nil, когда соседа нет или он давно молчит —
        // тогда про разгрузку просто ничего не известно, и решение
        // принимается по своим признакам, как раньше.
        input.gymDeload = GymBridge.isDeload(gymState, now: now)
        return input
    }

    /// Совет одной строкой — или nil, когда всё идёт как задумано.
    /// Сколько недель подряд вес стоит.
    ///
    /// Идём назад по неделям, пока каждая следующая не двигала тренд больше
    /// чем на треть плана. По тренду, а не по отдельным утрам: одно
    /// взвешивание ничего не значит, а вопрос здесь про недели.
    ///
    /// Шесть недель — потолок: дальше считать незачем, отдыхать и так давно
    /// пора, а каждая неделя стоит прохода по дневнику.
    ///
    /// `since` — начало нынешнего дефицита: неделя, захватившая брейк или
    /// поддержание, о застое не говорит — там вес стоять и должен.
    func stallWeeks(now: Date, plannedWeeklyKg: Double?, since start: Date? = nil) -> Int {
        guard let planned = plannedWeeklyKg, planned > 0 else { return 0 }
        let calendar = Calendar.current
        var weeks = 0
        for step in 0..<6 {
            guard let later = calendar.date(byAdding: .day, value: -step * 7, to: now),
                  let earlier = calendar.date(byAdding: .day, value: -(step + 1) * 7, to: now),
                  start.map({ calendar.startOfDay(for: earlier) >= $0 }) ?? true,
                  let a = weightTrend(on: later), let b = weightTrend(on: earlier) else { break }
            guard -(a - b) < planned * RecoverySignal.stallShare else { break }
            weeks += 1
        }
        return weeks
    }

    /// Насколько просел измеренный расход за три недели, в процентах.
    ///
    /// Три недели, а не одна: расход считается по сглаженному весу и
    /// съеденному, и за семь дней он гуляет вместе с водой. За три гуляние
    /// усредняется, а тренд остаётся.
    ///
    /// nil, пока истории нет: расход здесь измеренный, и до того, как факт
    /// накопился, говорить не о чем.
    ///
    /// Сравнивается недельный расход без поправки на шаги этого дня: иначе
    /// активный день три недели назад против ночи, в которую сделано
    /// девятнадцать шагов, выглядел как обвал расхода.
    ///
    /// `since` — начало нынешнего дефицита. Окно, задевшее брейк, сравнивает
    /// дефицит с поддержанием, а там расход по весам гуляет вместе с
    /// гликогеном: еды больше, вода прибывает, и расход «падает» на бумаге.
    func tdeeDropPercent(now: Date, days: Int = 21, since start: Date? = nil) -> Double? {
        let calendar = Calendar.current
        guard let then = calendar.date(byAdding: .day, value: -days, to: now),
              start.map({ calendar.startOfDay(for: then) >= $0 }) ?? true,
              let before = baseExpenditure(on: then), before > 0,
              let current = baseExpenditure(on: now) else { return nil }
        return max(0, (before - current) / before * 100)
    }

    func recoveryAdvice(now: Date = Date()) -> (verdict: RecoverySignal.Verdict, text: String)? {
        let input = recoveryInput(now: now)
        guard let text = RecoverySignal.reason(input, brief: ExplanationSettings.shared.level == .expert)
        else { return nil }
        return (RecoverySignal.verdict(input), text)
    }

    /// Всё, что нужно для разбора расхождения: план против факта за окно.
    ///
    /// Собирается здесь, а не в экране: это данные, и проверяются они тестами.
    func stallInput(window length: Int = 14, now: Date = Date()) -> StallReport.Input {
        let calendar = Calendar.current
        let from = calendar.startOfDay(for: now.addingTimeInterval(-Double(length) * 86_400))
        var input = StallReport.Input(days: length)

        input.plannedWeeklyRateKg = plan?.weeklyRateKg(on: now) ?? 0

        // Темп по тренду, а не по двум случайным взвешиваниям: вердикт по
        // разнице двух дней — это вердикт по воде.
        if let then = weightTrend(on: from), let nowWeight = weightTrend(on: now) {
            input.actualWeeklyRateKg = (nowWeight - then) / (Double(length) / 7)
            input.weightKg = nowWeight
        }
        input.weightKg = input.weightKg ?? latestWeight?.weightKg ?? profile?.weightKg

        // Съеденное против нормы — по тем дням, где записи есть. Пустой день
        // не значит «съедено ноль», и считать его нулём было бы враньём.
        let logged: [DaySummary] = days.filter { $0.date >= from && !$0.entries.isEmpty && !$0.isCruise }
        if !logged.isEmpty {
            let eaten: Int = logged.reduce(0) { $0 + $1.totalCalories }
            let goals: Int = logged.reduce(0) { $0 + $1.goal }
            input.loggedDays = logged.count
            input.meanIntake = Double(eaten) / Double(logged.count)
            input.meanGoal = Double(goals) / Double(logged.count)
        }
        input.weighIns = weightEntries.filter { $0.date >= from }.count

        let activity: [ActivityDay] = stepHistory.filter { $0.date >= from }
        if !activity.isEmpty {
            let steps: Int = activity.reduce(0) { $0 + $1.steps }
            input.meanSteps = steps / activity.count
            input.shortSleepNights = activity.filter { ($0.sleepHours ?? 99) < 6 }.count
        }
        input.baselineSteps = activityBaseline?.steps

        input.formulaTDEE = profile?.tdee
        input.measuredTDEE = smoothedTDEE ?? adaptiveTDEE?.tdee
        input.usesMeasuredTDEE = usesMeasuredExpenditure && hasMeasuredExpenditure
        return input
    }

    /// Обстоятельства дня для разбора: нагрузка, сон, пульс, вес и перебор.
    ///
    /// Собирается здесь, а не в экране: это данные, а не оформление, и
    /// проверять их надо тестами, а не глазами.
    func dayContext(on date: Date) -> DayAnalysis.Context {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        var context = DayAnalysis.Context()

        let activity = self.activity(on: day)
        context.activityAdjustment = Int(activityAdjustment(on: day).rounded())
        context.steps = activity?.steps
        context.usualSteps = activityBaseline?.steps
        context.workoutTitle = activity?.workoutTitle
        context.workoutMinutes = activity?.workoutMinutes

        if let sleep = sleep(on: day) {
            context.sleepHours = sleep.hours
            context.sleepShortfall = sleep.shortfall
            context.sleepFromBedOnly = sleep.fromBedOnly
        }
        context.restingPulseRise = restingPulse(now: max(day, Date()))?.rise

        // Вес утром против тренда: одно утро ничего не значит, и сказать об
        // этом стоит именно тогда, когда оно выбилось.
        if let morning = weightEntries.filter({ calendar.isDate($0.date, inSameDayAs: day) })
            .min(by: { $0.date < $1.date })?.weightKg {
            context.weightKg = morning
            if let trend = weightTrend(on: day) { context.weightAboveTrend = morning - trend }
        }

        // Белок за день против нормы. Экран дня показывает съеденные граммы,
        // но не норму, так что ответ «хватило или нет» взять неоткуда.
        if let summary = days.first(where: { calendar.isDate($0.date, inSameDayAs: day) }) {
            context.proteinGrams = summary.totalMacros.protein
        } else if calendar.isDateInToday(day) {
            context.proteinGrams = macrosToday.protein
        }
        context.proteinTarget = profile?.proteinTargetGrams(from: latestMeasurement)
        return context
    }

    /// Взвешивание, ближайшее к дате. Замеры и весы живут по своим расписаниям,
    /// и требовать, чтобы они совпали день в день, значит не показать ничего.
    func weight(nearest date: Date) -> Double? {
        weightEntries.min { a, b in
            abs(a.date.timeIntervalSince(date)) < abs(b.date.timeIntervalSince(date))
        }?.weightKg
    }

    /// Итог дошедшего до финиша плана. nil, пока план идёт.
    var planOutcome: PlanOutcome? {
        guard let plan, plan.isFinished else { return nil }
        // Тот же тренд, что и везде: раньше здесь было своё сглаживание по
        // семи последним записям, и итог плана считался иначе, чем прогресс.
        return PlanOutcome(plan: plan, finalWeightKg: weightTrend(on: plan.endDate))
    }

    func computePlanAdherence() -> PlanAdherence? {
        // Профиль тут нужен лишь как признак, что расчёту есть на чём стоять.
        guard let plan, profile != nil else { return nil }

        let today = Date()
        let totalDays = Double(plan.durationWeeks * 7)
        let elapsedDays = min(max(today.timeIntervalSince(plan.startDate) / 86400, 0), totalDays)
        // Прогноз берётся у цепочки, а не тянется прямой от старта к финишу.
        // На прямой поддержание посреди плана выглядит как продолжающийся
        // дефицит, и приложение обвиняло бы человека в том, что само же
        // и запланировало.
        let expectedWeightToday = plan.projectedWeight(on: today)

        // Дальше всё меряется по идущей фазе, а не по плану целиком. Средний
        // темп цепочки «сушка — поддержание — набор» близок к нулю и не
        // отвечает ни на один вопрос, который здесь задают.
        let timeline = plan.timeline
        let phaseIndex = plan.phaseIndex(on: today) ?? max(0, timeline.count - 1)
        let phase = timeline[phaseIndex]
        let phaseStart = plan.startDate(ofPhaseAt: phaseIndex)
        let phaseEnd = Calendar.current.date(byAdding: .day,
                                             value: phase.durationWeeks * 7,
                                             to: phaseStart) ?? plan.endDate
        let phaseTargetWeight = plan.weight(atStartOfPhaseAt: phaseIndex + 1)

        let relevantEntries = weightEntries.filter { $0.date >= plan.startDate }
        guard relevantEntries.last != nil else {
            return PlanAdherence(
                expectedWeightToday: expectedWeightToday,
                actualWeightToday: nil,
                observedWeeklyRateKg: nil,
                projectedEndDate: nil,
                projectedWeightAtPlanEnd: nil,
                recalibratedDailyCalories: nil,
                status: .insufficientData,
                dataGap: AdherenceDataGap(
                    weighInsLogged: 0,
                    weighInsRequired: 2,
                    daysUntilTrend: max(0, 7 - Int(elapsedDays))
                )
            )
        }
        let recentWindow = relevantEntries.suffix(7)
        let actualWeightToday = recentWindow.reduce(0) { $0 + $1.weightKg } / Double(recentWindow.count)

        let elapsedWeeks = elapsedDays / 7
        guard elapsedWeeks >= 1, relevantEntries.count >= Self.minimumWeighInsForStatus else {
            return PlanAdherence(
                expectedWeightToday: expectedWeightToday,
                actualWeightToday: actualWeightToday,
                observedWeeklyRateKg: nil,
                projectedEndDate: nil,
                projectedWeightAtPlanEnd: nil,
                recalibratedDailyCalories: nil,
                status: .insufficientData,
                dataGap: AdherenceDataGap(
                    weighInsLogged: relevantEntries.count,
                    weighInsRequired: Self.minimumWeighInsForStatus,
                    daysUntilTrend: max(0, 7 - Int(elapsedDays))
                )
            )
        }

        // Прямая по всем взвешиваниям фазы, когда их хватает: по двум точкам
        // ошибка любой из них целиком уходит в наклон, и дата финиша прыгает
        // от одного солёного ужина. У прямой же есть своя погрешность, и её
        // можно показать вместо того, чтобы делать вид, что её нет.
        let phaseEntries = weightEntries.filter { $0.date >= phaseStart }
            .map { (date: $0.date, kg: $0.weightKg) }
        let fit = WeightTrendFit.fit(phaseEntries)
        // Менее 4 взвешиваний — прямая по двум точкам не имеет погрешности,
        // и один солёный ужин сдвигает темп на сотню граммов в неделю.
        // Не показываем такой темп как достоверный.
        let observedWeeklyRate = fit?.weeklyRateKg

        var projectedEndDate: Date?
        if let rate = observedWeeklyRate, rate != 0 {
            let remainingChange = phaseTargetWeight - actualWeightToday
            let weeksNeeded = remainingChange / rate
            if weeksNeeded.isFinite, weeksNeeded > 0 {
                projectedEndDate = Calendar.current.date(byAdding: .day, value: Int((weeksNeeded * 7).rounded()), to: today)
            }
        }

        // Пересчёт нормы — до конца фазы, а не до конца плана. Иначе он размажет
        // оставшийся дефицит по месяцам поддержания, которые идут следом.
        let remainingDaysInPhase = max(0, phaseEnd.timeIntervalSince(today) / 86400)
        var recalibratedDailyCalories: Int?
        // Неделя — тот минимум, на котором пересчёт ещё что-то значит. На двух
        // оставшихся днях он честно делил отставание в килограмм на два дня и
        // выдавал «ставить −700 ккал/день»: арифметически верно, съесть
        // невозможно, а кнопка рядом это ещё и записывала в норму.
        if remainingDaysInPhase >= 7 {
            let remainingChangeNeeded = phaseTargetWeight - actualWeightToday
            let dailyDelta = remainingChangeNeeded * Plan.kcalPerKg / remainingDaysInPhase
            let raw = workingTDEE + dailyDelta
            // Коридор: ниже основного обмена не предлагаем никогда — это уже
            // не дефицит, а голод, — и выше полутора расходов тоже, иначе
            // «догнать план» превращается в совет переедать.
            let floor = profile.map { max($0.bmr, workingTDEE * 0.6) } ?? workingTDEE * 0.6
            let ceiling = workingTDEE * 1.5
            // Упёрлись в край — значит план этими калориями уже не спасти, и
            // предлагать нечего: такое чинится сроком или целью, а не тарелкой.
            if raw >= floor, raw <= ceiling {
                recalibratedDailyCalories = Int(raw.rounded())
            }
        }

        let remainingWeeksInPhase = remainingDaysInPhase / 7
        let projectedWeightAtPlanEnd: Double?
        if let rate = observedWeeklyRate, remainingWeeksInPhase > 0 {
            projectedWeightAtPlanEnd = actualWeightToday + rate * remainingWeeksInPhase
        } else {
            projectedWeightAtPlanEnd = nil
        }

        // Сам вердикт — у `PlanStatus`: это правила, а не расчёт, и проверять
        // их удобнее отдельно от сборки всех чисел вокруг.
        let deviation = actualWeightToday - expectedWeightToday
        let phasePlannedChange = phaseTargetWeight - plan.weight(atStartOfPhaseAt: phaseIndex)
        let settling = plan.isSettling(on: today)
        let verdict = PlanStatus.verdict(
            deviationKg: deviation,
            direction: phase.intent.direction,
            tolerance: PlanStatus.tolerance(plannedChangeKg: phasePlannedChange, settling: settling)
        )
        // «Опережаешь график» на быстром наборе звучало бы похвалой за жир.
        let status: PlanStatus = verdict == .ahead && fastGainPercent(now: today) != nil
            ? .gainingFast : verdict

        return PlanAdherence(
            expectedWeightToday: expectedWeightToday,
            actualWeightToday: actualWeightToday,
            observedWeeklyRateKg: observedWeeklyRate,
            projectedEndDate: projectedEndDate,
            projectedWeightAtPlanEnd: projectedWeightAtPlanEnd,
            recalibratedDailyCalories: recalibratedDailyCalories,
            status: status,
            dataGap: nil,
            isSettlingAfterIncrease: settling,
            phaseTargetWeightKg: phaseTargetWeight,
            direction: phase.intent.direction,
            phaseEnd: phaseEnd,
            trendFit: fit
        )
    }

    /// Синхронизирует норму с измеренным расходом: если расход изменился,
    /// предлагает новую цель или откладывает до недельного обзора.
    ///
    /// Вызывается из rebuildCaches() при каждом пересчёте кэша.
    func syncGoalWithExpenditure() {
        guard let plan, profile != nil else { return }
        // Своё число не трогаем: за ним нет формулы, которую можно пересчитать,
        // а молча заменить его — значит отменить решение человека. Если из-за
        // расхода оно устарело, об этом скажет экран плана своим предложением.
        guard dailyGoalSource != .manual else { return }
        let expenditure = (workingTDEE / 5).rounded() * 5
        guard defaults.object(forKey: Keys.goalSyncedTDEE) as? Double != expenditure else { return }
        defaults.set(expenditure, forKey: Keys.goalSyncedTDEE)
        // Договорились — значит договорились до следующего обзора.
        //
        // Норма шла за расходом сама, и правильно шла: расход меряется, и
        // застывшее число быстро перестаёт значить обещанное. Но человек от
        // этого жил с цифрой, которая менялась у него за спиной: сегодня
        // 2824, завтра 2492, и ни одного слова о том, почему. Теперь
        // пересчёт не применяется молча — он откладывается до недельного
        // обзора, где его показывают и спрашивают.
        if goalWasAgreed {
            proposeGoalChange(plan: plan)
            return
        }
        // Принятый пересчёт пересчитываем так же, как его считал экран плана:
        // человек согласился приходить к цели фазы в срок, а не на конкретное
        // число. Иначе подтянувшиеся шаги возвращали норму к плановой, и
        // прибавка, принятая утром, пропадала без следа.
        let target = dailyGoalSource == .recalibrated
            ? (recalibratedGoal() ?? plan.dailyCalorieTarget(for: Date(), tdee: workingTDEE))
            : plan.dailyCalorieTarget(for: Date(), tdee: workingTDEE)
        if target != dailyGoal { dailyGoal = target }
    }

    /// Сколько есть, чтобы прийти к цели идущей фазы в срок от нынешнего веса.
    ///
    /// Считается здесь, а не берётся у `adherence`: сверка собирается раньше
    /// расхода, и на том самом пересчёте, ради которого всё затевается, у неё
    /// в руках вчерашний расход.
    func recalibratedGoal(now: Date = Date()) -> Int? {
        guard let adherence, let weight = adherence.actualWeightToday else { return nil }
        let remainingDays = adherence.phaseEnd.timeIntervalSince(now) / 86400
        guard remainingDays > 0 else { return nil }
        let dailyDelta = (adherence.phaseTargetWeightKg - weight) * Plan.kcalPerKg / remainingDays
        return Int((workingTDEE + dailyDelta).rounded())
    }

    /// Серии: дней подряд с записями, с выполненной нормой и с белком.
    func rebuildStreaks(_ calendar: Calendar) {
        let (currentStreak, bestStreakVal, currentLoggingStreak) = computeStreak()
        streak = currentStreak
        bestStreak = bestStreakVal
        loggingStreak = currentLoggingStreak

        let today14 = calendar.startOfDay(for: Date())
        proteinStreak = computeProteinStreak()

        streakHistory = (0..<14).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today14) else { return nil }
            return (date, isDayLogged(date), isDayKept(date))
        }
    }

    /// Записать норму, которая стоит на экране сегодня.
    ///
    /// Прошедший день до сих пор получал свою норму задним числом: вечером
    /// `lockPastGoals` считал её заново — и считал **сегодняшним** числом.
    /// А `dailyGoal` меняется сам, вслед за измеренным расходом. В итоге день,
    /// прожитый с нормой 2822, назавтра показывал 2492, и съеденное ровно в
    /// норму превращалось в перебор на триста килокалорий.
    ///
    /// Поэтому норма дня записывается, пока день идёт: на экране и в истории
    /// должно стоять одно и то же число. Запись обновляется на каждой
    /// перестройке — к полуночи в ней останется то, что человек видел
    /// последним.
    func rememberTodaysGoal(_ goal: Int) {
        let today = Calendar.current.startOfDay(for: Date())
        if let existing = goalRecords.first(where: { Calendar.current.isDate($0.date, inSameDayAs: today) }) {
            guard existing.goal != goal else { return }
            existing.goal = goal
        } else {
            let record = GoalRecord(date: today, goal: goal)
            context.insert(record)
            goalRecords = (goalRecords + [record]).sorted { $0.date < $1.date }
        }
        goalsByDay[today] = goal
        do { try context.save() } catch { storeLogger.error("context.save failed: \(error)") }
    }

    /// Как только день перестаёт быть сегодняшним, фиксирует его текущую (адаптированную!)  эффективную цель
    /// снапшотом. Обновляет goalRecords в памяти напрямую — без полного DB-перечита.
    func lockPastGoals() {
        let today = Calendar.current.startOfDay(for: Date())
        // Если сегодня уже лочили и goalsByDay покрывает все прошлые дни — выходим без O(n) скана
        if goalLockedOnDay == today {
            let entryDates = Set(entries.lazy.filter {
                Calendar.current.startOfDay(for: $0.date) < today
            }.map { Calendar.current.startOfDay(for: $0.date) })
            guard !entryDates.subtracting(goalsByDay.keys).isEmpty else { return }
        }
        let entryDates = Set(entries.map { Calendar.current.startOfDay(for: $0.date) })
        let datesToLock = entryDates.subtracting(goalsByDay.keys).filter { $0 < today }
        guard !datesToLock.isEmpty else { goalLockedOnDay = today; return }

        var newRecords: [GoalRecord] = []
        // По возрастанию даты и с немедленной записью в goalsByDay: adaptedGoal(for:)
        // читает цели предыдущих дней недели через goal(for:), то есть из этого же словаря.
        // Без сортировки порядок обхода Set недетерминирован, а без записи в словарь дни
        // одной пачки считали бы банк друг от друга по неадаптированной цели — и итог
        // зависел бы от того, когда пользователь открыл приложение, а не от данных.
        for date in datesToLock.sorted() {
            let lockedGoal = adaptedGoal(for: date)
            goalsByDay[date] = lockedGoal
            let record = GoalRecord(date: date, goal: lockedGoal)
            context.insert(record)
            newRecords.append(record)
        }
        do { try context.save() } catch { storeLogger.error("context.save failed: \(error)") }
        goalRecords = (goalRecords + newRecords).sorted { $0.date < $1.date }
        goalLockedOnDay = today
        rebuildCaches()
    }
}
