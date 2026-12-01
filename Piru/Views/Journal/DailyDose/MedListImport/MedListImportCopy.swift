import Foundation

/// The med list import's words for schedules, drafts and left-out rows.
enum MedListImportCopy {
    /// "Daily", "Every 5 days", "Mon, Wed, Fri", "As needed".
    static func schedule(_ schedule: MedListSchedule) -> String {
        if schedule.isAsNeeded { return String(localized: "As needed") }
        switch schedule.frequency {
        case .everyNDays:
            return String(localized: "Every \(schedule.intervalDays) days")
        case .specificDays:
            let symbols = Calendar.current.shortWeekdaySymbols
            return schedule.weekdays.compactMap { symbols.indices.contains($0 - 1) ? symbols[$0 - 1] : nil }.joined(separator: ", ")
        default:
            return String(localized: schedule.frequency.shortLabel)
        }
    }

    /// The line under a draft's name: the substance behind a brand, the
    /// route, the schedule with its start day, and the times.
    static func detail(_ draft: MedListDraft) -> String {
        var parts: [String] = []
        if draft.productName != nil { parts.append(draft.substance) }
        parts.append(String(localized: draft.route.localizedName))
        parts.append(schedule(draft.schedule))
        if let start = draft.startDate {
            parts.append(String(localized: "from \(start.formatted(date: .abbreviated, time: .omitted))"))
        }
        if !draft.reminderTimesMinutes.isEmpty {
            parts.append(draft.reminderTimesMinutes.map(MedTimeGroup.clockText).joined(separator: ", "))
        }
        return parts.joined(separator: " · ")
    }

    /// Names the catalog doesn't know, in the spreadsheet import's words.
    static func unresolved(_ names: [String]) -> String {
        SpreadsheetImportCopy.warning(.unresolvedSubstances(names))
    }

    static func skipped(_ row: MedListSkippedRow) -> String {
        let reason = reason(row.reason)
        return row.name.isEmpty ? String(localized: "Row \(row.row): \(reason)") : "\(row.name): \(reason)"
    }

    private static func reason(_ reason: MedListSkipReason) -> String {
        switch reason {
        case .noName:
            String(localized: "no med name")
        case .noDose:
            String(localized: "no dose")
        case let .unreadableDose(text):
            String(localized: "“\(text)” isn't one exact dose")
        case let .noUnit(text):
            String(localized: "the dose “\(text)” has no unit")
        case let .unreadableRoute(text):
            String(localized: "“\(text)” isn't a route Piru knows")
        case .noSchedule:
            String(localized: "no schedule")
        case let .unreadableSchedule(text):
            String(localized: "“\(text)” isn't a schedule Piru can read")
        case .noStartDate:
            String(localized: "this schedule counts from a day, and the list gives none")
        case let .unreadableStartDate(text):
            String(localized: "“\(text)” isn't a start date written as YYYY-MM-DD")
        case let .unreadableTimes(text):
            String(localized: "“\(text)” isn't a list of clock times")
        }
    }
}
