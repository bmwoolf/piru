import Foundation
import SwiftData

/// Everything behind the med list import sheet: the pasted text, what it
/// reads as, which of its meds My Meds already holds, and committing the
/// rest. The views only present.
@Observable
@MainActor
final class MedListImportModel {
    enum Step: Equatable {
        case paste
        case preview
        case done(DataExportImport.MedListImportOutcome)
    }

    private(set) var step = Step.paste
    var text = ""
    private(set) var conversion: MedListConversion?
    /// The meds the import will add: what the list read as, less what My Meds
    /// already holds.
    private(set) var additions: [MedListDraft] = []
    private(set) var duplicateCount = 0
    private(set) var isWorking = false
    private(set) var promptCopied = false
    var errorMessage: String?

    var canRead: Bool {
        !isWorking && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func copyPrompt() {
        PlatformPasteboard.copy(MedListParser.prompt)
        promptCopied = true
    }

    func read(context: ModelContext) async {
        isWorking = true
        defer { isWorking = false }
        await SubstanceStore.shared.ensureAllLoaded()
        do {
            let conversion = try await MedListParser.convert(text, resolver: MedListSubstanceMatch.library)
            let duplicates = DataExportImport.medListDuplicates(conversion.drafts, context: context)
            self.conversion = conversion
            additions = zip(conversion.drafts, duplicates).filter { !$0.1 }.map(\.0)
            duplicateCount = duplicates.count { $0 }
            step = .preview
        } catch {
            errorMessage = String(localized: "Piru found no table of meds in this text. Paste the assistant's whole reply, header row included.")
        }
    }

    func backToPaste() {
        step = .paste
    }

    func commit(context: ModelContext) {
        guard let conversion else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let outcome = try DataExportImport.importMedList(conversion.drafts, context: context)
            // Times, the Quiet grouping and the Ask Again cadence all feed the
            // pending-notification set, as after the add form's save.
            DoseNotificationManager.syncMedReminders(in: context)
            step = .done(outcome)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
