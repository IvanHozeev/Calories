import SwiftUI

/// Числа режима в тех единицах, что выбраны в настройках.
enum CruiseText {
    private static let poundsPerKilogram = 2.20462

    /// Число без единицы: «82,6».
    static func number(_ kg: Double, imperial: Bool) -> String {
        (imperial ? kg * poundsPerKilogram : kg)
            .formatted(.number.precision(.fractionLength(1)))
    }

    /// С единицей: «82,6 кг».
    static func weight(_ kg: Double, imperial: Bool) -> String {
        number(kg, imperial: imperial) + " "
            + (imperial ? String(localized: "фунт") : String(localized: "кг"))
    }

    static func direction(_ direction: CruiseDirection, imperial: Bool) -> String {
        switch direction {
        case .above(let delta):
            return String(format: String(localized: "на %@ выше старта"),
                          weight(delta, imperial: imperial))
        case .below(let delta):
            return String(format: String(localized: "на %@ ниже старта"),
                          weight(delta, imperial: imperial))
        case .atStart:
            return String(localized: "как на старте")
        }
    }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide))
    }
}

/// «Взвеситься» — единственное действие режима, внизу, под большим пальцем.
struct CruiseWeighButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Взвеситься")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.mainAction)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .accessibilityIdentifier("cruiseWeigh")
    }
}

/// Где в плане идёт режим: фаза, её неделя и что после неё.
struct CruisePlanLine {
    let title: String
    let symbol: String
    let tint: Color
    let week: (week: Int, total: Int)?
    /// «Дальше: сушка с 12 января» или «Финиш 5 марта».
    let detail: String
}

/// «Сегодня» во время круиз-контроля: вес в коридоре.
struct CruiseToday<Hints: View>: View {
    let summary: CruiseSummary
    let imperial: Bool
    /// Строка плана. Без плана её нет: поддержание тогда — просто цель профиля.
    var plan: CruisePlanLine? = nil
    var onOpenPlan: () -> Void = {}
    @ViewBuilder var hints: Hints

    private var isStale: Bool { summary.silenceExit != nil }

    var body: some View {
        VStack(spacing: 14) {
            ring
                .frame(maxWidth: 300)
                .padding(.top, 20)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: spoken))
                .accessibilityIdentifier("cruiseRing")

            if !isStale {
                VStack(spacing: 4) {
                    Text(verbatim: holding)
                        .font(.app(.title2, weight: .bold))
                    Text(verbatim: String(format: String(localized: "Взвешиваний за 2 недели: %lld"),
                                          summary.daysCount))
                        .font(.app(.footnote))
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
            }

            if let protein = summary.proteinTarget {
                proteinLine(protein)
            }

            if let exit = summary.silenceExit {
                silenceCard(exit)
            }

            // План в режиме не пропадает: поддержание — его фаза, и когда начнётся
            // следующая, подсчёт вернётся. Об этом лучше знать заранее.
            if let plan {
                planRow(plan)
            }

            hints
        }
        .frame(maxWidth: .infinity)
    }

    private var ring: some View {
        CruiseRing(position: CruiseRules.position(kg: summary.shownKg, anchor: summary.anchorKg),
                   anchorLabel: CruiseText.number(summary.anchorKg, imperial: imperial),
                   lowLabel: CruiseText.number(summary.anchorKg - CruiseRules.corridorKg,
                                               imperial: imperial),
                   highLabel: CruiseText.number(summary.anchorKg + CruiseRules.corridorKg,
                                                imperial: imperial),
                   isStale: isStale,
                   colors: ProgressRing.kcalColors) {
            VStack(spacing: 0) {
                Text("Вес")
                    .font(.app(.subheadline))
                    .foregroundStyle(.secondary)
                Text(verbatim: CruiseText.number(summary.shownKg, imperial: imperial))
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isStale ? .secondary : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(verbatim: caption)
                    .font(.app(.subheadline))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
    }

    /// Под числом: насколько от старта, а когда взвешиваний мало — когда было
    /// последнее.
    private var caption: String {
        guard isStale else {
            return CruiseText.direction(
                CruiseRules.direction(kg: summary.shownKg, anchor: summary.anchorKg),
                imperial: imperial)
        }
        guard let last = summary.lastWeighIn else { return "" }
        let calendar = Calendar.current
        let style = Date.RelativeFormatStyle(presentation: .named, unitsStyle: .wide)
        // Дни, а не часы: «сегодня», «вчера», «неделю назад».
        return calendar.isDateInToday(last)
            ? String(localized: "сегодня")
            : last.formatted(style)
    }

    private var holding: String {
        let weeks = CruiseRules.days(from: summary.since, to: Date(), .current) / 7
        guard weeks > 0 else {
            return String(format: String(localized: "Держится с %@"), CruiseText.day(summary.since))
        }
        return String(localized: "Держится \(weeks) нед.")
    }

    private var spoken: String {
        let weight = CruiseText.weight(summary.shownKg, imperial: imperial)
        return String(format: String(localized: "Вес %1$@, коридор от %2$@ до %3$@"), weight,
                      CruiseText.weight(summary.anchorKg - CruiseRules.corridorKg, imperial: imperial),
                      CruiseText.weight(summary.anchorKg + CruiseRules.corridorKg, imperial: imperial))
    }

    /// Ориентир по белку тихой строкой: за ним режим не следит и записывать
    /// не просит, но помнить о нём стоит.
    private func proteinLine(_ grams: Double) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(ProgressRing.proteinColors[1])
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(verbatim: String(format: String(localized: "Белок: около %lld г в день"),
                                  Int(grams.rounded())))
                .font(.app(.footnote))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cruiseProtein")
    }

    private func planRow(_ plan: CruisePlanLine) -> some View {
        Button(action: onOpenPlan) {
            HStack(spacing: 10) {
                Image(systemName: plan.symbol)
                    .foregroundStyle(plan.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: plan.week.map {
                        plan.title + " · " + String(format: String(localized: "неделя %d из %d"),
                                                    $0.week, $0.total)
                    } ?? plan.title)
                        .font(.app(.subheadline, weight: .semibold))
                    Text(verbatim: plan.detail)
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.app(.caption))
                    .foregroundStyle(.tertiary)
            }
            .hintSurface()
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cruisePlan")
    }

    private func silenceCard(_ exit: Date) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "scalemass")
                .foregroundStyle(Palette.over)
            VStack(alignment: .leading, spacing: 2) {
                Text("Взвеситься бы сегодня")
                    .font(.app(.subheadline, weight: .semibold))
                Text(verbatim: String(
                    format: String(localized: "Взвешиваний за 2 недели: %1$lld. Нужно 4, иначе %2$@ вернётся подсчёт."),
                    summary.daysCount, CruiseText.day(exit)))
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .hintSurface()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cruiseSilence")
    }
}
