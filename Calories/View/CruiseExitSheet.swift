import SwiftUI

/// «Подсчёт снова включён» — сообщение о возврате.
///
/// Говорит фактом, без оценки: приложение не сообщает человеку, что у него не
/// получилось.
struct CruiseExitSheet: View {
    let exit: CruiseState.Exit
    /// Опора — для коридора на графике. nil — графика нет.
    let anchorKg: Double?
    /// Веса по дням за окно, от давнего к свежему.
    let points: [Double]
    let imperial: Bool
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text("Подсчёт снова включён")
                .font(.app(.title2, weight: .bold))
                .multilineTextAlignment(.center)
                .padding(.top, 28)
            Text(verbatim: message)
                .font(.app(.body))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if exit.reason == .drift, let anchorKg, points.count > 1 {
                CorridorChart(anchorKg: anchorKg, points: points, imperial: imperial)
                    .frame(height: 140)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
            Button(action: onClose) {
                Text("Понятно")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.mainAction)
            .accessibilityIdentifier("cruiseExitClose")
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .presentationDetents([.height(hasChart ? 440 : 300), .large])
    }

    private var hasChart: Bool { exit.reason == .drift && anchorKg != nil && points.count > 1 }

    private var message: String {
        switch exit.reason {
        case .drift:
            return String(
                format: String(localized: "Вес ушёл на %@ от того, с которого начался режим. Записывай еду, как раньше. Включить режим снова можно, когда вес вернётся."),
                CruiseText.weight(abs(exit.deltaKg ?? CruiseRules.corridorKg), imperial: imperial))
        case .noWeighIns:
            return String(localized: "Взвешиваний за две недели мало, и следить за весом не по чему. Записывай еду, как раньше. Режим можно включить снова после четырёх взвешиваний.")
        case .goalChanged:
            return String(localized: "Режим работает только на поддержании.")
        case .subscription:
            return String(localized: "Режим входит в Premium.")
        }
    }
}

/// Веса за две недели на фоне коридора; всё, что вышло за него, — цветом
/// «мимо», а не красным.
private struct CorridorChart: View {
    let anchorKg: Double
    let points: [Double]
    let imperial: Bool

    private var low: Double { anchorKg - CruiseRules.corridorKg }
    private var high: Double { anchorKg + CruiseRules.corridorKg }

    /// Справа — подписи границ, сверху — подпись последнего веса.
    private static let labelWidth: CGFloat = 42
    private static let headroom: CGFloat = 20

    var body: some View {
        Canvas { context, size in
            let bottom = min(points.min() ?? low, low) - 0.2
            let top = max(points.max() ?? high, high) + 0.2
            let plot = CGSize(width: size.width - Self.labelWidth,
                              height: size.height - Self.headroom - 8)
            func y(_ kg: Double) -> CGFloat {
                Self.headroom + plot.height * (1 - (kg - bottom) / (top - bottom))
            }
            func x(_ index: Int) -> CGFloat {
                8 + (plot.width - 16) * CGFloat(index) / CGFloat(max(points.count - 1, 1))
            }
            let mint = ProgressRing.kcalColors[0]
            context.fill(Path(CGRect(x: 0, y: y(high), width: plot.width, height: y(low) - y(high))),
                         with: .color(mint.opacity(0.12)))
            for edge in [low, high] {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y(edge)))
                line.addLine(to: CGPoint(x: plot.width, y: y(edge)))
                context.stroke(line, with: .color(mint),
                               style: StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
            }
            var path = Path()
            for (index, kg) in points.enumerated() {
                let point = CGPoint(x: x(index), y: y(kg))
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: .color(mint.opacity(0.6)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            for (index, kg) in points.enumerated() {
                let outside = kg > high || kg < low
                let radius: CGFloat = outside ? 5 : 3
                context.fill(
                    Path(ellipseIn: CGRect(x: x(index) - radius, y: y(kg) - radius,
                                           width: radius * 2, height: radius * 2)),
                    with: .color(outside ? Palette.over : mint))
            }
            // Подписи — на высоте своих линий, а не вразрядку по краю.
            for edge in [low, high] {
                context.draw(label(edge).foregroundStyle(.secondary),
                             at: CGPoint(x: plot.width + 6, y: y(edge)), anchor: .leading)
            }
            if let last = points.last {
                context.draw(label(last).bold().foregroundStyle(Palette.over),
                             at: CGPoint(x: x(points.count - 1), y: y(last) - 8), anchor: .bottom)
            }
        }
        // Время идёт слева направо на любом языке.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private func label(_ kg: Double) -> Text {
        Text(verbatim: CruiseText.number(kg, imperial: imperial)).font(.app(.caption))
    }
}
