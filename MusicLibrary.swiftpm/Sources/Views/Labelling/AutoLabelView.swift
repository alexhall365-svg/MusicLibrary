import SwiftUI
import SwiftData

/// Fill in titles, composers and more for many scores at once with Apple
/// Intelligence, on the device. Every suggestion is reviewed before it's saved.
struct AutoLabelView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Score.dateAdded) private var allScores: [Score]
    @AppStorage("labelling.onlyMissing") private var onlyMissing = true
    @AppStorage(AppleIntelligence.autoLabelOnImportKey) private var autoLabelOnImport = true
    @State private var aiStatus: AppleIntelligenceStatus = .unavailable("Checking…")
    @State private var showingPaywall = false
    @State private var confirmRescan = false

    /// Scores this person can change (not music in a group they only view).
    private var scores: [Score] { allScores.filter { CloudSync.shared.canEdit($0) } }

    private var targetScores: [Score] {
        onlyMissing ? scores.filter(\.needsAttention) : scores
    }

    var body: some View {
        let labeler = appState.autoLabeler
        Form {
            Section {
                Text("Fill in titles, composers and more for many scores at once. Apple Intelligence works on this \(UIDevice.current.model), privately and offline, and you review every suggestion before it's saved.")
                    .font(.callout)
                Toggle("Only scores that need details", isOn: $onlyMissing)
                LabeledContent("Scores", value: "\(targetScores.count)")
            }

            if !appState.pro.isPro {
                Section {
                    Button {
                        showingPaywall = true
                    } label: {
                        Label("Auto-labelling is part of Pro: a one-time unlock. Tap to see what's included.", systemImage: "sparkles")
                    }
                }
            }

            Section {
                HStack {
                    Text("Status")
                    Spacer()
                    Image(systemName: aiStatus.isAvailable ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(aiStatus.isAvailable ? Color.green : Color.secondary)
                        .accessibilityHidden(true)
                    Text(aiStatus.isAvailable ? "Ready" : "Unavailable")
                        .foregroundStyle(aiStatus.isAvailable ? Color.green : Color.secondary)
                }
                .accessibilityElement(children: .combine)
                if !aiStatus.isAvailable {
                    Text(aiStatus.message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Toggle("Fill in details when importing", isOn: $autoLabelOnImport)
                    .disabled(!aiStatus.isAvailable)
                Button {
                    if appState.pro.isPro {
                        labeler.start(targetScores.map(\.id), mode: .review, context: modelContext, appState: appState)
                    } else {
                        showingPaywall = true
                    }
                } label: {
                    Label("Label \(targetScores.count) Score\(targetScores.count == 1 ? "" : "s") on This \(UIDevice.current.model)", systemImage: "sparkles")
                }
                .disabled(!aiStatus.isAvailable || labeler.isRunning || targetScores.isEmpty)
                Button {
                    if appState.pro.isPro {
                        confirmRescan = true
                    } else {
                        showingPaywall = true
                    }
                } label: {
                    Label("Rescan All \(scores.count) Score\(scores.count == 1 ? "" : "s")", systemImage: "arrow.clockwise")
                }
                .disabled(!aiStatus.isAvailable || labeler.isRunning || scores.isEmpty)
                if labeler.isRunning {
                    Text("Working… \(labeler.done) of \(labeler.total) done. You can leave this screen; the review opens when it's finished.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Apple Intelligence")
            } footer: {
                Text("New imports are filled in automatically; anything uncertain appears under Needs Details. Use the button to relabel scores you imported earlier. It takes a few seconds per score.")
            }
            Section {
                NavigationLink {
                    ExternalAILabellingView()
                } label: {
                    Label("Label with an AI Assistant", systemImage: "bubble.left.and.text.bubble.right")
                }
            } header: {
                Text("More Careful Labelling")
            } footer: {
                Text("Send a file to an AI assistant you already use, then check its suggestions here. Slower, but more accurate for tricky scores, and works on any device.")
            }
            Section {
                NavigationLink {
                    LabellingTestView()
                } label: {
                    Label("Labelling Test", systemImage: "checklist")
                }
                .disabled(!aiStatus.isAvailable)
            } footer: {
                Text("Labels a folder of PDFs without importing them and exports the results as a spreadsheet, to check accuracy and speed.")
            }
        }
        .navigationTitle("Auto-Label")
        .sheet(isPresented: $showingPaywall) { PaywallView() }
        .confirmationDialog("Rescan all scores?", isPresented: $confirmRescan, titleVisibility: .visible) {
            Button("Rescan \(scores.count) Score\(scores.count == 1 ? "" : "s")") {
                labeler.start(scores.map(\.id), mode: .review, context: modelContext, appState: appState)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Apple Intelligence reads every score again with the latest labelling, including looking for collections. Nothing changes until you review the suggestions. This takes a few seconds per score.")
        }
        .onAppear { aiStatus = AppleIntelligence.status }
    }
}
