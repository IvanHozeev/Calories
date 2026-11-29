# Круиз-контроль («Интуитивное питание») — план реализации

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Платный режим на поддержании: еда не записывается, пока вес держится в коридоре ±1,5 кг; иначе подсчёт включается сам.

**Architecture:** Правила живут чистыми функциями в `CruiseMode.swift` и ничего не знают о хранилище. `CalorieStore` держит состояние режима в `UserDefaults`, проверяет предохранитель на каждой перестройке кэшей и убирает дни режима из расчётов по дневнику. Экраны, уведомления и виджеты читают готовую сводку.

**Tech Stack:** Swift, SwiftUI, SwiftData (модель не меняется), Swift Testing, XCUITest, WidgetKit; iOS 26.0.

**Spec:** [Docs/cruise-control-design-2026-11-29.md](cruise-control-design-2026-11-29.md). Макет: https://claude.ai/artifact/8EsUC7kfCi5JvYrrLPET5u

## Global Constraints

- Коридор `1.5` кг, строго **больше**; окно `14` дней (D−13…D); минимум `4` дня с весом; тишина `7` дней.
- Вес дня — первое взвешивание дня; дни поста не считаются.
- Режим только с Premium и только на поддержании, не раньше `PhaseAdvice.minimumRestWeeks` (2 недели).
- Модель SwiftData не меняется. Состояние — `UserDefaults`, ключ `cruise_state`, и резервная копия.
- Тексты берутся из раздела «Тексты» спецификации дословно; обращение на «ты», без родовых форм; слова «опора» на экране нет.
- Русский — исходный язык; ключи в `Calories/Localizable.xcstrings` на всех языках `en es pt fr de ar he`, файл правится как текст с сохранением порядка ключей.
- Файлы в `Calories/`, `Shared/`, тестовых папках попадают в проект сами (синхронизируемые группы).
- Пока идёт прогон тестов, симулятор и исходники не трогать.
- Коммиты локальные, сообщение по-английски в повелительном наклонении с причиной и числом тестов, в конце `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`. **Не пушить.**

Команда тестов (дальше `TEST <фильтр>`):

```bash
xcodebuild -scheme Calories -destination 'platform=iOS Simulator,id=D1732E4A-D75E-41A2-9CBA-4E31EEFD35C5' \
  -derivedDataPath /tmp/calories-ui-onb test -only-testing:<фильтр> 2>&1 \
  | grep -E "✘ Test |XCTAssert|error:|Test run with|Executed|TEST (SUCCEEDED|FAILED)" | sort -u
```

## Review Focus

1. Premium из пары с GymLogger при запуске ещё не прочитан: режим не должен выключаться «из-за подписки» (тест в задаче 2).
2. Предохранитель срабатывает, пока открыт лист взвешивания: сообщение обязано появиться после его закрытия (UI-тест в задаче 4).
3. Приложение не открывали два месяца: одно сообщение, один закрытый период, серия не порвана днями режима (тест в задаче 2).
4. Восстановление из старой копии, пока режим включён: режим выключен, напоминания вернулись (тесты в задачах 2 и 6).
5. Арабский и иврит: низ коридора остаётся слева, кольцо не зеркалится (проверка в задаче 8).

## Два расхождения со спецификацией, о которых знает владелец

- Приложение сегодня **не снимает** Premium, когда подписка в App Store кончилась (`CalorieCounterApp.applyEntitlements` только включает). Правило «кончилась подписка» сработает для пары с GymLogger и отладочного переключателя. Менять поведение покупок — отдельная задача.
- «День режима не участвует в расчётах» понимается как расчёты нормы, прогресса и разборов. Подсказки поиска («Недавнее», «Как обычно», пары) берут и такие записи.

## Файлы

| Файл | Что в нём |
|---|---|
| `Calories/Model/CruiseMode.swift` (новый) | состояние и чистые правила |
| `Calories/Model/CalorieStore+Cruise.swift` (новый) | включение, проверка, сводка, дни режима |
| `Shared/CruiseRing.swift` (новый) | кольцо-коридор, общее с виджетом |
| `Calories/View/Components/CruiseToday.swift` (новый) | «Сегодня» в режиме |
| `Calories/View/Components/CruiseRow.swift` (новый) | строка профиля и лист условия |
| `Calories/View/CruiseExitSheet.swift` (новый) | сообщение о возврате |
| `Calories/Model/CruiseNotifications.swift` (новый) | уведомления о нехватке веса |
| `Shared/CruiseSnapshot.swift` (новый) | то, что видит виджет |

---

### Task 0: Чистое дерево

В дереве три незакоммиченные правки (шаги слева, карточка веса, кнопка «Сохранить»). Они не про этот режим.

