import SwiftUI
import SwiftData
import PDFKit

/// Edit a score's pages: drag to reorder, turn, crop or delete. Nothing changes
/// until Save; markings, bookmarks and setlists follow their pages.
struct PageEditorView: View {
    let score: Score
    /// Called after saving, with where each original page went.
    var onSaved: ((@escaping (Int) -> Int) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var edits: [PageEdit] = []
    @State private var originalCount = 0
    @State private var thumbnails: [Int: UIImage] = [:]
    @State private var cropping: PageEdit?
    @State private var saving = false
    @State private var errorMessage: String?

    private var changed: Bool { PageArrangement.changesAnything(edits, originalCount: originalCount) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($edits) { $edit in
                        row(for: $edit, position: edits.firstIndex(where: { $0.source == edit.source }) ?? 0)
                    }
                    .onMove { edits.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { offsets in
                        guard edits.count - offsets.count >= 1 else { return }
                        edits.remove(atOffsets: offsets)
                    }
                } footer: {
                    Text("Drag pages to reorder them, swipe to delete. Turning or cropping fixes sideways or badly scanned pages. Saving changes the PDF itself (on every device, and for your group if you host it); your markings, bookmarks and setlists move with their pages.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Edit Pages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!changed || saving)
                }
            }
            .sheet(item: $cropping) { edit in
                CropEditor(url: score.fileURL, edit: edit) { crop in
                    if let index = edits.firstIndex(where: { $0.source == edit.source }) { edits[index].crop = crop }
                }
            }
            .alert("Couldn't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .overlay {
                if saving { ProgressView("Saving…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) }
            }
        }
        .task { await load() }
    }

    private func row(for edit: Binding<PageEdit>, position: Int) -> some View {
        let value = edit.wrappedValue
        return HStack(spacing: 14) {
            ZStack {
                if let image = thumbnails[value.source] {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .overlay {
                            if let crop = value.crop, value.rotation == 0 {
                                GeometryReader { proxy in
                                    Rectangle()
                                        .stroke(Color.accentColor, lineWidth: 2)
                                        .frame(width: crop.width * proxy.size.width, height: crop.height * proxy.size.height)
                                        .offset(x: crop.minX * proxy.size.width, y: crop.minY * proxy.size.height)
                                }
                            }
                        }
                        .rotationEffect(.degrees(Double(value.rotation)))
                } else {
                    Rectangle().fill(Color.secondary.opacity(0.15))
                }
            }
            .frame(width: 60, height: 80)
            .clipped()

            VStack(alignment: .leading, spacing: 2) {
                Text("Page \(position + 1)").font(.headline)
                if value.source != position || !value.isUnchanged {
                    Text(details(value)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                edit.wrappedValue.rotateClockwise()
            } label: {
                Image(systemName: "rotate.right")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Turn page \(position + 1) clockwise")
            Button {
                cropping = value
            } label: {
                Image(systemName: "crop")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Crop page \(position + 1)")
        }
    }

    private func details(_ edit: PageEdit) -> String {
        var parts = ["was page \(edit.source + 1)"]
        if edit.rotation != 0 { parts.append("turned \(edit.rotation)°") }
        if edit.crop != nil { parts.append("cropped") }
        return parts.joined(separator: ", ")
    }

    private func load() async {
        let url = score.fileURL
        let count = score.pageCount > 0 ? score.pageCount
            : await Task.detached { PDFDocument(url: url)?.pageCount ?? 0 }.value
        originalCount = count
        edits = (0..<count).map { PageEdit(source: $0) }
        // Small pictures of each page, made in the background from one copy of
        // the PDF, a few at a time.
        var start = 0
        while start < count, !Task.isCancelled {
            let range = start..<min(start + 8, count)
            let images = await Task.detached(priority: .userInitiated) { () -> [Int: UIImage] in
                guard let document = PDFDocument(url: url) else { return [:] }
                var result: [Int: UIImage] = [:]
                for index in range {
                    autoreleasepool {
                        if let page = document.page(at: index) {
                            result[index] = page.thumbnail(of: CGSize(width: 120, height: 160), for: .cropBox)
                        }
                    }
                }
                return result
            }.value
            thumbnails.merge(images) { _, new in new }
            start = range.upperBound
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        Task {
            do {
                let mapPage = try await PageEditing.apply(edits, to: score, context: modelContext)
                onSaved?(mapPage)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            saving = false
        }
    }
}

/// Drag the corners to choose the part of the page to keep.
private struct CropEditor: View {
    let url: URL
    let edit: PageEdit
    let onDone: (CGRect?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    @State private var detected: CGRect?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let image {
                    GeometryReader { proxy in
                        let fitted = fit(image.size, in: proxy.size)
                        ZStack(alignment: .topLeading) {
                            Image(uiImage: image)
                                .resizable()
                                .frame(width: fitted.width, height: fitted.height)
                            cropBox(in: fitted)
                        }
                        .frame(width: fitted.width, height: fitted.height)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HStack {
                    Button("Whole Page") { crop = CGRect(x: 0, y: 0, width: 1, height: 1) }
                    Spacer()
                    if let detected {
                        Button("Fit to Music") { crop = detected }
                    }
                }
                .padding(.horizontal)
            }
            .padding(.vertical)
            .navigationTitle("Crop Page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        let whole = crop.width > 0.99 && crop.height > 0.99
                        onDone(whole ? nil : crop)
                        dismiss()
                    }
                }
            }
        }
        .task { await load() }
    }

    private func fit(_ size: CGSize, in space: CGSize) -> CGSize {
        let scale = min(space.width / max(size.width, 1), space.height / max(size.height, 1))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private func cropBox(in size: CGSize) -> some View {
        let rect = CGRect(x: crop.minX * size.width, y: crop.minY * size.height,
                          width: crop.width * size.width, height: crop.height * size.height)
        return ZStack(alignment: .topLeading) {
            // Shade what will be cut off.
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
            Rectangle()
                .stroke(Color.accentColor, lineWidth: 2)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
            ForEach(0..<4) { corner in
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 28, height: 28)
                    .position(cornerPoint(corner, of: rect))
                    .gesture(DragGesture().onChanged { value in
                        move(corner, to: value.location, in: size)
                    })
                    .accessibilityLabel(["Top left", "Top right", "Bottom left", "Bottom right"][corner] + " corner")
            }
        }
    }

    private func cornerPoint(_ corner: Int, of rect: CGRect) -> CGPoint {
        CGPoint(x: corner % 2 == 0 ? rect.minX : rect.maxX, y: corner < 2 ? rect.minY : rect.maxY)
    }

    private func move(_ corner: Int, to point: CGPoint, in size: CGSize) {
        let x = min(max(point.x / size.width, 0), 1)
        let y = min(max(point.y / size.height, 0), 1)
        var minX = crop.minX, maxX = crop.maxX, minY = crop.minY, maxY = crop.maxY
        if corner % 2 == 0 { minX = min(x, maxX - 0.1) } else { maxX = max(x, minX + 0.1) }
        if corner < 2 { minY = min(y, maxY - 0.1) } else { maxY = max(y, minY + 0.1) }
        crop = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func load() async {
        crop = edit.crop ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let url = url
        let source = edit.source
        let rotation = edit.rotation
        let result = await Task.detached(priority: .userInitiated) { () -> (UIImage?, CGRect?) in
            guard let page = PDFDocument(url: url)?.page(at: source) else { return (nil, nil) }
            page.rotation = (page.rotation + rotation) % 360
            let size = PageRenderer.displaySize(of: page)
            let width: CGFloat = 900
            let image = page.thumbnail(of: CGSize(width: width, height: width * size.height / max(size.width, 1)), for: .cropBox)
            return (image, PageRenderer.printedFraction(of: page))
        }.value
        image = result.0
        detected = result.1
    }
}
