import Testing
import Foundation
@testable import Calories

/// Обещание пэйвола: на наборе приложение предупреждает о темпе выше 0,5% в неделю.
struct GainPaceTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func weighIns(_ values: [(daysAgo: Double, kg: Double)]) -> [(date: Date, kg: Double)] {
        values.map { (date: now.addingTimeInterval(-$0.daysAgo * 86_400), kg: $0.kg) }
    }

    /// Ровный набор: `percent` процентов от 80 кг в неделю, четыре взвешивания за 12 дней.
    private func steady(_ percent: Double) -> [(date: Date, kg: Double)] {
        let weekly = 80 * percent / 100
        return weighIns([12.0, 8, 4, 0].map { (daysAgo: $0, kg: 80 - weekly * $0 / 7) })
    }

    @Test func fasterThanHalfAPercentWarns() throws {
        let rate = try #require(GainPace.fastRate(steady(0.7), since: .distantPast, now: now))
        #expect(abs(rate - 0.7) < 0.02)
    }

    @Test func slowerThanHalfAPercentStaysQuiet() {
        #expect(GainPace.fastRate(steady(0.4), since: .distantPast, now: now) == nil)
    }

    @Test func aLosingWeightStaysQuiet() {
        #expect(GainPace.fastRate(steady(-0.9), since: .distantPast, now: now) == nil)
    }

    /// Две ровные недели и плюс килограмм в последнее утро — вода, а не темп.
    @Test func oneSaltyMorningStaysQuiet() {
        let spike = weighIns([(12, 80), (8, 80), (4, 80), (0, 81)])
        #expect(GainPace.fastRate(spike, since: .distantPast, now: now) == nil)
    }

    @Test func threeWeighInsAreNotEnough() {
        let few = weighIns([(12, 79), (6, 79.8), (0, 80.6)])
        #expect(GainPace.fastRate(few, since: .distantPast, now: now) == nil)
    }

    @Test func aShortSpanIsNotATrend() {
        let burst = weighIns([(6, 79), (4, 79.5), (2, 80), (0, 80.5)])
        #expect(GainPace.fastRate(burst, since: .distantPast, now: now) == nil)
    }

    /// Взвешивания до начала фазы набора не считаются: там вода прошлого режима.
    @Test func weighInsBeforeThePhaseAreIgnored() {
        let phaseStart = now.addingTimeInterval(-5 * 86_400)
        #expect(GainPace.fastRate(steady(0.9), since: phaseStart, now: now) == nil)
    }

    @Test func theAdviceAppearsOnlyOnABulk() {
        func advice(_ intent: PlanIntent) -> DailyAdvice {
            DailyAdviceEngine.advice(consumedToday: 0, adaptedTodayGoal: 0, macrosToday: .zero,
                                     proteinTarget: nil, fatTarget: nil, carbsTarget: nil,
                                     lastLoggedDay: nil, intent: intent, fastGainPercent: 0.8, now: now)
        }
        #expect(advice(.bulk) == .fastGain(percent: 0.8))
        #expect(advice(.maintenance) == .none)
        #expect(advice(.cut) == .none)
    }
}
