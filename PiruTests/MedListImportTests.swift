import Foundation
import SwiftData
import Testing
@testable import Piru

@MainActor
private enum Fixtures {
    /// A resolver over a handful of names, so parsing tests don't depend on
    /// the bundled catalog.
    static let resolver: MedListSubstanceResolver = { typed in
        switch typed.lowercased() {
        case "concerta":
            MedListSubstanceMatch(name: "Methylphenidate", substanceUID: "test-mph", releaseForm: "XR", productName: "Concerta")
        case "methylphenidate":
            MedListSubstanceMatch(name: "Methylphenidate", substanceUID: "test-mph")
        case "magnesium":
            MedListSubstanceMatch(name: "Magnesium", isSupplement: true)
        case "testosterone cypionate":
            MedListSubstanceMatch(name: "Testosterone", saltForm: "Cypionate", defaultRoute: .intramuscular)
        case "aspirin":
            MedListSubstanceMatch(name: "Aspirin")
        case "methotrexate":
            MedListSubstanceMatch(name: "Methotrexate")
        default:
            nil
        }
    }

    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }

    static func convert(_ text: String) async throws -> MedListConversion {
        try await MedListParser.convert(text, resolver: resolver, calendar: utc)
    }

    /// An assistant's reply as it is copied whole: a sentence, the table in a
    /// fenced block, and a sentence after it.
    static let reply = """
    Here is your medication list, formatted as CSV:
    
    ```csv
    Medication,Dose,Route,Schedule,Times,Start
    Concerta,27 mg,oral,daily,08:00,
    Magnesium,400 mg,,daily,,
    Testosterone Cypionate,100 mg,,weekly,,2026-11-30
    Vitamin Zed,5 mg,oral,as needed,09:00,
    Methylphenidate,10 mg,oral,Mon Wed Fri,07:30 12:30,
    ```
    
    Let me know if anything is missing, or if a dose has changed.
    """

    /// One row per reason a row is left out, around one row that reads.
    static let strict = """
    Medication,Dose,Unit,Schedule,Times,Start
    ,10 mg,,daily,,
    Aspirin,,,daily,,
    Aspirin,75,,daily,,
    Aspirin,75,mg,daily,,
    Aspirin,"1,250 mg",,daily,,
    Aspirin,75-100 mg,,daily,,
    Aspirin,about 75 mg,,daily,,
    Aspirin,5 mg/kg,,daily,,
    Methotrexate,10 mg,,,,
    Methotrexate,10 mg,,twice weekly,,
    Methotrexate,10 mg,,weekly,,
    Methotrexate,10 mg,,weekly,,next Monday
    Methotrexate,10 mg,,weekly,,2026-02-30
    Aspirin,75 mg,,daily,morning,
    """
}

// MARK: - Schedules

@Suite("Med list import — schedules")
@MainActor
struct MedListScheduleTests {
    @Test
    func `The fixed cadences read by name`() {
        #expect(MedListSchedule.parse("daily") == MedListSchedule())
        #expect(MedListSchedule.parse("Once a day") == MedListSchedule())
        #expect(MedListSchedule.parse("As needed") == .asNeeded)
        #expect(MedListSchedule.parse("PRN") == .asNeeded)
        #expect(MedListSchedule.parse("every other day") == MedListSchedule(frequency: .everyOtherDay))
        #expect(MedListSchedule.parse("Weekly") == MedListSchedule(frequency: .weekly))
        #expect(MedListSchedule.parse("fortnightly") == MedListSchedule(frequency: .biweekly))
        #expect(MedListSchedule.parse("monthly") == MedListSchedule(frequency: .monthly))
    }

    @Test
    func `A day or week count becomes the cadence that stores it`() {
        #expect(MedListSchedule.parse("every 1 days") == MedListSchedule())
        #expect(MedListSchedule.parse("every 2 days") == MedListSchedule(frequency: .everyOtherDay))
        #expect(MedListSchedule.parse("every 3 days") == MedListSchedule(frequency: .everyNDays, intervalDays: 3))
        #expect(MedListSchedule.parse("every 7 days") == MedListSchedule(frequency: .weekly))
        #expect(MedListSchedule.parse("every 2 weeks") == MedListSchedule(frequency: .biweekly))
        #expect(MedListSchedule.parse("every two weeks") == MedListSchedule(frequency: .biweekly))
        #expect(MedListSchedule.parse("every 4 weeks") == MedListSchedule(frequency: .everyNDays, intervalDays: 28))
        // Past the custom interval's range there is no cadence to store it in.
        #expect(MedListSchedule.parse("every 91 days") == nil)
        #expect(MedListSchedule.parse("every 0 days") == nil)
    }

