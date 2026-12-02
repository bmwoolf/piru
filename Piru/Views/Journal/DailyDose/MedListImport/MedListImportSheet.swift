import SwiftData
import SwiftUI

/// Adds a whole list of meds to My Meds at once: copy a prompt for an AI
/// assistant that already knows the list, paste its reply, check what Piru
/// read, then import. Piru talks to no assistant itself; the person carries
/// the text both ways. Each step is its own view fed only what it shows; the
/// work lives in ``MedListImportModel``.
struct MedListImportSheet: View {
    @Environment(\.modelContext) private var modelContext
    /// Presented as a local sheet from the My Meds hub, like the add form, so
    /// dismissal is the environment's.
    @Environment(\.dismiss) private var dismiss
    @State private var model = MedListImportModel()

    var body: some View {
        NavigationStack {
            content
                .themedPage()
                .navigationTitle(title)
                .inlineNavigationTitle()
                .toolbar { toolbar }
        }
        .alert("Import Failed", isPresented: errorBinding, presenting: model.errorMessage) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.step {
        case .paste:
            MedListPasteStep(text: $model.text, promptCopied: model.promptCopied) { model.copyPrompt() }
        case .preview:
            if let conversion = model.conversion {
                MedListPreviewStep(
                    additions: model.additions,
                    duplicateCount: model.duplicateCount,
                    skipped: conversion.skipped,
                    unresolved: conversion.unresolved,
                )
            }
        case let .done(outcome):
            MedListDoneStep(outcome: outcome)
        }
    }

    private var title: LocalizedStringKey {
        switch model.step {
        case .paste: "Import a List"
        case .preview: "Preview"
        case .done: "Imported"
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            switch model.step {
            case .preview:
                Button("Back") { model.backToPaste() }
            case .done:
                EmptyView()
            case .paste:
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Close")
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            switch model.step {
            case .paste:
                Button("Next") {
                    Task { await model.read(context: modelContext) }
                }
                .disabled(!model.canRead)
            case .preview:
                Button("Import") { model.commit(context: modelContext) }
                    .disabled(model.isWorking || model.additions.isEmpty)
            case .done:
                Button("Done") { dismiss() }
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
    }
}

// MARK: - Paste the reply

private struct MedListPasteStep: View {
    @Binding var text: String
    let promptCopied: Bool
    let onCopyPrompt: () -> Void

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Image(systemName: "list.clipboard")
                        .font(.largeTitle)
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    Text("Bring in a list of meds an AI assistant already knows. Copy the prompt and send it there, then paste the reply below. Piru shows you what it read before anything is saved.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, Spacing.sm)
                .listRowBackground(CardBackground())

                Button(action: onCopyPrompt) {
                    if promptCopied {
                        Label("Prompt Copied", systemImage: "checkmark")
                    } else {
                        Label("Copy Prompt", systemImage: "doc.on.doc")
                    }
                }
                .listRowBackground(CardBackground())
            } footer: {
                Text("Piru sends nothing anywhere. The prompt goes where you paste it, and the reply comes back the same way.")
            }

            Section {
                TextEditor(text: $text)
                    .font(.footnote.monospaced())
                    .frame(minHeight: 180)
                    .autocorrectionDisabled()
                    .neverAutocapitalize()
                    .accessibilityLabel("Reply")
                    .listRowBackground(CardBackground())
            } header: {
                Text("Reply")
            } footer: {
                Text("A list you write yourself works too: a table with the columns Medication, Dose, Route, Schedule, Times and Start.")
            }
        }
    }
}

// MARK: - Preview

/// What the import will do: how many meds it adds, how many My Meds already
/// holds, which names the library doesn't know, each med as it will be saved,
/// and the rows it leaves out with the reason for each.
private struct MedListPreviewStep: View {
    let additions: [MedListDraft]
    let duplicateCount: Int
    let skipped: [MedListSkippedRow]
    let unresolved: [String]

    private static let skippedShown = 20

    var body: some View {
        List {
            Section {
                MedListSummaryRow(title: "Meds to add", value: additions.count)
                if duplicateCount > 0 {
                    MedListSummaryRow(title: "Already in My Meds", value: duplicateCount)
                }
                if !skipped.isEmpty {
                    MedListSummaryRow(title: "Rows left out", value: skipped.count)
                }
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Nothing is saved until you tap Import.")
                    Text("An assistant can get a dose or a schedule wrong. Check each med against its label.")
                }
            }

            if !unresolved.isEmpty {
                Section("Worth Checking") {
                    Label {
                        Text(MedListImportCopy.unresolved(unresolved))
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "info.circle").foregroundStyle(Theme.accent).accessibilityHidden(true)
                    }
                    .font(.footnote)
                    .listRowBackground(CardBackground())
                }
            }

            if !additions.isEmpty {
                Section {
                    ForEach(additions, id: \.row) { draft in
                        MedListDraftRow(draft: draft)
                    }
                } header: {
                    Text("Meds to add")
                } footer: {
                    if additions.contains(where: { !$0.reminderTimesMinutes.isEmpty }) {
                        Text("A med with times gets a reminder at each one.")
                    }
                }
            }

            if !skipped.isEmpty {
                Section {
                    ForEach(skipped.prefix(Self.skippedShown), id: \.row) { row in
                        Text(MedListImportCopy.skipped(row))
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryLabel)
                            .listRowBackground(CardBackground())
                    }
                } header: {
                    Text("Left Out")
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        if skipped.count > Self.skippedShown {
                            Text("And \(skipped.count - Self.skippedShown) more.")
                        }
                        Text("Piru fills in no dose or schedule a row leaves unclear. Add these in My Meds yourself.")
                    }
                }
            }
        }
    }
}

private struct MedListSummaryRow: View {
    let title: LocalizedStringKey
    let value: Int

    var body: some View {
        LabeledContent(title) {
            Text("\(value)").foregroundStyle(Theme.secondaryLabel).monospacedDigit()
        }
        .listRowBackground(CardBackground())
    }
}

/// A med as it will be saved: its name and dose, then route, schedule and times.
private struct MedListDraftRow: View {
    let draft: MedListDraft

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(alignment: .firstTextBaseline) {
                Text(draft.title).font(.body.weight(.medium))
                Spacer(minLength: Spacing.md)
                Text(amountText).foregroundStyle(Theme.secondaryLabel).monospacedDigit()
            }
            Text(MedListImportCopy.detail(draft))
                .captionSecondary()
                .lineLimit(2)
        }
        .listRowBackground(CardBackground())
        .accessibilityElement(children: .combine)
    }

    private var amountText: String {
        "\(draft.amount.doseFormatted) \(draft.unit)"
    }
}

// MARK: - Done

private struct MedListDoneStep: View {
    let outcome: DataExportImport.MedListImportOutcome

    var body: some View {
        List {
            Section {
                LabeledContent("Meds added") {
                    Text("\(outcome.imported)").foregroundStyle(Theme.secondaryLabel)
                }
                .listRowBackground(CardBackground())
                if outcome.duplicates > 0 {
                    LabeledContent("Already in My Meds") {
                        Text("\(outcome.duplicates)").foregroundStyle(Theme.secondaryLabel)
                    }
                    .listRowBackground(CardBackground())
                }
            } footer: {
                Text("Each med is in My Meds, where you can change its schedule, times and reminders.")
            }
        }
    }
}
