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

/// «Сегодня» во время круиз-контроля: вес в коридоре.
struct CruiseToday<Plan: View, Hints: View>: View {
    let summary: CruiseSummary
    let imperial: Bool
    /// Плитка плана и всё, что о весе относительно плана. Без плана — пусто:
    /// поддержание тогда — просто цель профиля.
    @ViewBuilder var plan: Plan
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
            // следующая, подсчёт вернётся.
            plan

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

/// Вес уходит от плана — предложить вернуть подсчёт, не дожидаясь края коридора.
///
/// Кнопкой внутри плашки, а не тапом по ней: выключить режим случайным касанием
/// при прокрутке было бы слишком легко.
struct CruiseResumeCard: View {
    /// «на 0,8 кг выше плана».
    let deviation: String
    let onResume: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.uturn.backward.circle")
                .foregroundStyle(Palette.over)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Вес уходит от плана")
                        .font(.app(.subheadline, weight: .semibold))
                    Text(verbatim: String(
                        format: String(localized: "Уже %@. Можно вернуть подсчёт, не дожидаясь края коридора."),
                        deviation))
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Button("Вернуть подсчёт", action: onResume)
                    .font(.app(.caption, weight: .semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("cruiseResume")
            }
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.app(.caption, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Закрыть")
        }
        .hintSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cruiseResumeCard")
    }
}
