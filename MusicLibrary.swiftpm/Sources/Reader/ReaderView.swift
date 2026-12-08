import SwiftUI
import SwiftData

struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var session: ReaderSession
    @State private var annotation = AnnotationController()
    /// After following a jump link: the page to come back to.
    @State private var jumpBack: Int?
    @State private var headCamera = HeadGestureCamera()
    @State private var faceCamera = FaceTrackingCamera()
    @State private var cameraUnavailable = false
    /// False once the reader closes, so a camera still starting up is stopped.
    @State private var isOpen = false

    init(request: ReaderRequest) {
        _session = State(initialValue: ReaderSession(
            scores: request.scores, startIndex: request.startIndex,
            pageRanges: request.pageRanges, startPage: request.startPage))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            SpreadView(
                renderer: session.renderer,
                state: SpreadState(
                    pages: session.visiblePages,
                    peekPage: session.peekPage,
                    annotating: session.isAnnotating,
                    pencilWrites: pencilWrites,
                    trimMargins: session.trimMargins,
                    appearance: session.appearance,
                    animateTurns: session.animateTurns,
                    turnedForward: session.turnedForward,
                    stacked: session.isStacking),
                controller: annotation,
                toolKey: annotation.configurationKey,
                pageDescription: "Page \(session.pageLabel)",
                onGesture: handle
            )
            .ignoresSafeArea()

            if session.chromeVisible && !session.isAnnotating {
                ReaderChrome(session: session, annotation: annotation, onClose: close)
                    .ignoresSafeArea(.keyboard)
                    .transition(.opacity)
            }

            if session.isAnnotating {
                annotationOverlay
                    .ignoresSafeArea(.keyboard)
            }

            if let back = jumpBack, !session.isAnnotating {
                VStack {
                    Spacer()
                    HStack {
                        Button {
                            session.goToPage(back)
                            jumpBack = nil
                        } label: {
                            Label("Back to Page \(back + 1)", systemImage: "arrow.uturn.backward")
                                .font(.callout.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(.regularMaterial, in: Capsule())
                        }
                        Button {
                            jumpBack = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .frame(width: 32, height: 32)
                                .background(.regularMaterial, in: Circle())
                        }
                        .accessibilityLabel("Stay here")
                        Spacer()
                    }
                    .padding(.leading, 16)
                    .padding(.bottom, session.chromeVisible ? 72 : 20)
                }
                .transition(.opacity)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { session.updateLayout(for: proxy.size) }
                    .onChange(of: proxy.size) { _, size in
                        session.updateLayout(for: size)
                    }
            }
        )
        // The reader never needs room for a keyboard. Without this, a keyboard left
        // open by the library's search (or Go to Page) pushes the page slider up
        // into the middle of the music.
        .ignoresSafeArea(.keyboard)
        .statusBarHidden(!session.chromeVisible || session.isAnnotating)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onAppear {
            Diagnostics.note("Opened reader: \(session.scores.count) score(s), \(session.pageCount) pages, page \(session.pageIndex + 1)")
            // Writing with the Pencil hides the bars, so they don't cover the music.
            annotation.onDrawingBegan = { [session] in
                if session.chromeVisible && !session.isAnnotating {
                    withAnimation(.easeInOut(duration: 0.2)) { session.chromeVisible = false }
                }
            }
            annotation.loadExtras(for: session.currentScore.id)
            annotation.onJump = { target, from in
                withAnimation { jumpBack = from }
                session.goToPage(target)
            }
            UIApplication.shared.isIdleTimerDisabled = true
            isOpen = true
            // Head turns stay on from the last score until they're switched off.
            if session.headGestures { startHeadCamera() }
            // Close any keyboard still open behind the reader (e.g. from search).
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .onChange(of: session.isAnnotating) { _, on in
            Diagnostics.note(on ? "Marking: on" : "Marking: off")
        }
        .onChange(of: session.isPerformanceMode) { _, on in
            Diagnostics.note(on ? "Performance mode: on" : "Performance mode: off")
        }
        .onChange(of: session.headGestures) { _, on in
            Diagnostics.note(on ? "Head turns: on" : "Head turns: off")
            if on { startHeadCamera() } else { stopFaceGestures() }
        }
        .onChange(of: session.faceGesture) { _, gesture in
            Diagnostics.note("Face gesture: \(gesture.rawValue)")
            guard session.headGestures else { return }
            stopFaceGestures()
            startHeadCamera()
        }
        .alert("Camera Not Available", isPresented: $cameraUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Turning pages with a face gesture needs the front camera. You can allow it in Settings > Privacy & Security > Camera > Quire.")
        }
        .onChange(of: session.currentScore.id) { _, id in
            annotation.loadExtras(for: id)
            jumpBack = nil
        }
        .onDisappear {
            Diagnostics.note("Closed reader")
            isOpen = false
            stopFaceGestures()
            UIApplication.shared.isIdleTimerDisabled = false
            session.saveProgress()
            try? modelContext.save()
        }
    }

    /// Starts the camera for the chosen face gesture. Mouth and wink use face
    /// tracking; a device without it falls back to head turns.
    private func startHeadCamera() {
        let gesture = session.faceGesture
        let tracking = gesture.needsFaceTracking && FaceTrackingCamera.isSupported
        let onTurn: (Int) -> Void = { turn in handle(turn > 0 ? .next : .previous) }
        headCamera.onTurn = onTurn
        faceCamera.onTurn = onTurn
        Task {
            let started = tracking ? await faceCamera.start(gesture: gesture) : await headCamera.start()
            guard started else {
                session.headGestures = false
                cameraUnavailable = true
                return
            }
            // Closed, switched off or changed while the camera was starting.
            if !isOpen || !session.headGestures || session.faceGesture != gesture {
                if tracking { faceCamera.stop() } else { headCamera.stop() }
            }
        }
    }

    private func stopFaceGestures() {
        headCamera.stop()
        faceCamera.stop()
    }

    /// On iPad, Apple Pencil writes on the page straight away (fingers still turn
    /// pages), except in Performance mode. The pencil button stays for choosing
    /// pens and writing with a finger.
    private var pencilWrites: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && ReaderSettings.pencilWrites
            && !session.isPerformanceMode && !session.isAnnotating
    }

    private var annotationOverlay: some View {
        ZStack {
            HStack {
                Spacer()
                AnnotationToolbar(controller: annotation) {
                    withAnimation { session.isAnnotating = false }
                }
                .padding(.trailing, 12)
            }
            VStack {
                Spacer()
                HStack(spacing: 24) {
                    Button { session.previousPage() } label: {
                        Image(systemName: "chevron.left")
                            .frame(width: 44, height: 44)
                    }
                    .disabled(!session.canGoBack)
                    .accessibilityLabel("Previous page")
                    Text(session.pageLabel)
                        .font(.footnote.monospacedDigit())
                    Button { session.nextPage() } label: {
                        Image(systemName: "chevron.right")
                            .frame(width: 44, height: 44)
                    }
                    .disabled(!session.canGoForward)
                    .accessibilityLabel("Next page")
                }
                .padding(.horizontal, 12)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 12)
            }
        }
    }

    private func handle(_ gesture: ReaderGesture) {
        switch gesture {
        case .previous:
            session.previousPage()
            hideChrome()
        case .next:
            session.nextPage()
            hideChrome()
        case .toggleControls:
            withAnimation(.easeInOut(duration: 0.2)) { session.chromeVisible.toggle() }
        }
    }

    private func hideChrome() {
        if session.chromeVisible {
            withAnimation(.easeInOut(duration: 0.2)) { session.chromeVisible = false }
        }
    }

    private func close() {
        session.saveProgress()
        try? modelContext.save()
        dismiss()
    }
}

