import Foundation

/// A catalog substance a med list's name resolved to, with the identity a
/// saved med carries.
nonisolated struct MedListSubstanceMatch: Equatable, Sendable {
    /// The catalog's canonical name.
    let name: String
    var substanceUID: String?
    var isomer: String?
    var releaseForm: String?
    var saltForm: String?
    /// The brand or synonym the list used ("Concerta"); `nil` for the canonical name.
    var productName: String?
    var defaultRoute: RouteOfAdministration = .oral
    /// A supplement, which My Meds files as a Quiet med.
    var isSupplement = false
}

/// Resolves a typed med name, brand and alias included, or answers `nil`.
typealias MedListSubstanceResolver = @MainActor (String) async -> MedListSubstanceMatch?

extension MedListSubstanceMatch {
    /// Resolution through ``SubstanceLibrary/resolveNamed(_:)``, the rule the
    /// Shortcuts actions use, so "Concerta" is Methylphenidate under that
    /// product. Await ``SubstanceStore/ensureAllLoaded()`` before calling it.
    @MainActor static let library: MedListSubstanceResolver = { typed in
        guard let named = await SubstanceLibrary.resolveNamed(typed) else { return nil }
        let facetName = named.productName ?? typed
        return MedListSubstanceMatch(
            name: named.substance.name,
            substanceUID: named.substance.substanceUID,
            isomer: SubstanceLibrary.isomer(for: facetName),
            releaseForm: SubstanceLibrary.releaseForm(for: facetName),
            saltForm: named.saltForm,
            productName: named.productName,
            defaultRoute: named.esterRoute ?? named.substance.defaultRoute,
            isSupplement: named.substance.category == .supplement,
        )
    }
}

// MARK: - Schedule

/// When a listed med is taken, in the terms ``DailyDoseItem`` stores.
struct MedListSchedule: Equatable {
    var frequency: DoseFrequency = .daily
    /// `Calendar` weekdays (1 = Sunday), sorted, for ``DoseFrequency/specificDays``.
    var weekdays: [Int] = []
    var intervalDays = DoseFrequency.defaultIntervalDays
    var isAsNeeded = false

    static let asNeeded = MedListSchedule(isAsNeeded: true)

    /// Whether the cadence counts from a day (every other day, weekly,
    /// monthly), so the med needs a date it is due on.
    var needsStartDate: Bool {
        guard !isAsNeeded else { return false }
        return frequency == .monthly || frequency.intervalDays(custom: intervalDays) != nil
    }

    /// Reads a schedule cell, or answers `nil` for anything outside the
    /// vocabulary below. Never a guess: a weekly med read as daily is the
    /// mistake this exists to prevent, so "twice weekly", "biweekly" (twice a
    /// week or every two weeks) and free text all read as nothing.
    static func parse(_ text: String) -> MedListSchedule? {
        let key = SpreadsheetColumnRole.normalize(text)
        guard !key.isEmpty else { return nil }
        if let fixed = phrases[key] { return fixed }
        let words = key.split(separator: " ").map(String.init)
        return interval(words) ?? weekdays(words)
    }

    private static let phrases: [String: MedListSchedule] = {
        let groups: [(MedListSchedule, [String])] = [
            (MedListSchedule(), [
                "daily", "every day", "everyday", "each day", "once daily", "once a day", "once per day",
                "every morning", "every evening", "every night", "nightly",
            ]),
            (.asNeeded, ["as needed", "when needed", "if needed", "prn", "p r n", "on demand"]),
            (MedListSchedule(frequency: .everyOtherDay), ["every other day", "every second day", "alternate days"]),
            (MedListSchedule(frequency: .weekly), ["weekly", "once weekly", "once a week", "once per week", "every week"]),
            (MedListSchedule(frequency: .biweekly), ["every other week", "every second week", "fortnightly"]),
            (MedListSchedule(frequency: .monthly), ["monthly", "once monthly", "once a month", "once per month", "every month"]),
            (MedListSchedule(frequency: .specificDays, weekdays: [2, 3, 4, 5, 6]), ["weekdays", "every weekday", "on weekdays"]),
            (MedListSchedule(frequency: .specificDays, weekdays: [1, 7]), ["weekends", "every weekend", "on weekends"]),
        ]
        var table: [String: MedListSchedule] = [:]
        for (schedule, keys) in groups {
            for key in keys {
                table[key] = schedule
            }
        }
        return table
    }()

