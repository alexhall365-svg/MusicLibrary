import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Labels every PDF in a folder without importing anything, and exports a CSV
/// to compare with a sheet of correct answers. For measuring labelling accuracy
/// and speed on a real device.
struct LabellingTestView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var choosingFolder = false
    @State private var isRunning = false
    @State private var progress = (done: 0, total: 0)
    @State private var current = ""
    @State private var rows: [LabellingTestRow] = []
    @State private var reportURL: URL?
    @State private var message: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                Text("Choose a folder of PDFs. Each one is labelled exactly as if it were imported, but nothing is added to your library. You get a CSV of the results and timings to compare with the correct answers.")
                    .font(.callout)
                Button {
                    choosingFolder = true
                } label: {
                    Label("Choose Folder…", systemImage: "folder")
                }
                .disabled(isRunning)
            }

            if isRunning {
                Section("Running") {
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    Text("\(progress.done) of \(progress.total): \(current)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Button("Stop", role: .destructive) { task?.cancel() }
                }
            }

            if let message {
                Section { Text(message).font(.footnote) }
            }

            if let reportURL {
                Section("Results") {
                    ShareLink(item: reportURL) {
                        Label("Share Results CSV", systemImage: "square.and.arrow.up")
                    }
                    ForEach(rows, id: \.fileName) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.failed ? "Couldn't be read" : (row.metadata.title.isEmpty ? "No title" : row.metadata.title))
                                .font(.subheadline.weight(.medium))
                            Text([row.metadata.composer, ScoreCategory.derive(scoring: row.metadata.scoring, genre: row.metadata.genre)?.label ?? "",
                                  row.metadata.isCollection ? "\(row.metadata.contents.count) pieces" : "",
                                  String(format: "%.1fs", row.labelSeconds + row.scanSeconds)]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(row.fileName)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Labelling Test")
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let folder) = result {
                task = Task { await run(folder: folder) }
            }
        }
    }

    private func run(folder: URL) async {
        let library = (try? modelContext.fetch(FetchDescriptor<Score>())) ?? []
        guard let pipeline = LabellingPipeline.appleIntelligence(library: library) else {
            message = AppleIntelligence.status.message
            return
        }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }

        let pdfs = ImportService.collectFiles(from: [folder]).pdfs
        guard !pdfs.isEmpty else {
            message = "No PDFs in that folder."
            return
        }
        isRunning = true
        rows = []
        reportURL = nil
        message = nil
        progress = (0, pdfs.count)
        defer {
            isRunning = false
            ReferenceCatalog.releaseShared()
        }

        for url in pdfs {
            if Task.isCancelled { break }
            current = url.lastPathComponent
            var row = LabellingTestRow(fileName: url.lastPathComponent)
            if let result = await pipeline.label(fileURL: url, fileName: url.lastPathComponent) {
                var suggestion = result.suggestion
                row.labelSeconds = result.seconds
                if result.shouldScanForPieces {
                    row.scannedForPieces = true
                    let start = Date()
                    let items = await pipeline.scanForPieces(fileURL: url)
                    let pdfTitle = await LabellingPipeline.read(url)?.title
                    LabellingPipeline.applyContents(items, to: &suggestion, fileName: url.lastPathComponent, pdfTitle: pdfTitle)
                    row.scanSeconds = Date().timeIntervalSince(start)
                }
                row.metadata = suggestion.metadata
                row.confidence = suggestion.confidence["*"]
                row.flags = suggestion.flags
            } else {
                row.failed = true
            }
            rows.append(row)
            progress.done += 1
        }

        let name = "Labelling test \(Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))).csv"
            .replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try LabellingTestReport.csv(rows).write(to: url, atomically: true, encoding: .utf8)
            reportURL = url
            let total = rows.reduce(0) { $0 + $1.labelSeconds + $1.scanSeconds }
            message = "Labelled \(rows.count) PDF\(rows.count == 1 ? "" : "s") in \(Int(total.rounded())) seconds."
        } catch {
            message = "Couldn't save the results: \(error.localizedDescription)"
        }
    }
}