/// The top and bottom bars shown over the music.
private struct ReaderChrome: View {
    @Bindable var session: ReaderSession
    let annotation: AnnotationController
    let onClose: () -> Void
    @State private var showingBookmarks = false
    @State private var editingPages = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// iPhone (and narrow iPad split view): fewer, smaller controls.
    private var isCompact: Bool { sizeClass == .compact }

    @State private var showingGoTo = false
    @State private var exportRequest: ExportRequest?
    @State private var goToText = ""

    /// The page number; tap it to jump to another page.
    private var pageButton: some View {
        Button {
            goToText = ""
            showingGoTo = true
        } label: {
            Text(session.pageLabel)
                .font((isCompact ? Font.caption : Font.footnote).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .accessibilityLabel("Page \(session.pageLabel)")
        .accessibilityHint("Go to another page")
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Spacer()
            if session.pageCount > 1 && !session.isPerformanceMode {
                pageScrubber
            }
        }
        .exportSheet($exportRequest)
        .sheet(isPresented: $editingPages) {
            PageEditorView(score: session.currentScore) { mapPage in
                session.reloadCurrentScore(mapPage: mapPage)
            }
        }
        .sheet(isPresented: $showingBookmarks) {
            BookmarksView(controller: annotation, currentPage: session.pageIndex, pageCount: session.pageCount) { page in
                session.goToPage(page)
            }
        }
        .alert("Go to Page", isPresented: $showingGoTo) {
            TextField("1–\(session.pageCount)", text: $goToText)
                .keyboardType(.numberPad)
            Button("Go") {
                if let number = Int(goToText.trimmed), number >= 1 {
                    session.goToPage(number - 1)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a page number from 1 to \(session.pageCount).")
        }
    }

    private var topBar: some View {
        HStack(spacing: isCompact ? 6 : 12) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel("Close")

            VStack(alignment: .leading, spacing: 1) {
                Text(session.currentPiece?.title ?? session.currentScore.displayTitle)
                    .font(.headline)
                    .lineLimit(1)
                if let piece = session.currentPiece ?? session.pieceOnPage, !isCompact {
                    Text([piece.credit, session.currentPiece == nil ? piece.title : session.currentScore.displayTitle]
                            .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if !session.currentScore.subtitle.isEmpty && !isCompact {
                    Text(session.currentScore.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if session.isSetlist {
                setlistControls
            }

            if session.currentScore.isCollection {
                contentsMenu
            }

            if !isCompact {
                pageButton
            }

            if session.isPerformanceMode && !isCompact {
                Label("Performance", systemImage: "lock.fill")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.35), in: Capsule())
            }

            if session.canShowTwoPages {
                Button { session.toggleTwoUp() } label: {
                    Image(systemName: twoPageIcon)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel(session.showsTwoPages ? "Show one page" : "Show two pages")
            }

            pageOptionsMenu

            if !session.isPerformanceMode {
                Button {
                    let score = session.currentScore
                    exportRequest = ExportRequest(scores: [score], name: score.displayTitle)
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("Share")

                Button {
                    withAnimation { session.isAnnotating = true }
                } label: {
                    Image(systemName: "pencil.tip.crop.circle")
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("Annotate")
            }

            Button {
                withAnimation { session.isPerformanceMode.toggle() }
            } label: {
                Image(systemName: session.isPerformanceMode ? "lock.fill" : "lock.open")
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel(session.isPerformanceMode ? "Leave performance mode" : "Performance mode")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial)
    }

    private var twoPageIcon: String {
        if session.isLandscape { return session.showsTwoPages ? "book.pages.fill" : "book.pages" }
        return session.showsTwoPages ? "rectangle.split.1x2.fill" : "rectangle.split.1x2"
    }

    /// Page colour and how pages turn and fit, kept in one menu.
    private var pageOptionsMenu: some View {
        Menu {
            Picker(selection: $session.appearance) {
                ForEach(PageAppearance.allCases) { appearance in
                    Label(appearance.label, systemImage: appearance.systemImage).tag(appearance)
                }
            } label: {
                Label("Page Colour", systemImage: "circle.lefthalf.filled")
            }
            .pickerStyle(.menu)

            Button {
                showingBookmarks = true
            } label: {
                Label("Bookmarks", systemImage: "bookmark")
            }
            if !session.isPerformanceMode && CloudSync.shared.canEdit(session.currentScore) {
                Button {
                    editingPages = true
                } label: {
                    Label("Edit Pages…", systemImage: "doc.on.doc")
                }
            }

            if session.pagesPerSpread == 2 {
                Button {
                    session.shiftPairs()
                } label: {
                    Label(session.pairOffset == 0 ? "Shift Pairs by One Page" : "Undo Page Shift",
                          systemImage: "arrow.left.arrow.right.square")
                }
            }

            Section {
                Toggle(isOn: $session.trimMargins) {
                    Label("Fill the Screen", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                Toggle(isOn: $session.halfTurns) {
                    Label("Half-Page Turns", systemImage: "rectangle.split.1x2")
                }
                Toggle(isOn: $session.headGestures) {
                    Label("Turn Pages with \(session.faceGesture.menuLabel)", systemImage: session.faceGesture.systemImage)
                }
                if FaceTrackingCamera.isSupported {
                    Picker(selection: $session.faceGesture) {
                        ForEach(FaceGesture.allCases) { gesture in
                            Label(gesture.label, systemImage: gesture.systemImage).tag(gesture)
                        }
                    } label: {
                        Label("Face Gesture", systemImage: "face.dashed")
                    }
                    .pickerStyle(.menu)
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(width: 36, height: 36)
        }
        .accessibilityLabel("Page options")
    }

    /// Jump to a piece inside a collection.
    private var contentsMenu: some View {
        Menu {
            ForEach(session.currentScore.contents.filter { $0.page > 0 }) { piece in
                Button {
                    session.goToPage(piece.pageIndex)
                } label: {
                    Text(piece.title)
                    Text([piece.credit, "p. \(piece.page)"].filter { !$0.isEmpty }.joined(separator: " · "))
                }
            }
        } label: {
            Image(systemName: "list.bullet")
                .frame(width: 36, height: 36)
        }
        .accessibilityLabel("Contents")
    }

    private var setlistControls: some View {
        HStack(spacing: 4) {
            Button { session.previousScore() } label: {
                Image(systemName: "backward.end.fill")
                    .frame(width: 32, height: 32)
            }
            .disabled(!session.hasPreviousScore)
            .accessibilityLabel("Previous piece")
            if !isCompact {
                Text("\(session.scoreIndex + 1)/\(session.scores.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button { session.nextScore() } label: {
                Image(systemName: "forward.end.fill")
                    .frame(width: 32, height: 32)
            }
            .disabled(!session.hasNextScore)
            .accessibilityLabel("Next piece")
        }
        .padding(.horizontal, 6)
        .background(Color.primary.opacity(0.08), in: Capsule())
    }

    private var pageScrubber: some View {
        HStack {
            if isCompact {
                pageButton
            } else {
                Text("1").font(.caption2).foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(
                    get: { Double(session.pageIndex) },
                    set: { session.goToPage(Int($0.rounded())) }
                ),
                in: 0...Double(max(session.pageCount - 1, 1)),
                step: 1
            )
            .accessibilityLabel("Page")
            .accessibilityValue(session.pageLabel)
            if !isCompact {
                Text("\(session.pageCount)").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.regularMaterial)
    }
}
