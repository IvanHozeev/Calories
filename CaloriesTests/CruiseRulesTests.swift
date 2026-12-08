import Testing
import Foundation
@testable import Calories

@Suite struct CruiseRulesTests {
    private let calendar = Calendar.current
    /// День с номером из спецификации: day(1) — первое число отсчёта.
    private func day(_ n: Int) -> Date {
        calendar.date(byAdding: .day, value: n - 1,
                      to: calendar.date(from: DateComponents(year: 2027, month: 3, day: 1))!)!
    }
    private func daily(_ pairs: [(Int, Double)]) -> [Date: Double] {
        Dictionary(uniqueKeysWithValues: pairs.map { (day($0.0), $0.1) })
    }
    private func exit(_ weights: [(Int, Double)], on n: Int, since: Int = 14) -> CruiseExitReason? {
        CruiseRules.exit(daily: daily(weights), anchor: 80, since: day(since), today: day(n), calendar: calendar)
    }

    @Test func anchorIsTheWindowMedian() {                       // 1
        #expect(abs(CruiseRules.median([80.0, 80.4, 79.8, 80.2])! - 80.1) < 0.001)
    }
    @Test func corridorEdges() {                                  // 2, 3, 4, 5
        func run(_ w: [Double]) -> CruiseExitReason? {
            exit(Array(zip([11, 12, 13, 14], w)), on: 14)
        }
        #expect(run([81.4, 81.6, 81.5, 81.5]) == nil)
        #expect(run([81.5, 81.7, 81.6, 81.6]) == .drift)
        #expect(run([78.3, 78.4, 78.5, 78.4]) == .drift)
        #expect(run([80.0, 80.1, 83.0, 79.9]) == nil)
    }
    @Test func firstWeighInOfTheDayCounts() {                     // 6
        let morning = day(1).addingTimeInterval(7 * 3600)
        let evening = day(1).addingTimeInterval(21 * 3600)
        let result = CruiseRules.dailyWeights([(evening, 82.5), (morning, 80.0)], excluding: [], calendar: calendar)
        #expect(result == [day(1): 80.0])
    }
    @Test func fastDaysDoNotCount() {                             // 18
        let weighIns = (1...4).map { (date: day($0), kg: 80.0) }
        let result = CruiseRules.dailyWeights(weighIns, excluding: [day(2)], calendar: calendar)
        #expect(result.count == 3)
    }
    @Test func threeDaysNeverJudgeWeight() {                      // 7
        #expect(exit([(12, 83), (13, 83), (14, 83)], on: 14) == nil)
        #expect(CruiseRules.silenceStart(daily([(12, 83), (13, 83), (14, 83)]),
                                         on: day(14), since: day(14), calendar: calendar) == day(14))
    }
    @Test func silenceTurnsTheModeOffAfterSevenDays() {           // 8, 9
        let base = [(1, 80.0), (4, 80.0), (8, 80.0), (11, 80.0)]
        #expect(CruiseRules.silenceStart(daily(base), on: day(15), since: day(14), calendar: calendar) == day(15))
        #expect(exit(base, on: 21) == nil)
        #expect(exit(base, on: 22) == .noWeighIns)
        #expect(exit(base + [(18, 80)], on: 22) == .noWeighIns)
    }
    @Test func twoMoreWeighInsRestartTheCount() {                 // 10
        let w = [(1, 80.0), (4, 80.0), (8, 80.0), (11, 80.0), (18, 80.0), (19, 80.0)]
        #expect(exit(w, on: 22) == nil)
        #expect(CruiseRules.silenceStart(daily(w), on: day(22), since: day(14), calendar: calendar) == day(22))
    }
    @Test func forecastNamesTheFirstQuietDay() {
        let w = daily([(1, 80), (4, 80), (8, 80), (11, 80)])
        #expect(CruiseRules.silenceForecast(w, from: day(14), calendar: calendar) == day(15))
    }

    private func blocker(intent: PlanIntent = .maintenance, isDietBreak: Bool = false, premium: Bool = true,
                         since: Int = -20, weights: [Double] = [80, 80, 80, 80], anchor: Double? = nil) -> CruiseBlocker? {
        CruiseRules.blocker(isPremium: premium, intent: intent, isDietBreak: isDietBreak,
                            maintenanceStart: day(since),
                            daily: daily(Array(zip([11, 12, 13, 14], weights))),
                            anchor: anchor, today: day(14), calendar: calendar)
    }
    @Test func anchorKeepsTheCorridor() {                         // 14, 15
        #expect(blocker(weights: [81.7, 81.7, 81.7, 81.7], anchor: 80) == .outsideCorridor(low: 78.5, high: 81.5))
        #expect(blocker(weights: [81.5, 81.5, 81.5, 81.5], anchor: 80) == nil)
    }
    @Test func blockersInOrder() {                                // 16
        #expect(blocker(premium: false) == .needsPremium)
        #expect(blocker(intent: .cut) == .notMaintenance)
        #expect(blocker(isDietBreak: true) == .notMaintenance)
        #expect(blocker(since: 4) == .tooEarly(until: day(18)))   // 10 дней поддержания
        #expect(blocker(weights: [80, 80]) == .fewWeighIns(2))
        #expect(blocker() == nil)
    }
    @Test func ringPositionAndDirection() {
        #expect(abs(CruiseRules.position(kg: 82.6, anchor: 82.4) - 17.0 / 30) < 0.001)
        #expect(CruiseRules.position(kg: 85, anchor: 82.4) == 1)
        #expect(CruiseRules.position(kg: 79, anchor: 82.4) == 0)
        #expect(CruiseRules.direction(kg: 82.62, anchor: 82.4) == .above(0.2))
        #expect(CruiseRules.direction(kg: 82.36, anchor: 82.4) == .atStart)
        #expect(CruiseRules.direction(kg: 82.1, anchor: 82.4) == .below(0.3))
    }
}

