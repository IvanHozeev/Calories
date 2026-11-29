import SwiftUI
import SwiftData

struct FoodQuantityView: View {
    let food: FoodItem
    let onAdd: (MealItem) -> Void
    var onSave: (() -> Void)? = nil
    var onAddAndSave: ((MealItem) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var savedToMyFoods = false

    @State private var grams: Double
    @State private var gramsText: String
    /// Штуки — у продукта «на штуку», чей вес неизвестен. Числа продукта
    /// введены на одну штуку, и в арифметике она — сто условных единиц.
    @State private var pieces: Double
    /// Вес — готового продукта, а не сухого: переключатель есть только там, где
    /// измерено, сколько из сухого выходит готового.
    @State private var isCooked = false
    @FocusState private var gramsFocused: Bool

    /// Открыт переходом внутри стека, а не листом. Тогда «Отмена» не нужна:
    /// назад ведёт системная стрелка, и две кнопки закрытия спорили бы.
    var isPushed: Bool = false

    /// Подпись основной кнопки. При правке уже добавленного продукта это не
    /// «в приём пищи» — он уже там, — а подтверждение нового веса.
    private let addTitle: LocalizedStringKey

    /// День и набранный приём — чтобы показать, что порция сделает с днём.
    /// nil — не показываем: правят запись за прошлый день или экран открыт
    /// из «Рациона», где «после приёма» нечего сравнивать.
    private let impactBase: MealImpact.Base?

    /// С чего начинали: обычная порция, она же первая из быстрых.
    private let startGrams: Double

    /// Время приёма — когда экран открыт из приёма пищи и записать его можно отсюда.
    private let mealTime: Binding<Date>?
    /// Калории остальных позиций приёма — для подписи «Сохранить обед».
    private let restOfMealCalories: Int

    /// Что станет с нормой, если взять эту порцию, — этим говорят кнопки. Вне приёма
    /// пищи и для прошлых дней — обычный вид.
    private var dayState: MealImpact.DayState {
        guard mealTime != nil, let impactBase else { return .room }
        return MealImpact(base: impactBase, thisCalories: calories, thisMacros: macros).dayState
    }

    init(food: FoodItem, grams initialGrams: Double? = nil, addTitle: LocalizedStringKey = "В приём пищи",
         onSave: (() -> Void)? = nil, onAddAndSave: ((MealItem) -> Void)? = nil,
         impactBase: MealImpact.Base? = nil, restOfMealCalories: Int = 0,
         isPushed: Bool = false, mealTime: Binding<Date>? = nil, onAdd: @escaping (MealItem) -> Void) {
        self.restOfMealCalories = restOfMealCalories
        self.mealTime = mealTime
        self.isPushed = isPushed
        self.impactBase = impactBase
        self.food = food
        self.addTitle = addTitle
        self.onSave = onSave
        self.onAddAndSave = onAddAndSave
        self.onAdd = onAdd
        let g = initialGrams ?? (food.defaultGrams > 0 ? food.defaultGrams : 100)
        self.startGrams = g
        _grams = State(initialValue: g)
        _gramsText = State(initialValue: "\(Int(g))")
        _pieces = State(initialValue: food.isPerUnit ? max(0.5, (initialGrams ?? 100) / 100) : 1)
    }

    /// Количество в единицах, на которые введены числа продукта: граммы или
    /// штуки, переведённые в сотни.
    private var amount: Double { food.isPerUnit ? pieces * 100 : grams }

    /// Числа на сто грамм: сухого или готового — как выбрано.
    private var basis: (calories: Int, macros: Macros) {
        if isCooked, let cooked = food.cookedPer100g { return cooked }
        return (food.caloriesPer100g, food.macrosPer100g)
    }

    private var calories: Int {
        Int((Double(basis.calories) * amount / 100).rounded())
    }

    /// Что положить в приём: у продукта «на штуку» — штуки без граммов.
    private var mealItem: MealItem {
        MealItem(name: food.name, calories: calories, macros: macros,
                 grams: food.isPerUnit ? nil : grams,
                 pieces: food.isPerUnit ? pieces : nil)
    }

    /// Ровно сто граммов: тогда съеденное и цена ста граммов — одно число.
    private var isHundredGrams: Bool { abs(amount - 100) < 0.5 }

    private var macros: Macros {
        basis.macros.portion(grams: amount)
    }

    var body: some View {
        Form {
            // «После этого приёма» — первой: остаток дня виден над всем, пока
            // набирают граммы. Так решил владелец; то же место, что на экране приёма.
            if let impactBase {
                Section {
                    MealImpactCard(impact: MealImpact(base: impactBase,
                                                      thisCalories: calories, thisMacros: macros))
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            // Карточка сжата по высоте намеренно: с поднятой клавиатурой
            // экрану остаётся около половины, и раньше поле веса уезжало под
            // неё — приходилось ждать автоподскролл, чтобы увидеть, что
            // набираешь. Теперь и поле, и кнопки стоят сразу над клавиатурой.
            Section {
                // Название ушло в заголовок экрана: оно и так стоит над
                // карточкой. Цена ста граммов — только когда она отличается
                // от съеденного: на ста граммах это было то же число дважды.
                FoodSummaryCard(
                    calories: calories,
                    densityLine: isHundredGrams ? nil
                        : (food.isPerUnit
                           ? String(localized: "\(food.caloriesPer100g) ккал / шт")
                           : String(localized: "\(basis.calories) ккал / 100 г")),
                    macros: macros,
                    traits: food.traits)
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            }

            // Сухой или готовый: вес в граммах — того, что лежит на весах. Только у
            // продукта, для которого человек сам измерил, сколько из сухого
            // выходит готового.
            if !food.isPerUnit, food.cookedPer100g != nil {
                Section {
                    Picker("Вид", selection: $isCooked) {
                        Text("Сухой").tag(false)
                        Text("Готовый").tag(true)
                    }
                    .pickerStyle(.segmented)
                    // Мельче и без полей: с поднятой клавиатурой экрану места
                    // в обрез, и переключатель во весь рост выталкивал
                    // «после приёма» под кнопки.
                    .controlSize(.small)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .accessibilityIdentifier("cookedState")
                }
            }

            // Порядок: «после приёма», карточка продукта, количество. Карточка
            // продукта — по ней понятно, что выбирают; количество и быстрые
            // порции сразу под ней. С поднятой
            // цифровой клавиатурой места в обрез, поэтому интервалы между
            // блоками короткие (`listSectionSpacing`), а у количества нет
            // заголовка: единица стоит рядом с числом.
            if food.isPerUnit {
                // Штуками, а не граммами: вес у такого продукта неизвестен.
                // Половинками — выпил полшейка, съел полбатончика.
                Section {
                    AmountRow(label: PortionLabel.text(grams: nil, pieces: pieces) ?? "",
                              onMinus: { pieces = max(0.5, pieces - 0.5) },
                              onPlus: { pieces = min(20, pieces + 0.5) })
                        .listRowSeparator(.hidden)
                        .listRowInsets(Self.amountInsets)
                        .accessibilityIdentifier("piecesStepper")
                }
            } else {
                Section {
                    AmountRow(text: $gramsText, focus: $gramsFocused, unit: String(localized: "г"),
                              onMinus: { grams = max(5, grams - 10) },
                              onPlus: { grams = min(2000, grams + 10) })
                        .listRowSeparator(.hidden)
                        .listRowInsets(Self.amountInsets)
                        .onChange(of: gramsText) { _, newValue in
                            // Нули в начале не вводятся: «000» и «05» читаются как
                            // ошибка ввода, а ноль граммов — не порция.
                            let cleaned = AmountText.clean(newValue)
                            if cleaned != newValue { gramsText = cleaned; return }
                            if let value = Double(newValue), value > 0 {
                                grams = min(value, 2000)
                            }
                        }
                        .onChange(of: grams) { _, newValue in
                            // Не по фокусу, а по расхождению: с поднятой клавиатурой
                            // степпер тоже жмут, и строка оставалась со старым числом.
                            // Своё же набранное не перетираем — оно уже совпадает.
                            if Double(gramsText) != newValue {
                                gramsText = "\(Int(newValue))"
                            }
                        }
                    QuickAmounts(options: Self.quickOptions(start: startGrams), current: grams) {
                        grams = $0
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(Self.chipsInsets)
                }
            }

        }
        .glassRow()
        // Чуть плотнее обычного: три карточки подряд, и с клавиатурой места
        // мало, но слипшимися они выглядели тесно.
        .listSectionSpacing(8)
        // Карточка прижата к заголовку: сгруппированный список по умолчанию
        // отступает от навигации на три десятка точек, а здесь над карточкой
        // ничего нет — это был пустой промежуток под названием продукта.
        .contentMargins(.top, 0, for: .scrollContent)
        // Клавиатура над цифровым полем закрывает половину экрана, а кнопки
        // «Готово» у numberPad нет — убрать её можно только смахиванием.
        .scrollDismissesKeyboard(.interactively)
        // Одного scrollDismissesKeyboard мало: он живёт на прокрутке, а здесь
        // содержимое короткое и двигать нечего — смахивание уходило в никуда.
        // Жест ловим сами и не мешаем прокрутке, когда она всё-таки есть.
        .simultaneousGesture(
            DragGesture(minimumDistance: 24).onEnded { drag in
                if drag.translation.height > 40 { gramsFocused = false }
            }
        )
        // Клавиатура сразу: на этот экран приходят ровно за одним — сказать,
        // сколько съел. Ждать ещё одного тапа по полю незачем.
        .modifier(EntryFocus(isPushed: isPushed) {
            // Штуки выбирают степпером, поля с клавиатурой нет.
            if !food.isPerUnit { gramsFocused = true }
        })
        .navigationTitle(food.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbar {
            // Пополнение справочника — редкое действие, поэтому оно иконкой наверху.
            // Внизу под большим пальцем то, ради чего на экран и зашли.
            if !isPushed {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
            // Пополнение справочника не должно закрывать экран: порцию ещё
            // не выбрали, а ради неё сюда и зашли. Кнопка просто исчезает —
            // сохранять второй раз нечего, и это же служит подтверждением.
            if let mealTime {
                ToolbarItem(placement: .topBarTrailing) { MealTimeButton(date: mealTime) }
            }
            if let onSave, !savedToMyFoods {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onSave()
                        savedToMyFoods = true
                    } label: {
                        Image(systemName: "bookmark")
                    }
                    .accessibilityLabel("Сохранить в мои продукты")
                    .accessibilityIdentifier("saveToMyFoods")
                }
            }
        }
        // Панель действий своя, а не ToolbarItem: в тулбаре две кнопки склеиваются
        // в одну капсулу без зазора, и широкая накрывает соседнюю.
        //
        // Фона у панели нет: матовая полоса торчала над содержимым отдельной
        // плашкой. Кнопки заметны сами по себе, а safeAreaInset и без неё не даёт
        // содержимому под ними застревать.
        .safeAreaInset(edge: .bottom) {
            // Кнопки во всю ширину и делят её поровну. Раньше они были по
            // размеру подписи и стояли по центру между распорками: одинокое
            // «Готово» при правке висело маленькой плашкой посреди экрана над
            // клавиатурой и не читалось как главное действие.
            HStack(spacing: 10) {
                // Второй сценарий: не копить приём пищи, а записать продукт сразу.
                if let onAddAndSave {
                    SaveMealButton(mealTime: mealTime?.wrappedValue,
                                   calories: restOfMealCalories + calories,
                                   impact: impactBase.map { MealImpact(base: $0, thisCalories: calories, thisMacros: macros) }) {
                        onAddAndSave(mealItem)
                    }
                }

                Button {
                    // Клавиатуру убираем до ухода: иначе она остаётся поднятой
                    // над вернувшимся списком и накрывает панель «Сохранить».
                    gramsFocused = false
                    // Закрывается экран сам, но через `dismiss` только когда
                    // открыт листом. В стеке за это отвечает тот, кто его
                    // открыл: со строкой поиска в нижнем тулбаре `dismiss`
                    // отсюда уносил весь лист приёма пищи, а не одну порцию.
                    onAdd(mealItem)
                    if !isPushed { dismiss() }
                } label: {
                    MainMealLabel(title: addTitle, calories: mealTime == nil ? nil : calories)
                }
                .buttonStyle(MainActionButtonStyle(fill: dayState.buttonColor))
                .accessibilityIdentifier("addToMeal")
            }
            // Обе кнопки одной высоты — по более высокой подписи.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
    }

    /// Отступы строк количества и быстрых порций: у системных по одиннадцать
    /// точек сверху и снизу у каждой строки, и две строки подряд съедали
    /// высоту, нужную, чтобы три карточки поместились над клавиатурой.
    static let amountInsets = EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16)
    static let chipsInsets = EdgeInsets(top: 6, leading: 16, bottom: 14, trailing: 16)

    /// Быстрые порции: с чего начали (обычная), затем сто, сто пятьдесят и
    /// двести пятьдесят — без повторов, не больше четырёх.
    static func quickOptions(start: Double) -> [Double] {
        var options: [Double] = [start.rounded()]
        for candidate in [100.0, 150, 250, 200, 50] where !options.contains(candidate) {
            options.append(candidate)
            if options.count == 4 { break }
        }
        return options
    }
}

/// Количество: крупное число между «−» и «+».
///
/// Раньше это был системный степпер с мелким полем в строке. Число, ради
/// которого на экран и заходят, стоило набрано кеглем текста; теперь оно
/// главное на экране, а «−» и «+» — под большим пальцем по краям. Поле, как
/// и раньше, редактируется с клавиатуры.
private struct AmountRow: View {
    var text: Binding<String>? = nil
    var focus: FocusState<Bool>.Binding? = nil
    /// Готовая подпись вместо поля — для штук, где поля с клавиатурой нет.
    var label: String? = nil
    var unit: String = ""
    var onMinus: () -> Void
    var onPlus: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            stepButton("minus", label: String(localized: "Меньше"), action: onMinus)
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let text, let focus {
                    // Невидимая копия единицы слева: число стоит по центру
                    // карточки, а единица висит справа от него. Без неё по
                    // центру стояла пара «число и единица», и само число
                    // косило влево, а на глаз — вправо от «−».
                    Text(verbatim: unit)
                        .font(.app(.body))
                        .hidden()
                        .accessibilityHidden(true)
                    // Ширину числу задаёт невидимая копия его цифр, а не само
                    // поле: у `TextField` с `fixedSize` она равна ширине
                    // подсказки, и единица висела в тридцати точках от
                    // последней цифры. Пока поле пусто, ширину задаёт сама
                    // подсказка «Вес»: с шириной нуля она обрезалась до одной
                    // буквы.
                    Text(verbatim: text.wrappedValue.isEmpty ? String(localized: "Вес") : text.wrappedValue)
                        .font(.app(size: 30, weight: .bold))
                        .monospacedDigit()
                        .hidden()
                        .overlay {
                            TextField("Вес", text: text)
                                .keyboardType(.numberPad)
                                .focused(focus)
                                .font(.app(size: 30, weight: .bold))
                                .multilineTextAlignment(.center)
                                .monospacedDigit()
                        }
                    Text(verbatim: unit)
                        .font(.app(.body))
                        .foregroundStyle(.secondary)
                } else if let label {
                    Text(verbatim: label)
                        .font(.app(size: 30, weight: .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            Spacer(minLength: 0)
            stepButton("plus", label: String(localized: "Больше"), action: onPlus)
        }
    }

    private func stepButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.app(size: 18, weight: .bold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 40, height: 40)
                .background(Color.secondary.opacity(0.16), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label))
    }
}

/// Быстрые порции под числом: нажал — граммы подставились.
private struct QuickAmounts: View {
    let options: [Double]
    let current: Double
    let pick: (Double) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.self) { value in
                let selected = abs(current - value) < 0.5
                Button {
                    pick(value)
                } label: {
                    Text(verbatim: "\(Int(value)) \(String(localized: "г"))")
                        .font(.app(.subheadline, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(selected ? Color(.systemBackground) : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(selected ? Color.primary : Color.secondary.opacity(0.16),
                                    in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

#Preview("FoodQuantityView") {
    NavigationStack {
        FoodQuantityView(
            food: FoodItem(name: "Куриная грудка варёная", caloriesPer100g: 165, protein: 31.0, fat: 3.6, carbs: 0.0)
        ) { _ in }
    }
}

/// Подпись главной кнопки: что она делает, а из приёма пищи — ещё и сколько калорий
/// в этой позиции. Цвет кнопки говорит, что станет с нормой.
private struct MainMealLabel: View {
    let title: LocalizedStringKey
    /// nil — экран открыт не из приёма пищи, и говорить о калориях незачем.
    let calories: Int?

    var body: some View {
        Group {
            if let calories {
                Text("\(Text(title))\(Text(verbatim: " · \(calories) \(String(localized: "ккал"))"))")
            } else {
                Text(title)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Подпись «Сохранить»: из приёма пищи — какой приём и под ним его калории.
///
/// Двумя строками: кнопке достаётся половина ширины, и в одну строку название приёма с
/// калориями не помещалось — мельчало и обрывалось на «150…».
private struct SaveMealLabel: View {
    let title: String
    /// nil — экран открыт не из приёма пищи, и это одно слово «Сохранить».
    let amount: String?

    var body: some View {
        VStack(spacing: 0) {
            if let amount {
                Text(verbatim: title)
                    .font(.app(.caption, weight: .semibold))
                    // Длинное название («Enregistrer le petit-déjeuner») переносится.
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
                Text(verbatim: amount)
                    .monospacedDigit()
                    .lineLimit(1)
            } else {
                Text(verbatim: title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// «Сохранить» слева от главной кнопки: записать всё сразу.
///
/// Из приёма пищи говорит, что именно запишется — приём по времени и его калории, — и
/// цветом, что станет с нормой. Всегда тише главной: пока запас есть, серая, а дальше
/// лишь подкрашена тем же цветом, которым главная залита. Две залитые кнопки спорили бы.
/// Вне приёма — просто «Сохранить».
private struct SaveMealButton: View {
    let mealTime: Date?
    let calories: Int
    let impact: MealImpact?
    let action: () -> Void

    private var title: String {
        guard let mealTime else { return String(localized: "Сохранить") }
        return MealPeriod.period(for: mealTime).saveTitle
    }

    private var amount: String? {
        mealTime == nil ? nil : "\(calories) \(String(localized: "ккал"))"
    }

    private var button: some View {
        Button(action: action) {
            SaveMealLabel(title: title, amount: amount)
        }
        .accessibilityIdentifier("addAndSave")
        .accessibilityLabel(amount.map { Text(verbatim: "\(title) · \($0)") } ?? Text("Добавить и сохранить"))
    }

    var body: some View {
        let state = mealTime == nil ? MealImpact.DayState.room : (impact?.dayState ?? .room)
        if state == .room {
            button.buttonStyle(.secondaryAction)
        } else {
            button.buttonStyle(TintedActionButtonStyle(color: state.buttonColor))
        }
    }
}

struct DishQuantityView: View {
    let dish: Dish
    let onAdd: (MealItem) -> Void
    var onAddAndSave: ((MealItem) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var grams: Double
    @State private var gramsText: String
    @FocusState private var gramsFocused: Bool

    var isPushed: Bool = false


    /// Подпись основной кнопки: из приёма пищи блюдо кладут в него, а из
    /// поиска — сразу в дневник.
    private let addTitle: LocalizedStringKey

    /// День и набранный приём — как у продукта.
    private let impactBase: MealImpact.Base?

    private let mealTime: Binding<Date>?
    private let restOfMealCalories: Int

    /// Как у продукта: что станет с нормой.
    private var dayState: MealImpact.DayState {
        guard mealTime != nil, let impactBase else { return .room }
        return MealImpact(base: impactBase, thisCalories: calories, thisMacros: macros).dayState
    }

    /// - Parameter grams: вес, с которым открыть, — у позиции, уже лежащей в приёме.
    init(dish: Dish, grams initialGrams: Double? = nil, addTitle: LocalizedStringKey = "В приём пищи",
         onAddAndSave: ((MealItem) -> Void)? = nil,
         remainingGrams: Double? = nil,
         impactBase: MealImpact.Base? = nil, restOfMealCalories: Int = 0,
         isPushed: Bool = false, mealTime: Binding<Date>? = nil, onAdd: @escaping (MealItem) -> Void) {
        self.restOfMealCalories = restOfMealCalories
        self.mealTime = mealTime
        self.isPushed = isPushed
        self.impactBase = impactBase
        self.dish = dish
        self.addTitle = addTitle
        self.onAddAndSave = onAddAndSave
        self.remainingGrams = remainingGrams
        self.onAdd = onAdd
        // Предлагаем то, что действительно есть.
        //
        // В кастрюле осталось двести грамм, а порция по умолчанию четыреста —
        // подставлять четыреста значит предлагать съесть то, чего нет, и
        // заставлять человека вычитать самому. Если остатка меньше порции,
        // берём остаток: доесть то, что есть, — обычный конец партии.
        let defaultGrams: Double
        if let remainingGrams, remainingGrams > 0, remainingGrams < dish.servingGrams {
            defaultGrams = remainingGrams
        } else {
            defaultGrams = dish.servingGrams
        }
        let start = initialGrams ?? defaultGrams
        _grams = State(initialValue: start)
        _gramsText = State(initialValue: "\(Int(start))")
    }

    /// Сколько этого блюда ещё осталось в партии. nil — партии нет.
    private let remainingGrams: Double?

    private var calories: Int {
        Int((Double(dish.caloriesPer100g) * grams / 100).rounded())
    }

    /// Ровно сто граммов: тогда съеденное и цена ста граммов — одно число.
    private var isHundredGrams: Bool { abs(grams - 100) < 0.5 }

    private var macros: Macros {
        dish.macrosPer100g.portion(grams: grams)
    }

    var body: some View {
        Form {
            // «После этого приёма» — первой: остаток дня виден над всем, пока
            // набирают граммы. Так решил владелец; то же место, что на экране приёма.
            if let impactBase {
                Section {
                    MealImpactCard(impact: MealImpact(base: impactBase,
                                                      thisCalories: calories, thisMacros: macros))
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section {
                // Название — в заголовке экрана, как и у продукта.
                FoodSummaryCard(
                    calories: calories,
                    densityLine: isHundredGrams
                        ? nil
                        : String(localized: "\(dish.caloriesPer100g) ккал / 100 г"),
                    macros: macros,
                    traits: dish.traits)
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            }

            // Порядок и интервалы — как у продукта.
            Section {
                AmountRow(text: $gramsText, focus: $gramsFocused, unit: String(localized: "г"),
                          onMinus: { grams = max(5, grams - 10) },
                          onPlus: { grams = min(5000, grams + 10) })
                    .listRowSeparator(.hidden)
                    .listRowInsets(FoodQuantityView.amountInsets)
                    .onChange(of: gramsText) { _, newValue in
                        let cleaned = AmountText.clean(newValue)
                        if cleaned != newValue { gramsText = cleaned; return }
                        if let value = Double(newValue), value > 0 {
                            grams = min(value, 5000)
                        }
                    }
                    .onChange(of: grams) { _, newValue in
                        // Не по фокусу, а по расхождению: с поднятой клавиатурой
                        // степпер тоже жмут, и строка оставалась со старым числом.
                        // Своё же набранное не перетираем — оно уже совпадает.
                        if Double(gramsText) != newValue {
                            gramsText = "\(Int(newValue))"
                        }
                    }
                QuickAmounts(options: FoodQuantityView.quickOptions(start: dish.servingGrams),
                             current: grams) { grams = $0 }
                    .listRowSeparator(.hidden)
                    .listRowInsets(FoodQuantityView.chipsInsets)
            }


        }
        .glassRow()
        .listSectionSpacing(8)
        // Карточка прижата к заголовку: сгруппированный список по умолчанию
        // отступает от навигации на три десятка точек, а здесь над карточкой
        // ничего нет — это был пустой промежуток под названием продукта.
        .contentMargins(.top, 0, for: .scrollContent)
        // Клавиатура над цифровым полем закрывает половину экрана, а кнопки
        // «Готово» у numberPad нет — убрать её можно только смахиванием.
        .scrollDismissesKeyboard(.interactively)
        // Одного scrollDismissesKeyboard мало: он живёт на прокрутке, а здесь
        // содержимое короткое и двигать нечего — смахивание уходило в никуда.
        // Жест ловим сами и не мешаем прокрутке, когда она всё-таки есть.
        .simultaneousGesture(
            DragGesture(minimumDistance: 24).onEnded { drag in
                if drag.translation.height > 40 { gramsFocused = false }
            }
        )
        // Клавиатура сразу — как на экране порции продукта.
        .modifier(EntryFocus(isPushed: isPushed) { gramsFocused = true })
        .navigationTitle(dish.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbar {
            if !isPushed {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
            if let mealTime {
                ToolbarItem(placement: .topBarTrailing) { MealTimeButton(date: mealTime) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                if let onAddAndSave {
                    SaveMealButton(mealTime: mealTime?.wrappedValue,
                                   calories: restOfMealCalories + calories,
                                   impact: impactBase.map { MealImpact(base: $0, thisCalories: calories, thisMacros: macros) }) {
                        onAddAndSave(MealItem(name: dish.name, calories: calories, macros: macros, grams: grams))
                    }
                }

                Button {
                    gramsFocused = false
                    onAdd(MealItem(name: dish.name, calories: calories, macros: macros, grams: grams))
                    if !isPushed { dismiss() }
                } label: {
                    MainMealLabel(title: addTitle, calories: mealTime == nil ? nil : calories)
                }
                .buttonStyle(MainActionButtonStyle(fill: dayState.buttonColor))
                .accessibilityIdentifier("addToMeal")
            }
            // Обе кнопки одной высоты — по более высокой подписи.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
    }
}

#Preview("DishQuantityView") {
    let dish = Dish(name: "Борщ", ingredients: [
        DishIngredient(foodName: "Картофель варёный", caloriesPer100g: 87, macrosPer100g: Macros(protein: 2, fat: 0.1, carbs: 20), grams: 150),
        DishIngredient(foodName: "Говядина", caloriesPer100g: 250, macrosPer100g: Macros(protein: 26, fat: 15, carbs: 0), grams: 100),
        DishIngredient(foodName: "Капуста белокочанная", caloriesPer100g: 25, macrosPer100g: Macros(protein: 1.3, fat: 0.1, carbs: 6), grams: 100),
    ])
    NavigationStack {
        DishQuantityView(dish: dish) { _ in }
    }
}


/// Набранное количество граммов: только цифры и без нулей в начале.
///
/// «000» не должно набираться вовсе: ноль граммов — не порция, а нули
/// спереди — ошибка ввода. Пустая строка остаётся пустой.
enum AmountText {
    static func clean(_ text: String) -> String {
        let digits = text.filter { $0.isASCII && $0.isNumber }
        return String(digits.drop(while: { $0 == "0" }))
    }
}