- [ ] Спросить владельца, коммитить ли их; после «да» — полный прогон (`xcodebuild … test`, без фильтра), ожидается `TEST SUCCEEDED`, затем отдельный коммит. Документы из `Docs/cruise-control-*` — своим коммитом.

---

### Task 1: Правила режима

**Files:** Create `Calories/Model/CruiseMode.swift`; Test `CaloriesTests/CruiseRulesTests.swift`.

**Interfaces — Produces:**

```swift
enum CruiseExitReason: String, Codable, Equatable { case drift, noWeighIns, goalChanged, subscription }

struct CruiseState: Codable, Equatable {
    struct Period: Codable, Equatable { let start: Date; var end: Date? }        // начала суток
    struct Anchor: Codable, Equatable { let weightKg: Double; let maintenanceStart: Date? }
    struct Exit: Codable, Equatable { let reason: CruiseExitReason; let deltaKg: Double?; let date: Date }
    var periods: [Period] = []
    var anchor: Anchor? = nil
    var pendingExit: Exit? = nil
    var isActive: Bool                       // у последнего периода нет конца
    var activeSince: Date?
    func contains(_ day: Date, today: Date, calendar: Calendar) -> Bool
    static let key = "cruise_state"
    static func load(from defaults: UserDefaults) -> CruiseState   // нет ключа — пустое
    func save(to defaults: UserDefaults)
}

enum CruiseBlocker: Equatable {
    case needsPremium, notMaintenance, tooEarly(until: Date), fewWeighIns(Int), outsideCorridor(low: Double, high: Double)
}

enum CruiseDirection: Equatable { case above(Double), below(Double), atStart }

enum CruiseRules {
    static let corridorKg = 1.5, windowDays = 14, minimumDays = 4, silenceDays = 7
    static func dailyWeights(_ weighIns: [(date: Date, kg: Double)], excluding fastDays: Set<Date>, calendar: Calendar) -> [Date: Double]
    static func window(_ daily: [Date: Double], on day: Date, calendar: Calendar) -> [Double]
    static func median(_ values: [Double]) -> Double?
    static func isDrift(median: Double, anchor: Double) -> Bool        // > 1.5 + 1e-9
    static func silenceStart(_ daily: [Date: Double], on day: Date, since start: Date, calendar: Calendar) -> Date?
    static func silenceForecast(_ daily: [Date: Double], from day: Date, calendar: Calendar) -> Date
    static func exit(daily: [Date: Double], anchor: Double, since start: Date, today: Date, calendar: Calendar) -> CruiseExitReason?
    static func blocker(isPremium: Bool, intent: PlanIntent, isDietBreak: Bool, maintenanceStart: Date?,
                        daily: [Date: Double], anchor: Double?, today: Date, calendar: Calendar) -> CruiseBlocker?
    static func position(kg: Double, anchor: Double) -> Double         // 0…1 по дуге
    static func direction(kg: Double, anchor: Double) -> CruiseDirection  // округление до 0,1
}
```

`blocker` проверяет по порядку: Premium → поддержание → 2 недели → число дней с весом → коридор. `silenceStart` идёт назад от `day` до `start`, пока в окне меньше 4 дней. `silenceForecast` — первый день, начиная с `day`, когда в окне станет меньше 4, если больше не взвешиваться.

- [ ] **Step 1: Тесты** (номера — строки приёмки спецификации)

