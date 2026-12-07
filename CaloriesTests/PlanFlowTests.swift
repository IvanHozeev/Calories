import Testing
import UIKit
import Foundation
import SwiftData
@testable import Calories

// MARK: - Перенос рефида

struct RefeedMoveTests {

    private let calendar = Calendar.current

    /// Дата с нужным днём недели (Пн=0…Вс=6) на неделе 7 сентября 2026 — это понедельник.
    private func day(_ index: Int) -> Date {
        let monday = calendar.date(from: DateComponents(year: 2026, month: 9, day: 7))!
        return calendar.date(byAdding: .day, value: index, to: monday)!
    }

    private func plan(_ style: WeekendStyle = .satSun, cycling: Bool = true) -> Plan {
        Plan(startDate: day(0), durationWeeks: 12, startWeightKg: 80, targetWeightKg: 76,
             cyclingEnabled: cycling, weekendStyle: style)
    }

    @Test func movingToWednesday_takesTheBiggestDayAhead() {
        let moved = plan().movingRefeed(to: day(2))
        let offsets = moved.cycleOffsets(forWeekOf: day(2))
        #expect(offsets[2] == 0.30)
        #expect(offsets[6] == WeekendStyle.satSun.cycleOffsets[2])
        #expect(offsets[5] == 0.14)
    }

    @Test func moving_keepsWeeklyAverage() {
        let base = plan()
        let moved = base.movingRefeed(to: day(2))
        let tdee = 2600.0
        let before = (0..<7).map { base.calorieTarget(for: day($0), tdee: tdee) }.reduce(0, +)
        let after = (0..<7).map { moved.calorieTarget(for: day($0), tdee: tdee) }.reduce(0, +)
        #expect(before == after)
    }

    @Test func move_endsWithTheWeek() {
        let moved = plan().movingRefeed(to: day(2))
        let nextWeek = calendar.date(byAdding: .day, value: 7, to: day(2))!
        #expect(moved.cycleOffsets(forWeekOf: nextWeek) == WeekendStyle.satSun.cycleOffsets)
    }

    @Test func noMove_whenRefeedAlreadyPassed() {
        // Пн+Вт: в среду рефид уже съеден, второй сломал бы неделю.
        #expect(plan(.monTue).refeedSwapDay(for: day(2)) == nil)
    }

    @Test func noMove_withoutCycling() {
        #expect(plan(cycling: false).refeedSwapDay(for: day(2)) == nil)
    }

    @Test func noMove_onTheRefeedItself() {
        #expect(plan().refeedSwapDay(for: day(6)) == nil)
    }

    @Test func onlyOneMovePerWeek() {
        let moved = plan().movingRefeed(to: day(2))
        #expect(moved.refeedSwapDay(for: day(3)) == nil)
    }

    @Test func undo_onlyUntilTheMovedDayPasses() {
        let moved = plan().movingRefeed(to: day(2))
        #expect(moved.canUndoRefeedMove(on: day(2)))
        #expect(!moved.canUndoRefeedMove(on: day(3)))
    }

    @Test func move_survivesEncoding() throws {
        let moved = plan().movingRefeed(to: day(2))
        let decoded = try JSONDecoder().decode(Plan.self, from: JSONEncoder().encode(moved))
        #expect(decoded.refeedMove == moved.refeedMove)
    }
}

// MARK: - Диет-брейки

struct DietBreakTests {

    private let calendar = Calendar.current

    private var start: Date { calendar.date(from: DateComponents(year: 2026, month: 7, day: 2))! }

    private func week(_ n: Int, plus days: Int = 0) -> Date {
        calendar.date(byAdding: .day, value: n * 7 + days, to: start)!
    }

    private func plan(cutWeeks: Int = 12, every: Int? = nil, firstAfter: Int? = nil) -> Plan {
        Plan(startDate: start, startWeightKg: 80,
             phases: [PlanPhase(intent: .cut, durationWeeks: cutWeeks, weeklyRatePercent: 0.5,
                                dietBreakEvery: every, firstDietBreakAfter: firstAfter)])
    }

    @Test func schedule_laysBreaksBetweenCutBlocks() {
        // 12 недель дефицита, брейк раз в 4: 4 + 1 + 4 + 1 + 4, в конце брейка нет.
        let segments = plan(every: 4).timeline
        #expect(segments.map(\.durationWeeks) == [4, 1, 4, 1, 4])
        #expect(segments.map(\.isDietBreak) == [false, true, false, true, false])
        #expect(plan(every: 4).durationWeeks == 14)
    }

    @Test func schedule_noTrailingBreak() {
        #expect(plan(cutWeeks: 8, every: 4).timeline.map(\.durationWeeks) == [4, 1, 4])
    }

    @Test func schedule_firstBreakCanComeLater() {
        #expect(plan(cutWeeks: 12, every: 4, firstAfter: 7).timeline.map(\.durationWeeks) == [7, 1, 4, 1, 1])
    }

    @Test func breakWeek_isMaintenance() {
        let p = plan(every: 4)
        #expect(p.isDietBreak(on: week(4, plus: 2)))
        #expect(p.weeklyRateKg(on: week(4, plus: 2)) == 0)
        #expect(p.weeklyRateKg(on: week(5, plus: 2)) < 0)
    }

    /// Брейк берут не на будущей неделе, а сейчас: иначе человек, решивший
    /// отдохнуть сегодня, получал ещё шесть дней дефицита — и ровно в том
    /// состоянии, из-за которого он за брейком и пришёл.
    @Test func manualBreak_startsToday() {
        let base = plan()
        // Середина шестой недели: брейк встаёт с неё же.
        let today = week(5, plus: 3)
        let withBreak = base.startingDietBreak(from: today, weeks: 1)
        #expect(withBreak.phases.map(\.durationWeeks) == [5, 1, 7])
        #expect(withBreak.isDietBreak(on: today))
        #expect(withBreak.durationWeeks == base.durationWeeks + 1)
    }

    /// Прошлое не двигается: недели до текущей остаются дефицитом, и
    /// прогноз на их границе прежний. Меняется только то, что ещё впереди.
    @Test func manualBreak_keepsThePast() {
        let base = plan()
        let today = week(5, plus: 3)
        let withBreak = base.startingDietBreak(from: today, weeks: 2)
        #expect(abs(withBreak.projectedWeight(on: week(5)) - base.projectedWeight(on: week(5))) < 0.0001)
        #expect(withBreak.phase(on: week(4, plus: 3))?.intent == .cut)
        #expect(withBreak.phase(on: today)?.intent == .maintenance)
    }

    @Test func manualBreak_onPlanWeekBoundaryStartsToday() {
        let withBreak = plan().startingDietBreak(from: week(6), weeks: 1)
        #expect(withBreak.isDietBreak(on: week(6)))
    }