    private static let numberWords = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7]

    /// "every 3 days", "every 2 weeks": a day count, as the cadence that stores it.
    private static func interval(_ words: [String]) -> MedListSchedule? {
        guard words.count == 3, words[0] == "every", let count = Int(words[1]) ?? numberWords[words[1]], count > 0 else { return nil }
        let days: Int
        switch words[2] {
        case "day", "days": days = count
        case "week", "weeks": days = count * 7
        default: return nil
        }
        switch days {
        case 1: return MedListSchedule()
        case 2: return MedListSchedule(frequency: .everyOtherDay)
        case 7: return MedListSchedule(frequency: .weekly)
        case 14: return MedListSchedule(frequency: .biweekly)
        case DoseFrequency.intervalRange: return MedListSchedule(frequency: .everyNDays, intervalDays: days)
        default: return nil
        }
    }

    private static let weekdayNumbers: [String: Int] = {
        let names: [(Int, [String])] = [
            (1, ["sun", "sunday", "sundays"]),
            (2, ["mon", "monday", "mondays"]),
            (3, ["tue", "tues", "tuesday", "tuesdays"]),
            (4, ["wed", "weds", "wednesday", "wednesdays"]),
            (5, ["thu", "thur", "thurs", "thursday", "thursdays"]),
            (6, ["fri", "friday", "fridays"]),
            (7, ["sat", "saturday", "saturdays"]),
        ]
        var table: [String: Int] = [:]
        for (number, words) in names {
            for word in words {
                table[word] = number
            }
        }
        return table
    }()

    private static let weekdayFillers: Set<String> = ["and", "on", "every", "each"]

    /// "Mon Wed Fri", "every Monday", "Tuesdays and Thursdays".
    private static func weekdays(_ words: [String]) -> MedListSchedule? {
        var days = Set<Int>()
        for word in words where !weekdayFillers.contains(word) {
            guard let day = weekdayNumbers[word] else { return nil }
            days.insert(day)
        }
        guard !days.isEmpty else { return nil }
        if days.count == 7 { return MedListSchedule() }
        return MedListSchedule(frequency: .specificDays, weekdays: days.sorted())
    }
}

// MARK: - Times

nonisolated enum MedListTimes {
    /// The times of day in a cell as minutes from midnight, sorted, each once:
    /// "08:00 20:00", "8:00 AM; 9 pm", "8h30". `nil` when any part of the cell
    /// is not a clock time, since a dropped time is a dose the schedule loses.
    static func parse(_ text: String) -> [Int]? {
        var cleaned = text.lowercased()
        for (written, plain) in [("a.m.", "am"), ("p.m.", "pm"), ("a.m", "am"), ("p.m", "pm")] {
            cleaned = cleaned.replacingOccurrences(of: written, with: plain)
        }
        let separators: Set<Character> = [";", ",", "/", "&", "|"]
        let tokens = cleaned.split { $0.isWhitespace || separators.contains($0) }.map(String.init)
            .filter { $0 != "and" && $0 != "at" }
        var times: [(hour: Int, minute: Int?, meridiem: String?)] = []
        for token in tokens {
            if token == "am" || token == "pm" {
                guard let last = times.indices.last, times[last].meridiem == nil else { return nil }
                times[last].meridiem = token
                continue
            }
            var body = Substring(token)
            var meridiem: String?
            if body.hasSuffix("am") || body.hasSuffix("pm") {
                meridiem = String(body.suffix(2))
                body = body.dropLast(2)
            }
            let parts = body.split(omittingEmptySubsequences: false) { $0 == ":" || $0 == "h" }
            guard (1 ... 3).contains(parts.count),
                  parts.allSatisfy({ !$0.isEmpty && $0.count <= 2 && $0.allSatisfy(\.isASCIIDigit) }),
                  let hour = Int(parts[0])
            else { return nil }
            times.append((hour, parts.count > 1 ? Int(parts[1]) : nil, meridiem))
        }
        var minutes = Set<Int>()
        for time in times {
            var hour = time.hour
            // A bare number is an hour only beside am or pm; "8" alone could be anything.
            guard let minute = time.minute ?? (time.meridiem == nil ? nil : 0), (0 ..< 60).contains(minute) else { return nil }
            if let meridiem = time.meridiem {
                guard (1 ... 12).contains(hour) else { return nil }
                hour = hour % 12 + (meridiem == "pm" ? 12 : 0)
            }
            guard (0 ..< 24).contains(hour) else { return nil }
            minutes.insert(hour * 60 + minute)
        }
        return minutes.isEmpty ? nil : minutes.sorted()
    }
}