/// Дни режима — календарные: перелёт не должен сдвигать первый и последний.
@Suite struct CruiseDayTests {
    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }
    private func date(_ day: Int, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 3, day: day))!
    }

    @Test(arguments: [("Europe/Moscow", "America/Los_Angeles"),
                      ("America/Los_Angeles", "Europe/Moscow")])
    func daysSurviveATimeZoneChange(zones: (home: String, away: String)) {
        let home = calendar(zones.home)
        let away = calendar(zones.away)
        var state = CruiseState()
        state.periods = [.init(start: date(10, in: home), end: date(12, in: home), calendar: home)]
        let today = date(20, in: away)
        let inside = (8...14).filter {
            state.contains(date($0, in: away), today: today, calendar: away)
        }
        #expect(inside == [10, 11, 12])
    }

    @Test func periodsAreStoredAsDates() throws {
        let home = calendar("Europe/Moscow")
        var state = CruiseState()
        state.periods = [.init(start: date(10, in: home), end: date(12, in: home), calendar: home)]
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as! [String: Any]
        let period = (json["periods"] as! [[String: Any]])[0]
        #expect(period["start"] as? String == "2027-03-10")
        #expect(period["end"] as? String == "2027-03-12")
    }

    /// Режим, включённый сборкой, которая писала моменты времени, не пропадает.
    @Test func periodsStoredAsInstantsStillLoad() throws {
        let calendar = Calendar.current
        let start = date(10, in: calendar)
        let json = #"{"periods":[{"start":\#(start.timeIntervalSinceReferenceDate)}]}"#
        let state = try JSONDecoder().decode(CruiseState.self, from: Data(json.utf8))
        #expect(state.isActive)
        #expect(state.contains(start, today: start, calendar: calendar))
        #expect(!state.contains(date(9, in: calendar), today: start, calendar: calendar))
    }
}


/// Предложить вернуть подсчёт раньше края коридора: вес ушёл от опоры на
/// полкоридора, и уходит он в сторону от плана.
@Suite struct CruisePlanDriftTests {
    @Test func movingAwayFromThePlanByHalfTheCorridorOffersCounting() {
        // План 80, включали на 80,5, тренд дошёл до 81,3.
        #expect(CruiseRules.driftsAwayFromPlan(trendKg: 81.3, anchorKg: 80.5, planKg: 80))
        // Вниз от плана — так же.
        #expect(CruiseRules.driftsAwayFromPlan(trendKg: 79.2, anchorKg: 80, planKg: 80))
    }

    @Test func movingTowardThePlanIsFine() {
        // Включали на килограмм выше плана, вес идёт к нему.
        #expect(!CruiseRules.driftsAwayFromPlan(trendKg: 80.2, anchorKg: 81, planKg: 80))
    }

    @Test func startingOffThePlanIsNotADrift() {
        // В день включения вес уже на килограмм выше плана, но не двигался.
        #expect(!CruiseRules.driftsAwayFromPlan(trendKg: 81, anchorKg: 81, planKg: 80))
    }

    @Test func lessThanHalfTheCorridorIsNoise() {
        #expect(!CruiseRules.driftsAwayFromPlan(trendKg: 81.2, anchorKg: 80.5, planKg: 80))
        #expect(CruiseRules.driftsAwayFromPlan(trendKg: 81.25, anchorKg: 80.5, planKg: 80),
                "Ровно полкоридора — уже предлагаем")
    }
}
