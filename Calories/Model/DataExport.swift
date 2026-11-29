import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Полный снимок данных пользователя. SwiftData живёт только на устройстве, синхронизации нет,
/// поэтому единственная защита от потери телефона — выгрузка файлом.
/// Формат намеренно плоский и самодостаточный: его можно прочитать чем угодно
/// и позже использовать для импорта обратно.
struct CaloriesBackup: Codable {
    struct Entry: Codable {
        let name: String
        let calories: Int
        let protein: Double
        let fat: Double
        let carbs: Double
        let grams: Double?
        let date: Date
        /// Из чего собран приём. Необязательное: в копиях, снятых до того, как
        /// состав начали хранить, его нет, и старый файл обязан читаться дальше.
        ///
        /// Без него восстановление из копии стирало бы ровно то, ради чего
        /// состав и заводился: «Недавнее» снова не видело бы продуктов внутри
        /// приёма, а разбор дня — категорий рациона.
        var components: [EntryComponent]?
    }

    struct Weight: Codable {
        let weightKg: Double
        let date: Date
    }

    struct Product: Codable {
        let name: String
        let caloriesPer100g: Int
        let protein: Double
        let fat: Double
        let carbs: Double
        let defaultGrams: Double
        /// Необязательные — в копиях, снятых до того, как они здесь появились,
        /// их нет, и старый файл обязан читаться дальше.
        let category: String?
        let micronutrients: Micronutrients?
        /// Строка каталога, из которой взяты витамины. Без неё после
        /// восстановления пропадала бы подпись «взяты из „Творог 5%“» и
        /// возможность отвязать.
        let catalogID: Int?
        /// Состав оценён по похожему продукту, а не измерен. Без этого после
        /// восстановления оценка выглядела бы измерением.
        let micronutrientsAreEstimated: Bool?
        /// Когда продукт правили. Без неё восстановленные продукты выпадали бы
        /// из «Недавнего» — приложение считало бы их никогда не тронутыми.
        let updatedAt: Date?
        /// Продукт «на штуку»: числа выше — на одну штуку, а не на 100 г.
        /// Необязательное, как всё новое: без него старая копия читается, а
        /// продукт восстанавливается обычным, «на 100 г».
        var isPerUnit: Bool? = nil
    }

    /// Сеанс замеров. Поля перечислены плоско, а не словарём: набор мест меняется
    /// редко, зато плоский файл читается глазами и чем угодно ещё.
    struct Measurement: Codable {
        let date: Date
        let neck, chest, shoulders, waist, belt, pelvis, glutes: Double
        let bicepsLeft, bicepsRight: Double
        let forearmLeft, forearmRight: Double
        let wristLeft, wristRight: Double
        let thighLeft, thighRight: Double
        let quadLeft, quadRight: Double
        let calfLeft, calfRight: Double
    }

    struct Fast: Codable {
        let date: Date
        let kind: String
        let startedAt: Date?
        let endedAt: Date?
    }

    struct DishExport: Codable {
        let name: String
        let createdAt: Date
        let ingredients: [DishIngredient]
    }

    struct Goal: Codable {
        let date: Date
        let goal: Int
    }

    let exportedAt: Date
    let appVersion: String
    let profile: UserProfile?
    let plan: Plan?
    let dailyGoal: Int
    let entries: [Entry]
    let weights: [Weight]
    let products: [Product]
    let dishes: [DishExport]
    let goalHistory: [Goal]
    /// Необязательные по той же причине, что и поля продукта: копия, снятая
    /// раньше, должна восстанавливаться, а не отвергаться целиком.
    let measurements: [Measurement]?
    let fastDays: [Fast]?
    /// История активности: шаги и активные калории по дням. Необязательная по
    /// той же причине, что и остальное новое здесь.
    ///
    /// Шаги приложение не заводит само — они приходят из «Здоровья», и на новом
    /// телефоне «Здоровье» их отдаст. Но история в копии всё равно нужна: она
    /// хранится дольше тех тридцати дней, что отдаёт запрос, и это косвенная
    /// метрика нагрузки — по ней видно, в какой день человек реально
    /// наработался, а в какой просто съел больше.
    let steps: [ActivityDay]?
    /// Журнал подсказок: что показали, на что нажали, что смахнули.
    /// Необязательный, как всё новое здесь: старые копии без него читаются, а
    /// восстановление из такой копии журнал на телефоне не трогает.
    var hints: [HintJournal.Event]? = nil
    /// Круиз-контроль: периоды и опорный вес. Необязательный по той же причине.
    var cruise: CruiseState? = nil
}

