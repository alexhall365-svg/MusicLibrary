import SwiftUI

/// The floating vertical toolbar shown while annotating. Everyday tools are
/// buttons; pen style, the lasso, the ruler and layers are in the More menu.
struct AnnotationToolbar: View {
    @Bindable var controller: AnnotationController
    let onDone: () -> Void

    @State private var showingStamps = false
    @State private var showingLayers = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                ForEach(AnnotationTool.toolbarTools) { tool in
                    toolButton(tool)
                }

                if controller.tool == .stamp {
                    divider
                    stampButton
                }

                if !colors.isEmpty {
                    divider
                    ForEach(colors) { ink in
                        colorButton(ink)
                    }
                }

                if ![.eraser, .lasso, .link].contains(controller.tool) {
                    iconButton(controller.size.systemImage, label: "Size: \(controller.size.label)") {
                        controller.size = controller.size.next
                    }
                }

                divider

                iconButton("arrow.uturn.backward", label: "Undo") { controller.undo() }
                iconButton("arrow.uturn.forward", label: "Redo") { controller.redo() }
                iconButton(
                    controller.fingerDrawing ? "hand.draw.fill" : "hand.draw",
                    label: controller.fingerDrawing ? "Finger drawing on" : "Finger drawing off",
                    highlighted: controller.fingerDrawing
                ) {
                    controller.fingerDrawing.toggle()
                }
                moreMenu

                divider

                Button(action: onDone) {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.bold))
                        .frame(width: 40, height: 40)
                        .background(Color.accentColor, in: Circle())
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("Done annotating")
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
        }
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxHeight: 720)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        .sheet(isPresented: $showingLayers) {
            LayersView(controller: controller)
        }
    }

    private var colors: [InkColor] {
        switch controller.tool {
        case .highlighter: return InkColor.highlighterColors
        case .pen, .text, .stamp: return InkColor.penColors
        case .eraser, .lasso, .link: return []
        }
    }

    private func isSelected(_ ink: InkColor) -> Bool {
        controller.tool == .highlighter ? controller.highlighterColor == ink : controller.penColor == ink
    }

    private func colorButton(_ ink: InkColor) -> some View {
        Button {
            if controller.tool == .highlighter {
                controller.highlighterColor = ink
            } else {
                controller.penColor = ink
            }
        } label: {
            Circle()
                .fill(ink.color)
                .frame(width: 24, height: 24)
                .overlay(Circle().stroke(Color.white.opacity(0.6), lineWidth: 1))
                .padding(4)
                .overlay(
                    Circle().stroke(Color.accentColor, lineWidth: isSelected(ink) ? 2.5 : 0)
                )
        }
        .accessibilityLabel(ink.label)
        .accessibilityAddTraits(isSelected(ink) ? .isSelected : [])
    }

    /// The stamp that tapping places; tap to choose another.
    private var stampButton: some View {
        Button {
            showingStamps = true
        } label: {
            StampLabel(stamp: controller.stamp, size: 18)
                .frame(width: 40, height: 40)
                .background(Color.accentColor.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel("Stamp: \(MusicStamps.accessibilityName(controller.stamp)). Choose another")
        .popover(isPresented: $showingStamps) {
            StampPicker(selection: $controller.stamp) { showingStamps = false }
                .presentationCompactAdaptation(.popover)
        }
    }

    private var moreMenu: some View {
        Menu {
            Picker(selection: $controller.penStyle) {
                ForEach(PenStyle.allCases) { style in
                    Text(style.label).tag(style)
                }
            } label: {
                Label("Pen Style", systemImage: "pencil.tip")
            }
            .pickerStyle(.menu)

            Button {
                controller.tool = .lasso
            } label: {
                Label("Select and Move", systemImage: "lasso")
            }
            Button {
                controller.tool = .link
            } label: {
                Label("Add Jump Link", systemImage: "arrow.turn.down.right")
            }
            Toggle(isOn: $controller.rulerActive) {
                Label("Ruler", systemImage: "ruler")
            }
            Button {
                showingLayers = true
            } label: {
                Label("Layers…", systemImage: "square.3.layers.3d")
            }
        } label: {
            Image(systemName: [.lasso, .link].contains(controller.tool) ? controller.tool.systemImage : "ellipsis.circle")
                .font(.title3)
                .frame(width: 40, height: 40)
                .background([.lasso, .link].contains(controller.tool) ? Color.accentColor.opacity(0.3) : Color.clear,
                            in: Circle())
        }
        .accessibilityLabel("More tools")
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.4))
            .frame(width: 28, height: 1)
    }

    private func toolButton(_ tool: AnnotationTool) -> some View {
        iconButton(tool.systemImage, label: tool.label, highlighted: controller.tool == tool) {
            controller.tool = tool
        }
    }

    private func iconButton(
        _ systemImage: String,
        label: String,
        highlighted: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3)
                .frame(width: 40, height: 40)
                .background(highlighted ? Color.accentColor.opacity(0.3) : Color.clear, in: Circle())
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }
}

