import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// Копия всех данных в один файл: машина, расходы (с фото чеков), напоминания, постоянные платежи.
// Ключ Gemini в копию НЕ попадает — он хранится только в связке ключей телефона.
enum Backup {
    struct File: Codable {
        var version = 1
        var created = Date()
        var cars: [CarDTO]
        var expenses: [ExpenseDTO]
        var reminders: [ReminderDTO]
        var payments: [PaymentDTO]
    }

    struct CarDTO: Codable {
        var name, make, modelName: String
        var year, startOdometer: Int
        var createdAt: Date
        var photo: Data?
        var lastKnownOdometer: Int?
        var plate, colorRaw, bodyRaw: String?
        var photoIsAI: Bool?
    }

    struct ExpenseDTO: Codable {
        var date: Date
        var categoryRaw: String
        var amount: Double
        var liters: Double?
        var odometer: Int?
        var note: String
        var photo: Data?
        var createdAt: Date
    }

    struct ReminderDTO: Codable {
        var title, kindRaw: String
        var dueDate: Date?
        var dueOdometer: Int?
        var done: Bool
        var notificationID: String
        var createdAt: Date
    }

    struct PaymentDTO: Codable {
        var title, categoryRaw: String
        var amount: Double
        var periodRaw: String
        var startDate: Date
        var paidCount: Int
        var notificationID: String
        var createdAt: Date
    }

    @MainActor
    static func export(_ ctx: ModelContext) throws -> Data {
        let cars = (try? ctx.fetch(FetchDescriptor<Car>())) ?? []
        let expenses = (try? ctx.fetch(FetchDescriptor<Expense>())) ?? []
        let reminders = (try? ctx.fetch(FetchDescriptor<Reminder>())) ?? []
        let payments = (try? ctx.fetch(FetchDescriptor<RecurringPayment>())) ?? []
        let file = File(
            cars: cars.map {
                CarDTO(name: $0.name, make: $0.make, modelName: $0.modelName, year: $0.year,
                       startOdometer: $0.startOdometer, createdAt: $0.createdAt, photo: $0.photo,
                       lastKnownOdometer: $0.lastKnownOdometer, plate: $0.plate, colorRaw: $0.colorRaw,
                       bodyRaw: $0.bodyRaw, photoIsAI: $0.photoIsAI)
            },
            expenses: expenses.map {
                ExpenseDTO(date: $0.date, categoryRaw: $0.categoryRaw, amount: $0.amount, liters: $0.liters,
                           odometer: $0.odometer, note: $0.note, photo: $0.photo, createdAt: $0.createdAt)
            },
            reminders: reminders.map {
                ReminderDTO(title: $0.title, kindRaw: $0.kindRaw, dueDate: $0.dueDate, dueOdometer: $0.dueOdometer,
                            done: $0.done, notificationID: $0.notificationID, createdAt: $0.createdAt)
            },
            payments: payments.map {
                PaymentDTO(title: $0.title, categoryRaw: $0.categoryRaw, amount: $0.amount, periodRaw: $0.periodRaw,
                           startDate: $0.startDate, paidCount: $0.paidCount, notificationID: $0.notificationID,
                           createdAt: $0.createdAt)
            })
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        return try enc.encode(file)
    }