extension CalorieStore {
    /// Собирает снимок для выгрузки. Читает уже загруженные коллекции, в базу не ходит.
    func makeBackup() -> CaloriesBackup {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        return CaloriesBackup(
            exportedAt: Date(),
            appVersion: version,
            profile: profile,
            plan: plan,
            dailyGoal: dailyGoal,
            entries: entries.map {
                .init(name: $0.name, calories: $0.calories, protein: $0.protein,
                      fat: $0.fat, carbs: $0.carbs, grams: $0.grams, date: $0.date,
                      components: $0.components.isEmpty ? nil : $0.components)
            },
            weights: weightEntries.map { .init(weightKg: $0.weightKg, date: $0.date) },
            products: customFoods.map {
                .init(name: $0.name, caloriesPer100g: $0.caloriesPer100g, protein: $0.protein,
                      fat: $0.fat, carbs: $0.carbs, defaultGrams: $0.defaultGrams,
                      category: $0.category,
                      micronutrients: $0.micronutrients.isEmpty ? nil : $0.micronutrients,
                      catalogID: $0.catalogID,
                      micronutrientsAreEstimated: $0.micronutrientsAreEstimated ? true : nil,
                      updatedAt: $0.updatedAt,
                      isPerUnit: $0.isPerUnit ? true : nil)
            },
            dishes: dishes.map { .init(name: $0.name, createdAt: $0.createdAt, ingredients: $0.ingredients) },
            goalHistory: goalRecords.map { .init(date: $0.date, goal: $0.goal) },
            measurements: measurements.map {
                .init(date: $0.date,
                      neck: $0.neckCm, chest: $0.chestCm, shoulders: $0.shouldersCm,
                      waist: $0.waistCm, belt: $0.beltCm, pelvis: $0.pelvisCm, glutes: $0.glutesCm,
                      bicepsLeft: $0.bicepsLeftCm, bicepsRight: $0.bicepsRightCm,
                      forearmLeft: $0.forearmLeftCm, forearmRight: $0.forearmRightCm,
                      wristLeft: $0.wristLeftCm, wristRight: $0.wristRightCm,
                      thighLeft: $0.thighLeftCm, thighRight: $0.thighRightCm,
                      quadLeft: $0.quadLeftCm, quadRight: $0.quadRightCm,
                      calfLeft: $0.calfLeftCm, calfRight: $0.calfRightCm)
            },
            fastDays: fastDays.map {
                .init(date: $0.date, kind: $0.kindRaw, startedAt: $0.startedAt, endedAt: $0.endedAt)
            },
            steps: storedActivity.isEmpty ? nil : storedActivity,
            hints: hintJournal.events.isEmpty ? nil : hintJournal.events,
            cruise: cruise
        )
    }

    /// Дневник в CSV — чтобы открыть в таблице и посчитать что-то своё.
    /// Разделитель запятая, поля с запятыми и кавычками экранируются по RFC 4180.
    func makeDiaryCSV() -> String {
        let formatter = ISO8601DateFormatter()
        var rows = ["date,name,calories,protein_g,fat_g,carbs_g,grams"]
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            let fields = [
                formatter.string(from: entry.date),
                Self.csvEscape(entry.name),
                "\(entry.calories)",
                String(format: "%.1f", entry.protein),
                String(format: "%.1f", entry.fat),
                String(format: "%.1f", entry.carbs),
                entry.grams.map { String(format: "%.0f", $0) } ?? ""
            ]
            rows.append(fields.joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    /// Профиль в том виде, в каком его читает GymLogger.
    ///
    /// Два приложения, одно тело: вес, рост и возраст человек вводит дважды и
    /// дважды забывает обновить. Пока общего хранилища у них нет, это
    /// единственный путь, который работает **без единой правки на той
    /// стороне**: у GymLogger есть импорт, и он разбирает файл `field,value`,
    /// понимая `name`, `height`, `weight`, `dateOfBirth`, `trainingStartYear`
    /// и `activeSplit`.
    ///
    /// Вес отдаём трендовый, а не последнее взвешивание: именно он — настоящий
    /// вес человека, и именно от него считается всё остальное.
    func makeGymProfileCSV(now: Date = Date()) -> String {
        var rows = ["field,value"]
        if let weight = weightTrend(on: now) ?? latestWeight?.weightKg ?? profile?.weightKg {
            rows.append(String(format: "weight,%.1f", weight))
        }
        if let height = profile?.heightCm {
            rows.append(String(format: "height,%.1f", height))
        }
        // Дата рождения у профиля не хранится — там возраст. Считаем от него
        // первое января: месяц и день приложению неизвестны, и притворяться,
        // что известны, не стоит.
        if let age = profile?.age, age > 0 {
            let year = Calendar.current.component(.year, from: now) - age
            if let birth = Calendar.current.date(from: DateComponents(year: year, month: 1, day: 1)) {
                rows.append("dateOfBirth,\(ISO8601DateFormatter().string(from: birth))")
            }
        }
        return rows.joined(separator: "\n")
    }

    /// История взвешиваний для GymLogger — отдельным файлом.
    ///
    /// Модель веса с историей там уже есть, импорта для неё пока нет: GymLogger
    /// забирает из профиля только сегодняшнее число. Файл лежит готовым, и на
    /// той стороне его разбор — два десятка строк.
    func makeGymWeightsCSV() -> String {
        let formatter = ISO8601DateFormatter()
        var rows = ["date,value"]
        for entry in weightEntries.sorted(by: { $0.date < $1.date }) {
            rows.append("\(formatter.string(from: entry.date)),\(String(format: "%.1f", entry.weightKg))")
        }
        return rows.joined(separator: "\n")
    }

    private static func csvEscape(_ value: String) -> String {
        guard value.contains(",") || value.contains("\"") || value.contains("\n") else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

/// Документ для системного экспорта — сохраняется в «Файлы», iCloud Drive или куда выберет пользователь.
struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }

    var data: Data
    var type: UTType

    init(text: String, type: UTType) {
        self.data = Data(text.utf8)
        self.type = type
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        type = .json
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