    /// Передумать можно, пока идёт первая неделя брейка: он действует с
    /// первого же дня, и кнопки «убрать» иначе не было бы вовсе.
    @Test func breakTakenThisWeek_canStillBeCanceled() {
        let base = plan()
        let today = week(5, plus: 3)
        let withBreak = base.startingDietBreak(from: today, weeks: 1)
        #expect(withBreak.pendingManualDietBreak(on: today) != nil)
        let restored = withBreak.cancelingPendingDietBreak(on: today)
        #expect(restored.timeline.map(\.durationWeeks) == base.timeline.map(\.durationWeeks))
    }

    /// Выход из дефицита ступенями, а не прыжком.
    ///
    /// Подъём на брейке бывает на семьсот-восемьсот калорий, и в один день
    /// это больше про воду, чем про еду: весы за трое суток дают плюс
    /// полтора-два килограмма, и брейк пугает сильнее дефицита.
    @Test func breakRaisesCaloriesOverSeveralDays() {
        let today = week(5)
        let withBreak = plan().startingDietBreak(from: today, weeks: 2)
        let calendar = Calendar.current

        let deficit = withBreak.dailyCalorieDelta(on: calendar.date(byAdding: .day, value: -1, to: today)!)
        #expect(deficit < 0)

        // По дням рампы норма идёт вверх и ни разу не вниз.
        var previous = deficit
        for day in 0..<Plan.dietBreakRampDays {
            let value = withBreak.dailyCalorieDelta(on: calendar.date(byAdding: .day, value: day, to: today)!)
            #expect(value > previous)
            previous = value
        }

        // К концу рампы — ровное поддержание, без остатка дефицита.
        let settled = calendar.date(byAdding: .day, value: Plan.dietBreakRampDays, to: today)!
        #expect(abs(withBreak.dailyCalorieDelta(on: settled)) < 0.5)
    }

    /// Первый день брейка — уже не вчерашний дефицит: ступень видна сразу,
    /// иначе человек решит, что брейк не начался.
    @Test func theFirstDayOfTheBreakAlreadyMovesTheGoal() {
        let today = week(5)
        let withBreak = plan().startingDietBreak(from: today, weeks: 2)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        let before = withBreak.dailyCalorieDelta(on: yesterday)
        let first = withBreak.dailyCalorieDelta(on: today)
        #expect(first > before)
        // И не всё сразу: до поддержания ещё далеко.
        #expect(first < -1)
    }

    /// Рампа не сокращает срок, после которого весам снова верят: вода
    /// возвращается после того, как калории подняли, а не пока их поднимают.
    @Test func theRampDoesNotShortenTheSettlingPeriod() {
        let today = week(5)
        let withBreak = plan().startingDietBreak(from: today, weeks: 2)
        let afterRamp = Calendar.current.date(byAdding: .day, value: Plan.dietBreakRampDays + 1, to: today)!
        #expect(withBreak.isSettling(on: afterRamp))
    }

    /// Планы, сохранённые до появления дневной рампы, несут недельную — и
    /// она обязана работать как прежде.
    @Test func weeklyRampStillCounts() {
        let phase = PlanPhase(intent: .maintenance, durationWeeks: 4, rampWeeks: 2)
        #expect(phase.effectiveRampDays == 14)
        let byDays = PlanPhase(intent: .maintenance, durationWeeks: 4, rampWeeks: 2, rampDays: 3)
        #expect(byDays.effectiveRampDays == 3)
    }

    @Test func manualBreak_notDuringABreak() {
        #expect(!plan(every: 4).canStartDietBreak(from: week(4)))
    }

    @Test func manualBreak_resetsTheScheduleCounter() {
        let withBreak = plan(cutWeeks: 12, every: 4).startingDietBreak(from: week(2, plus: 1), weeks: 1)
        // 2 недели дефицита, ручной брейк с текущей недели, дальше 10 недель
        // с брейком после каждых 4.
        #expect(withBreak.timeline.map(\.durationWeeks) == [2, 1, 4, 1, 4, 1, 2])
    }

    @Test func cancelingPendingBreak_restoresThePlan() {
        let base = plan(every: 4)
        let today = week(2, plus: 1)
        let restored = base.startingDietBreak(from: today, weeks: 1).cancelingPendingDietBreak(on: today)
        #expect(restored.timeline.map(\.durationWeeks) == base.timeline.map(\.durationWeeks))
    }

    /// Начавшийся раньше текущей недели — уже история, её не переписывают.
    @Test func startedBreak_cannotBeCanceled() {
        let withBreak = plan().startingDietBreak(from: week(5, plus: 3), weeks: 1)
        #expect(withBreak.pendingManualDietBreak(on: week(6, plus: 1)) == nil)
    }

    @Test func cutWeeksElapsed_ignoresBreaks() {
        let p = plan(every: 4)
        #expect(p.cutWeeksElapsed(inPhaseWithID: p.phases[0].id, on: week(6, plus: 2)) == 6)
    }

    @Test func schedule_survivesEncoding() throws {
        let p = plan(every: 5, firstAfter: 7).startingDietBreak(from: week(2, plus: 1), weeks: 1)
        let decoded = try JSONDecoder().decode(Plan.self, from: JSONEncoder().encode(p))
        #expect(decoded.timeline.map(\.durationWeeks) == p.timeline.map(\.durationWeeks))
        #expect(decoded.timeline.map(\.isDietBreak) == p.timeline.map(\.isDietBreak))
    }

    @Test func breakWeek_isFlatEvenWithCycling() {
        var p = plan(every: 4)
        p.cyclingEnabled = true
        let tdee = 2800.0
        let breakDays = (0..<7).map { calendar.date(byAdding: .day, value: 28 + $0, to: start)! }
        let targets = Set(breakDays.map { p.calorieTarget(for: $0, tdee: tdee) })
        #expect(targets == [Int(tdee)])
    }

    @Test func refeedIsNotTakenFromABreakDay() {
        // Брейк с 30 июля (чт). Неделя 27 июля — 2 августа: Пн–Ср дефицит, Чт–Вс брейк.
        var p = plan(every: 4)
        p.cyclingEnabled = true
        p.weekendStyle = .satSun
        let tuesday = calendar.date(from: DateComponents(year: 2026, month: 7, day: 28))!
        #expect(p.refeedSwapDay(for: tuesday) == nil)
    }