```swift
import Testing
import Foundation
@testable import Calories

@Suite struct CruiseRulesTests {
    private let calendar = Calendar.current
    /// День с номером из спецификации: day(1) — первое число отсчёта.
    private func day(_ n: Int) -> Date {
        calendar.date(byAdding: .day, value: n - 1,
                      to: calendar.date(from: DateComponents(year: 2027, month: 3, day: 1))!)!
    }
    private func daily(_ pairs: [(Int, Double)]) -> [Date: Double] {
        Dictionary(uniqueKeysWithValues: pairs.map { (day($0.0), $0.1) })
    }
    private func exit(_ weights: [(Int, Double)], on n: Int, since: Int = 14) -> CruiseExitReason? {
        CruiseRules.exit(daily: daily(weights), anchor: 80, since: day(since), today: day(n), calendar: calendar)
    }

    @Test func anchorIsTheWindowMedian() {                       // 1
        #expect(abs(CruiseRules.median([80.0, 80.4, 79.8, 80.2])! - 80.1) < 0.001)
    }
    @Test func corridorEdges() {                                  // 2, 3, 4, 5
        func run(_ w: [Double]) -> CruiseExitReason? {
            exit(Array(zip([11, 12, 13, 14], w)), on: 14)
        }
        #expect(run([81.4, 81.6, 81.5, 81.5]) == nil)
        #expect(run([81.5, 81.7, 81.6, 81.6]) == .drift)
        #expect(run([78.3, 78.4, 78.5, 78.4]) == .drift)
        #expect(run([80.0, 80.1, 83.0, 79.9]) == nil)
    }
    @Test func firstWeighInOfTheDayCounts() {                     // 6
        let morning = day(1).addingTimeInterval(7 * 3600)
        let evening = day(1).addingTimeInterval(21 * 3600)
        let result = CruiseRules.dailyWeights([(evening, 82.5), (morning, 80.0)], excluding: [], calendar: calendar)
        #expect(result == [day(1): 80.0])
    }
    @Test func fastDaysDoNotCount() {                             // 18
        let weighIns = (1...4).map { (date: day($0), kg: 80.0) }
        let result = CruiseRules.dailyWeights(weighIns, excluding: [day(2)], calendar: calendar)
        #expect(result.count == 3)
    }
    @Test func threeDaysNeverJudgeWeight() {                      // 7
        #expect(exit([(12, 83), (13, 83), (14, 83)], on: 14) == nil)
        #expect(CruiseRules.silenceStart(daily([(12, 83), (13, 83), (14, 83)]),
                                         on: day(14), since: day(14), calendar: calendar) == day(14))
    }
    @Test func silenceTurnsTheModeOffAfterSevenDays() {           // 8, 9
        let base = [(1, 80.0), (4, 80.0), (8, 80.0), (11, 80.0)]
        #expect(CruiseRules.silenceStart(daily(base), on: day(15), since: day(14), calendar: calendar) == day(15))
        #expect(exit(base, on: 21) == nil)
        #expect(exit(base, on: 22) == .noWeighIns)
        #expect(exit(base + [(18, 80)], on: 22) == .noWeighIns)
    }
    @Test func twoMoreWeighInsRestartTheCount() {                 // 10
        let w = [(1, 80.0), (4, 80.0), (8, 80.0), (11, 80.0), (18, 80.0), (19, 80.0)]
        #expect(exit(w, on: 22) == nil)
        #expect(CruiseRules.silenceStart(daily(w), on: day(22), since: day(14), calendar: calendar) == day(22))
    }
    @Test func forecastNamesTheFirstQuietDay() {
        let w = daily([(1, 80), (4, 80), (8, 80), (11, 80)])
        #expect(CruiseRules.silenceForecast(w, from: day(14), calendar: calendar) == day(15))
    }

    private func blocker(intent: PlanIntent = .maintenance, isDietBreak: Bool = false, premium: Bool = true,
                         since: Int = -20, weights: [Double] = [80, 80, 80, 80], anchor: Double? = nil) -> CruiseBlocker? {
        CruiseRules.blocker(isPremium: premium, intent: intent, isDietBreak: isDietBreak,
                            maintenanceStart: day(since),
                            daily: daily(Array(zip([11, 12, 13, 14], weights))),
                            anchor: anchor, today: day(14), calendar: calendar)
    }
    @Test func anchorKeepsTheCorridor() {                         // 14, 15
        #expect(blocker(weights: [81.7, 81.7, 81.7, 81.7], anchor: 80) == .outsideCorridor(low: 78.5, high: 81.5))
        #expect(blocker(weights: [81.5, 81.5, 81.5, 81.5], anchor: 80) == nil)
    }
    @Test func blockersInOrder() {                                // 16
        #expect(blocker(premium: false) == .needsPremium)
        #expect(blocker(intent: .cut) == .notMaintenance)
        #expect(blocker(isDietBreak: true) == .notMaintenance)
        #expect(blocker(since: 4) == .tooEarly(until: day(18)))   // 10 дней поддержания
        #expect(blocker(weights: [80, 80]) == .fewWeighIns(2))
        #expect(blocker() == nil)
    }
    @Test func ringPositionAndDirection() {
        #expect(abs(CruiseRules.position(kg: 82.6, anchor: 82.4) - 17.0 / 30) < 0.001)
        #expect(CruiseRules.position(kg: 85, anchor: 82.4) == 1)
        #expect(CruiseRules.position(kg: 79, anchor: 82.4) == 0)
        #expect(CruiseRules.direction(kg: 82.62, anchor: 82.4) == .above(0.2))
        #expect(CruiseRules.direction(kg: 82.36, anchor: 82.4) == .atStart)
        #expect(CruiseRules.direction(kg: 82.1, anchor: 82.4) == .below(0.3))
    }
}
```

- [ ] **Step 2:** `TEST CaloriesTests/CruiseRulesTests` — ожидается ошибка компиляции «cannot find 'CruiseRules'».
- [ ] **Step 3:** Написать `CruiseMode.swift` по интерфейсу.
- [ ] **Step 4:** Тот же прогон — `TEST SUCCEEDED`.
- [ ] **Step 5:** Коммит `Add the rules of the cruise mode`.

