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
    @AppStorage("labelling.batchSize") private var batchSize = 50
    @State private var exportedFiles: [URL] = []
    @State private var progressText: String?
    @State private var showingFileImporter = false
    @State private var copied = false
    @State private var showingPaywall = false

    /// Scores this person can change (not music in a group they only view).
    private var scores: [Score] { allScores.filter { CloudSync.shared.canEdit($0) } }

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
                Text("25").tag(25)
                Text("50").tag(50)
                Text("100").tag(100)
                Text("All in one").tag(0)
            }
            Button {
                withPro { Task { await export(targetScores, includeText: true, stem: "Scores to label") } }
            } label: {
                Label("Prepare File", systemImage: "square.and.arrow.up")
            }
            .disabled(targetScores.isEmpty || progressText != nil)

            if let progressText {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(progressText).foregroundStyle(.secondary)
                }
            }
            ForEach(exportedFiles, id: \.self) { url in
                ShareLink(item: url) {
                    Label(url.lastPathComponent, systemImage: "doc.text")
                }
            }
        } header: {
            Text("Step 1: Prepare a File")
        } footer: {
            Text("The file holds each score's name and the text on its first pages, so the assistant can identify it. The PDFs themselves aren't included. Tap a file to share it with your AI assistant's app, or save it to Files.")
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
            Text("Start a new chat, attach one file, paste this message and send. Use a new chat for each file. The detailed instructions are inside the file.")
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
            Text("You'll see every change before anything is saved. Anything the assistant was unsure about is highlighted.")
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
        do {
            exportedFiles = try MetadataExporter.writeFiles(
                for: list,
                includeText: includeText,
                batchSize: batchSize > 0 ? batchSize : nil,
                fileStem: stem)
        } catch {
            appState.alert = AppAlert(title: "Export Failed", message: error.localizedDescription)
        }
        progressText = nil
    }
}