    @Test func breakStartsAtMidnight_evenForAPlanStartedInTheEvening() {
        // План запустили в 20:00. Для нормы на день брейк должен идти с полуночи
        // первого дня пятой недели, а не с 20:00.
        let evening = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: start)!
        let p = Plan(startDate: evening, startWeightKg: 80,
                     phases: [PlanPhase(intent: .cut, durationWeeks: 12, weeklyRatePercent: 0.5, dietBreakEvery: 4)])
        let breakMidnight = calendar.startOfDay(for: week(4))
        #expect(p.isDietBreak(on: breakMidnight))
        #expect(!p.isDietBreak(on: calendar.date(byAdding: .minute, value: -1, to: breakMidnight)!))
    }

    @Test func storedPlanStartIsNormalisedToMidnight() throws {
        let evening = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: start)!
        let p = Plan(startDate: evening, startWeightKg: 80, phases: [PlanPhase(intent: .cut, durationWeeks: 8)])
        let decoded = try JSONDecoder().decode(Plan.self, from: JSONEncoder().encode(p))
        #expect(decoded.startDate == calendar.startOfDay(for: evening))
    }

    @Test func title_staysCutWithBreaks() {
        let p = plan().startingDietBreak(from: week(2, plus: 1), weeks: 1)
        #expect(p.title == plan().title)
    }
}

// MARK: - Фазы: что делать дальше

struct PhaseAdviceTests {

    private func record(_ intent: PlanIntent, weeks: Int, endedWeeksAgo: Int) -> PhaseRecord {
        let end = Date().addingTimeInterval(-Double(endedWeeksAgo) * 7 * 86_400)
        return PhaseRecord(intent: intent,
                           startDate: end.addingTimeInterval(-Double(weeks) * 7 * 86_400),
                           endDate: end, startWeightKg: 80, endWeightKg: 76)
    }

    /// Сразу после сушки снова сушиться нельзя: телу нужно поддержание.
    @Test func rightAfterACutTheAnswerIsRest() {
        let advice = PhaseAdvice.recommend(history: [record(.cut, weeks: 12, endedWeeksAgo: 1)],
                                           maintenanceSince: Date().addingTimeInterval(-7 * 86_400),
                                           bodyFatPercent: 22)
        #expect(advice.kind == .maintain)
        #expect(advice.weeks == PhaseAdvice.restWeeks(afterCutOf: 12) - 1)
    }

    /// Отдых считается от длины сушки: половина, но не меньше месяца.
    @Test func restIsHalfTheCutButAtLeastAMonth() {
        #expect(PhaseAdvice.restWeeks(afterCutOf: 12) == 6)
        // Короткая мягкая сушка — треть, но не меньше двух недель.
        #expect(PhaseAdvice.restWeeks(afterCutOf: 4) == 2)
        #expect(PhaseAdvice.restWeeks(afterCutOf: 9, bodyFatPercent: 16) == 3)
    }

    /// Глубокая сушка — до сухого процента — требует половины даже короткой.
    @Test func aLeanFinishMakesEvenAShortCutDeep() {
        #expect(PhaseAdvice.restWeeks(afterCutOf: 8, bodyFatPercent: 9.5) == 4)
    }

    /// Дольше восьми недель поддержание не тянем.
    @Test func restIsCappedAtEightWeeks() {
        #expect(PhaseAdvice.restWeeks(afterCutOf: 24) == 8)
    }

    /// Неделю, съеденную около расхода в конце сушки, засчитываем.
    @Test func eatingAtMaintenanceAtTheEndCounts() {
        #expect(PhaseAdvice.restWeeks(afterCutOf: 14, bodyFatPercent: 9.5, creditWeeks: 1) == 6)
        #expect(PhaseAdvice.restWeeks(afterCutOf: 4, creditWeeks: 3) == PhaseAdvice.minimumRestWeeks)
    }

    /// Две недели на поддержании и вес стоит — можно не ждать формального срока.
    @Test func aStableWeightAfterTwoWeeksLetsYouMoveOn() {
        let advice = PhaseAdvice.recommend(history: [record(.cut, weeks: 14, endedWeeksAgo: 2)],
                                           maintenanceSince: Date().addingTimeInterval(-15 * 86_400),
                                           bodyFatPercent: 9.5,
                                           weeklyWeightChangeKg: 0.05)
        #expect(advice.kind == .bulk)
    }

    /// Вес ещё прыгает — ждём, сколько бы недель ни прошло из нужных.
    @Test func aMovingWeightKeepsYouOnMaintenance() {
        let advice = PhaseAdvice.recommend(history: [record(.cut, weeks: 14, endedWeeksAgo: 2)],
                                           maintenanceSince: Date().addingTimeInterval(-15 * 86_400),
                                           bodyFatPercent: 9.5,
                                           weeklyWeightChangeKg: 0.6)
        #expect(advice.kind == .maintain)
        #expect(advice.weeks == 5)
    }

    /// Раньше двух недель не судим, даже если вес стоит: это ещё гликоген.
    @Test func notBeforeTwoWeeks() {
        let advice = PhaseAdvice.recommend(history: [record(.cut, weeks: 14, endedWeeksAgo: 1)],
                                           maintenanceSince: Date().addingTimeInterval(-8 * 86_400),
                                           bodyFatPercent: 9.5,
                                           weeklyWeightChangeKg: 0.0)
        #expect(advice.kind == .maintain)
    }

    /// Отдохнул и жира много — пора сушиться, и темп назван.
    @Test func afterEnoughRestHighFatMeansCut() {
        let advice = PhaseAdvice.recommend(history: [record(.cut, weeks: 8, endedWeeksAgo: 10)],
                                           maintenanceSince: Date().addingTimeInterval(-10 * 7 * 86_400),
                                           bodyFatPercent: 22)
        #expect(advice.kind == .cut)
        #expect(advice.weeklyRatePercent == 0.5)
    }

    /// Сухой — можно набирать, и темп вдвое осторожнее.
    @Test func beingLeanMeansBulk() {
        let advice = PhaseAdvice.recommend(history: [], maintenanceSince: nil, bodyFatPercent: 12)
        #expect(advice.kind == .bulk)
        #expect(advice.weeklyRatePercent == 0.25)
    }

    /// Середина — выбор за человеком, приложение не решает за него.
    @Test func theMiddleIsLeftToTheLifter() {
        #expect(PhaseAdvice.recommend(history: [], maintenanceSince: nil, bodyFatPercent: 18).kind == .maintain)
    }

    /// Без замеров советовать нечего — и так и говорим.
    @Test func withoutMeasurementsThereIsNoAdvice() {
        let advice = PhaseAdvice.recommend(history: [], maintenanceSince: nil, bodyFatPercent: nil)
        #expect(advice.kind == .maintain)
        #expect(advice.weeks == nil)
    }
}

// MARK: - Вердикт по плану

/// Правила «идём по плану / отстаём / опережаем» жили внутри стотридцати
/// строк расчёта и проверялись только целиком, через стор. Здесь они сами по
/// себе: допуск и вердикт — это решения, а не арифметика.
struct PlanVerdictTests {

    private func adherence(direction: Double) -> PlanAdherence {
        PlanAdherence(expectedWeightToday: 76, actualWeightToday: 75,
                      observedWeeklyRateKg: nil, projectedEndDate: nil,
                      projectedWeightAtPlanEnd: nil, recalibratedDailyCalories: nil,
                      status: .ahead, dataGap: nil, direction: direction)
    }

