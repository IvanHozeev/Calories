import SwiftUI

/// Матовое стекло вместо плоской серой подложки карточек.
/// Тонкий градиентный кант сверху вниз — то, что отличает «премиальную» вёрстку
/// от прямоугольника с заливкой: он имитирует блик по верхней кромке.
struct GlassCard: ViewModifier {
    var cornerRadius: CGFloat = 16
    @Environment(\.colorScheme) private var colorScheme

    private var strokeColors: [Color] {
        colorScheme == .dark
            ? [.white.opacity(0.18), .white.opacity(0.02)]
            : [.white.opacity(0.90), .black.opacity(0.04)]
    }

    /// Карточка почти не отличается от фона по цвету — отделяет её тень, а не заливка.
    /// Прежние 0.55 белого поверх материала давали серое пятно на сером фоне: границы
    /// читались, но выглядело грязно.
    private var tint: Color {
        colorScheme == .dark ? .white.opacity(0.08) : .white.opacity(0.92)
    }

    func body(content: Content) -> some View {
        // На iOS 26 карточки — то же живое стекло, что плашки плана и макросов
        // на «Сегодня»: один материал на всё приложение, а не белые карточки
        // рядом со стеклом. Ниже — прежняя карточка для ранних систем.
        if #available(iOS 26, *) {
            content.liquidGlass(in: RoundedRectangle(cornerRadius: max(cornerRadius, 18)))
        } else {
            legacy(content)
        }
    }

    private func legacy(_ content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(.ultraThinMaterial)
                    .overlay(RoundedRectangle(cornerRadius: cornerRadius).fill(tint))
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(
                        LinearGradient(colors: strokeColors, startPoint: .top, endPoint: .bottom),
                        lineWidth: 1
                    )
            )
            // Без тени: любая заметная тень на светлом сером фоне читается как подложка,
            // а не как объём, и карточка начинает отличаться от строк списка,
            // у которых тени нет. Разделяют заливка и кант.
    }
}

extension View {
    /// Живое стекло iOS 26 — плашки «Сегодня» и плана. На ранних системах
    /// стекла нет, вместо него полупрозрачная заливка той же формы.
    ///
    /// Одно место на все плашки: план, макросы, шапка плана должны быть
    /// одним материалом, а не тремя похожими.
    ///
    /// `interactive` — только для плашек без кнопки внутри: интерактивное
    /// стекло забирает касание себе, и обёрнутая им кнопка переставала
    /// нажиматься — строка плана не открывала ни план, ни пейволл.
    @ViewBuilder
    func liquidGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            background(Color.secondary.opacity(0.10), in: shape)
        }
    }

    /// Карточка из матового стекла с градиентным кантом.
    func glassCard(cornerRadius: CGFloat = 16) -> some View {
        modifier(GlassCard(cornerRadius: cornerRadius))
    }

}

/// Стеклянная подложка строки списка. Нужна там, где контент — обычные ячейки Form/List,
/// а не самостоятельные карточки: insetGrouped сам скругляет секцию, поэтому заливаем
/// прямоугольником, а не RoundedRectangle.
struct GlassRow: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    private var tint: Color {
        colorScheme == .dark ? .white.opacity(0.08) : .white.opacity(0.92)
    }

    func body(content: Content) -> some View {
        content.listRowBackground(
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Rectangle().fill(tint))
        )
    }
}

extension View {
    /// Строки секции на матовом стекле — как карточки на «Сегодня».
    func glassRow() -> some View {
        modifier(GlassRow())
    }
}


/// Поверхность плитки: системное стекло, а под старыми системами — его
/// рукотворная замена.
///
/// Рецепт — тот же, что у карточек соседнего приложения.
///
/// Системное стекло отсюда однажды уже убирали: на iOS 26 вокруг него есть
/// поле, и шесть плиток, стоящих вплотную, складывали эти поля в
/// прямоугольник на пару тонов темнее фона — в светлой теме его край торчал
/// из-под нижнего ряда. Плоская заливка это чинила, но и стекло убивала:
/// плитки стали просто белыми.
///
/// На iOS 27 поля больше нет, а на 26 оно осталось — это измерено, а не
/// предположено: на снимке экрана фон вокруг плиток на 27 ровный до самой
/// кромки (242), на 26.5 в той же полосе темнее на пять-шесть единиц.
/// Поэтому граница проходит по 27: там системное стекло, ниже — рукотворная
/// замена, которая поля не создаёт никогда.
///
/// Рецепт замены взят у соседнего приложения: там он написан для систем,
/// где `glassEffect` ещё не было, и выглядит почти как стекло.
///
/// Скругление непрерывное и не мельче восемнадцати: на меньшем системное
/// стекло ломает форму.
struct TileSurface: ViewModifier {
    var cornerRadius: CGFloat = 20
    @Environment(\.colorScheme) private var colorScheme

