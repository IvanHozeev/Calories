import SwiftUI

extension MealImpact {
    /// Интерполяцией, а не `String(format:)`: так число получает разделитель
    /// разрядов по языку — «2 547», а не «2547», как на кольце «Сегодня».
    var headline: Text {
        isOver
            ? Text("Сверх нормы на \(-remainingAfter) ккал")
            : Text("Останется \(remainingAfter) ккал")
    }
}

/// «После этого приёма» в шапке экрана приёма: то же, что карточка, но в одну
/// строку высоты — кольцо и два слова.
///
/// Карточка стояла первой в списке и занимала ладонь высоты, а видна была
/// только пока не ищут. В шапке она всегда на виду и ничего не вытесняет.
/// Строки белка здесь нет: в шапку она не влезает, а остаток калорий —
/// главное, ради чего на неё смотрят.
///
/// Кольцо и остаток стоят на месте с самого начала — это состояние дня. Слова
/// «После этого приёма» добавляются, когда в приёме появилось набранное: тогда
/// кольцо и число уже говорят о том, что будет после него, а не о дне как есть.
///
/// Места между названием и кнопками справа мало и по-разному: в немецком
/// название короче, в русском длиннее. Поэтому виды от полного к одному кольцу,
/// и берётся самый полный из тех, что помещаются.
struct MealImpactBar: View {
    let impact: MealImpact
    /// Есть ли в приёме набранное: только тогда подпись «После этого приёма».
    var showsCaption: Bool = true

    private static let ring: CGFloat = 30

    private var ringView: some View {
        ProgressRing(consumed: impact.eatenAfter,
                     goal: impact.day.goal,
                     macros: impact.macrosAfter,
                     proteinTarget: impact.day.proteinTarget,
                     fatTarget: impact.day.fatTarget,
                     carbsTarget: impact.day.carbsTarget,
                     miniature: Self.ring,
                     onOpen: {})
            .frame(width: Self.ring, height: Self.ring)
    }

    private var headline: some View {
        impact.headline
            .font(.app(.footnote, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .contentTransition(.numericText(value: Double(impact.remainingAfter)))
            .foregroundStyle(impact.isOver ? ProgressRing.overColor : Color.primary)
    }

    /// Только число: «2 749 ккал» или «−539 ккал». Перебор — минусом и красным,
    /// без слов, которые не влезают.
    private var shortHeadline: some View {
        Text(verbatim: "\(impact.remainingAfter.formatted()) \(String(localized: "ккал"))")
            .font(.app(.footnote, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .contentTransition(.numericText(value: Double(impact.remainingAfter)))
            .foregroundStyle(impact.isOver ? ProgressRing.overColor : Color.primary)
    }

    /// Одно число, без «ккал»: когда название приёма длинное («Second dinner») и число
    /// из четырёх цифр, «1 372 ккал» уже не влезает, а кольцо с числом ещё да. Лучше
    /// кольцо с числом, чем одно кольцо рядом с пустым местом.
    private var numberOnly: some View {
        Text(verbatim: impact.remainingAfter.formatted())
            .font(.app(.footnote, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .contentTransition(.numericText(value: Double(impact.remainingAfter)))
            .foregroundStyle(impact.isOver ? ProgressRing.overColor : Color.primary)
    }

    /// Остаток дня как есть, пока в приёме пусто: «1 084 ккал осталось». Перебор —
    /// прежними словами, «Останется» здесь было бы неправдой: ничего не набрано.
    private var leftText: Text {
        impact.isOver ? impact.headline : Text("Осталось \(impact.remainingAfter) ккал")
    }

    private var leftHeadline: some View {
        leftText
            .font(.app(.footnote, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .contentTransition(.numericText(value: Double(impact.remainingAfter)))
            .foregroundStyle(impact.isOver ? ProgressRing.overColor : Color.primary)
    }

    private var caption: some View {
        Text("После этого приёма")
            .font(.app(.caption2))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    /// Без подписи: кольцо и «N ккал осталось», потом одно число, потом одно кольцо.
    private var bare: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ringView
                leftHeadline
            }
            HStack(spacing: 6) {
                ringView
                shortHeadline
            }
            HStack(spacing: 6) {
                ringView
                numberOnly
            }
            ringView
        }
    }

    /// С подписью: от полного вида к одному кольцу.
    private var captioned: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ringView
                VStack(alignment: .leading, spacing: 0) {
                    caption
                    headline
                }
            }
            HStack(spacing: 8) {
                ringView
                VStack(alignment: .leading, spacing: 0) {
                    caption
                    shortHeadline
                }
            }
            HStack(spacing: 6) {
                ringView
                shortHeadline
            }
            HStack(spacing: 6) {
                ringView
                numberOnly
            }
            ringView
        }
    }

    var body: some View {
        Group {
            // Ветвь, а не значение: ViewThatFits не раскладывает `if` внутри себя
            // на отдельные варианты. Пересоздаётся только эта шапка, не стек.
            if showsCaption { captioned } else { bare }
        }
        .fixedSize(horizontal: false, vertical: true)
        .animation(.smooth(duration: 0.25), value: showsCaption)
        // Остаток меняется с каждым добавленным продуктом: цифры переезжают, а не
        // подменяются, — видно, в какую сторону сдвинулся день. Анимация привязана
        // к числу и висит на самой шапке, не на экране.
        .animation(.snappy, value: impact.remainingAfter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsCaption ? Text("После этого приёма") : leftText)
        .accessibilityValue(showsCaption ? impact.headline : Text(verbatim: ""))
        .accessibilityIdentifier(showsCaption ? "mealImpactBar" : "mealImpactBarBare")
    }
}