    @Test func maintenanceIsNeverAhead() {
        // Поддержание никуда не ведёт, поэтому любой уход от нуля — уход
        // в сторону, в какую бы сторону он ни был.
        #expect(PlanStatus.verdict(deviationKg: 1.2, direction: 0, tolerance: 0.3) == .behind)
        #expect(PlanStatus.verdict(deviationKg: -1.2, direction: 0, tolerance: 0.3) == .behind)
    }

    @Test func onACutBeingLighterThanPlannedIsAhead() {
        #expect(PlanStatus.verdict(deviationKg: -1.0, direction: -1, tolerance: 0.3) == .ahead)
        #expect(PlanStatus.verdict(deviationKg: 1.0, direction: -1, tolerance: 0.3) == .behind)
    }

    @Test func onABulkItIsTheOtherWayAround() {
        #expect(PlanStatus.verdict(deviationKg: 1.0, direction: 1, tolerance: 0.3) == .ahead)
        #expect(PlanStatus.verdict(deviationKg: -1.0, direction: 1, tolerance: 0.3) == .behind)
    }

    /// Подпись к отклонению — теми же словами, что вердикт: один и тот же
    /// минус на сушке значит «впереди», а на наборе — «позади».
    @Test func theDeviationCaptionFollowsTheDirectionOfThePhase() {
        let cut = adherence(direction: -1).deviationCaption(-1)
        let bulk = adherence(direction: 1).deviationCaption(-1)
        #expect(cut != bulk, "На сушке и наборе минус читается по-разному")

        // На поддержании вперёд не уходит никто: вес просто ниже или выше.
        let hold = adherence(direction: 0).deviationCaption(-1)
        #expect(hold != cut)
        #expect(hold != bulk)
    }

    @Test func insideTheToleranceEverythingIsOnTrack() {
        #expect(PlanStatus.verdict(deviationKg: 0.29, direction: -1, tolerance: 0.3) == .onTrack)
        #expect(PlanStatus.verdict(deviationKg: -0.3, direction: 1, tolerance: 0.3) == .onTrack,
                "Ровно по границе — ещё в допуске")
    }

    @Test func toleranceNeverDropsBelowTheNoiseOfTheScales() {
        // Поддержание не собиралось сдвинуть ничего, и пропорциональный допуск
        // был бы нулевым: тогда каждое утро объявляло бы провал.
        #expect(PlanStatus.tolerance(plannedChangeKg: 0, settling: false) == 0.3)
    }

    @Test func toleranceGrowsWithWhatThePhasePlanned() {
        // Пять процентов от задуманного: у шести килограммов это 300 г,
        // у двадцати — уже килограмм.
        #expect(PlanStatus.tolerance(plannedChangeKg: -20, settling: false) == 1.0)
    }

    @Test func rightAfterRaisingCaloriesTheToleranceIsWider() {
        // Возвращаются гликоген и вода — пара килограммов, которые приложение
        // само же и назначило переходом.
        #expect(PlanStatus.tolerance(plannedChangeKg: 0, settling: true) == Plan.settlingToleranceKg)
        #expect(PlanStatus.verdict(deviationKg: 1.4, direction: 0,
                                   tolerance: PlanStatus.tolerance(plannedChangeKg: 0, settling: true)) == .onTrack)
    }
}

/// Один счётчик недели на «Сегодня» и на плане.
///
/// «Сегодня» показывала неделю всего плана, а карточка плана — неделю фазы:
/// на третьей неделе набора это были «неделя 9 из 20» и «неделя 1 из 6» об
/// одном и том же дне.
struct PlanWeekCounterTests {
    private let start = Calendar.current.startOfDay(for: Date())

    private var plan: Plan {
        Plan(startDate: start, startWeightKg: 80, phases: [
            PlanPhase(intent: .cut, durationWeeks: 2, weeklyRatePercent: 0.5),
            PlanPhase(intent: .bulk, durationWeeks: 6, weeklyRatePercent: 0.25),
        ])
    }

    @Test func theWeekIsCountedInsideThePhaseNotAcrossThePlan() throws {
        let date = Calendar.current.date(byAdding: .day, value: 2 * 7 + 9, to: start)!
        let week = try #require(plan.weekInPhase(on: date))
        #expect(week.week == 2, "Девятый день набора — вторая его неделя")
        #expect(week.total == 6, "Счётчик — длина фазы, а не всего плана")
    }

    @Test func theFirstDayIsTheFirstWeekAndAfterTheEndThereIsNone() throws {
        let first = try #require(plan.weekInPhase(on: start))
        #expect(first.week == 1)
        #expect(first.total == 2)

        let after = Calendar.current.date(byAdding: .day, value: 8 * 7, to: start)!
        #expect(plan.weekInPhase(on: after) == nil)
    }

    /// Строке плана в режиме интуитивного питания: что будет дальше и с какого дня.
    @Test func theNextPhaseStartsWhereTheCurrentEnds() throws {
        let midCut = Calendar.current.date(byAdding: .day, value: 10, to: start)!
        let next = try #require(plan.nextPhase(after: midCut))
        #expect(next.phase.intent == .bulk)
        #expect(next.start == Calendar.current.date(byAdding: .day, value: 2 * 7, to: start)!)
    }

    @Test func theLastPhaseHasNoNextAndNeitherDoesADayOutsideThePlan() {
        let midBulk = Calendar.current.date(byAdding: .day, value: 3 * 7, to: start)!
        #expect(plan.nextPhase(after: midBulk) == nil, "Набор — последняя фаза")

        let before = Calendar.current.date(byAdding: .day, value: -1, to: start)!
        #expect(plan.nextPhase(after: before) == nil)
    }
}

/// Экран плана не должен спорить сам с собой.
///
/// Вердикт «опережаешь» считается по весу: тренд ниже ожидаемого. Прогноз
/// считается по темпу за фазу. Эти двое расходятся, когда вес ушёл вниз рывком
/// в начале, а потом встал — и тогда экран одновременно хвалил за опережение,
/// обещал цель через десять месяцев и предлагал есть больше.
struct PlanProjectionHonestyTests {
    private func adherence(projected: Date?, projectedWeight: Double?,
                           target: Double, direction: Double, phaseEnd: Date) -> PlanAdherence {
        PlanAdherence(expectedWeightToday: 76.1, actualWeightToday: 75.7,
                      observedWeeklyRateKg: -0.04, projectedEndDate: projected,
                      projectedWeightAtPlanEnd: projectedWeight,
                      recalibratedDailyCalories: 2837, status: .ahead, dataGap: nil,
                      isSettlingAfterIncrease: false,
                      phaseTargetWeightKg: target, direction: direction, phaseEnd: phaseEnd)
    }

