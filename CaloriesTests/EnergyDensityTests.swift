import Testing
import SwiftUI
@testable import Calories

/// Число калорий в строке: чем плотнее еда, тем темнее и жирнее.
struct EnergyDensityTests {
    @Test func theScaleRunsFromLightToDenseAndStopsAtBothEnds() {
        #expect(EnergyDensity.intensity(caloriesPer100g: 0) == 0)
        #expect(EnergyDensity.intensity(caloriesPer100g: 40) == 0)
        #expect(EnergyDensity.intensity(caloriesPer100g: 500) == 1)
        #expect(EnergyDensity.intensity(caloriesPer100g: 900) == 1)
        #expect(abs(EnergyDensity.intensity(caloriesPer100g: 270) - 0.5) < 1e-9)
    }

    /// Вес идёт в ту же сторону, что и цвет, — иначе два признака спорят.
    @Test func denserFoodIsHeavier() {
        #expect(EnergyDensity.weight(40) == .semibold)
        #expect(EnergyDensity.weight(200) == .bold)
        #expect(EnergyDensity.weight(350) == .heavy)
        #expect(EnergyDensity.weight(600) == .black)
    }

    @Test func unknownDensityIsNotMarked() {
        #expect(EnergyDensity.weight(nil) == .semibold)
        #expect(EnergyDensity.tint(nil) == .primary)
    }
}
