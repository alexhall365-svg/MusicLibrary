import SwiftUI
import UIKit

/// What to share: one score, a folder of scores or a setlist.
struct ExportRequest: Identifiable {
    let id = UUID()
    let scores: [Score]
    /// Used for a combined PDF's file name and the sheet's title.
    let name: String
    /// Setlists default to one PDF in order; folders to one file per score.
    var combineByDefault = false
}

extension View {
    /// Shows the share options for `request`, then the system share sheet.
    func exportSheet(_ request: Binding<ExportRequest?>) -> some View {
        sheet(item: request) { request in
            ExportSheet(request: request)
        }
    }
}

/// Options for sharing scores as PDFs (markings, one file or several), then
/// the system share sheet: AirDrop, Mail, Messages, Save to Files, Print.
struct ExportSheet: View {
    let request: ExportRequest

    @Environment(\.dismiss) private var dismiss
    @AppStorage("export.myMarkings") private var myMarkings = true
    @AppStorage("export.directorMarkings") private var directorMarkings = true
    @State private var combine: Bool
    @State private var isExporting = false
    @State private var progress = 0.0
    @State private var errorMessage: String?

    init(request: ExportRequest) {
        self.request = request
        _combine = State(initialValue: request.combineByDefault)
    }

    private var scores: [Score] { request.scores }
    private var pageCount: Int { scores.reduce(0) { $0 + $1.pageCount } }
    /// Members of a group can include the director's markings on its music.
    private var hasGroupMusic: Bool { scores.contains { CloudLibrary.isJoined($0.cloudLibrary) } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent(scores.count == 1 ? scores[0].displayTitle : request.name) {
                        Text(summary)
                    }
                }

                Section {
                    Toggle("My Markings", isOn: $myMarkings)
                    if hasGroupMusic {
                        Toggle("Director's Markings", isOn: $directorMarkings)
                    }
                } header: {
                    Text("Include")
                } footer: {
                    Text("Markings are added to the shared copy only. Your library isn't changed.")
                }

                if scores.count > 1 {
                    Section {
                        Picker("Format", selection: $combine) {
                            Text("One PDF").tag(true)
                            Text("Separate PDFs").tag(false)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } header: {
                        Text("Format")
                    } footer: {
                        Text(combine
                             ? "All \(scores.count) scores in one file, in this order."
                             : "One file for each score.")
                    }
                }

                if isExporting {
                    Section {
                        ProgressView(value: progress) {
                            Text("Preparing PDF…")
                        }
                    }
                }
            }
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await export() }
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .labelStyle(.titleAndIcon)
                    }
                    .disabled(isExporting || scores.isEmpty)
                }
            }
            .alert("Couldn't Share", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isExporting)
    }

    private var summary: String {
        let pages = "\(pageCount) page\(pageCount == 1 ? "" : "s")"
        return scores.count == 1 ? pages : "\(scores.count) scores · \(pages)"
    }

    private func export() async {
        isExporting = true
        progress = 0
        defer { isExporting = false }
        ScoreExporter.clearOldExports()
        var options = ScoreExporter.Options()
        options.myMarkings = myMarkings
        options.directorMarkings = hasGroupMusic && directorMarkings
        options.combine = combine
        options.combinedName = request.name
        let items = ScoreExporter.items(for: scores)
        do {
            let urls = try await ScoreExporter.export(items, options: options) { done, total in
                Task { @MainActor in progress = Double(done) / Double(total) }
            }
            presentShareSheet(urls)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func presentShareSheet(_ urls: [URL]) {
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            if completed { dismiss() }
        }
        guard let presenter = ChoirSharingPresenter.topViewController() else { return }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 60, width: 1, height: 1)
            popover.permittedArrowDirections = [.down]
        }
        presenter.present(controller, animated: true)
    }
}
