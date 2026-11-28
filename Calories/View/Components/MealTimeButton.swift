import SwiftUI

/// Когда ел — значком часов в тулбаре; по нажатию календарь с временем.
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
            // Только часы, без времени: так решил владелец. Само время читает
            // диктор и показывает календарь по нажатию. Другой день — оранжевым:
            // без этого приём молча уехал бы в чужой день.
            Image(systemName: "clock")
                .font(.app(size: 17, weight: .semibold))
                .foregroundStyle(Calendar.current.isDateInToday(date) ? Color.accentColor : Color.orange)
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Когда"))
        .accessibilityValue(Text(verbatim: Self.label(for: date)))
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
