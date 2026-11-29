import SwiftUI

/// Кольцо-коридор круиз-контроля: где вес между низом и верхом коридора.
///
/// Дуга открыта снизу и ничего не заполняет: это стрелка прибора, а не
/// прогресс. Чёрточка сверху — вес, с которым режим включили, яркий отрезок —
/// вес сейчас. Лежит в `Shared`, потому что то же кольцо рисует виджет, и
/// поэтому получает готовые строки и цвета, а сам ничего не считает.
struct CruiseRing<Center: View>: View {
    /// Место веса на дуге: 0 — низ коридора, 1 — верх.
    let position: Double
    /// Подписи чисел. nil — без подписи, как в виджете.
    var anchorLabel: String? = nil
    var lowLabel: String? = nil
    var highLabel: String? = nil
    /// Взвешиваний мало: отрезок серый, он показывает не то, по чему судят.
    var isStale = false
    let colors: [Color]
    @ViewBuilder var center: Center

    /// Дуга — три четверти круга, начало внизу слева.
    private static var sweep: Double { 0.75 }
    private static var turn: Angle { .degrees(135) }
    /// Половина длины яркого отрезка в долях круга.
    private static var markerHalf: Double { 0.019 }

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let line = side * 0.092
            let radius = (side - line * 1.2) / 2
            let middle = position * Self.sweep
            let from = max(middle - Self.markerHalf, 0)
            let to = min(middle + Self.markerHalf, Self.sweep)
            ZStack {
                arc(from: 0, to: Self.sweep, radius: radius, width: line,
                    style: AnyShapeStyle((isStale ? Color.secondary : colors[0]).opacity(0.18)))
                arc(from: from, to: to, radius: radius, width: line * 1.18,
                    style: isStale
                        ? AnyShapeStyle(Color.secondary)
                        : AnyShapeStyle(LinearGradient(colors: colors, startPoint: .topLeading,
                                                       endPoint: .bottomTrailing)))
                if let anchorLabel {
                    Capsule()
                        .fill(Color.secondary)
                        .frame(width: 2, height: line * 0.4)
                        .offset(y: -(radius - line * 0.9))
                    label(anchorLabel, side: side)
                        .offset(y: -(radius - line * 1.65))
                }
                // Концы дуги: 135° и 45° от оси x, ось y вниз.
                if let lowLabel {
                    label(lowLabel, side: side)
                        .offset(x: -radius * 0.707, y: radius * 0.707 + line * 1.1)
                }
                if let highLabel {
                    label(highLabel, side: side)
                        .offset(x: radius * 0.707, y: radius * 0.707 + line * 1.1)
                }
                center
                    .frame(maxWidth: radius * 1.7)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        // Низ коридора всегда слева, и в арабском с ивритом тоже: это шкала
        // чисел, а не направление чтения.
        .environment(\.layoutDirection, .leftToRight)
    }

    private func arc(from: Double, to: Double, radius: CGFloat, width: CGFloat,
                     style: AnyShapeStyle) -> some View {
        Circle()
            .trim(from: from, to: to)
            .stroke(style, style: StrokeStyle(lineWidth: width, lineCap: .round))
            .rotationEffect(Self.turn)
            .frame(width: radius * 2, height: radius * 2)
    }

    private func label(_ text: String, side: CGFloat) -> some View {
        Text(verbatim: text)
            .font(.system(size: max(11, side * 0.043)))
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }
}
