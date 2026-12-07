import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Labelling with an external AI assistant, for more careful results than the
/// on-device model: export a file, ask the assistant, then import and review its
/// reply. Part of Pro.
struct ExternalAILabellingView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Score.dateAdded) private var allScores: [Score]
    @AppStorage("labelling.onlyMissing") private var onlyMissing = true
    /// Small files: a reply for many scores is too long for most assistants.
    @AppStorage("labelling.scoresPerFile") private var batchSize = 20
    @State private var exportedFiles: [ExportedFile] = []
    @State private var progressText: String?
    @State private var showingFileImporter = false
    @State private var copied = false
    @State private var showingPaywall = false

    /// Scores this person can change: their own and music in groups they host
    /// (not groups they've only joined), each PDF once.
    private var scores: [Score] { LibraryFilter.uniqueByFile(allScores.filter { CloudSync.shared.canEdit($0) }) }

    /// Anthologies get a file each (with page images); the rest share files.
    private var fileCount: Int {
        let anthologies = targetScores.filter(MetadataExporter.isLikelyAnthology).count
        let others = targetScores.count - anthologies
        return anthologies + (others + batchSize - 1) / max(batchSize, 1)
    }

    private var targetScores: [Score] {
        onlyMissing ? scores.filter(\.needsAttention) : scores
    }

    /// Runs `action` with Pro, otherwise shows the Pro screen.
    private func withPro(_ action: () -> Void) {
        if appState.pro.isPro { action() } else { showingPaywall = true }
    }

    var body: some View {
        Form {
            Section {
                Text("For the most careful labelling, you can ask an AI assistant you already use. You send it a file from here, it sends back the details, and you check every change before it's saved.")
                    .font(.callout)
                Toggle("Only scores that need details", isOn: $onlyMissing)
                LabeledContent("Scores", value: "\(targetScores.count)")
                if fileCount > 1 {
                    LabeledContent("Files", value: "\(fileCount)")
                }
            }

            if !appState.pro.isPro {
                Section {
                    Button {
                        showingPaywall = true
                    } label: {
                        Label("Labelling with an AI assistant is part of Pro: a one-time unlock. Tap to see what's included.", systemImage: "sparkles")
                    }
                }
            }

            exportSection
            askSection
            importSection

            Section {
                Button("Export All Details Without Page Text", systemImage: "square.and.arrow.up.on.square") {
                    withPro { Task { await export(scores, includeText: false, stem: "Library details") } }
                }
                .disabled(scores.isEmpty || progressText != nil)
            } header: {
                Text("Edit Existing Details")
            } footer: {
                Text("Every score's current details in the same format, for tidying up with an AI assistant (for example \"use Surname, Forenames for every composer\") and importing back here.")
            }
        }
        .navigationTitle("Label with an AI Assistant")
        .sheet(isPresented: $showingPaywall) { PaywallView() }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.json, .plainText],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                coordinator.importMetadataFile(at: url)
            }
        }
    }

    private var coordinator: ImportCoordinator {
        ImportCoordinator(context: modelContext, appState: appState)
    }

    private var exportSection: some View {
        Section {
            Picker("Scores per file", selection: $batchSize) {
                Text("10").tag(10)
                Text("20").tag(20)
                Text("30").tag(30)
            }
            Button {
                withPro { Task { await export(targetScores, includeText: true, stem: "Scores to label") } }
            } label: {
                Label(fileCount > 1 ? "Prepare \(fileCount) Files" : "Prepare File", systemImage: "square.and.arrow.up")
            }
            .disabled(targetScores.isEmpty || progressText != nil)

            if let progressText {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(progressText).foregroundStyle(.secondary)
                }
            }
            ForEach(exportedFiles) { file in
                ShareLink(items: file.items) {
                    if let title = file.title {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title)
                                Text("Book of pieces: file and page images, send both together")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "books.vertical")
                        }
                    } else {
                        Label(file.json.lastPathComponent, systemImage: "doc.text")
                    }
                }
            }
        } header: {
            Text("Step 1: Prepare the Files")
        } footer: {
            Text("A large library is split into several small files, because a reply for many scores at once is too long for most assistants. Each file holds the scores' names and the text on their first pages (not the PDFs). A book of several pieces gets its own file plus pictures of the top of every page, so the assistant can find each piece. Tap a file to share it with your AI assistant's app, or save it to Files.")
        }
    }

    private var askSection: some View {
        Section {
            Text(ExternalAIInstructions.chatMessage)
                .font(.callout)
                .textSelection(.enabled)
            Button(copied ? "Copied" : "Copy Message", systemImage: copied ? "checkmark" : "doc.on.doc") {
                UIPasteboard.general.string = ExternalAIInstructions.chatMessage
                copied = true
            }
        } header: {
            Text("Step 2: Ask the Assistant")
        } footer: {
            Text("For each file: start a new chat, attach the file (for a book, attach its page images too), paste this message and send. The detailed instructions are inside the file.")
        }
    }

    private var importSection: some View {
        Section {
            Button("Paste the Reply", systemImage: "doc.on.clipboard") {
                guard appState.pro.isPro else {
                    showingPaywall = true
                    return
                }
                guard let text = UIPasteboard.general.string, !text.trimmed.isEmpty else {
                    appState.alert = AppAlert(
                        title: "Nothing to Paste",
                        message: "Copy the assistant's whole reply first (most apps have a copy button under it), then try again.")
                    return
                }
                coordinator.importMetadata(Data(text.utf8), title: "AI Assistant's Suggestions")
            }
            Button("Choose a Reply File…", systemImage: "folder") {
                withPro { showingFileImporter = true }
            }
        } header: {
            Text("Step 3: Check and Save")
        } footer: {
            Text("Do this after each reply, then go on to the next file. You'll see every change before anything is saved, with anything the assistant was unsure about highlighted. If a reply was cut off, the scores it finished are still imported; send that file again in a new chat for the rest.")
        }
    }

    private func export(_ list: [Score], includeText: Bool, stem: String) async {
        exportedFiles = []
        if includeText {
            let needingText = list.filter { $0.extractedText == nil }
            for (index, score) in needingText.enumerated() {
                progressText = "Reading score \(index + 1) of \(needingText.count)…"
                score.extractedText = await TextExtractor.extractText(from: score.fileURL)
                if index % 20 == 19 { try? modelContext.save() }
            }
            try? modelContext.save()
        }
        progressText = "Writing files…"
        let titles = includeText ? await MetadataExporter.pdfTitles(for: list) : [:]
        do {
            var files = try MetadataExporter.writeFiles(
                for: list,
                includeText: includeText,
                batchSize: includeText ? max(batchSize, 1) : nil,
                fileStem: stem,
                pdfTitles: titles)
            // Pictures of the page tops for each book, one page at a time in the background.
            for index in files.indices {
                guard let destination = files[index].pageImages, let source = files[index].source else { continue }
                progressText = "Making page images for \(files[index].title ?? "a book")…"
                let made = await Task.detached(priority: .userInitiated) {
                    (try? PageTopsSheet.write(from: source, to: destination)) != nil
                }.value
                if !made { files[index].pageImages = nil }
            }
            exportedFiles = files
        } catch {
            appState.alert = AppAlert(title: "Export Failed", message: error.localizedDescription)
        }
        progressText = nil
    }
}