    private var strokeColors: [Color] {
        colorScheme == .dark
            ? [.white.opacity(0.18), .white.opacity(0.02)]
            : [.white.opacity(0.90), .black.opacity(0.04)]
    }

    private var tint: Color {
        colorScheme == .dark ? .white.opacity(0.08) : .white.opacity(0.92)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: max(cornerRadius, 18), style: .continuous)
    }

    func body(content: Content) -> some View {
        if #available(iOS 27, *) {
            // Системное стекло — то же, что у карточек соседнего приложения.
            content.liquidGlass(in: shape)
        } else {
            handMade(content)
        }
    }

    /// Стекло, собранное руками, — для систем до 26: материал, почти
    /// непрозрачная краска поверх и кант в одну точку. Кант градиентный
    /// сверху вниз, потому что свет падает сверху: верхняя кромка почти
    /// белая, нижняя почти исчезает. Объём даёт он, а не тень — любая
    /// заметная тень на светлом сером фоне читается как подложка, и плитки
    /// выглядят наклеенными.
    private func handMade(_ content: Content) -> some View {
        content
            .background {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(shape.fill(tint))
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: strokeColors, startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            }
            .clipShape(shape)
    }
}

/// Как ставить стеклянные плитки в список, чтобы их тень не обрезалась.
///
/// У системного стекла есть тень и кромка за рамкой плитки, а ячейка списка
/// срезает всё, что за её краем: плитки в ячейке вровень с собой получают
/// тень, оборванную ровной линией. Поэтому ячейка шире плиток на `room` с
/// каждой стороны, а поле секции уже на столько же — видимая ширина плиток
/// остаётся как у остальных секций. Отрицательный отступ строки не помогает:
/// ячейка остаётся прежней, сдвигается только вид.
enum GlassListLayout {
    /// Запас по бокам ячейки под кромку и тень стекла, в точках.
    static let room: CGFloat = 12
    /// Боковое поле секций от края экрана. Шестнадцать точек, как у
    /// системных списков. Задаётся секции, а не списку: на уровне списка
    /// поле не доходит до секций, и они стоят с системным отступом.
    static let sectionMargin: CGFloat = 16
}

extension View {
    /// Плитка «Сегодня»: приём, план и четыре макроса.
    func tileSurface(cornerRadius: CGFloat = 20) -> some View {
        modifier(TileSurface(cornerRadius: cornerRadius))
    }

    /// Заголовок секции списка: название, а не подпись.
    ///
    /// Системный заголовок секции — мелкий серый комментарий над ней, а
    /// «Обычно вместе» и «Недавнее» — то, по чему экран и читают. Той же
    /// ступени, что название строки на ступень ниже: полужирный, чёрный, без
    /// верхнего регистра.
    func listSectionTitle() -> some View {
        font(.app(.subheadline, weight: .semibold))
            .foregroundStyle(.primary)
            .textCase(nil)
    }

    /// Строка подсказки на «Сегодня»: одна стеклянная плашка во всю ширину.
    ///
    /// Подсказки приходят от разных расчётов — совет, пост, обзор, копия,
    /// взвешивание, — и у каждой был свой вид: у одной фон цвета значка, у
    /// другой голый текст, у третьей закруглённый прямоугольник другого
    /// радиуса. Плитки под ними давно одной поверхности, и подсказка, стоящая
    /// между кольцом и плитками, должна быть той же породы.
    func hintSurface() -> some View {
        padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .tileSurface(cornerRadius: 18)
    }
}