/// A stamp drawn as it will look on the page.
struct StampLabel: View {
    let stamp: String
    let size: CGFloat

    var body: some View {
        Text(stamp)
            .font(MusicStamps.isDynamic(stamp)
                  ? .custom("TimesNewRomanPS-BoldItalicMT", size: size)
                  : .system(size: size, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}

/// The stamps to choose from, in groups.
struct StampPicker: View {
    @Binding var selection: String
    let onChosen: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(MusicStamps.groups) { group in
                    Text(group.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(52), spacing: 6), count: 5), spacing: 6) {
                        ForEach(group.stamps, id: \.self) { stamp in
                            Button {
                                selection = stamp
                                onChosen()
                            } label: {
                                StampLabel(stamp: stamp, size: 20)
                                    .frame(width: 52, height: 40)
                                    .background(
                                        (selection == stamp ? Color.accentColor.opacity(0.3) : Color.primary.opacity(0.06)),
                                        in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(MusicStamps.accessibilityName(stamp))
                        }
                    }
                }
            }
            .padding()
        }
        .frame(width: 320, height: 420)
    }
}

/// Layers: choose which one you draw on, show or hide them, add, rename, delete.
struct LayersView: View {
    @Bindable var controller: AnnotationController
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: AnnotationLayer?
    @State private var newName = ""
    @State private var addingLayer = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(controller.layers) { layer in
                        HStack {
                            Button {
                                controller.selectLayer(layer.id)
                            } label: {
                                HStack {
                                    Image(systemName: controller.activeLayer == layer.id ? "pencil.circle.fill" : "circle")
                                        .foregroundStyle(controller.activeLayer == layer.id ? Color.accentColor : .secondary)
                                    Text(layer.name)
                                        .foregroundStyle(layer.isHidden ? .secondary : .primary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(layer.name)\(controller.activeLayer == layer.id ? ", drawing here" : "")")
                            Spacer()
                            Button {
                                controller.updateLayers { $0.setHidden(layer.id, !layer.isHidden) }
                            } label: {
                                Image(systemName: layer.isHidden ? "eye.slash" : "eye")
                            }
                            .buttonStyle(.borderless)
                            .disabled(controller.activeLayer == layer.id && !layer.isHidden)
                            .accessibilityLabel(layer.isHidden ? "Show \(layer.name)" : "Hide \(layer.name)")
                        }
                        .contextMenu {
                            Button("Rename", systemImage: "pencil") {
                                newName = layer.name
                                renaming = layer
                            }
                            if layer.id != AnnotationLayer.mainID {
                                Button("Delete Layer", systemImage: "trash", role: .destructive) {
                                    controller.updateLayers { $0.removeLayer(layer.id) }
                                }
                            }
                        }
                        .swipeActions {
                            if layer.id != AnnotationLayer.mainID {
                                Button("Delete", role: .destructive) {
                                    controller.updateLayers { $0.removeLayer(layer.id) }
                                }
                            }
                            Button("Rename") {
                                newName = layer.name
                                renaming = layer
                            }
                        }
                    }
                } footer: {
                    Text("New markings go on the layer marked with the pencil. Hide a layer to see the music without it, for example keep rehearsal notes separate from concert markings. Touch and hold a layer to rename or delete it. Deleting a layer hides its markings on every page.")
                }

                Button("New Layer", systemImage: "plus") {
                    newName = ""
                    addingLayer = true
                }
            }
            .navigationTitle("Layers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("New Layer", isPresented: $addingLayer) {
                TextField("Name, e.g. Concert", text: $newName)
                Button("Add") {
                    var added: AnnotationLayer?
                    controller.updateLayers { added = $0.addLayer(named: newName) }
                    if let added { controller.selectLayer(added.id) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename Layer", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Rename") {
                    if let layer = renaming { controller.updateLayers { $0.rename(layer.id, to: newName) } }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Named pages in the score: tap to go there, add one for this page, swipe to delete.
struct BookmarksView: View {
    let controller: AnnotationController
    let currentPage: Int
    let pageCount: Int
    let onGo: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                if controller.extras.bookmarks.isEmpty {
                    Text("Bookmark pages you often jump to, such as movements, verses or the Gloria.")
                        .foregroundStyle(.secondary)
                }
                ForEach(controller.extras.sortedBookmarks) { bookmark in
                    Button {
                        onGo(bookmark.page)
                        dismiss()
                    } label: {
                        LabeledContent(bookmark.name, value: "p. \(bookmark.page + 1)")
                    }
                    .foregroundStyle(.primary)
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            controller.updateLayers { extras in extras.bookmarks.removeAll { $0.id == bookmark.id } }
                        }
                    }
                }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Bookmark Page \(currentPage + 1)", systemImage: "bookmark.fill") {
                        name = ""
                        adding = true
                    }
                }
            }
            .alert("Bookmark Page \(currentPage + 1)", isPresented: $adding) {
                TextField("Name, e.g. Gloria", text: $name)
                Button("Add") {
                    controller.updateLayers { $0.addBookmark(named: name, page: currentPage) }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .presentationDetents([.medium, .large])
    }
}