// MARK: - Conversion

/// One med a list row becomes, ready to insert.
struct MedListDraft: Equatable {
    /// The row of the pasted table it came from, the header being row 1.
    let row: Int
    /// The catalog's name when the list's name resolved, else the name as written.
    var substance: String
    var resolved: Bool
    var productName: String?
    var substanceUID: String?
    var isomer: String?
    var releaseForm: String?
    var saltForm: String?
    var amount: Double
    var unit: String
    var route: RouteOfAdministration
    var schedule: MedListSchedule
    /// The day a counted cadence is due on; `nil` for the cadences that need none.
    var startDate: Date?
    /// Minutes from midnight, sorted; empty for no set time and for as needed.
    var reminderTimesMinutes: [Int] = []
    var isQuiet = false

    /// The name the med shows under: the brand it was listed as, else the substance.
    var title: String {
        productName ?? substance
    }
}

/// Why a row produced no med. Each carries the cell as written.
nonisolated enum MedListSkipReason: Error, Equatable, Sendable {
    case noName
    case noDose
    case unreadableDose(String)
    case noUnit(String)
    case unreadableRoute(String)
    case noSchedule
    case unreadableSchedule(String)
    case noStartDate
    case unreadableStartDate(String)
    case unreadableTimes(String)
}

struct MedListSkippedRow: Equatable {
    let row: Int
    /// The med's name as written; empty when the row gave none.
    let name: String
    let reason: MedListSkipReason
}

/// What reading a pasted list yields.
struct MedListConversion: Equatable {
    var drafts: [MedListDraft] = []
    var skipped: [MedListSkippedRow] = []
    /// Names the catalog doesn't know, kept as written, in list order.
    var unresolved: [String] = []
    /// The rows read, header excluded.
    var rowCount = 0
}

nonisolated enum MedListReadError: Error, Equatable, Sendable {
    /// No row of the text is a table header naming a medication column.
    case noTable
}

/// Reads a medication list as an assistant or a person writes it: a CSV or
/// Markdown table with a header row, alone or inside a longer reply.
///
/// A row becomes a med only when its name, dose, unit and schedule are all
/// stated and read exactly. Nothing is filled in on the list's behalf: a dose
/// with no unit, a number that reads two ways ("1,250"), a range, a schedule
/// outside ``MedListSchedule/parse(_:)``'s vocabulary or a counted cadence
/// with no start day leaves the row out with its reason, for the person to add
/// by hand. Only the route falls back, to the substance's own default (oral
/// for a name the catalog doesn't know), as the add form does.
enum MedListParser {
    /// The header row the prompt asks for.
    static let columns = ["Medication", "Dose", "Route", "Schedule", "Times", "Start"]

    /// What to send the assistant. English on purpose, like the CSV export's
    /// header: the reader is the assistant, and the vocabulary it is told to
    /// answer in is the one ``MedListSchedule`` reads.
    static let prompt = """
    List every medication and supplement I take, from what I have told you, as a CSV table in one code block and nothing else. Use exactly this header row:
    
    \(columns.joined(separator: ","))
    
    One row per medication and strength:
    - Medication: the brand or generic name, as I use it.
    - Dose: the amount taken each time, with its unit, such as 27 mg or 50 mcg.
    - Route: oral, sublingual, buccal, inhaled, intranasal, transdermal, subcutaneous, intramuscular, intravenous or rectal. Leave it empty if you do not know.
    - Schedule: one of daily, every other day, every N days, weekly, every 2 weeks, monthly, as needed, or the weekdays it is taken on, such as Mon Wed Fri. For a weekly medication give its weekday if you know it.
    - Times: each time of day it is taken, as 24-hour HH:MM separated by spaces, such as 08:00 20:00. Leave it empty if there is no set time.
    - Start: for every other day, every N days, weekly, every 2 weeks and monthly schedules, a date the dose is due on, as YYYY-MM-DD. Leave it empty otherwise.
    
    Use a period as the decimal mark. If you do not know a dose or a schedule, leave that cell empty. Do not guess.
    """

