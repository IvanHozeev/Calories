import SwiftUI
import WidgetKit

/// Виджеты калорий и макросов во время круиз-контроля: вес в коридоре вместо
/// того, что сейчас не считается.
struct CruiseWidgetView: View {
    let snapshot: CruiseSnapshot
    let date: Date
    @Environment(\.widgetFamily) private var family

    private static let poundsPerKilogram = 2.20462

    private var isStale: Bool { snapshot.isStale(at: date) }

    private func number(_ kg: Double) -> String {
        (snapshot.imperial ? kg * Self.poundsPerKilogram : kg)
            .formatted(.number.precision(.fractionLength(1)))
    }

    private var unit: String {
        snapshot.imperial ? String(localized: "фунт") : String(localized: "кг")
    }

    private var status: String {
        isStale ? String(localized: "Взвеситься") : String(localized: "держится")
    }

    /// «Держится 3 нед.», а в первую неделю — с какого дня.
    private var holding: String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: snapshot.since),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        guard days >= 7 else {
            return String(format: String(localized: "Держится с %@"),
                          snapshot.since.formatted(.dateTime.day().month(.wide)))
        }
        let weeks = days / 7
        return String(localized: "Держится \(weeks) нед.")
    }

    private func ring<Center: View>(@ViewBuilder center: () -> Center) -> some View {
        CruiseRing(position: snapshot.position, isStale: isStale, colors: WidgetPalette.kcal,
                   center: center)
    }

    private func weight(size: CGFloat) -> some View {
        Text(verbatim: number(snapshot.shownKg))
            .font(.system(size: size, weight: .bold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label {
                Text(verbatim: "\(number(snapshot.shownKg)) \(unit) · \(status)")
            } icon: {
                Image(systemName: "scalemass")
            }
            .containerBackground(.clear, for: .widget)
        case .accessoryCircular:
            ring { weight(size: 14) }
                .containerBackground(.clear, for: .widget)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "scalemass")
                        .font(.caption)
                    Text(verbatim: "\(number(snapshot.shownKg)) \(unit)")
                        .font(.headline)
                }
                .widgetAccentable()
                Text(verbatim: isStale ? status : holding)
                    .font(.caption2)
            }
            .containerBackground(.clear, for: .widget)
        case .systemMedium:
            HStack(spacing: 18) {
                ring { weight(size: 28) }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Интуитивное питание")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text(verbatim: isStale ? status : holding)
                        .font(.system(size: 19, weight: .bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    Text(verbatim: "\(number(snapshot.anchorKg - snapshot.corridorKg)) – \(number(snapshot.anchorKg + snapshot.corridorKg)) \(unit)")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .containerBackground(for: .widget) { WidgetPalette.surface }
        default:
            ring {
                VStack(spacing: 0) {
                    weight(size: 30)
                    Text(verbatim: status)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .containerBackground(for: .widget) { WidgetPalette.surface }
        }
    }
}