---

### Task 2: Состояние в хранилище и резервная копия

**Files:** Create `Calories/Model/CalorieStore+Cruise.swift`; Modify `CalorieStore.swift` (свойство, `init`, `restore(from:)`, `hasPurchasedPremium.didSet`, `refreshSharedEntitlements`), `CalorieStore+Caches.swift` (`rebuildCaches`), `DataExport.swift`; Test `CaloriesTests/CruiseStoreTests.swift`.

**Interfaces:**
- Consumes: всё из задачи 1.
- Produces:

```swift
// CalorieStore.swift — хранимое свойство; didSet пишет cruise.save(to: defaults)
var cruise: CruiseState
// CalorieStore+Cruise.swift
var isCruising: Bool
func isCruiseDay(_ date: Date) -> Bool
func diaryEntries(on date: Date) -> [FoodEntry]        // [] в день режима
func cruiseBlocker(now: Date = Date()) -> CruiseBlocker?
@discardableResult func startCruise(now: Date = Date()) -> Bool
func stopCruise(now: Date = Date())                    // руками, без сообщения
func evaluateCruise(now: Date = Date(), checksSubscription: Bool = false)
func acknowledgeCruiseExit()
func cruiseMaintenanceStart(on date: Date) -> Date?    // старт фазы плана, без плана — maintenanceSince
var cruiseSummary: CruiseSummary? { get }
struct CruiseSummary: Equatable {
    let anchorKg: Double, shownKg: Double
    let lastWeighIn: Date?      // не nil, когда дней с весом меньше 4
    let daysCount: Int
    let silenceExit: Date?
    let since: Date
}
// DataExport.swift
var cruise: CruiseState? = nil   // в CaloriesBackup
```

`rebuildCaches()` зовёт `evaluateCruise()` сразу после `rebuildLookups` (ему нужны `fastDates`), без проверки подписки: при запуске права пары ещё не прочитаны. Подписка проверяется в конце `refreshSharedEntitlements()` и в `hasPurchasedPremium.didSet` при `false`. Если после этой проверки режим выключился, пересобрать кэши.

Смена цели (`planIntent` не `.maintenance` или диет-брейк) выключает режим и стирает опору. Другой `cruiseMaintenanceStart` стирает опору только у выключенного режима. `restore(from:)` присваивает `cruise = backup.cruise ?? CruiseState()` **до** `refresh()`.

- [ ] **Step 1: Тесты** — даты относительно сегодняшнего дня, потому что `rebuildCaches` проверяет по настоящему «сейчас».

