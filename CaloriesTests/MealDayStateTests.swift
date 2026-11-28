import Testing
@testable import Calories

/// Что говорит цветом кнопка «Сохранить приём».
struct MealDayStateTests {
    private func state(_ eaten: Int, goal: Int = 2000) -> MealImpact.DayState {
        MealImpact(day: MealImpact.Day(goal: goal, consumed: 0, macros: .zero),
                   thisCalories: eaten, thisMacros: .zero).dayState
    }

    @Test func belowNinetyFivePercentThereIsRoom() {
        #expect(state(1899) == .room)
    }

    @Test func fromNinetyFiveToAHundredAndFiveTheGoalIsClosed() {
        #expect(state(1900) == .closed)
        #expect(state(2000) == .closed)
        #expect(state(2100) == .closed)
    }

    @Test func aboveAHundredAndFiveIsOver() {
        #expect(state(2101) == .over)
    }

    @Test func withoutAGoalNothingIsClaimed() {
        #expect(state(5000, goal: 0) == .room)
    }
}