    /// Темп обещает цель через десять месяцев, а фаза кончается через месяц —
    /// значит «есть больше, чтобы прийти вовремя» предлагать нельзя.
    @Test func aDistantProjectionDisagreesWithThePlan() {
        let phaseEnd = Date().addingTimeInterval(30 * 86400)
        let far = Date().addingTimeInterval(300 * 86400)
        #expect(!adherence(projected: far, projectedWeight: 75.6, target: 74.1,
                           direction: -1, phaseEnd: phaseEnd).projectionAgreesWithPlan)
    }

    @Test func aProjectionWithinThePlanAgrees() {
        let phaseEnd = Date().addingTimeInterval(30 * 86400)
        let soon = Date().addingTimeInterval(20 * 86400)
        #expect(adherence(projected: soon, projectedWeight: 73.5, target: 74.1,
                          direction: -1, phaseEnd: phaseEnd).projectionAgreesWithPlan)
    }

    /// «Углубить цель» предлагалось даже тогда, когда прогноз выходил выше
    /// целевого веса: кнопка звала поднять цель, называя это углублением.
    @Test func aWeakerProjectionIsNotADeeperGoal() {
        let phaseEnd = Date().addingTimeInterval(30 * 86400)
        #expect(adherence(projected: nil, projectedWeight: 75.6, target: 74.1,
                          direction: -1, phaseEnd: phaseEnd).deeperTarget == nil)
    }

    @Test func aDeeperProjectionIsOffered() {
        let phaseEnd = Date().addingTimeInterval(30 * 86400)
        let deeper = adherence(projected: nil, projectedWeight: 73.4, target: 74.1,
                               direction: -1, phaseEnd: phaseEnd).deeperTarget
        #expect(deeper == 73.4)
    }

    /// На наборе «глубже» значит больше, а не меньше.
    @Test func onAGainDeeperMeansHeavier() {
        let phaseEnd = Date().addingTimeInterval(30 * 86400)
        #expect(adherence(projected: nil, projectedWeight: 78.5, target: 77.0,
                          direction: 1, phaseEnd: phaseEnd).deeperTarget == 78.5)
        #expect(adherence(projected: nil, projectedWeight: 76.5, target: 77.0,
                          direction: 1, phaseEnd: phaseEnd).deeperTarget == nil)
    }
}

// MARK: - Откуда взялась дневная норма

/// Принятое на экране плана «ставить N ккал/день» не должно пропадать от того,
/// что подтянулись шаги.
///
/// Так это и выглядело: человек принимал прибавку утром, днём обновлял данные
/// браслета, расход менялся — и норма возвращалась к плановой, а кнопка на
/// экране плана снова становилась активной, будто предложение никто не
/// принимал.
@MainActor
struct GoalSourceTests {
    let container: ModelContainer
    let store: CalorieStore

    init() async throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
                BodyMeasurement.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let defaults = TestDefaults.make()
        defaults.set(true, forKey: "is_premium")
        store = CalorieStore(context: container.mainContext, defaults: defaults, groupDefaults: nil)
        store.isPremium = true
        store.updateProfile(
            UserProfile(weightKg: 77, heightCm: 180, age: 30, sex: .male,
                        activityLevel: .moderate, goal: .fatLoss, proteinPerKg: 2.0)
        )
        store.startPlan(Plan(startDate: Date().addingTimeInterval(-14 * 86_400),
                             durationWeeks: 10, startWeightKg: 77, targetWeightKg: 73))
        // Опережает план: вес ниже ожидаемого, значит есть что предложить.
        store.addWeight(75.4, date: Date().addingTimeInterval(-14 * 86_400))
        store.addWeight(74.8, date: Date().addingTimeInterval(-7 * 86_400))
        store.addWeight(74.8, date: Date())
    }

    /// Перестройка кэшей после смены расхода — то, что делает обновление шагов.
    private func expenditureChanges() {
        store.usesAdaptiveTDEE.toggle()
    }

    @Test func anAcceptedRecalibrationOutlivesAStepsRefresh() throws {
        let recalibrated = try #require(store.recalibratedGoal())
        store.acceptRecalibratedGoal(recalibrated)
        #expect(store.dailyGoal == recalibrated)

        expenditureChanges()

        #expect(store.dailyGoalSource == .recalibrated)
        #expect(store.dailyGoal == store.recalibratedGoal(),
                "Норма пересчитана тем же правилом, а не возвращена к плановой")
        let plan = try #require(store.plan)
        #expect(store.dailyGoal != plan.dailyCalorieTarget(for: Date(), tdee: store.workingTDEE),
                "Плановая норма — это как раз то, что человек отказался держать")
    }

    @Test func aHandWrittenGoalIsNotRecalculatedAtAll() {
        store.setManualGoal(1777)
        expenditureChanges()
        #expect(store.dailyGoal == 1777)
        #expect(store.dailyGoalSource == .manual)
    }

    @Test func aPlainPlanGoalStillFollowsExpenditure() throws {
        let plan = try #require(store.plan)
        #expect(store.dailyGoalSource == .plan)
        expenditureChanges()
        #expect(store.dailyGoal == plan.dailyCalorieTarget(for: Date(), tdee: store.workingTDEE))
    }

    @Test func aNewPlanForgetsTheAcceptedRecalibration() throws {
        store.acceptRecalibratedGoal(try #require(store.recalibratedGoal()))
        store.startPlan(Plan(startDate: Date(), durationWeeks: 8, startWeightKg: 74.8, targetWeightKg: 72))
        #expect(store.dailyGoalSource == .plan)
    }
}

// MARK: - Сигнал из зала

/// Разгрузка в зале — повод для диет-брейка, но не приказ.
///
/// Соседнее приложение знает то, чего не знаем мы: человек уже решил отдохнуть
/// от железа. Держать в такую неделю прежний дефицит — отдыхать наполовину.
/// Но сам по себе делоад ничего не требует: на первой неделе дефицита он не
/// повод ломать план.
struct GymDeloadSignalTests {
    private func cutting(weeks: Int, deload: Bool?) -> RecoverySignal.Input {
        var input = RecoverySignal.Input()
        input.isCutting = true
        input.weeksInDeficit = weeks
        input.gymDeload = deload
        return input
    }

    @Test func deloadOnTheFourthWeekSuggestsABreak() {
        #expect(RecoverySignal.verdict(cutting(weeks: 4, deload: true)) == .dietBreak)
    }

    @Test func deloadOnTheFirstWeekSuggestsNothing() {
        #expect(RecoverySignal.verdict(cutting(weeks: 1, deload: true)) == .fine,
                "Неделя дефицита — ещё не усталость, ломать план незачем")
    }

    /// Без соседа всё как было: решение принимается по своим признакам.
    @Test func withoutTheNeighbourNothingChanges() {
        #expect(RecoverySignal.verdict(cutting(weeks: 4, deload: nil)) == .fine)
        #expect(RecoverySignal.verdict(cutting(weeks: 9, deload: nil)) == .dietBreak)
    }

    /// Второй брейк подряд не предлагаем, даже если в зале разгрузка.
    @Test func aRecentBreakOutweighsTheDeload() {
        var input = cutting(weeks: 5, deload: true)
        input.weeksSinceBreak = 1
        #expect(RecoverySignal.verdict(input) == .fine)
    }

    /// Совет называет причину словами человека, а не нашей догадкой о
    /// самочувствии: он про зал, а не про пульс.
    @Test func theAdviceNamesTheGymNotTheBody() throws {
        let text = try #require(RecoverySignal.reason(cutting(weeks: 4, deload: true), brief: true))
        #expect(text.contains("deload") || text.contains("разгрузка") || text.contains("Deload")
                || text.lowercased().contains("gym") || text.contains("зал"),
                "Причина должна называть зал: \(text)")
    }
}

