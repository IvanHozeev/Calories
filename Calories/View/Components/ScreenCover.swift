import UIKit

/// Снимок окна поверх приложения, который тает, открывая то, что под ним уже сменилось.
///
/// Анимация слоя, а не `UIView.animate`: её не гасит `setAnimationsEnabled(false)`,
/// которым в это же время выключают системный переход.
@MainActor
final class ScreenCover {
    private let view: UIView

    static let duration = 0.28

    private init(view: UIView) {
        self.view = view
    }

    static func make() -> ScreenCover? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first
        guard let window, let snapshot = window.snapshotView(afterScreenUpdates: false) else { return nil }
        // Касания проходят насквозь: треть секунды экран не должен быть глухим.
        snapshot.isUserInteractionEnabled = false
        window.addSubview(snapshot)
        return ScreenCover(view: snapshot)
    }

    func remove() {
        view.removeFromSuperview()
    }

    /// Время начала не задаётся: отсчёт идёт с того кадра, в котором анимацию приняли.
    /// Заданное заранее проходило, пока раскладка нового экрана держала главный поток,
    /// и растворения не было видно вовсе.
    func fadeOut() {
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [1, 1, 0]
        animation.keyTimes = [0, 0.12, 1]
        animation.duration = Self.duration
        animation.timingFunctions = [CAMediaTimingFunction(name: .linear),
                                     CAMediaTimingFunction(name: .easeInEaseOut)]
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { [view] in
            MainActor.assumeIsolated { view.removeFromSuperview() }
        }
        view.layer.add(animation, forKey: "fade")
        CATransaction.commit()
    }
}