```swift
@MainActor
@Suite(.serialized)
struct CruiseStoreTests {
    private let container: ModelContainer
    private let defaults = TestDefaults.make()
    private let store: CalorieStore
    private let calendar = Calendar.current

    init() throws {
        container = try ModelContainer(
            for: FoodEntry.self, FoodItem.self, WeightEntry.self, GoalRecord.self, Dish.self,
            BodyMeasurement.self, FastDay.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        store = CalorieStore(context: container.mainContext, defaults: defaults, groupDefaults: nil)
        store.isPremium = true
    }
    private func ago(_ days: Int) -> Date {
        calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: Date()))!.addingTimeInterval(8 * 3600)
    }
    private func weigh(_ kg: Double, _ days: [Int]) { for d in days { store.addWeight(kg, date: ago(d)) } }
    private func start() { weigh(80, [20, 9, 6, 3, 0]); #expect(store.startCruise()) }

    @Test func startingRemembersTheMedian() {
        start()
        #expect(store.isCruising)
        #expect(store.cruise.anchor?.weightKg == 80)
    }
    @Test func driftTurnsItOffWithAMessage() {
        start()
        weigh(84, [2, 1]); #expect(store.isCruising)              // медиана ещё 80
        store.addWeight(84, date: ago(5)); store.addWeight(84, date: ago(4))
        #expect(!store.isCruising)
        #expect(store.cruise.pendingExit?.reason == .drift)
        #expect(store.cruise.anchor?.weightKg == 80)              // опора осталась
        #expect(store.cruiseBlocker() == .outsideCorridor(low: 78.5, high: 81.5))
    }
    @Test func offAndOnTheSameDayLeavesNoPeriod() {               // 19
        start(); store.stopCruise()
        #expect(store.cruise.periods.isEmpty)
        #expect(!store.isCruiseDay(Date()))
        #expect(store.cruise.pendingExit == nil)
        #expect(store.cruise.anchor != nil)
    }
    @Test func aPlanOfCutEndsItAndForgetsTheAnchor() {
        start()
        store.startPlan(Plan(startDate: Date(), startWeightKg: 80,
                             phases: [PlanPhase(intent: .cut, durationWeeks: 8, weeklyRatePercent: 0.5)]))
        #expect(!store.isCruising)
        #expect(store.cruise.pendingExit?.reason == .goalChanged)
        #expect(store.cruise.anchor == nil)
    }
    @Test func longAbsenceGivesOneExit() {
        start()
        let later = calendar.date(byAdding: .day, value: 60, to: Date())!
        store.evaluateCruise(now: later); store.evaluateCruise(now: later)
        #expect(store.cruise.periods.count == 1)
        #expect(store.cruise.pendingExit?.reason == .noWeighIns)
    }
    @Test func bundlePremiumIsReadBeforeJudgingSubscription() {
        let group = TestDefaults.make()
        group.set(true, forKey: "gym_is_bundle")
        let own = TestDefaults.make()                     // своей покупки нет
        let first = CalorieStore(context: container.mainContext, defaults: own, groupDefaults: group)
        first.refreshSharedEntitlements()
        for d in [20, 9, 6, 3, 0] { first.addWeight(80, date: ago(d)) }
        #expect(first.startCruise())

        let second = CalorieStore(context: container.mainContext, defaults: own, groupDefaults: group)
        #expect(second.isCruising)                        // права ещё не прочитаны
        second.refreshSharedEntitlements()
        #expect(second.isCruising)
        group.set(false, forKey: "gym_is_bundle")
        second.refreshSharedEntitlements()
        #expect(second.cruise.pendingExit?.reason == .subscription)
    }
    @Test func backupKeepsTheMode() {                             // 17
        start()
        let backup = store.makeBackup()
        store.stopCruise()
        store.restore(from: backup)
        #expect(store.cruise == backup.cruise)
    }
    @Test func oldBackupMeansNoMode() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(store.makeBackup())) as! [String: Any]
        json.removeValue(forKey: "cruise")
        let old = try JSONDecoder().decode(CaloriesBackup.self, from: JSONSerialization.data(withJSONObject: json))
        start()
        store.restore(from: old)
        #expect(!store.isCruising)
    }
}
```

- [ ] **Step 2:** `TEST CaloriesTests/CruiseStoreTests` — не компилируется.
- [ ] **Step 3:** Реализовать.
- [ ] **Step 4:** `TEST CaloriesTests/CruiseStoreTests` и `TEST CaloriesTests` — `TEST SUCCEEDED`.
- [ ] **Step 5:** Коммит `Keep the cruise mode in the store and the backup`.

---

### Task 3: Дни режима вне расчётов

**Files:** Modify `CalorieStore+Goals.swift`, `CalorieStore+Expenditure.swift`, `CalorieStore+WeightExplainer.swift`, `CalorieStore+Micronutrients.swift`, `CalorieStore.swift` (разбор хвоста сушки), `View/Components/WeekStrip.swift`, `Model/Diary.swift`; Test `CaloriesTests/CruiseCalculationsTests.swift`.

**Interfaces:**
- Consumes: `isCruiseDay(_:)`, `diaryEntries(on:)`, `cruise`.
- Produces: `DayMark.isCruise: Bool = false`, `DaySummary.isCruise: Bool = false`.

Что меняется (всё, что читает дневник для вывода о человеке):

| Место | Правило |
|---|---|
| `computeStreak`, `computeProteinStreak` | день режима пропускается: не растит и не рвёт, в том числе в «лучшей» серии |
| `computeAdaptiveTDEE` | в режиме `nil` (сохранённый расход замирает) |
| `adaptiveDays` | только дни позже конца последнего периода |
| `adaptedGoal(for:)`, банк | день режима не входит ни в норму, ни в съеденное |
| `adherenceDays`, `weekReviewInput` | `diaryEntries(on:)` |
| `stallInput`, `intakeSummary`, `averageGoalGap`, хвост сушки | `!isCruiseDay` |
| объяснитель веса (`carbs`, `lateHours`, `sodium`) | у дня режима значений нет |
| `goalHistory`, `macroWeek`, сводки дней | `isCruise = true`, `hasEntries` для оценки — `false` |
| `micronutrients(on:)`, `summary(for:)`, поиск, «Как обычно» | не меняются: это показ |

- [ ] **Step 1: Тесты**

