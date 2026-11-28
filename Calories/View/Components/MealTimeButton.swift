import SwiftUI

/// Когда ел — часами и временем в тулбаре; по нажатию календарь с временем.
///
/// Один на экран приёма пищи и на экран веса позиции: записать приём можно с обоих, и
/// время поправить нужно там же, а не возвращаясь назад.
struct MealTimeButton: View {
    @Binding var date: Date
    @State private var isPicking = false

    var body: some View {
        Button {
            isPicking = true
        } label: {
            // Не `Label`: в тулбаре система показывает у него одну
            // иконку, а время должно читаться словами рядом с часами.
            //
            // Шрифт приложения, а не системный: в тулбаре текст берёт
            // системный кегль и выглядел чужим рядом с остальным
            // листом. Время — полужирным пятнадцатым, часы — акцентом
            // и чуть мельче: читается число, а не значок.
            HStack(spacing: 6) {
                Image(systemName: "clock")
                    .font(.app(size: 15, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(verbatim: Self.label(for: date))
                    .font(.app(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                    // Без этого система ужимала пункт до ширины
                    // значков, и «8:20» переносилось на две строки.
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mealTimePicker")
        .popover(isPresented: $isPicking) {
            DatePicker("Когда", selection: $date, in: ...Date(),
                       displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.graphical)
                .labelsHidden()
                .frame(width: 320)
                .padding(.vertical, 8)
                // Поповером, а не листом: лист поверх листа — это второй
                // этаж модальности, и выход из него человек ищет заново.
                .presentationCompactAdaptation(.popover)
        }
    }

    /// «13:20», а для другого дня — с датой: «вчера 13:20» не угадать по
    /// одним часам.
    static func label(for date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        guard !Calendar.current.isDateInToday(date) else { return time }
        return date.formatted(.dateTime.day().month(.abbreviated)) + " " + time
    }
}