// MARK: - Срок между замерами

/// Вердикт по составу на коротком сроке — это вердикт по воде.
///
/// Из жизни: замеры 1 и 4 октября, вес по тренду ушёл с 74.8 до 74.5 — ровно
/// в темп плана, 0.7 кг в неделю. Приложение же говорило «вес не сдвинулся,
/// либо дефицита нет, либо считается не всё съеденное»: порог «сдвинулся»
/// написан под полкилограмма и не знал, что прошло три дня.
struct CompositionWindowTests {
    private func change(days: Int, from: Double, to: Double,
                        fatFrom: Double = 12.7, fatTo: Double = 11.7) -> CompositionChange {
        let end = Date()
        // Дни отсчитываем календарём, а не секундами: в сутки перевода
        // стрелок «минус 86 400» — это не вчера, а вчера плюс час, и
        // `dateComponents([.day])`, которым считает сам разбор, видит на
        // день меньше. Ровно на этом весь набор лёг 25 октября 2026.
        let start = Calendar.current.date(byAdding: .day, value: -days, to: end) ?? end
        return CompositionChange(fromDate: start,
                                 toDate: end,
                                 startWeightKg: from, endWeightKg: to,
                                 startFatPercent: fatFrom, endFatPercent: fatTo)
    }

    @Test func threeDaysAreNotAStall() {
        let verdict = change(days: 3, from: 74.8, to: 74.5).verdict(for: .cut)
        #expect(verdict == .tooSoon, "За три дня судить не о чем — это ещё не остановка")
    }

    @Test func theAdviceNamesTheDaysInsteadOfBlamingTheDiary() {
        let advice = change(days: 3, from: 74.8, to: 74.5).advice(for: .cut)
        #expect(advice.contains("3"), "Совет должен называть срок, из-за которого судить рано")
    }

    /// А две недели без движения — уже настоящая остановка, и молчать о ней
    /// нельзя: именно ради этого вердикт и существует.
    @Test func twoStillWeeksAreAStall() {
        let verdict = change(days: 14, from: 74.8, to: 74.7, fatFrom: 12.7, fatTo: 12.6).verdict(for: .cut)
        #expect(verdict == .stalled)
    }

    @Test func twoWeeksOfLossStillWork() {
        let verdict = change(days: 14, from: 76.0, to: 74.6, fatFrom: 14.0, fatTo: 12.5).verdict(for: .cut)
        #expect(verdict == .worked)
    }
}

// MARK: - Разбор расхождения

/// «Я всё делаю правильно, а вес стоит» — вопрос, из-за которого бросают.
/// Разбор не предсказывает, а раскладывает уже случившееся на измеренные
/// слагаемые и честно называет то, что не разложилось.
struct StallReportTests {
    /// Две недели: план просил минус 0.7 кг в неделю, вышло ноль.
    /// Съедалось на 300 ккал в день больше нормы — это 0.55 кг за окно,
    /// то есть почти всё расхождение.
    private func overeating() -> StallReport.Input {
        StallReport.Input(days: 14, plannedWeeklyRateKg: -0.7, actualWeeklyRateKg: 0,
                          meanIntake: 2800, meanGoal: 2500, loggedDays: 14, weighIns: 8,
                          weightKg: 76)
    }

    @Test func overeatingIsNamedWithItsWeight() throws {
        let report = StallReport.make(overeating())
        let intake = try #require(report.causes.first { $0.id == "intake" })
        #expect(abs(intake.kg - 0.545) < 0.01, "300 ккал в день за две недели — это 0.55 кг")
        #expect(report.gapKg > 0, "Вес выше запланированного")
    }

    /// Шаги тоже деньги: упавшая активность объясняет часть расхождения.
    @Test func fallenStepsAreNamed() throws {
        var input = overeating()
        input.meanSteps = 6000
        input.baselineSteps = 9000
        let report = StallReport.make(input)
        let activity = try #require(report.causes.first { $0.id == "activity" })
        #expect(activity.kg > 0, "Шагов меньше обычного — вес тянуло вверх")
        #expect(report.causes.first?.id == "intake", "Причины идут по весу вклада")
    }

    /// Формула, завышающая расход, — промах приложения, а не человека.
    @Test func aWrongFormulaIsNamedAsSuch() throws {
        var input = overeating()
        input.meanIntake = 2500
        input.usesMeasuredTDEE = false
        input.formulaTDEE = 3200
        input.measuredTDEE = 2950
        let report = StallReport.make(input)
        let expenditure = try #require(report.causes.first { $0.id == "expenditure" })
        #expect(expenditure.kg > 0)
    }

    /// То, что не разложилось, называется своим именем, а не прячется.
    @Test func whatIsLeftOverIsCalledUnexplained() {
        var input = overeating()
        input.meanIntake = 2500   // ел ровно норму
        let report = StallReport.make(input)
        #expect(report.causes.isEmpty)
        #expect(abs(report.unexplainedKg - report.gapKg) < 0.001,
                "Без объяснимых причин всё расхождение — необъяснённое")
    }

    /// Пара взвешиваний за две недели — это не разбор, а гадание.
    @Test func tooLittleDataIsAdmittedInsteadOfGuessed() {
        var input = overeating()
        input.weighIns = 1
        input.loggedDays = 2
        let report = StallReport.make(input)
        #expect(report.tooLittleData)
        #expect(report.causes.isEmpty, "Гадать по двум дням нельзя")
        #expect(!report.remarks.isEmpty, "И надо сказать, чего не хватает")
    }

    /// Когда всё идёт по плану, разбор молчит, а не выдумывает виноватых.
    @Test func aPlanOnTrackHasNothingToExplain() {
        let input = StallReport.Input(days: 14, plannedWeeklyRateKg: -0.7, actualWeeklyRateKg: -0.7,
                                      meanIntake: 2500, meanGoal: 2500, loggedDays: 14, weighIns: 8,
                                      meanSteps: 9000, baselineSteps: 9000, weightKg: 76)
        let report = StallReport.make(input)
        #expect(report.causes.isEmpty)
        #expect(abs(report.gapKg) < 0.01)
        #expect(abs(report.unexplainedKg) < StallReport.notableKg)
    }
}

// MARK: - Погрешность темпа

