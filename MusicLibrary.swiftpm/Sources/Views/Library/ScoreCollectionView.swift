import SwiftUI
import SwiftData
import UniformTypeIdentifiers

enum LibraryScope: Hashable {
    case all, needsDetails
    /// Books and booklets of several pieces.
    case collections
    case facet(Facet)
    /// A Choir Library's music.
    case library(String)

    var title: String {
        switch self {
        case .all: return "All Scores"
        case .needsDetails: return "Needs Details"
        case .collections: return "Collections"
        case .facet(let facet): return facet.value
        case .library: return "Group Music"
        }
    }
}

/// A searchable, sortable grid or list of scores.
struct ScoreCollectionView: View {
    let scope: LibraryScope

    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query(sort: \Score.dateAdded, order: .reverse) private var allScores: [Score]
    @Query(sort: \Setlist.name) private var setlists: [Setlist]
    @AppStorage("library.sortOrder") private var sortRaw = ScoreSort.recent.rawValue
    @AppStorage("library.layout") private var layoutRaw = "grid"
    @AppStorage("library.groupByComposer") private var groupByComposer = false
    @State private var openFolders: Set<String> = []
    @State private var searchText = ""
    @State private var isDropTargeted = false
    @State private var showingPaywall = false
    @State private var scoreToRemoveFromChoir: Score?
    @Environment(CloudSync.self) private var sync
    /// Scores waiting for the user to confirm deletion.
    @State private var pendingDeletion: [Score] = []
    @State private var isSelecting = false
    @State private var exportRequest: ExportRequest?
    @State private var selection: Set<UUID> = []

    private var sort: ScoreSort {
        ScoreSort(rawValue: sortRaw) ?? .recent
    }

    private var scores: [Score] {
        var base = allScores
        var facet: Facet?
        switch scope {
        case .all: base = base.filter(\.isPersonal)
        case .collections: base = base.filter(\.isCollection)
        case .needsDetails: base = base.filter { $0.needsAttention && sync.canEdit($0) }
        case .facet(let value): facet = value
        case .library(let key): base = base.filter { $0.cloudLibrary == key }
        }
        // A score you've added to a group is also there as a group copy: show it once,
        // except in the group's own list.
        if case .library = scope {} else { base = LibraryFilter.uniqueByFile(base) }
        return LibraryFilter.apply(base, search: searchText, facet: facet, sort: sort)
    }