    // Заменяет все данные содержимым файла
    @MainActor
    static func restore(_ data: Data, into ctx: ModelContext) throws -> (expenses: Int, reminders: Int, payments: Int) {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let file = try dec.decode(File.self, from: data)
        guard !file.cars.isEmpty else { throw BackupError.empty }

        try ctx.delete(model: Expense.self)
        try ctx.delete(model: Reminder.self)
        try ctx.delete(model: RecurringPayment.self)

        // машину не удаляем (на неё смотрят открытые экраны), а переписываем её поля
        let c = file.cars[0]
        let car: Car
        if let existing = (try? ctx.fetch(FetchDescriptor<Car>(sortBy: [SortDescriptor(\.createdAt)])))?.first {
            car = existing
        } else {
            car = Car(name: c.name, make: c.make, modelName: c.modelName, year: c.year, startOdometer: c.startOdometer)
            ctx.insert(car)
        }
        car.name = c.name
        car.make = c.make
        car.modelName = c.modelName
        car.year = c.year
        car.startOdometer = c.startOdometer
        car.photo = c.photo
        car.lastKnownOdometer = c.lastKnownOdometer
        car.plate = c.plate
        car.colorRaw = c.colorRaw
        car.bodyRaw = c.bodyRaw
        car.photoIsAI = c.photoIsAI
        for e in file.expenses {
            let x = Expense(date: e.date, category: ExpenseCategory(rawValue: e.categoryRaw) ?? .other, amount: e.amount,
                            liters: e.liters, odometer: e.odometer, note: e.note, photo: e.photo)
            x.categoryRaw = e.categoryRaw
            x.createdAt = e.createdAt
            ctx.insert(x)
        }
        for r in file.reminders {
            let x = Reminder(title: r.title, kind: ReminderKind(rawValue: r.kindRaw) ?? .other,
                             dueDate: r.dueDate, dueOdometer: r.dueOdometer)
            x.kindRaw = r.kindRaw
            x.done = r.done
            x.notificationID = r.notificationID
            x.createdAt = r.createdAt
            ctx.insert(x)
            if !x.done { Task { await Notifications.schedule(x) } }
        }
        for p in file.payments {
            let x = RecurringPayment(title: p.title, category: ExpenseCategory(rawValue: p.categoryRaw) ?? .other,
                                     amount: p.amount, period: PaymentPeriod(rawValue: p.periodRaw) ?? .monthly,
                                     startDate: p.startDate)
            x.categoryRaw = p.categoryRaw
            x.periodRaw = p.periodRaw
            x.startDate = p.startDate
            x.paidCount = p.paidCount
            x.notificationID = p.notificationID
            x.createdAt = p.createdAt
            ctx.insert(x)
        }
        try ctx.save()
        Recurring.catchUp(ctx)
        return (file.expenses.count, file.reminders.count, file.payments.count)
    }

    static var fileName: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return "AutoNote-копия-\(f.string(from: .now))"
    }
}

enum BackupError: LocalizedError {
    case empty
    var errorDescription: String? { "В файле нет данных AutoNote." }
}

// Файл для системного окна «Сохранить в Файлы»
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// Раздел в Настройках
struct BackupSection: View {
    @Environment(\.modelContext) private var context
    @State private var exportDoc: BackupDocument?
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var pendingRestore: Data?
    @State private var message: String?

    var body: some View {
        Section {
            Button {
                do {
                    exportDoc = BackupDocument(data: try Backup.export(context))
                    showExporter = true
                } catch {
                    message = "Не получилось сделать копию: \(error.localizedDescription)"
                }
            } label: {
                Label("Сохранить копию данных", systemImage: "square.and.arrow.up")
            }
            Button {
                showImporter = true
            } label: {
                Label("Загрузить копию", systemImage: "square.and.arrow.down")
            }
        } header: {
            Text("Копия данных")
        } footer: {
            Text("Машина, расходы с фото чеков, напоминания и платежи — одним файлом. Ключ Gemini в копию не входит.")
        }
        .fileExporter(isPresented: $showExporter, document: exportDoc, contentType: .json,
                      defaultFilename: Backup.fileName) { result in
            if case .success = result { message = "Копия сохранена ✅" }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                pendingRestore = data
            } else {
                message = "Не получилось прочитать файл."
            }
        }
        .alert("Заменить данные копией?",
               isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } })) {
            Button("Заменить", role: .destructive) {
                guard let data = pendingRestore else { return }
                pendingRestore = nil
                do {
                    let n = try Backup.restore(data, into: context)
                    message = "Готово ✅ Расходов: \(n.expenses), напоминаний: \(n.reminders), платежей: \(n.payments)."
                } catch {
                    message = (error as? LocalizedError)?.errorDescription ?? "Файл не подходит."
                }
            }
            Button("Отмена", role: .cancel) { pendingRestore = nil }
        } message: {
            Text("Всё, что сейчас в приложении, заменится данными из файла.")
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }
}