```swift
// init и ago(_:) — как в CruiseStoreTests. Период задаётся напрямую:
private func cruise(from: Int, to: Int) {
    store.cruise.periods = [.init(start: calendar.startOfDay(for: ago(from)), end: calendar.startOfDay(for: ago(to)))]
    store.rebuildCaches()
}
private func eat(_ kcal: Int, _ day: Int) {
    store.add(name: "Еда", calories: kcal, macros: .zero, grams: 300, date: ago(day))
}

@Test func streakCrossesTheCruise() {                    // 11
    for d in 16...20 { eat(1800, d) }
    eat(1800, 0)
    cruise(from: 15, to: 1)
    #expect(store.streak == 6)
    #expect(store.bestStreak == 6)
    #expect(store.loggingStreak == 6)
}
@Test func calorieBankSkipsCruiseDays() {                // 12
    let today = calendar.startOfDay(for: Date())
    let back = (calendar.component(.weekday, from: today) - calendar.firstWeekday + 7) % 7
    let weekStart = calendar.date(byAdding: .day, value: -back - 7, to: today)!
    func at(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: weekStart)! }
    store.add(name: "Еда", calories: 300, macros: .zero, grams: 100, date: at(0).addingTimeInterval(43_200))
    store.cruise.periods = [.init(start: at(0), end: at(2))]
    store.rebuildCaches()
    #expect(store.adaptedGoal(for: at(3)) == store.effectiveGoal(for: at(3)))
}
@Test func expenditureFreezes() {                        // 13
    for d in 1...14 { eat(2500, d) }
    weigh(80, [20, 12, 9, 6, 3, 0]); #expect(store.startCruise())
    let frozen = store.smoothedTDEE
    #expect(frozen != nil)
    weigh(81, [2, 1])
    #expect(store.smoothedTDEE == frozen)
    #expect(store.computeAdaptiveTDEE() == nil)
}
@Test func expenditureRestartsAfterTheCruise() {
    for d in 3...20 { eat(2500, d) }
    cruise(from: 2, to: 1)
    #expect(store.adaptiveDays().allSatisfy { $0.date > calendar.startOfDay(for: ago(1)) })
}
@Test func reviewsIgnoreCruiseDays() {
    for d in 1...7 { eat(1000, d) }
    cruise(from: 7, to: 1)
    #expect(store.weekReviewInput().loggedDays == 0)
    #expect(store.stallInput().loggedDays == 0)
    #expect(store.intakeSummary(from: ago(7), to: ago(1)) == nil)
    #expect(store.goalHistory(days: 8).filter(\.isCruise).count == 7)
}
```

- [ ] **Step 2:** `TEST CaloriesTests/CruiseCalculationsTests` — проверки падают.
- [ ] **Step 3:** Внести правки по таблице.
- [ ] **Step 4:** Прогон зелёный, затем проверка, что не осталось пропущенных читателей:

```bash
grep -nE 'entriesByDay|days\.(filter|first)' Calories/Model/CalorieStore*.swift
```

Каждая строка вывода — либо место из таблицы, либо показ. Необъяснённых не остаётся.

- [ ] **Step 5:** `TEST CaloriesTests`, коммит `Leave cruise days out of every diary calculation`.

---

### Task 4: «Сегодня» в режиме и сообщение о возврате

**Files:** Create `Shared/CruiseRing.swift`, `Calories/View/Components/CruiseToday.swift`, `Calories/View/CruiseExitSheet.swift`; Modify `Core/ContentView.swift`, `Core/RootView.swift`, `View/DayDetailView.swift`, `View/Components/WeekStrip.swift`, `Model/CalorieStore.swift` (посев для UI-теста); Test `CaloriesUITests/CaloriesUITests.swift`.

**Interfaces — Produces:**

```swift
struct CruiseRing: View { let shownKg: Double; let anchorKg: Double; let isStale: Bool }   // Shared/: без CalorieStore и без UIKit
struct CruiseToday: View { let summary: CruiseSummary; let onWeigh: () -> Void }
struct CruiseExitSheet: View { let exit: CruiseState.Exit; let anchorKg: Double?; let onClose: () -> Void }
```

Вид — по макету: `Main.dc.html` (обычный), `TodayStates.dc.html` (нехватка веса), `Exit.dc.html`. Дуга 270°, разрыв снизу, `Palette.kcal`; серая при `isStale`; выход за коридор в листе — `Palette.over`. Дуга всегда слева направо (`.environment(\.layoutDirection, .leftToRight)`).

В `ContentView` в режиме: вместо `summaryCards` и приёмов — `CruiseToday` и очередь подсказок без `dailyAdvice`, восстановления, недельного обзора и банка; кастрюли, открытка и миниатюра кольца скрыты; из «+» убраны сканер, приём пищи, калории, продукт, рецепт. Шаги остаются. `onOpen` кольца и быстрые действия не трогаются.