/// Главная кнопка экрана: чёрная в светлой теме и белая в тёмной.
///
/// Акцент приложения — цвет значков, переключателей и выбранных строк, и он
/// настраивается: от голубого до персикового. Голубой и персиковый на белом
/// читаются хуже чёрного, а кнопка, которую нажимают чаще всего, должна быть
/// самой читаемой вещью на экране. Поэтому она берёт не акцент, а
/// `Palette.brand` с подписью `Palette.onBrand`.
struct MainActionButtonStyle: ButtonStyle {
    /// Заливка. Меняют только там, где цвет что-то сообщает.
    var fill: Color = Palette.brand

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.app(.subheadline, weight: .semibold))
            .foregroundStyle(Palette.onBrand)
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .background(fill, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

extension View {
    /// Плашка главной или второй кнопки как часть подписи.
    ///
    /// Для двух кнопок в одной строке списка: у стиля `ButtonStyle` строка
    /// отдаёт тап обеим, а `.borderless` держит их независимыми. Поэтому там
    /// стиль кнопки системный, а вид — здесь, в подписи.
    func actionPlate(prominent: Bool) -> some View {
        font(.app(.subheadline, weight: .semibold))
            .foregroundStyle(prominent ? Palette.onBrand : Color.primary)
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .background(prominent ? Palette.brand : Color.secondary.opacity(0.16), in: Capsule())
            .contentShape(Capsule())
    }
}

/// Вторая кнопка рядом с главной: серая заливка и обычный текст.
///
/// Нужна там, где действий два и одно из них — «записать сразу» вместо
/// главного «в приём пищи»: оба должны читаться кнопками, но не спорить.
struct SecondaryActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.app(.subheadline, weight: .semibold))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .background(Color.secondary.opacity(0.16), in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

/// Вторая кнопка, которой тоже есть что сообщить: заливка и подпись цветом, но тихо —
/// главная рядом залита им целиком.
struct TintedActionButtonStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.app(.subheadline, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .background(color.opacity(0.16), in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

extension ButtonStyle where Self == MainActionButtonStyle {
    static var mainAction: MainActionButtonStyle { MainActionButtonStyle() }
}

extension ButtonStyle where Self == SecondaryActionButtonStyle {
    static var secondaryAction: SecondaryActionButtonStyle { SecondaryActionButtonStyle() }
}

/// Цветная бусина под стеклом: кружок выбора цвета.
///
/// Цвет лежит под материалом, а не вместо него: сквозь матовое стекло он
/// остаётся узнаваемым, но перестаёт быть плоской наклейкой. Объём даёт кант —
/// градиентный сверху вниз, потому что свет падает сверху, — и блик по верхней
/// дуге; тени здесь нет, шесть теней подряд на светлой строке читались бы как
/// грязь.
///
/// Рукотворное стекло, а не системное, и это не экономия. У `glassEffect` на
/// iOS 26 есть поле вокруг фигуры — это измерено на плитках «Сегодня», где
/// шесть штук вплотную складывали свои поля в заметный прямоугольник. Здесь
/// кружки стоят в десяти точках друг от друга, то есть ещё теснее, и поля
/// слились бы в сплошную полосу под всей лентой.
struct GlassBead: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    private var strokeColors: [Color] {
        colorScheme == .dark
            ? [.white.opacity(0.45), .white.opacity(0.05)]
            : [.white.opacity(0.95), .black.opacity(0.08)]
    }

    func body(content: Content) -> some View {
        content
            // Материал поверх цвета — это и есть стекло: цвет виден, но уже
            // не как заливка.
            .overlay { Circle().fill(.ultraThinMaterial).opacity(0.28) }
            // Блик: короткая дуга по верхней кромке, а не круглое пятно —
            // пятно посреди бусины читается как дырка.
            .overlay {
                Circle()
                    .trim(from: 0.58, to: 0.92)
                    .stroke(Color.white.opacity(colorScheme == .dark ? 0.35 : 0.75),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .blur(radius: 0.8)
                    .padding(2.5)
            }
            .overlay {
                Circle().strokeBorder(
                    LinearGradient(colors: strokeColors, startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            }
            .clipShape(Circle())
    }
}

extension View {
    /// Кружок цвета под стеклом.
    func glassBead() -> some View { modifier(GlassBead()) }
}

/// Вдавленность: канавка, прорезанная в поверхности карточки.
///
/// Приём один на кольцо, полосу и всё остальное, что показывает прогресс, поэтому
/// цвета живут здесь, а не расползаются по компонентам.
///
/// Физика простая, её стоит держать в голове при правке чисел: свет падает
/// сверху. Верхняя стенка канавки бросает тень внутрь и вниз, нижняя — ловит
/// свет. Две встречные внутренние тени и дают глубину; одна, без ответной
/// подсветки, читается не как углубление, а как грязное пятно.
///
/// Тени именно `.shadow(.inner(…))`, а не собранные руками из размытых копий
/// контура. Руками выходит быстрее и заманчивее, но смещение там глобальное:
/// на верхе и низе кольца полоса горизонтальна и всё работает, а на боках она
/// вертикальна — тень едет вдоль канавки, и кольцо превращается в лежащую
/// поверх трубку. Внутренняя тень считается от границы самой фигуры, поэтому
/// на кольце, капсуле и любой другой форме ведёт себя одинаково правильно.
/// Пустая канавка как стиль заливки.
///
/// Отдельный тип, а не функция от `ColorScheme`, чтобы на месте вызова не
/// заводить `@Environment`. Экраны вроде «Плана» и «Активности» большие, и
/// каждое лишнее хранимое свойство там — это риск получить от компилятора
/// «unable to type-check in reasonable time» на ровном месте. `resolve(in:)`
/// сам достаёт тему из окружения в момент отрисовки.
struct ChannelStyle: ShapeStyle {
    var thickness: CGFloat = 9

    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        Engraving.channel(for: environment.colorScheme, thickness: thickness)
    }
}

extension ShapeStyle where Self == ChannelStyle {
    /// Канавка: пустая часть любой полосы или кольца прогресса.
    static func channel(thickness: CGFloat = 9) -> ChannelStyle {
        ChannelStyle(thickness: thickness)
    }
}

enum Engraving {
    /// Пустая канавка: дно плюс стенки.
    ///
    /// В светлой теме дно темнее поверхности — так и выглядит углубление.
    /// В тёмной наоборот, светлее: фон там чёрный, темнее уже некуда, и дно,
    /// затемнённое ещё раз, просто исчезло бы. А канавку надо видеть целиком —
    /// по ней читается, сколько ещё осталось до цели.
    static func channel(for scheme: ColorScheme, thickness: CGFloat = 9) -> AnyShapeStyle {
        let floor: Color = scheme == .dark ? .white.opacity(0.08) : .black.opacity(0.12)
        let depth: Color = scheme == .dark ? .black.opacity(0.9) : .black.opacity(0.5)
        let light: Color = scheme == .dark ? .white.opacity(0.26) : .white.opacity(1)
        // Тени привязаны к толщине канавки, а не заданы числами: на кольце в 9
        // пунктов и на полосе в 4 одни и те же 3 пункта размытия дают совершенно
        // разное — во втором случае тень съедает канавку целиком.
        let wall = thickness / 3
        return AnyShapeStyle(
            floor
                .shadow(.inner(color: depth, radius: wall, x: 0, y: wall))
                .shadow(.inner(color: light, radius: wall * 0.7, x: 0, y: -wall * 0.7))
        )
    }

}

/// Линейный прогресс в той же канавке, что кольцо и полосы.
///
/// Свой стиль, а не `.tint` поверх системного: системная полоса рисует трек
/// собственной заливкой, вклиниться в неё нечем. Цвет идёт параметром, потому
/// что внутри стиля системный tint не прочитать.
struct EngravedProgressViewStyle: ProgressViewStyle {
    let color: Color
    var thickness: CGFloat = 4

    func makeBody(configuration: Configuration) -> some View {
        Bar(value: configuration.fractionCompleted ?? 0, color: color, thickness: thickness)
    }

    private struct Bar: View {
        let value: Double
        let color: Color
        let thickness: CGFloat

        var body: some View {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    // Плоская дорожка тем же цветом, приглушённым, — как полоски
                    // макросов на «Сегодня». Канавка со свечением осталась
                    // только у кольца.
                    Capsule()
                        .fill(color.opacity(0.18))
                    Capsule()
                        .fill(color)
                        // Ноль остаётся нулём: полоски-огрызка на пустом прогрессе
                        // быть не должно, иначе «ещё не начато» выглядит как «чуть-чуть».
                        .frame(width: max(0, geometry.size.width * min(max(value, 0), 1)))
                }
            }
            .frame(height: thickness)
        }
    }
}

extension ProgressViewStyle where Self == EngravedProgressViewStyle {
    static func engraved(_ color: Color, thickness: CGFloat = 4) -> EngravedProgressViewStyle {
        EngravedProgressViewStyle(color: color, thickness: thickness)
    }
}

/// Цвет пламени по длине серии. Пороги были продублированы в бейдже тулбара
/// и в hero-карточке «Активности» — при правке одного места они разъезжались.
enum StreakStyle {
    static func color(for streak: Int) -> Color {
        if streak >= 100 { return Color(red: 1, green: 0.75, blue: 0) }
        if streak >= 30 { return .red }
        if streak >= 7 { return .orange }
        return streak > 0 ? .orange : .secondary
    }
}

/// Цвет категории процента жира. Общий для экрана профиля и экрана замеров.
enum BodyFatStyle {
    static func color(for category: String) -> Color {
        switch category {
        case "Атлетический", "Фитнес": return .green
        case "Норма": return .yellow
        default: return .red
        }
    }
}

/// Цвет акцента приложения — на выбор в настройках.
///
/// Сначала вкладки подсвечивались каждая своим макросом, но низ экрана от
/// этого мельтешил. Цвет теперь один на всё приложение, и его выбирает человек.
enum AppAccent: String, CaseIterable, Identifiable {
    /// Цвет ведёт к тому, что ещё не закрыто.
    ///
    /// Порядок не произвольный: белок решает, уходит жир или мышцы, поэтому он
    /// первый; жир — про гормоны, у него есть нижняя граница, поэтому второй;
    /// углеводы закрывают остаток нормы и терпят. Пока белок недобран, всё
    /// приложение синее; закрыл — стало оранжевым, значит очередь жира.
    /// Закрыто всё — цвет калорий, и это тоже сообщение: день собран.
    case focus
    case system, kcal, protein, fat, carbs

    /// Ключ читают и там, где главного актора нет: виджет собирает цвет в
    /// фоновом проходе, не заходя в интерфейс. Константе изоляция не нужна —
    /// это строка, а не состояние.
    nonisolated static let defaultsKey = "app_accent"

    var id: String { rawValue }

    /// Макросы в том порядке, в каком их закрывают.
    static let focusOrder: [MacroKind] = [.protein, .fat, .carbs]

    /// Выбранный цвет. Читается напрямую там, где своего окружения нет:
    /// кольцо шагов и графики красятся им же, а не системным синим.
    static var current: AppAccent {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(AppAccent.init(rawValue:)) ?? .system
    }

    var color: Color {
        switch self {
        // Без контекста ведущий макрос неизвестен — показываем цвет калорий.
        // Контекст есть у `color(focus:)`, и все экраны зовут именно его.
        case .focus:   return ProgressRing.kcalColors[0]
        case .system:  return Palette.tint
        case .kcal:    return ProgressRing.kcalColors[0]
        case .protein: return MacroKind.protein.color
        case .fat:     return MacroKind.fat.color
        case .carbs:   return MacroKind.carbs.color
        }
    }

    /// Ведущий макрос, как его посчитал дневник.
    ///
    /// Экранам без стора — кольцу шагов, графикам — ходить за ним в дневник
    /// незачем: `CalorieStore` кладёт ответ в настройки на каждой перестройке.
    static var storedFocusMacro: MacroKind? {
        UserDefaults.standard.string(forKey: "focus_macro").flatMap(MacroKind.init(rawValue:))
    }

    /// Цвет с оглядкой на то, какой макрос сегодня ведущий.
    func color(focus: MacroKind?) -> Color {
        guard self == .focus else { return color }
        guard let focus else { return ProgressRing.kcalColors[0] }
        return focus.color
    }

    var title: String {
        switch self {
        case .focus:   return String(localized: "По макросу")
        case .system:  return String(localized: "Системный")
        case .kcal:    return String(localized: "Калории")
        case .protein: return String(localized: "Белки")
        case .fat:     return String(localized: "Жиры")
        case .carbs:   return String(localized: "Углеводы")
        }
    }
}