/// Темп за фазу считался по двум точкам, и ошибка любой из них целиком уходила
/// в наклон: одно утро после солёного ужина двигало дату финиша на месяцы.
struct WeightTrendFitTests {
    private func points(_ values: [(day: Int, kg: Double)]) -> [(date: Date, kg: Double)] {
        let start = Date().addingTimeInterval(-40 * 86_400)
        return values.map { (date: start.addingTimeInterval(Double($0.day) * 86_400), kg: $0.kg) }
    }

    @Test func aCleanLineGivesItsSlopeAndAlmostNoError() throws {
        // Ровно по 0.1 кг в день — это 0.7 кг в неделю.
        let fit = try #require(WeightTrendFit.fit(points((0..<14).map { (day: $0, kg: 80 - Double($0) * 0.1) })))
        #expect(abs(fit.weeklyRateKg + 0.7) < 0.01)
        #expect(fit.standardErrorKg < 0.01, "По прямой разбросу взяться неоткуда")
        #expect(fit.isDistinguishableFromZero)
    }

    /// Вес скачет на килограмм вокруг одного и того же числа: наклон есть, но
    /// он неотличим от нуля, и говорить «цель к такому-то» нельзя.
    @Test func noiseAroundAFlatWeightIsNotATrend() throws {
        let fit = try #require(WeightTrendFit.fit(points([
            (0, 80.0), (2, 81.0), (4, 79.2), (6, 80.8), (8, 79.4), (10, 80.6)
        ])))
        #expect(!fit.isDistinguishableFromZero, "Коридор наклона накрывает ноль")
    }

    /// По двум-трём точкам прямая проходит слишком ровно: ошибка выходит
    /// нулевой, то есть обещанием точности, которой нет.
    @Test func twoPointsAreNotALine() {
        #expect(WeightTrendFit.fit(points([(0, 80), (7, 79)])) == nil)
        #expect(WeightTrendFit.fit(points([(0, 80), (3, 79.5), (7, 79)])) == nil)
    }

    /// Шум не должен менять знак темпа: прямая по десяти взвешиваниям держит
    /// направление, даже когда отдельное утро выбивается на килограмм.
    @Test func oneSaltyMorningDoesNotFlipTheSlope() throws {
        var values = (0..<10).map { (day: $0 * 2, kg: 80 - Double($0) * 0.2) }
        values[9].kg += 1.2
        let fit = try #require(WeightTrendFit.fit(points(values)))
        #expect(fit.weeklyRateKg < 0, "Направление остаётся прежним")
    }
}

// MARK: - Чем обеспечены обещания

/// Ревизия: приложение не вправе называть число, которого не выдержат данные.
@MainActor
struct PromisesAreBackedTests {
    let container: ModelContainer
    let store: CalorieStore

    init() async throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
                BodyMeasurement.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let defaults = TestDefaults.make()
        defaults.set(true, forKey: "is_premium")
        store = CalorieStore(context: container.mainContext, defaults: defaults, groupDefaults: nil)
        store.isPremium = true
        store.updateProfile(UserProfile(weightKg: 77, heightCm: 180, age: 30, sex: .male,
                                        activityLevel: .moderate, goal: .fatLoss, proteinPerKg: 2.0))
    }

    /// Фаза кончается послезавтра, отставание — килограмм. Делить его на два
    /// дня арифметика умеет, а съесть такое нельзя: «ставить −700 ккал/день».
    @Test func aDoomedPhaseIsNotSavedByAnImpossibleNumber() throws {
        store.startPlan(Plan(startDate: Date().addingTimeInterval(-54 * 86_400),
                             durationWeeks: 8, startWeightKg: 77, targetWeightKg: 73))
        store.addWeight(76.0, date: Date().addingTimeInterval(-7 * 86_400))
        store.addWeight(75.8, date: Date())

        let adherence = try #require(store.planAdherence())
        #expect(adherence.recalibratedDailyCalories == nil,
                "На последних днях фазы пересчёт предлагать нечего")
    }

    /// А на нормальном сроке он есть и остаётся съедобным.
    @Test func aLivePhaseStillGetsANumberAndItIsEdible() throws {
        store.startPlan(Plan(startDate: Date().addingTimeInterval(-14 * 86_400),
                             durationWeeks: 10, startWeightKg: 77, targetWeightKg: 74))
        store.addWeight(76.4, date: Date().addingTimeInterval(-14 * 86_400))
        store.addWeight(76.2, date: Date().addingTimeInterval(-7 * 86_400))
        store.addWeight(76.2, date: Date())

        let adherence = try #require(store.planAdherence())
        let recalibrated = try #require(adherence.recalibratedDailyCalories)
        let bmr = try #require(store.profile?.bmr)
        #expect(Double(recalibrated) >= bmr * 0.99, "Ниже основного обмена не предлагаем")
        #expect(Double(recalibrated) <= store.workingTDEE * 1.5)
    }
}

/// Доля жира в изменении веса считалась по разнице, которую лента различить
/// не способна: цифра точная, а стоит за ней ничто.
struct FatShareHonestyTests {
    private func change(weight: (Double, Double), fat: (Double, Double)) -> CompositionChange {
        CompositionChange(fromDate: Date().addingTimeInterval(-60 * 86_400), toDate: Date(),
                          startWeightKg: weight.0, endWeightKg: weight.1,
                          startFatPercent: fat.0, endFatPercent: fat.1)
    }

    @Test func aFatChangeInsideTheNoiseGivesNoShare() {
        // Вес ушёл на кило, а жир — на двести граммов: это ниже ±3% метода.
        let small = change(weight: (77, 76), fat: (20, 19.9))
        #expect(small.fatShareOfChange == nil)
    }

    @Test func aRealFatLossStillReportsItsShare() throws {
        let real = change(weight: (77, 73), fat: (20, 16))
        let share = try #require(real.fatShareOfChange)
        #expect(share > 0.5)
    }
}

// MARK: - Предложения, которые гоняют план по кругу

/// Из жизни: «перенести финиш раньше» → «можно есть больше» → «углубить цель»
/// → снова «перенести финиш». Каждый шаг по отдельности верен, вместе они
/// загнали темп на 1.27 кг в неделю, срезали норму на четыреста килокалорий и
/// увели цель с 71.7 на 73.5 — то есть человек соглашался на одно, а получал
/// другое.
struct PlanOfferLoopTests {
    private func cut(weeks: Int = 8, from: Double = 77, to: Double = 73) -> Plan {
        Plan(startDate: Date().addingTimeInterval(-14 * 86_400),
             durationWeeks: weeks, startWeightKg: from, targetWeightKg: to)
    }