Лист о возврате — новый случай `todaySheet`, а не второй `.sheet`: показывается, когда `store.cruise.pendingExit != nil` и других листов нет, иначе в `onDismiss` предыдущего. `RootView` в этот момент выбирает вкладку 0. Закрытие зовёт `acknowledgeCruiseExit()`.

Под кольцом: «Держится N недель» по полным неделям от `summary.since`, первую неделю «Держится с %@»; «Взвешиваний за 2 недели: N». Когда `summary.silenceExit != nil` — крупно последнее взвешивание с подписью, когда оно было, и карточка «Взвеситься бы сегодня» со сроком.

В `WeekStrip` прошлый день режима — пустое нейтральное кольцо с подписью доступности «Интуитивное питание». `DayDetailView` для дня режима показывает подпись «Интуитивное питание» вместо разбора; записи, если есть, остаются списком.

Посев: аргумент `-ui_test_seed_cruise <вариант>` — только в памяти, как `ui_test_seed_plan`: без плана, `cruise` в `UserDefaults` не сохраняется, опора 82.4, период с −14.

| Вариант | Взвешивания (день: кг) | Режим |
|---|---|---|
| `YES` | −20, −9, −6, −3: 82.4; −1: 82.6 | включён |
| `edge` | −20, −9, −8, −6: 82.4; −4, −2: 90 | включён, следующее 90 выключает |
| `few` | −20, −1: 82.4 | выключен, опоры нет |

- [ ] **Step 1: UI-тесты**

```swift
func testCruiseReplacesTheRingWithTheCorridor() {
    let app = launchApp(premium: true, extraArguments: ["-ui_test_seed_cruise", "YES"])
    XCTAssertTrue(app.otherElements["cruiseRing"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["cruiseWeigh"].isHittable)
    XCTAssertFalse(app.otherElements["calorieRing"].exists)   // идентификатор большого кольца сверить по коду
    app.buttons["addMenu"].tap()
    XCTAssertFalse(app.buttons["Meal"].exists)
}
func testCruiseExitMessageFollowsTheWeighSheet() {
    // посев edge; «Взвеситься», 90 кг (колесо веса — как в существующих тестах взвешивания), сохранить;
    // после закрытия листа веса виден app.otherElements["cruiseExit"]; «Понятно» → большое кольцо вернулось
}
```

Второй тест написать целиком по комментарию, взяв ввод веса из существующих UI-тестов.

- [ ] **Step 2:** `TEST CaloriesUITests/CaloriesUITests/testCruiseReplacesTheRingWithTheCorridor` — падает.
- [ ] **Step 3:** Реализовать.
- [ ] **Step 4:** Оба теста зелёные (добавить `-default-test-execution-time-allowance 300 -maximum-test-execution-time-allowance 300`).
- [ ] **Step 5:** Коммит `Show the weight corridor on Today while cruising`.

---

### Task 5: Включение из профиля

**Files:** Create `View/Components/CruiseRow.swift`; Modify `View/Components/NutritionSection.swift`, `View/ProfileView.swift`; Test UI.

**Interfaces — Produces:**

```swift
struct CruiseRow: View { var store: CalorieStore; let onPaywall: () -> Void }
// NutritionSection получает let onPaywall: () -> Void
```

Строка — последней в секции «Питание». По макетам `Profile.dc.html`, `Sheet.dc.html`, `Reasons.dc.html`: тумблер `cruiseToggle`, «i» `cruiseInfo`, причина одной строкой под названием; без Premium вместо тумблера кнопка «Premium» → `onPaywall`. Первое включение (опоры ещё нет) открывает лист с «Включить» (`cruiseEnable`); лист из «i» у включённого режима кнопки не имеет. В листе — вес за 2 недели и коридор числами. `.sheet` вешается на саму строку, а не на `ProfileView`: там уже есть свои.

- [ ] **Step 1: UI-тест** `testCruiseNeedsWeighIns`: `launchApp(premium: true, extraArguments: ["-ui_test_seed_cruise", "few"])` → профиль → `scrollIntoReach(cruiseToggle)` → `XCTAssertFalse(toggle.isEnabled)`; `cruiseInfo` открывает лист без `cruiseEnable`.
- [ ] **Step 2:** UI-тест `testCruiseTurnsOffFromProfile`: посев `YES` → профиль → тумблер включён → тап → на «Сегодня» вернулось большое кольцо.
- [ ] **Step 3:** Прогон — падают; реализовать; прогон — зелёные.
- [ ] **Step 4:** `TEST CaloriesUITests/CaloriesUITests/testEverySettingsScreenOpens` (профиль трогали).
- [ ] **Step 5:** Коммит `Let the profile turn the cruise mode on`.

---

### Task 6: Уведомления