    private enum Column: CaseIterable {
        case schedule
        case times
        case start
        case name
        case dose
        case unit
        case route
    }

    private static let nameHeaders: Set<String> = ["medications", "medicines", "medication name", "med name"]
    private static let scheduleHeaders: Set<String> = ["schedule", "frequency", "repeats", "repeat", "how often", "cadence"]
    private static let timesHeaders: Set<String> = ["times", "time", "time of day", "times of day", "reminder", "reminders", "reminder times"]
    private static let startHeaders: Set<String> = ["start", "start date", "starts", "starts on", "starting from", "first day"]

    /// How well `header` names `column`, 0–1.
    private static func headerScore(_ column: Column, _ header: String) -> Double {
        let normalized = SpreadsheetColumnRole.normalize(header)
        switch column {
        case .schedule: return scheduleHeaders.contains(normalized) ? 1 : 0
        case .times: return timesHeaders.contains(normalized) ? 1 : 0
        case .start: return startHeaders.contains(normalized) ? 1 : 0
        case .name: return nameHeaders.contains(normalized) ? 1 : SpreadsheetColumnRole.substance.headerScore(header)
        case .dose: return normalized == "strength" ? 1 : SpreadsheetColumnRole.amount.headerScore(header)
        case .unit: return SpreadsheetColumnRole.unit.headerScore(header)
        case .route: return SpreadsheetColumnRole.route.headerScore(header)
        }
    }

    /// Each column's place in a header row; a header goes to the column it
    /// names best, and a column to the first header that names it.
    private static func columnLayout(_ header: [String]) -> [Column: Int] {
        var layout: [Column: Int] = [:]
        for (index, title) in header.enumerated() {
            var best: (column: Column, score: Double)?
            for column in Column.allCases {
                let score = headerScore(column, title)
                if score > (best?.score ?? 0) { best = (column, score) }
            }
            if let best, layout[best.column] == nil { layout[best.column] = index }
        }
        return layout
    }

    // MARK: Finding the table