    var body: some View {
        let visible = scores
        content(visible)
        .navigationTitle(isSelecting ? selectionTitle : title)
        .navigationBarTitleDisplayMode(isSelecting ? .inline : .automatic)
        .searchable(text: $searchText, prompt: "Title, composer, catalogue…")
        .toolbar {
            if isSelecting {
                ToolbarItem(placement: .cancellationAction) {
                    let allSelected = !visible.isEmpty && visible.allSatisfy { selection.contains($0.id) }
                    Button(allSelected ? "Deselect All" : "Select All") {
                        selection = allSelected ? [] : Set(visible.map(\.id))
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { endSelecting() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        exportRequest = ExportRequest(scores: selectedScores(in: visible), name: title)
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .disabled(selection.isEmpty)
                    Spacer()
                    addToSetlistMenu(for: selectedScores(in: visible))
                        .disabled(selection.isEmpty)
                    Spacer()
                    Button(role: .destructive) {
                        pendingDeletion = selectedScores(in: visible).filter(\.isPersonal)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .disabled(!selectedScores(in: visible).contains(where: \.isPersonal))
                }
            } else {
                ToolbarItemGroup(placement: .primaryAction) {
                    if canGroup {
                        Button {
                            withAnimation { groupByComposer.toggle() }
                        } label: {
                            Label(groupByComposer ? "Show All Together" : "Group by Composer",
                                  systemImage: groupByComposer ? "folder.fill" : "folder")
                        }
                    }
                    sortMenu
                    Button {
                        layoutRaw = layoutRaw == "list" ? "grid" : "list"
                    } label: {
                        Label(
                            layoutRaw == "list" ? "Show as Grid" : "Show as List",
                            systemImage: layoutRaw == "list" ? "square.grid.2x2" : "list.bullet")
                    }
                    if !visible.isEmpty {
                        Button {
                            isSelecting = true
                        } label: {
                            Label("Select", systemImage: "checkmark.circle")
                        }
                        Button {
                            exportRequest = ExportRequest(scores: visible, name: title)
                        } label: {
                            Label("Share All", systemImage: "square.and.arrow.up")
                        }
                    }
                    if canImportHere { ImportMenu() }
                }
            }
        }
        .exportSheet($exportRequest)
        .onDrop(of: [.pdf], isTargeted: $isDropTargeted) { providers in
            DropImporter.importPDFs(from: providers, coordinator: coordinator)
            return true
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.accentColor, lineWidth: 3)
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $showingPaywall) { PaywallView() }
        .deleteConfirmation(for: $pendingDeletion) { scores in
            LibraryActions.delete(scores, context: modelContext)
            selection.subtract(scores.map(\.id))
            if isSelecting && selection.isEmpty { endSelecting() }
        }
        .onChange(of: scope) { _, _ in endSelecting() }
        .confirmationDialog(
            "Remove \"\(scoreToRemoveFromChoir?.displayTitle ?? "")\" from the group?",
            isPresented: Binding(get: { scoreToRemoveFromChoir != nil }, set: { if !$0 { scoreToRemoveFromChoir = nil } }),
            titleVisibility: .visible
        ) {
            if let score = scoreToRemoveFromChoir, CloudLibrary.isHosted(score.cloudLibrary) {
                Button("Remove, Keep in My Library") {
                    LibraryActions.removeFromChoir(score, keepCopy: true, context: modelContext)
                    scoreToRemoveFromChoir = nil
                }
            }
            Button("Remove from Group", role: .destructive) {
                if let score = scoreToRemoveFromChoir {
                    LibraryActions.removeFromChoir(score, keepCopy: false, context: modelContext)
                }
                scoreToRemoveFromChoir = nil
            }
        } message: {
            Text("It's removed from every member's devices, with their annotations on it.")
        }
        .task {
            if UserDefaults.standard.bool(forKey: "demoLibrary") {
                let demo = UserDefaults.standard.string(forKey: "demoScreen")
                if demo == "select" || demo == "delete" {
                    isSelecting = true
                    selection = Set(visible.prefix(3).map(\.id))
                    if demo == "delete" { pendingDeletion = selectedScores(in: visible) }
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ visible: [Score]) -> some View {
        if case .library = scope, visible.isEmpty, searchText.isEmpty {
            emptyChoir
        } else if allScores.isEmpty {
            emptyLibrary
        } else if visible.isEmpty {
            if searchText.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: "music.note")
            } else {
                ContentUnavailableView.search(text: searchText)
            }
        } else if isGrouped {
            let groups = Diagnostics.measure("Grouping by composer") { LibraryFilter.groupedByComposer(visible) }
            if layoutRaw == "list" { groupedList(groups) } else { groupedGrid(groups) }
        } else if layoutRaw == "list" {
            list(visible)
        } else {
            grid(visible)
        }
    }

    // MARK: Selection

    private var selectionTitle: String {
        selection.isEmpty ? "Select Scores" : "\(selection.count) Selected"
    }

    private func selectedScores(in visible: [Score]) -> [Score] {
        visible.filter { selection.contains($0.id) }
    }

    private func endSelecting() {
        isSelecting = false
        selection = []
    }

    private func toggleSelection(_ score: Score) {
        if selection.contains(score.id) {
            selection.remove(score.id)
        } else {
            selection.insert(score.id)
        }
    }

    private func tapped(_ score: Score) {
        if isSelecting {
            toggleSelection(score)
        } else {
            open(score)
        }
    }

    private func addToSetlistMenu(for scores: [Score]) -> some View {
        Menu {
            ForEach(setlists.filter { $0.cloudLibrary == nil }) { setlist in
                Button(setlist.name) {
                    LibraryActions.add(scores, to: setlist, context: modelContext)
                    if isSelecting { endSelecting() }
                }
            }
            ForEach(choirLists(for: scores)) { setlist in
                Button("\(setlist.name) (\(sync.choir(setlist.cloudLibrary)?.name ?? "Group"))") {
                    LibraryActions.add(scores, to: setlist, context: modelContext)
                    if isSelecting { endSelecting() }
                }
            }
            Button("New Setlist", systemImage: "plus") {
                let name = scores.count == 1 ? scores[0].displayTitle : "New Setlist"
                let setlist = LibraryActions.createSetlist(named: name, context: modelContext)
                LibraryActions.add(scores, to: setlist, context: modelContext)
                if isSelecting { endSelecting() }
            }
        } label: {
            Label("Add to Setlist", systemImage: "text.badge.plus")
        }
    }

    /// Imports always go into your own library, so Import isn't offered in a choir.
    private var canImportHere: Bool {
        if case .library = scope { return false }
        return true
    }

    private var emptyChoir: some View {
        ContentUnavailableView {
            Label("No group music yet", systemImage: "person.3")
        } description: {
            if case .library(let key) = scope, sync.canEdit(key) {
                Text("Add scores from your library with \"Add to\" your group (touch and hold a score), or add them to a group list.")
            } else {
                Text("Music the group shares appears here and stays on this device for rehearsal.")
            }
        }
    }

    private var title: String {
        if case .library(let key) = scope, let choir = sync.choir(key) { return choir.name }
        return scope.title
    }

    private var coordinator: ImportCoordinator {
        ImportCoordinator(context: modelContext, appState: appState)
    }

    private var emptyTitle: String {
        switch scope {
        case .needsDetails: return "Every score has its details"
        case .collections: return "No collections yet. A carol book or service booklet becomes one when its pieces are found, or when you list them in Score Details."
        default: return "No scores here"
        }
    }

    private var emptyLibrary: some View {
        ContentUnavailableView {
            Label("Your library is empty", systemImage: "music.note.list")
        } description: {
            Text("Import PDFs from Files, share them to \(AppConfig.displayName) from another app, or drag them here.")
        } actions: {
            ImportMenu()
                .buttonStyle(.borderedProminent)
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $sortRaw) {
                ForEach(ScoreSort.allCases) { option in
                    Text(option.label).tag(option.rawValue)
                }
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
    }

    private func grid(_ scores: [Score]) -> some View {
        ScrollView {
            LazyVGrid(
                columns: gridColumns,
                alignment: .leading,
                spacing: 28
            ) {
                ForEach(scores) { score in gridCell(score) }
            }
            .padding()
        }
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: sizeClass == .compact ? 140 : 170), spacing: 20)]
    }

    private func gridCell(_ score: Score) -> some View {
        Button { tapped(score) } label: {
            ScoreGridItem(score: score)
                .overlay(alignment: .topLeading) {
                    if isSelecting { SelectionMark(isSelected: selection.contains(score.id)).padding(6) }
                }
                .opacity(isSelecting && !selection.contains(score.id) ? 0.75 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelecting && selection.contains(score.id) ? .isSelected : [])
        .contextMenu { if !isSelecting { menu(for: score) } }
    }

    // MARK: Composer folders (groups)

    /// Group music can be shown in folders by composer.
    private var canGroup: Bool {
        if case .library = scope { return true }
        return false
    }

    private var isGrouped: Bool { canGroup && groupByComposer }

    /// Folders start closed; a search opens them all so matches are visible.
    private func isOpen(_ composer: String) -> Bool {
        !searchText.isEmpty || openFolders.contains(composer)
    }

    private func folderBinding(_ composer: String) -> Binding<Bool> {
        Binding(
            get: { isOpen(composer) },
            set: { open in
                if open { openFolders.insert(composer) } else { openFolders.remove(composer) }
            })
    }

    private func folderHeader(_ composer: String, count: Int) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { folderBinding(composer).wrappedValue.toggle() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isOpen(composer) ? "folder.fill" : "folder")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                Text(composer)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Text("\(count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isOpen(composer) ? 90 : 0))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(isOpen(composer) ? "Closes the folder" : "Opens the folder")
    }

    private func groupedGrid(_ groups: [(composer: String, scores: [Score])]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(groups, id: \.composer) { group in
                    folderHeader(group.composer, count: group.scores.count)
                    if isOpen(group.composer) {
                        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 28) {
                            ForEach(group.scores) { score in gridCell(score) }
                        }
                        .padding(.vertical, 12)
                    }
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
    }

    private func groupedList(_ groups: [(composer: String, scores: [Score])]) -> some View {
        List {
            ForEach(groups, id: \.composer) { group in
                Section(isExpanded: folderBinding(group.composer)) {
                    ForEach(group.scores) { score in listRow(score) }
                } header: {
                    HStack {
                        Label(group.composer, systemImage: "folder")
                        Spacer()
                        Text("\(group.scores.count)").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func list(_ scores: [Score]) -> some View {
        List(scores) { score in listRow(score) }
            .listStyle(.plain)
    }

    private func listRow(_ score: Score) -> some View {
        Button { tapped(score) } label: {
            HStack(spacing: 12) {
                if isSelecting { SelectionMark(isSelected: selection.contains(score.id)) }
                ScoreListRow(score: score, matchingPieces: matchingPieces(of: score))
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelecting && selection.contains(score.id) ? .isSelected : [])
        .contextMenu { if !isSelecting { menu(for: score) } }
        .swipeActions {
            if !isSelecting && sync.canEdit(score) {
                if score.isPersonal {
                    Button("Delete", systemImage: "trash", role: .destructive) { pendingDeletion = [score] }
                }
                Button("Details", systemImage: "info.circle") { appState.editingScore = score }
            }
        }
    }

    @ViewBuilder
    private func menu(for score: Score) -> some View {
        let canEdit = sync.canEdit(score)
        Button("Open", systemImage: "book") { open(score) }
        if canEdit {
            Button("Edit Details", systemImage: "info.circle") { appState.editingScore = score }
        }
        if canEdit && AppleIntelligence.status.isAvailable {
            Button("Relabel with Apple Intelligence", systemImage: "sparkles") {
                if appState.pro.isPro {
                    appState.autoLabeler.start([score.id], mode: .review, context: modelContext, appState: appState)
                } else {
                    showingPaywall = true
                }
            }
            .disabled(appState.autoLabeler.isRunning)
        }
        Button("Share…", systemImage: "square.and.arrow.up") {
            exportRequest = ExportRequest(scores: [score], name: score.displayTitle)
        }
        addToSetlistMenu(for: [score])
        Button("Select", systemImage: "checkmark.circle") {
            isSelecting = true
            selection = [score.id]
        }
        if score.isPersonal {
            ForEach(sync.editableChoirs) { choir in
                Button("Add to \(choir.name)", systemImage: "person.3") {
                    LibraryActions.moveToChoir([score], library: choir.id, context: modelContext)
                }
            }
        } else if canEdit {
            Button("Remove from Group…", systemImage: "person.badge.minus") { scoreToRemoveFromChoir = score }
        }
        if canEdit && score.isPersonal {
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDeletion = [score] }
        }
    }

    /// Choir lists these scores can go in: lists in their own choir, or (for
    /// your own scores) lists in a group you can edit, which moves them into it.
    private func choirLists(for scores: [Score]) -> [Setlist] {
        setlists.filter { list in
            guard let library = list.cloudLibrary, sync.canEdit(library) else { return false }
            return scores.allSatisfy { $0.isPersonal || $0.cloudLibrary == library }
        }
    }

    private func open(_ score: Score) {
        // Found by a piece inside a collection: open at that piece.
        let piece = matchingPieces(of: score).first { $0.page > 0 }
        appState.readerRequest = ReaderRequest(scores: [score], startIndex: 0, startPage: piece?.pageIndex)
    }

    /// Pieces inside a collection that the search or the browsed composer/genre matched.
    private func matchingPieces(of score: Score) -> [ContentsItem] {
        guard score.isCollection else { return [] }
        if !searchText.trimmed.isEmpty {
            return LibraryFilter.matchingContents(score, search: searchText)
        }
        if case .facet(let facet) = scope {
            return LibraryFilter.matchingContents(score, facet: facet)
        }
        return []
    }
}

struct ScoreGridItem: View {
    let score: Score

    var body: some View {
        // Every card has the same layout (two title lines, composer, catalogue
        // line) so thumbnails line up whatever details a score has.
        VStack(alignment: .leading, spacing: 6) {
            Color.white
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .overlay {
                    ScoreThumbnailView(scoreID: score.id, fileURL: score.fileURL)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 4, y: 2)

            Text(score.displayTitle)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            Text(score.composer.isEmpty ? "Unknown composer" : score.composer)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(score.catalogueNumber.isEmpty ? " " : score.catalogueNumber)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the score")
    }
}

struct ScoreListRow: View {
    let score: Score
    /// A piece inside the collection to show instead (setlist entries).
    var piece: ContentsItem? = nil
    /// Pieces inside the collection that matched a search or browse.
    var matchingPieces: [ContentsItem] = []
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        HStack(spacing: 12) {
            Color.white
                .frame(width: 42, height: 56)
                .overlay { ScoreThumbnailView(scoreID: score.id, fileURL: score.fileURL) }
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
            VStack(alignment: .leading, spacing: 2) {
                if let piece {
                    Text(piece.title)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text([piece.credit, "in \(score.displayTitle), p. \(piece.page)"].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(score.displayTitle)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(score.subtitle.isEmpty ? "Unknown composer" : score.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let first = matchingPieces.first {
                        Label(matchingPieces.count == 1
                              ? "Contains \(first.title)\(first.page > 0 ? ", p. \(first.page)" : "")"
                              : "Contains \(first.title) and \(matchingPieces.count - 1) more",
                              systemImage: "text.book.closed")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(1)
                    } else if score.isCollection {
                        Label("\(score.contents.count) pieces", systemImage: "text.book.closed")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            Spacer()
            if !score.scoring.isEmpty && sizeClass != .compact {
                Text(score.scoring)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ScoreThumbnailView: View {
    let scoreID: UUID
    let fileURL: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "music.note")
                    .font(.title)
                    .foregroundStyle(.gray.opacity(0.5))
            }
        }
        .accessibilityHidden(true)
        .task(id: scoreID) {
            image = ThumbnailCache.shared.cachedImage(for: scoreID)
            if image == nil {
                image = await ThumbnailCache.shared.thumbnail(for: scoreID, pdfURL: fileURL)
            }
        }
    }
}

/// The tick circle shown on scores while selecting.
struct SelectionMark: View {
    let isSelected: Bool

    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title2)
            .symbolRenderingMode(.palette)
            .foregroundStyle(isSelected ? Color.white : Color.secondary, isSelected ? Color.accentColor : Color.clear)
            .background(Circle().fill(.background.opacity(isSelected ? 0 : 0.8)))
            .accessibilityHidden(true)
    }
}
