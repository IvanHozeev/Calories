import SwiftUI

/// Строка «Интуитивное питание» в профиле: переключатель режима, причина,
/// по которой включить нельзя, и описание за «i».
///
/// Своей вьюхой, а не строками в секции питания: лист описания вешается на
/// саму строку, а у профиля листы уже есть, и два одинаковых на одной вьюхе
/// спорят.
struct CruiseRow: View {
    var store: CalorieStore
    let onPaywall: () -> Void
    @State private var showingInfo = false
    @AppStorage("use_imperial") private var useImperial = false

    var body: some View {
        let blocker = store.isCruising ? nil : store.cruiseBlocker()
        HStack(spacing: 8) {
            settingLabel(systemImage: "scalemass") {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Интуитивное питание")
                            .foregroundStyle(Color.primary)
                        Button { showingInfo = true } label: {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.tint)
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        // `.borderless`: иначе тап по строке нажимал бы всё
                        // кнопки в ней разом.
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Что такое интуитивное питание"))
                        .accessibilityIdentifier("cruiseInfo")
                    }
                    if let reason = blocker.flatMap(reason) {
                        Text(verbatim: reason)
                            .font(.app(.footnote))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 4)
            if blocker == .needsPremium {
                Button("Premium", action: onPaywall)
                    .font(.app(.footnote, weight: .bold))
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .accessibilityIdentifier("cruisePremium")
            } else {
                Toggle("Интуитивное питание", isOn: Binding(
                    get: { store.isCruising },
                    set: { set($0) }))
                    .labelsHidden()
                    .disabled(blocker != nil)
                    .accessibilityIdentifier("cruiseToggle")
            }
        }
        .sheet(isPresented: $showingInfo) {
            CruiseInfoSheet(store: store, imperial: useImperial,
                            canEnable: !store.isCruising && store.cruiseBlocker() == nil,
                            onEnable: {
                                store.startCruise()
                                showingInfo = false
                            },
                            onClose: { showingInfo = false })
        }
    }

    /// Первое включение за это поддержание начинается с описания: условие
    /// должно быть сказано до того, как режим пошёл.
    private func set(_ isOn: Bool) {
        if !isOn {
            store.stopCruise()
        } else if store.cruise.anchor == nil {
            showingInfo = true
        } else {
            store.startCruise()
        }
    }

    private func reason(_ blocker: CruiseBlocker) -> String? {
        switch blocker {
        case .needsPremium:
            return nil
        case .notMaintenance:
            return String(localized: "Только на поддержании")
        case .tooEarly(let until):
            return String(format: String(localized: "Доступно с %@: пусть вес сначала успокоится"),
                          CruiseText.day(until))
        case .fewWeighIns(let count):
            return String(format: String(localized: "Нужно 4 взвешивания за 2 недели, есть %lld"), count)
        case .outsideCorridor(let low, let high):
            return String(format: String(localized: "Когда вес будет от %1$@ до %2$@"),
                          CruiseText.weight(low, imperial: useImperial),
                          CruiseText.weight(high, imperial: useImperial))
        }
    }
}

/// Условие режима: что он делает, когда выключится и от какого веса.
private struct CruiseInfoSheet: View {
    var store: CalorieStore
    let imperial: Bool
    let canEnable: Bool
    let onEnable: () -> Void
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    CruiseRing(position: 0.5, colors: ProgressRing.kcalColors) { EmptyView() }
                        .frame(width: 150, height: 150)
                        .accessibilityHidden(true)
                    Text("Интуитивное питание")
                        .font(.app(.title2, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text(verbatim: String(
                        format: String(localized: "Ешь по привычке и ничего не записывай. Нужно только взвешиваться, хотя бы дважды в неделю. Если вес уйдёт от нынешнего больше чем на %@, режим выключится и вернётся подсчёт. Мы об этом скажем."),
                        CruiseText.weight(CruiseRules.corridorKg, imperial: imperial)))
                        .font(.app(.body))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if let anchor = store.cruisePlannedAnchor {
                        VStack(spacing: 0) {
                            if let median = store.cruiseWindowMedian {
                                row("Вес за 2 недели", CruiseText.weight(median, imperial: imperial))
                                Divider()
                            }
                            row("Коридор",
                                CruiseText.number(anchor - CruiseRules.corridorKg, imperial: imperial)
                                    + " – " + CruiseText.weight(anchor + CruiseRules.corridorKg,
                                                                imperial: imperial))
                        }
                        .padding(.horizontal, 16)
                        .tileSurface()
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) {
                if canEnable {
                    Button(action: onEnable) {
                        Text("Включить")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.mainAction)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("cruiseEnable")
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Закрыть"))
                        .accessibilityIdentifier("cruiseSheetClose")
                }
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(title)
                Spacer(minLength: 12)
                Text(verbatim: value).foregroundStyle(.secondary).monospacedDigit()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(verbatim: value).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.app(.body))
        // Поле — на случай двух строк: в длинных языках они упирались в кант.
        .padding(.vertical, 8)
        .frame(minHeight: 48)
    }
}