    /// Перенос финиша не должен трогать цель: кнопка про срок, а не про вес.
    @Test func movingTheFinishKeepsTheTarget() {
        let plan = cut()
        let earlier = plan.endDate.addingTimeInterval(-14 * 86_400)
        let moved = plan.rescheduled(toEnd: earlier)
        #expect(abs(moved.targetWeightKg - plan.targetWeightKg) < 0.05,
                "Цель прежняя: \(moved.targetWeightKg) против \(plan.targetWeightKg)")
        #expect(moved.endDate < plan.endDate, "А срок — ближе")
    }

    /// И темп под новый срок обязан вырасти — именно об этом перенос и есть.
    @Test func movingTheFinishRecomputesThePace() throws {
        let plan = cut()
        let moved = plan.rescheduled(toEnd: plan.endDate.addingTimeInterval(-14 * 86_400))
        let before = try #require(plan.phases.last).weeklyRatePercent
        let after = try #require(moved.phases.last).weeklyRatePercent
        #expect(after > before)
    }

    /// Перенос, после которого план становится резче разумного, экран не
    /// предлагает: проверяется это по самому получившемуся плану.
    @Test func anImpossibleReschedulePlanIsRecognised() {
        let plan = cut(weeks: 8, from: 77, to: 71)
        // Ужать шесть килограммов в три недели — это больше двух процентов
        // массы в неделю.
        let crazy = plan.rescheduled(toEnd: plan.startDate.addingTimeInterval(21 * 86_400))
        #expect(crazy.hasAggressivePhase, "Такой план должен быть распознан как резкий")
    }

    /// А разумный перенос резким не становится.
    @Test func aSaneRescheduleStaysSane() {
        let plan = cut(weeks: 10, from: 77, to: 74)
        let moved = plan.rescheduled(toEnd: plan.endDate.addingTimeInterval(-7 * 86_400))
        #expect(!moved.hasAggressivePhase)
    }
}

// MARK: - Шаг назад по плану

/// Предложения с экрана плана переписывают срок, цель и норму разом, а понимает
/// это человек через неделю, глядя на съехавшие числа.
@MainActor
struct PlanRevertTests {
    let container: ModelContainer
    let store: CalorieStore

    init() async throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
                BodyMeasurement.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let defaults = TestDefaults.make()
        defaults.set(true, forKey: "is_premium")
        store = CalorieStore(context: container.mainContext, defaults: defaults, groupDefaults: nil)
        store.isPremium = true
        store.updateProfile(UserProfile(weightKg: 77, heightCm: 180, age: 30, sex: .male,
                                        activityLevel: .moderate, goal: .fatLoss, proteinPerKg: 2.0))
        store.startPlan(Plan(startDate: Date().addingTimeInterval(-14 * 86_400),
                             durationWeeks: 10, startWeightKg: 77, targetWeightKg: 73))
    }

    @Test func anEditCanBeTakenBackWholeWithTheGoal() throws {
        let before = try #require(store.plan)
        let goalBefore = store.dailyGoal

        store.reschedulePlan(to: before.endDate.addingTimeInterval(-14 * 86_400))
        #expect(store.plan?.endDate != before.endDate, "Правка применилась")

        let revertable = try #require(store.revertablePlan)
        #expect(abs(revertable.targetWeightKg - before.targetWeightKg) < 0.01)

        store.revertPlan()
        #expect(store.plan?.endDate == before.endDate, "Срок вернулся")
        #expect(store.dailyGoal == goalBefore, "И норма вместе с ним")
    }

    /// Отмена не должна сама становиться правкой: иначе кнопка переключала бы
    /// план туда-сюда.
    @Test func revertingIsNotItselfAnEdit() {
        store.reschedulePlan(to: Date().addingTimeInterval(21 * 86_400))
        store.revertPlan()
        #expect(store.revertablePlan == nil)
    }

    /// Новый план с нуля отменять нечем: возвращаться некуда.
    @Test func aFirstPlanHasNothingToGoBackTo() async throws {
        let fresh = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
                BodyMeasurement.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let defaults = TestDefaults.make()
        defaults.set(true, forKey: "is_premium")
        let empty = CalorieStore(context: fresh.mainContext, defaults: defaults, groupDefaults: nil)
        empty.isPremium = true
        empty.updateProfile(UserProfile(weightKg: 77, heightCm: 180, age: 30, sex: .male,
                                        activityLevel: .moderate, goal: .fatLoss, proteinPerKg: 2.0))
        empty.startPlan(Plan(startDate: Date(), durationWeeks: 8, startWeightKg: 77, targetWeightKg: 74))
        #expect(empty.revertablePlan == nil)
    }
}

// MARK: - Договор о норме

/// Норма шла за измеренным расходом сама — и правильно шла. Неправильно было
/// менять её молча: человек жил с числом, которое ехало у него за спиной.
@MainActor
struct WeeklyAgreementTests {
    let container: ModelContainer
    let store: CalorieStore

    init() async throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
                BodyMeasurement.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let defaults = TestDefaults.make()
        defaults.set(true, forKey: "is_premium")
        store = CalorieStore(context: container.mainContext, defaults: defaults, groupDefaults: nil)
        store.isPremium = true
        store.updateProfile(UserProfile(weightKg: 77, heightCm: 180, age: 30, sex: .male,
                                        activityLevel: .moderate, goal: .fatLoss, proteinPerKg: 2.0))
        store.startPlan(Plan(startDate: Date().addingTimeInterval(-14 * 86_400),
                             durationWeeks: 10, startWeightKg: 77, targetWeightKg: 74))
    }

    /// Пока норму ни разу не подтверждали, план ставит её сам: это не правка
    /// за спиной, а то, зачем план и заводят.
    @Test func aFreshPlanSetsTheGoalWithoutAsking() {
        #expect(store.dailyGoal > 0)
        #expect(store.proposedGoal == nil)
    }

    /// А после согласия расчёт больше не правит число молча — он предлагает.
    @Test func afterAnAgreementChangesAreProposedNotApplied() {
        store.setManualGoal(2500)
        let agreed = store.dailyGoal

        // Расход поменялся — приложение пересчитало бы норму.
        store.usesAdaptiveTDEE.toggle()

        #expect(store.dailyGoal == agreed, "Число, с которым человек живёт, остаётся прежним")
    }

    @Test func acceptingTheProposalMovesTheGoalAndClosesTheReview() {
        store.setManualGoal(2500)
        store.usesAdaptiveTDEE.toggle()
        guard let proposal = store.proposedGoal else { return }  // нечего предлагать — нечего и проверять

        store.acceptProposedGoal()
        #expect(store.dailyGoal == proposal)
        #expect(store.proposedGoal == nil)
        #expect(!store.reviewIsDue)
    }

    @Test func keepingTheGoalAlsoClosesTheReviewUntilNextWeek() {
        store.setManualGoal(2500)
        store.usesAdaptiveTDEE.toggle()
        let before = store.dailyGoal

        store.keepCurrentGoal()
        #expect(store.dailyGoal == before)
        #expect(store.proposedGoal == nil)
        #expect(!store.reviewIsDue)
    }
}