    @Test
    func `Weekday names become specific days, Sunday first`() {
        #expect(MedListSchedule.parse("Mon Wed Fri") == MedListSchedule(frequency: .specificDays, weekdays: [2, 4, 6]))
        #expect(MedListSchedule.parse("Tuesdays and Thursdays") == MedListSchedule(frequency: .specificDays, weekdays: [3, 5]))
        #expect(MedListSchedule.parse("every Monday") == MedListSchedule(frequency: .specificDays, weekdays: [2]))
        #expect(MedListSchedule.parse("Sat, Sun") == MedListSchedule(frequency: .specificDays, weekdays: [1, 7]))
        #expect(MedListSchedule.parse("weekdays") == MedListSchedule(frequency: .specificDays, weekdays: [2, 3, 4, 5, 6]))
        #expect(MedListSchedule.parse("Mon Tue Wed Thu Fri Sat Sun") == MedListSchedule())
    }

    @Test(arguments: ["", "biweekly", "bi-weekly", "twice daily", "2x daily", "BID", "twice weekly", "Mon and sometimes Fri", "with meals"])
    func `A schedule outside the vocabulary reads as nothing`(text: String) {
        #expect(MedListSchedule.parse(text) == nil)
    }

    @Test
    func `Only a cadence counted from a day needs a start date`() {
        #expect(!MedListSchedule().needsStartDate)
        #expect(!MedListSchedule.asNeeded.needsStartDate)
        #expect(!MedListSchedule(frequency: .specificDays, weekdays: [2]).needsStartDate)
        #expect(MedListSchedule(frequency: .everyOtherDay).needsStartDate)
        #expect(MedListSchedule(frequency: .everyNDays, intervalDays: 5).needsStartDate)
        #expect(MedListSchedule(frequency: .weekly).needsStartDate)
        #expect(MedListSchedule(frequency: .biweekly).needsStartDate)
        #expect(MedListSchedule(frequency: .monthly).needsStartDate)
    }
}

// MARK: - Times

@Suite("Med list import — times")
struct MedListTimesTests {
    @Test
    func `Clock times read in 24-hour and 12-hour forms`() {
        #expect(MedListTimes.parse("08:00 20:00") == [480, 1_200])
        #expect(MedListTimes.parse("8:00 AM; 9 pm") == [480, 1_260])
        #expect(MedListTimes.parse("8h30") == [510])
        #expect(MedListTimes.parse("7:30am and 12:30 p.m.") == [450, 750])
        #expect(MedListTimes.parse("12 am") == [0])
        #expect(MedListTimes.parse("12:30 pm") == [750])
        #expect(MedListTimes.parse("08:00:00") == [480])
    }

    @Test
    func `Times come back sorted, each once`() {
        #expect(MedListTimes.parse("20:00, 08:00, 08:00") == [480, 1_200])
    }

    @Test(arguments: ["", "morning", "8", "25:00", "8:75", "13 pm", "pm", "08:00 with food", "8.30"])
    func `Anything that is not all clock times reads as nothing`(text: String) {
        #expect(MedListTimes.parse(text) == nil)
    }
}

// MARK: - Finding the table

@Suite("Med list import — finding the table")
@MainActor
struct MedListTableTests {
    @Test
    func `The table is cut out of the reply around it`() throws {
        let table = try #require(MedListParser.table(in: Fixtures.reply))
        #expect(table.records.count == 6)
        #expect(table.records.first?.cells == MedListParser.columns)
        #expect(table.records.last?.cell(0) == "Methylphenidate")
    }

    @Test
    func `A Markdown table reads by its pipes`() throws {
        let text = """
        | Medication | Dose | Schedule |
        |:-----------|-----:|----------|
        | Concerta   | 27 mg | daily   |
        | Aspirin    | 75 mg | as needed |
        """
        let table = try #require(MedListParser.table(in: text))
        #expect(table.records.map(\.cells) == [["Medication", "Dose", "Schedule"], ["Concerta", "27 mg", "daily"], ["Aspirin", "75 mg", "as needed"]])
    }

    @Test
    func `A tab-separated table keeps an empty first cell`() throws {
        let table = try #require(MedListParser.table(in: "Medication\tDose\tSchedule\n\t10 mg\tdaily\n"))
        #expect(table.records.last?.cells == ["", "10 mg", "daily"])
    }

