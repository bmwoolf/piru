import Foundation
import SwiftData

// MARK: - Med list import

extension DataExportImport {
    /// How a med list import landed.
    struct MedListImportOutcome: Equatable {
        let imported: Int
        /// Meds My Meds already held, from an earlier import of the same list
        /// or added by hand.
        let duplicates: Int
    }

    /// Adds the drafts a ``MedListParser`` produced to My Meds, after the meds
    /// already there, skipping any My Meds already holds
    /// (``medListDuplicates(_:context:)``), and saves.
    ///
    /// Each med is stored as the add form stores it: an as-needed med keeps no
    /// times, a supplement is a Quiet med and so a background one, and a
    /// cadence that counts from no day starts `now`. The caller reschedules
    /// reminders (``DoseNotificationManager/syncMedReminders(in:)``).
    @MainActor
    @discardableResult
    static func importMedList(_ drafts: [MedListDraft], context: ModelContext, now: Date = .now) throws -> MedListImportOutcome {
        let existing = (try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []
        let duplicates = medListDuplicates(drafts, existing: existing)
        var sortOrder = (existing.map(\.sortOrder).max() ?? -1) + 1
        var imported = 0
        for (draft, isDuplicate) in zip(drafts, duplicates) where !isDuplicate {
            let schedule = draft.schedule
            context.insert(DailyDoseItem(
                substance: draft.substance,
                amount: draft.amount,
                unit: draft.unit,
                route: draft.route,
                sortOrder: sortOrder,
                frequency: schedule.isAsNeeded ? .daily : schedule.frequency,
                frequencyDays: schedule.weekdays,
                frequencyIntervalDays: schedule.intervalDays,
                startDate: draft.startDate ?? now,
                isBackgroundMed: draft.isQuiet,
                substanceUID: draft.substanceUID,
                isomer: draft.isomer,
                releaseForm: draft.releaseForm,
                saltForm: draft.saltForm,
                productName: draft.productName,
                reminderTimesMinutes: schedule.isAsNeeded ? [] : draft.reminderTimesMinutes,
                isQuiet: draft.isQuiet,
                isAsNeeded: schedule.isAsNeeded,
            ))
            sortOrder += 1
            imported += 1
        }
        try context.save()
        return MedListImportOutcome(imported: imported, duplicates: duplicates.count { $0 })
    }

    /// Per draft, whether My Meds already holds it.
    @MainActor
    static func medListDuplicates(_ drafts: [MedListDraft], context: ModelContext) -> [Bool] {
        medListDuplicates(drafts, existing: (try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? [])
    }

    /// Per draft, whether `existing` already holds it: the same substance,
    /// under the same product, at the same amount, unit and route. Importing a
    /// list twice adds each med once, while a second strength of a med already
    /// there is a med of its own. Each held med answers for one draft, and
    /// drafts are never matched against each other.
    @MainActor
    static func medListDuplicates(_ drafts: [MedListDraft], existing: [DailyDoseItem]) -> [Bool] {
        var held: [String: Int] = [:]
        for item in existing {
            let key = medListDedupKey(
                substance: item.substance, productName: item.productName, amount: item.amount, unit: item.unit, route: item.route,
            )
            held[key, default: 0] += 1
        }
        return drafts.map { draft in
            let key = medListDedupKey(
                substance: draft.substance, productName: draft.productName, amount: draft.amount, unit: draft.unit, route: draft.route,
            )
            guard let count = held[key], count > 0 else { return false }
            held[key] = count - 1
            return true
        }
    }

    private static func medListDedupKey(
        substance: String, productName: String?, amount: Double, unit: String, route: RouteOfAdministration,
    ) -> String {
        "\(substance.lowercased())|\((productName ?? "").lowercased())|\(amount)|\(SpreadsheetUnits.normalized(unit).lowercased())|\(route.rawValue)"
    }
}
