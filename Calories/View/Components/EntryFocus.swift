import SwiftUI

/// Ставит фокус на открывшемся экране тогда, когда это можно сделать без сбоя.
///
/// На экране, открытом пушем, — после окончания перехода: фокус, поставленный раньше,
/// система прикрепляет к переходу, и клавиатура въезжает сбоку вместе с экраном.
/// Задержкой это не угадать — сколько длится переход, решает система, а `viewDidAppear`
/// она зовёт ровно после него.
///
/// На листе — вскоре после появления: клавиатура поднимается вместе с листом.
struct EntryFocus: ViewModifier {
    let isPushed: Bool
    let focus: () -> Void

    func body(content: Content) -> some View {
        content
            .task {
                guard !isPushed,
                      (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
                focus()
            }
            .background {
                if isPushed { TransitionEndReader(action: focus) }
            }
    }
}

/// Сообщает один раз, что экран приехал.
private struct TransitionEndReader: UIViewControllerRepresentable {
    let action: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller(action: action) }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        private var action: (() -> Void)?

        init(action: @escaping () -> Void) {
            self.action = action
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            // Только в первый раз: отменённый свайп назад зовёт это снова, а курсор
            // там возвращает сама система.
            action?()
            action = nil
        }
    }
}