    @Test
    func `A sentence that mentions medication is not a header`() async {
        #expect(MedListParser.table(in: "Here is your medication list, as requested.") == nil)
        await #expect(throws: MedListReadError.noTable) {
            try await Fixtures.convert("I don't know which medications you take, sorry.")
        }
    }

    @Test
    func `The prompt asks for the header the parser reads`() throws {
        let header = MedListParser.columns.joined(separator: ",")
        #expect(MedListParser.prompt.contains(header))
        let table = try #require(MedListParser.table(in: header + "\nAspirin,75 mg,oral,daily,08:00,\n"))
        #expect(table.records.count == 2)
    }
}

// MARK: - Conversion

@Suite("Med list import — conversion")
@MainActor
struct MedListConversionTests {
    @Test
    func `A reply becomes one med per row, as the add form would save it`() async throws {
        let conversion = try await Fixtures.convert(Fixtures.reply)
        #expect(conversion.rowCount == 5)
        #expect(conversion.skipped.isEmpty)
        #expect(conversion.unresolved == ["Vitamin Zed"])
        let drafts = conversion.drafts
        try #require(drafts.count == 5)

        // A brand stays on the med as its product, over the catalog's substance.
        #expect(drafts[0].substance == "Methylphenidate")
        #expect(drafts[0].productName == "Concerta")
        #expect(drafts[0].title == "Concerta")
        #expect(drafts[0].substanceUID == "test-mph")
        #expect(drafts[0].releaseForm == "XR")
        #expect(drafts[0].amount == 27)
        #expect(drafts[0].unit == "mg")
        #expect(drafts[0].route == .oral)
        #expect(drafts[0].schedule == MedListSchedule())
        #expect(drafts[0].reminderTimesMinutes == [480])
        #expect(drafts[0].startDate == nil)

        // A supplement is a Quiet med, with no set time.
        #expect(drafts[1].isQuiet)
        #expect(drafts[1].reminderTimesMinutes.isEmpty)

        // An empty route is the substance's own, and a weekly med counts from its start day.
        #expect(drafts[2].substance == "Testosterone")
        #expect(drafts[2].saltForm == "Cypionate")
        #expect(drafts[2].route == .intramuscular)
        #expect(drafts[2].schedule == MedListSchedule(frequency: .weekly))
        #expect(drafts[2].startDate == Fixtures.utc.date(from: DateComponents(year: 2026, month: 11, day: 30)))

        // A name the catalog doesn't know is kept as written, and as needed keeps no times.
        #expect(drafts[3].substance == "Vitamin Zed")
        #expect(!drafts[3].resolved)
        #expect(drafts[3].schedule == .asNeeded)
        #expect(drafts[3].reminderTimesMinutes.isEmpty)

        #expect(drafts[4].schedule == MedListSchedule(frequency: .specificDays, weekdays: [2, 4, 6]))
        #expect(drafts[4].reminderTimesMinutes == [450, 750])
    }

    @Test
    func `A row with anything unclear is left out with its reason`() async throws {
        let conversion = try await Fixtures.convert(Fixtures.strict)
        #expect(conversion.rowCount == 14)

        // The one row that reads: a bare number with its unit in the unit column.
        try #require(conversion.drafts.count == 1)
        #expect(conversion.drafts[0].row == 5)
        #expect(conversion.drafts[0].amount == 75)
        #expect(conversion.drafts[0].unit == "mg")

        #expect(conversion.skipped.map(\.reason) == [
            .noName,
            .noDose,
            .noUnit("75"),
            .unreadableDose("1,250 mg"),
            .unreadableDose("75-100 mg"),
            .unreadableDose("about 75 mg"),
            .unreadableDose("5 mg/kg"),
            .noSchedule,
            .unreadableSchedule("twice weekly"),
            .noStartDate,
            .unreadableStartDate("next Monday"),
            .unreadableStartDate("2026-02-30"),
            .unreadableTimes("morning"),
        ])
        #expect(conversion.skipped.first?.name.isEmpty == true)
        #expect(conversion.skipped.last?.name == "Aspirin")
    }

    @Test
    func `A route Piru doesn't know leaves the row out`() async throws {
        let conversion = try await Fixtures.convert("Medication,Dose,Route,Schedule\nAspirin,75 mg,by magic,daily\nAspirin,75 mg,by mouth,daily\n")
        #expect(conversion.skipped.map(\.reason) == [.unreadableRoute("by magic")])
        #expect(conversion.drafts.map(\.route) == [.oral])
    }

    @Test
    func `A decimal comma reads as a decimal`() async throws {
        let conversion = try await Fixtures.convert("Medication;Dose;Schedule\nAspirin;0,5 g;daily\n")
        #expect(conversion.drafts.map(\.amount) == [0.5])
        #expect(conversion.drafts.map(\.unit) == ["g"])
    }

    @Test
    func `A start date is a calendar day written year first`() {
        let calendar = Fixtures.utc
        #expect(MedListParser.day("2026-11-30", calendar: calendar) == calendar.date(from: DateComponents(year: 2026, month: 11, day: 30)))
        #expect(MedListParser.day("30-11-2026", calendar: calendar) == nil)
        #expect(MedListParser.day("2026-13-01", calendar: calendar) == nil)
        #expect(MedListParser.day("2026-11-31", calendar: calendar) == nil)
        #expect(MedListParser.day("2026-11-30T08:00", calendar: calendar) == nil)
    }
}