    /// The pasted text's table, from its header row to the first blank line
    /// or closing Markdown fence after it, so the sentences an assistant
    /// writes around a table are left behind. A Markdown table's pipes are
    /// read as its cells. `nil` when no row is a header.
    static func table(in text: String) -> DelimitedTable? {
        var rows: [String] = []
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let isFence = trimmed.hasPrefix("```")
            var row = String(line)
            if trimmed.hasPrefix("|") {
                let cells = markdownCells(trimmed)
                if isMarkdownRule(cells) { continue }
                row = DelimitedText.write([cells]).trimmingCharacters(in: .newlines)
            }
            if rows.isEmpty {
                if !isFence, isHeader(row) { rows.append(row) }
            } else if isFence || trimmed.isEmpty {
                break
            } else {
                rows.append(row)
            }
        }
        return rows.isEmpty ? nil : DelimitedText.read(rows.joined(separator: "\n"))
    }

    /// A header names the medication column and at least the dose or the
    /// schedule, so a sentence that mentions "medication" is not one.
    private static func isHeader(_ line: String) -> Bool {
        guard let record = DelimitedText.read(line).records.first else { return false }
        let layout = columnLayout(record.cells)
        return layout[.name] != nil && (layout[.dose] != nil || layout[.schedule] != nil)
    }

    private static func markdownCells(_ line: String) -> [String] {
        var cells = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        if cells.first?.isEmpty == true { cells.removeFirst() }
        if cells.last?.isEmpty == true { cells.removeLast() }
        return cells
    }

    /// The `|---|:--:|` row under a Markdown table's header.
    private static func isMarkdownRule(_ cells: [String]) -> Bool {
        !cells.isEmpty && cells.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0 == "-" || $0 == ":" } }
    }

    // MARK: Rows

    static func convert(
        _ text: String,
        resolver: MedListSubstanceResolver,
        calendar: Calendar = .current,
    ) async throws(MedListReadError) -> MedListConversion {
        guard let table = Self.table(in: text), let header = table.records.first else { throw .noTable }
        let layout = columnLayout(header.cells)
        let records = table.records.dropFirst()
        var result = MedListConversion(rowCount: records.count)

        for record in records {
            let typed = layout[.name].map { record.cell($0) } ?? ""
            let row: Row
            do throws(MedListSkipReason) {
                row = try read(record, layout: layout, calendar: calendar)
            } catch {
                result.skipped.append(MedListSkippedRow(row: record.row, name: typed, reason: error))
                continue
            }
            let match = await resolver(typed)
            if match == nil, !result.unresolved.contains(typed) { result.unresolved.append(typed) }
            result.drafts.append(MedListDraft(
                row: record.row,
                substance: match?.name ?? typed,
                resolved: match != nil,
                productName: match?.productName,
                substanceUID: match?.substanceUID,
                isomer: match?.isomer,
                releaseForm: match?.releaseForm,
                saltForm: match?.saltForm,
                amount: row.amount,
                unit: row.unit,
                route: row.route ?? match?.defaultRoute ?? .oral,
                schedule: row.schedule,
                startDate: row.startDate,
                reminderTimesMinutes: row.times,
                isQuiet: match?.isSupplement ?? false,
            ))
        }
        return result
    }

    /// What a row states, before its name is resolved.
    private struct Row {
        var amount: Double
        var unit: String
        /// `nil` when the row names no route.
        var route: RouteOfAdministration?
        var schedule: MedListSchedule
        var startDate: Date?
        var times: [Int] = []
    }

    private static func read(_ record: DelimitedRecord, layout: [Column: Int], calendar: Calendar) throws(MedListSkipReason) -> Row {
        let cell = { (column: Column) -> String in layout[column].map { record.cell($0) } ?? "" }
        guard !cell(.name).isEmpty else { throw .noName }
        let dose = try readDose(cell(.dose), unitCell: cell(.unit))

        let scheduleText = cell(.schedule)
        guard !scheduleText.isEmpty else { throw .noSchedule }
        guard let schedule = MedListSchedule.parse(scheduleText) else { throw .unreadableSchedule(scheduleText) }
        var row = Row(amount: dose.amount, unit: dose.unit, schedule: schedule)

        if schedule.needsStartDate {
            let startText = cell(.start)
            guard !startText.isEmpty else { throw .noStartDate }
            guard let start = day(startText, calendar: calendar) else { throw .unreadableStartDate(startText) }
            row.startDate = start
        }

        let timesText = cell(.times)
        if !schedule.isAsNeeded, !timesText.isEmpty {
            guard let times = MedListTimes.parse(timesText) else { throw .unreadableTimes(timesText) }
            row.times = times
        }

        let routeText = cell(.route)
        if !routeText.isEmpty {
            guard let route = SpreadsheetRouteParser.route(from: routeText) else { throw .unreadableRoute(routeText) }
            row.route = route
        }
        return row
    }

    /// One exact amount and its unit, from the dose cell and, for a bare
    /// number, the unit column.
    private static func readDose(_ text: String, unitCell: String) throws(MedListSkipReason) -> (amount: Double, unit: String) {
        guard !text.isEmpty else { throw .noDose }
        let evidence = SpreadsheetNumberEvidence.collect([text])
        guard evidence.ambiguous == 0,
              let dose = SpreadsheetDoseParser.parse(text, style: evidence.settled ?? .point),
              let amount = dose.amount, amount > 0, dose.leftover == nil, !dose.isApproximate
        else { throw .unreadableDose(text) }
        switch dose.unit.map(SpreadsheetUnitReading.unit) ?? SpreadsheetUnits.reading(ofUnitCell: unitCell) {
        case let .unit(unit): return (amount, unit)
        case let .unsupported(expression): throw .unreadableDose("\(text) \(expression)")
        case nil: throw .noUnit(text)
        }
    }

    /// A `YYYY-MM-DD` day in `calendar`, at its start; `nil` for any other
    /// spelling or a day the calendar doesn't have.
    static func day(_ text: String, calendar: Calendar) -> Date? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isASCIIDigit) }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day))
        else { return nil }
        let read = calendar.dateComponents([.year, .month, .day], from: date)
        guard read.year == year, read.month == month, read.day == day else { return nil }
        return calendar.startOfDay(for: date)
    }
}

private nonisolated extension Character {
    var isASCIIDigit: Bool {
        isASCII && isNumber
    }
}