**Files:** Create `Model/CruiseNotifications.swift`; Modify `Model/MealReminders.swift`, `Model/ReminderStore.swift`, `Core/RootView.swift`; Test `CaloriesTests/CruiseNotificationTests.swift`.

**Interfaces — Produces:**

```swift
enum CruiseNotifications {
    struct Planned: Equatable { let id: String; let date: Date }       // "cruise.silence", "cruise.exit"
    static func planned(cruise: CruiseState, daily: [Date: Double], now: Date, at time: DateComponents, calendar: Calendar) -> [Planned]
    @MainActor static func reschedule(store: CalorieStore, center: UNUserNotificationCenter = .current())
}
// MealReminders.reschedule(settings:store:center:cruising: Bool = CruiseState.load(from: .standard).isActive)
// ReminderStore.rescheduleAll() молчит, когда CruiseState.load(from: defaults).isActive
```

Даты: `S = silenceStart(на сегодня) ?? silenceForecast(с сегодня)`, выключение `S + 7`, время — из `MealScheduleSettings.weighIn`. В прошлом не ставится. В режиме `MealReminders` оставляет только напоминание о взвешивании. `RootView` зовёт все три перепланирования в `.onChange(of: store.cruise)` и при изменении числа взвешиваний.

- [ ] **Step 1: Тесты:** веса в дни 1, 4, 8, 11, сейчас день 14, время 9:00 → `[("cruise.silence", день 15 9:00), ("cruise.exit", день 22 9:00)]`; режим выключен → `[]`; сейчас день 16 → только `cruise.exit`; `ReminderStore` с включёнными тремя напоминаниями и активным `cruise_state` в тех же `defaults` не оставляет их в `rescheduleAll` (проверять через вынесенное свойство `var scheduledReminders: [ReminderItem]`, пустое в режиме и равное включённым без него).
- [ ] **Step 2–4:** Прогон падает → реализовать → `TEST CaloriesTests` зелёный.
- [ ] **Step 5:** Коммит `Remind about weighing instead of meals while cruising`.

---

### Task 7: Виджеты, Siri, GymLogger

**Files:** Create `Shared/CruiseSnapshot.swift`; Modify `Model/CalorieStore+Widget.swift`, `CaloriesWidget/CaloriesWidget.swift`, `CaloriesWidget/MealWidget.swift`, `Core/CalorieIntents.swift`; Test `CaloriesTests/CruiseSharedTests.swift`.

**Interfaces — Produces:**

```swift
struct CruiseSnapshot: Codable, Equatable { let shownKg: Double; let anchorKg: Double; let since: Date; let isStale: Bool
    static let key = "widget_cruise"
    static func read(_ defaults: UserDefaults?) -> CruiseSnapshot? }
```

В режиме `publishToWidget` кладёт `widget_cruise` и **удаляет** `shared_balance_today`, `widget_goal_today`, `last_meal_at`, `last_meal_calories`, `widget_meals`; вне режима удаляет `widget_cruise` и пишет всё как прежде. Виджет калорий всех семейств рисует по `Widgets.dc.html`; виджет и контрол приёмов показывают «Интуитивное питание». Siri: остаток — «Идёт интуитивное питание, калории не считаются.»; запись калорий — «Записал N ккал.» без остатка.

- [ ] **Step 1: Тесты:** хранилище с `groupDefaults` на тестовом наборе, как в `BundleUnlockTests`; после `startCruise()` — `CruiseSnapshot.read(group) != nil` и все пять ключей `nil`; после `stopCruise()` на следующий день (период задать напрямую) — наоборот.
- [ ] **Step 2–4:** падает → реализовать → `TEST CaloriesTests`; сборка схемы виджета без ошибок.
- [ ] **Step 5:** Коммит `Tell widgets and neighbours that nothing is being counted`.

---

### Task 8: Семь языков и приёмка

**Files:** Modify `Calories/Localizable.xcstrings`, строки виджета; память проекта.

- [ ] **Step 1:** Добавить все новые ключи на `en es pt fr de ar he`; точные ключи с подстановками брать из `*.stringsdata` сборки (см. skill `calories-workflow`).
- [ ] **Step 2:** Проверка непереведённых из того же skill — `БЕЗ ПЕРЕВОДА: 0`.
- [ ] **Step 3:** Снимки «Сегодня» в режиме и листа условия на `ru`, `de`, `he`, крупный шрифт: ничего не обрезано; в иврите низ коридора слева.
- [ ] **Step 4:** Полный прогон без фильтра — `TEST SUCCEEDED`; число тестов вписать в сообщение коммита.
- [ ] **Step 5:** `Tools/build.sh phone` — «Готово».
- [ ] **Step 6:** Коммит `Translate the cruise mode`; обновить память проекта (режим сделан, что проверить на телефоне).