// MARK: - Committing

@Suite("Med list import — import", .serialized)
@MainActor
struct MedListImportCommitTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    @Test
    func `Each draft is saved as the add form saves a med`() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let drafts = try await Fixtures.convert(Fixtures.reply).drafts

        let outcome = try DataExportImport.importMedList(drafts, context: context, now: now)
        #expect(outcome == .init(imported: 5, duplicates: 0))

        let meds = try context.fetch(FetchDescriptor<DailyDoseItem>(sortBy: [SortDescriptor(\.sortOrder)]))
        try #require(meds.count == 5)
        #expect(meds.map(\.sortOrder) == [0, 1, 2, 3, 4])

        let concerta = meds[0]
        #expect(concerta.substance == "Methylphenidate")
        #expect(concerta.productName == "Concerta")
        #expect(concerta.substanceUID == "test-mph")
        #expect(concerta.releaseForm == "XR")
        #expect(concerta.amount == 27)
        #expect(concerta.unit == "mg")
        #expect(concerta.route == .oral)
        #expect(concerta.frequency == .daily)
        #expect(concerta.reminderTimesMinutes == [480])
        #expect(concerta.remind)
        #expect(!concerta.isAsNeeded)
        #expect(!concerta.isQuiet)
        // A cadence that counts from no day starts when it was imported.
        #expect(concerta.startDate == now)

        // A supplement is Quiet, and a Quiet med is a background med.
        #expect(meds[1].isQuiet)
        #expect(meds[1].isBackgroundMed)

        let weekly = meds[2]
        #expect(weekly.frequency == .weekly)
        #expect(weekly.saltForm == "Cypionate")
        #expect(weekly.route == .intramuscular)
        #expect(weekly.startDate == Fixtures.utc.date(from: DateComponents(year: 2026, month: 11, day: 30)))

        let asNeeded = meds[3]
        #expect(asNeeded.isAsNeeded)
        #expect(asNeeded.frequency == .daily)
        #expect(asNeeded.reminderTimesMinutes.isEmpty)
        #expect(asNeeded.maxPerDay == nil)

        #expect(meds[4].frequency == .specificDays)
        #expect(meds[4].frequencyDays == [2, 4, 6])
        #expect(meds[4].reminderTimesMinutes == [450, 750])
    }

    @Test
    func `Importing a list twice adds each med once`() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let drafts = try await Fixtures.convert(Fixtures.reply).drafts

        try DataExportImport.importMedList(drafts, context: context)
        #expect(DataExportImport.medListDuplicates(drafts, context: context) == [true, true, true, true, true])
        let again = try DataExportImport.importMedList(drafts, context: context)
        #expect(again == .init(imported: 0, duplicates: 5))
        #expect(try context.fetchCount(FetchDescriptor<DailyDoseItem>()) == 5)
    }

    @Test
    func `Another strength or product of a med already there is its own med`() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(DailyDoseItem(substance: "Methylphenidate", amount: 27, sortOrder: 7, productName: "Concerta"))
        try context.save()

        let drafts = try await Fixtures.convert("""
        Medication,Dose,Schedule
        Concerta,27 mg,daily
        Concerta,36 mg,daily
        Methylphenidate,27 mg,daily
        Concerta,27 mg,daily
        """).drafts
        // The med already there answers for one row; the list's own repeat is a second med.
        #expect(DataExportImport.medListDuplicates(drafts, context: context) == [true, false, false, false])
        let outcome = try DataExportImport.importMedList(drafts, context: context)
        #expect(outcome == .init(imported: 3, duplicates: 1))

        let meds = try context.fetch(FetchDescriptor<DailyDoseItem>(sortBy: [SortDescriptor(\.sortOrder)]))
        // Imported meds follow the ones already there.
        #expect(meds.map(\.sortOrder) == [7, 8, 9, 10])
        #expect(meds.map(\.amount) == [27, 36, 27, 27])
    }
}
