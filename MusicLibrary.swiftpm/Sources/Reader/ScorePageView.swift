import UIKit
import PencilKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// One PDF page with its annotation canvas on top.
final class ScorePageView: UIView, PKCanvasViewDelegate {
    typealias Alignment = PageFit.Alignment
    /// Which part of the view shows (half-page turns show half of two pages).
    enum Band { case full, top, bottom }

    var alignment: Alignment = .center {
        didSet { if alignment != oldValue { setNeedsLayout() } }
    }
    /// Crop the white margins so the music fills the space.
    var trimMargins = false {
        didSet { if trimMargins != oldValue { setNeedsLayout() } }
    }
    var appearance: PageAppearance = .normal {
        didSet { if appearance != oldValue { applyAppearance() } }
    }
    var band: Band = .full {
        didSet { if band != oldValue { setNeedsLayout() } }
    }
    weak var annotationController: AnnotationController?
    /// How far the reader is zoomed in; images are rendered sharper to match.
    var zoomScale: CGFloat = 1 {
        didSet {
            guard abs(zoomScale - oldValue) > 0.01 else { return }
            setNeedsLayout()
        }
    }

    private let imageView = UIImageView()
    /// Warm, dim or night colouring over the page (under your markings).
    private let tintView = UIView()
    /// The page as rendered, before any night-mode inversion.
    private var pageImage: UIImage?
    private var measuringPage = -1
    private let canvasView = QuietCanvasView()
    /// The group director's markings (members only): shown under your own
    /// annotations, and never editable here.
    private let directorView = PKCanvasView()
    private var directorDrawing = PKDrawing()
    /// Your other visible layers, shown under the one you're drawing on.
    private let layersView = PKCanvasView()
    /// Stamps and text.
    private let marksView = MarksOverlayView()
    /// Stamps, text and extra layers' strokes on this page.
    private var marks = PageMarks()
    /// Where this page's visible markings are, in page points.
    private var markedArea = CGRect.null
    private var directorMarks = PageMarks()
    private var activeLayer = AnnotationLayer.mainID
    private var hiddenLayers: Set<String> = []
    private var mainChanged = false
    private var marksChanged = false
    private var remoteObserver: NSObjectProtocol?
    private let store = AnnotationStore()

    private var renderer: PageRenderer?
    private(set) var pageIndex = -1
    /// The drawing in PDF page coordinates.
    private var pageDrawing = PKDrawing()
    private var displayScale: CGFloat = 0
    private var isApplyingDrawing = false
    private var saveWorkItem: DispatchWorkItem?
    private var requestedImageKey: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = true

        imageView.contentMode = .scaleToFill
        imageView.backgroundColor = .white
        addSubview(imageView)
        tintView.isUserInteractionEnabled = false
        tintView.backgroundColor = .clear
        addSubview(tintView)

        canvasView.backgroundColor = .clear
        canvasView.isOpaque = false
        canvasView.delegate = self
        canvasView.isScrollEnabled = false
        canvasView.minimumZoomScale = 1
        canvasView.maximumZoomScale = 1
        canvasView.contentInsetAdjustmentBehavior = .never
        canvasView.isUserInteractionEnabled = false
        // Keep ink colours true; PencilKit would otherwise invert them in dark mode.
        canvasView.overrideUserInterfaceStyle = .light
        directorView.backgroundColor = .clear
        directorView.isOpaque = false
        directorView.isScrollEnabled = false
        directorView.isUserInteractionEnabled = false
        directorView.contentInsetAdjustmentBehavior = .never
        directorView.overrideUserInterfaceStyle = .light
        directorView.accessibilityElementsHidden = true
        layersView.backgroundColor = .clear
        layersView.isOpaque = false
        layersView.isScrollEnabled = false
        layersView.isUserInteractionEnabled = false
        layersView.contentInsetAdjustmentBehavior = .never
        layersView.overrideUserInterfaceStyle = .light
        layersView.accessibilityElementsHidden = true
        addSubview(directorView)
        addSubview(layersView)
        addSubview(canvasView)
        addSubview(marksView)
        marksView.onTapEmpty = { [weak self] point in self?.placeMark(at: point) }
        marksView.onTapItem = { [weak self] id in self?.tappedMark(id) }
        marksView.onMoveItem = { [weak self] id, point in self?.moveMark(id, to: point) }

        // Annotations that arrive from iCloud while the page is open.
        remoteObserver = NotificationCenter.default.addObserver(
            forName: AnnotationStore.remoteDidChange, object: nil, queue: .main
        ) { [weak self] note in
            let scoreID = note.object as? UUID
            let page = note.userInfo?["page"] as? Int
            MainActor.assumeIsolated {
                guard let self, let renderer = self.renderer, scoreID == renderer.scoreID,
                      page == self.pageIndex || page == AnnotationStore.allPages else { return }
                self.reloadFromDisk()
            }
        }

        isAccessibilityElement = true
        accessibilityTraits = .image
    }

    deinit {
        if let remoteObserver { NotificationCenter.default.removeObserver(remoteObserver) }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(renderer: PageRenderer, pageIndex: Int) {
        if renderer === self.renderer && pageIndex == self.pageIndex { return }
        flushSave()
        self.renderer = renderer
        self.pageIndex = pageIndex
        imageView.image = nil
        pageImage = nil
        requestedImageKey = nil
        Diagnostics.measure("Loading page markings") {
            pageDrawing = store.loadDrawing(scoreID: renderer.scoreID, page: pageIndex)
            marks = store.loadMarks(scoreID: renderer.scoreID, page: pageIndex)
            loadDirectorMarkings()
            updateMarkedArea()
        }
        mainChanged = false
        marksChanged = false
        displayScale = 0
        canvasView.undoManager?.removeAllActions()
        accessibilityLabel = "Page \(pageIndex + 1) of \(renderer.pageCount)"
        setNeedsLayout()
    }

    /// `annotating`: the pencil button is on. `pencilWrites`: Apple Pencil draws
    /// straight away even when it isn't (fingers still turn pages).
    func setAnnotating(_ annotating: Bool, pencilWrites: Bool = false, tool: PKTool, fingerDrawing: Bool,
                       marksMode: MarksOverlayView.Mode = .none, ruler: Bool = false) {
        canvasView.isUserInteractionEnabled = (annotating || pencilWrites) && band == .full && marksMode != .place
        marksView.mode = band == .full ? marksMode : .none
        canvasView.isRulerActive = ruler && annotating
        canvasView.tool = tool
        canvasView.allowsEditMenu = annotating && tool is PKLassoTool
        if annotating {
            canvasView.drawingPolicy = fingerDrawing ? .anyInput : .default
        } else {
            canvasView.drawingPolicy = .pencilOnly
        }
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let renderer, pageIndex >= 0, bounds.width > 0, bounds.height > 0 else { return }
        let pageSize = renderer.pageSize(pageIndex)
        let trims = trimMargins && PageFit.shouldTrim(pageSize: pageSize, in: bounds.size)
        if trims && !renderer.hasMeasuredMargins(pageIndex) && measuringPage != pageIndex {
            measuringPage = pageIndex
            renderer.measureMargins([pageIndex]) { [weak self] in self?.setNeedsLayout() }
        }
        let rect = PageFit.pageFrame(
            pageSize: pageSize, visible: trims ? keepingMarkings(renderer.printedArea(pageIndex)) : nil,
            in: bounds.size, alignment: alignment)
        imageView.frame = rect
        directorView.frame = rect
        layersView.frame = rect
        canvasView.frame = rect
        marksView.frame = rect
        // When trimming, the whole space is page-coloured, so it reads as one page.
        backgroundColor = trims ? pageColor : .clear
        tintView.frame = trims ? bounds : rect
        layoutBand()

        let scale = rect.width / max(pageSize.width, 1)
        if abs(scale - displayScale) > 0.0001 {
            displayScale = scale
            applyDrawing()
        }
        loadImage(width: rect.width)
    }

    /// The printed area grown to take in your markings, so "Fill the Screen"
    /// never trims away notes written in the margin.
    private func keepingMarkings(_ printed: CGRect?) -> CGRect? {
        guard let printed else { return nil }
        return markedArea.isNull ? printed : printed.union(markedArea)
    }

    /// Recomputed when a page's markings load or layers change, not while you
    /// draw, so the page doesn't shift under your pen.
    private func updateMarkedArea() {
        var area = CGRect.null
        for drawing in [activeDrawing, otherLayersDrawing, directorDrawing] where !drawing.strokes.isEmpty {
            area = area.union(drawing.bounds)
        }
        let items = marks.items.filter { $0.layer == activeLayer || !hiddenLayers.contains($0.layer) }
            + directorMarks.items
        for item in items {
            // Roughly the label's size: wide enough for its text.
            let height = item.size * 1.3
            let width = item.size * max(1, Double(item.text.count) * 0.6) + item.size * 0.6
            area = area.union(CGRect(x: item.x - width / 2, y: item.y - height / 2, width: width, height: height))
        }
        let padded = area.isNull ? area : area.insetBy(dx: -6, dy: -6)
        if padded != markedArea {
            markedArea = padded
            setNeedsLayout()
        }
    }

    private func layoutBand() {
        switch band {
        case .full:
            layer.mask = nil
        case .top, .bottom:
            let mask = layer.mask ?? CALayer()
            mask.backgroundColor = UIColor.black.cgColor
            let half = bounds.height / 2
            mask.frame = CGRect(x: 0, y: band == .top ? 0 : half, width: bounds.width, height: half)
            layer.mask = mask
        }
    }

    // MARK: Appearance

    private var pageColor: UIColor { appearance == .night ? .black : .white }

    private func applyAppearance() {
        switch appearance {
        case .normal, .night: tintView.backgroundColor = .clear
        case .warm: tintView.backgroundColor = UIColor(red: 1, green: 0.76, blue: 0.42, alpha: 0.17)
        case .dim: tintView.backgroundColor = UIColor(white: 0, alpha: 0.38)
        }
        imageView.backgroundColor = pageColor
        // In night mode PencilKit shows ink in light colours, so markings stay visible.
        let inkStyle: UIUserInterfaceStyle = appearance == .night ? .dark : .light
        canvasView.overrideUserInterfaceStyle = inkStyle
        directorView.overrideUserInterfaceStyle = inkStyle
        layersView.overrideUserInterfaceStyle = inkStyle
        showPageImage()
        applyDrawing()
        setNeedsLayout()
    }

    private func setPageImage(_ image: UIImage?) {
        pageImage = image
        showPageImage()
    }

    private func showPageImage() {
        guard let pageImage else {
            imageView.image = nil
            return
        }
        guard appearance == .night else {
            imageView.image = pageImage
            return
        }
        if let cached = PageInverter.cached(pageImage) {
            imageView.image = cached
            return
        }
        // Inverting a large page takes a moment: do it off the main thread, and
        // keep whatever is showing until it's ready.
        if imageView.image === pageImage { imageView.image = nil }
        let source = pageImage
        PageInverter.queue.async { [weak self] in
            let inverted = PageInverter.inverted(source)
            DispatchQueue.main.async {
                guard let self, self.pageImage === source, self.appearance == .night else { return }
                self.imageView.image = inverted
            }
        }
    }



    private func loadImage(width: CGFloat) {
        guard let renderer, width > 0 else { return }
        let pixelWidth = PageRenderer.bucket(min(width * traitCollection.displayScale * max(zoomScale, 1), 3072))
        let page = pageIndex
        let key = "\(page)-\(pixelWidth)"
        guard key != requestedImageKey else { return }
        requestedImageKey = key
        if let cached = renderer.cachedImage(page: page, pixelWidth: pixelWidth) {
            setPageImage(cached)
            return
        }
        // Show a smaller copy straight away (e.g. after zooming) while the sharp one loads.
        if pageImage == nil, let preview = renderer.previewImage(page: page, below: pixelWidth) {
            setPageImage(preview)
        }
        renderer.image(page: page, pixelWidth: pixelWidth) { [weak self] image in
            guard let self, self.pageIndex == page, self.renderer === renderer else { return }
            if let image {
                self.setPageImage(image)
            } else {
                // Skipped while flicking past; ask again if this page is shown later.
                self.requestedImageKey = nil
            }
        }
    }

    // MARK: Drawing

    /// Which layer you draw on, and which are hidden.
    func setLayers(active: String, hidden: Set<String>) {
        guard active != activeLayer || hidden != hiddenLayers else { return }
        flushSave()
        activeLayer = active
        hiddenLayers = hidden
        updateMarkedArea()
        applyDrawing()
    }

    private static func drawing(_ data: Data?) -> PKDrawing {
        data.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
    }

    /// The strokes of the layer you're drawing on, in page points.
    private var activeDrawing: PKDrawing {
        activeLayer == AnnotationLayer.mainID ? pageDrawing : Self.drawing(marks.layerDrawings[activeLayer])
    }

    /// Your other visible layers, merged.
    private var otherLayersDrawing: PKDrawing {
        var result = PKDrawing()
        if activeLayer != AnnotationLayer.mainID && !hiddenLayers.contains(AnnotationLayer.mainID) {
            result.append(pageDrawing)
        }
        for id in marks.layerDrawings.keys.sorted() where id != activeLayer && !hiddenLayers.contains(id) {
            result.append(Self.drawing(marks.layerDrawings[id]))
        }
        return result
    }

    private func loadDirectorMarkings() {
        guard let renderer, AnnotationStore.showsDirectorMarkings else {
            directorDrawing = PKDrawing()
            directorMarks = PageMarks()
            return
        }
        let hidden = store.loadExtras(scoreID: renderer.scoreID, director: true).hiddenLayerIDs
        var drawing = hidden.contains(AnnotationLayer.mainID)
            ? PKDrawing() : store.loadDirectorDrawing(scoreID: renderer.scoreID, page: pageIndex)
        var directorPage = store.loadMarks(scoreID: renderer.scoreID, page: pageIndex, director: true)
        for (id, data) in directorPage.layerDrawings where !hidden.contains(id) {
            drawing.append(Self.drawing(data))
        }
        directorPage.items.removeAll { hidden.contains($0.layer) }
        directorDrawing = drawing
        directorMarks = directorPage
    }

    private func applyDrawing() {
        guard displayScale > 0 else { return }
        isApplyingDrawing = true
        let scale = CGAffineTransform(scaleX: displayScale, y: displayScale)
        canvasView.drawing = activeDrawing.transformed(using: scale)
        layersView.drawing = otherLayersDrawing.transformed(using: scale)
        directorView.drawing = directorDrawing.transformed(using: scale)
        isApplyingDrawing = false
        let visible = marks.items.filter { $0.layer == activeLayer || !hiddenLayers.contains($0.layer) }
        marksView.show(items: visible, fixed: directorMarks.items, scale: displayScale, night: appearance == .night)
    }

    /// Picks up annotations synced from another device or the group director,
    /// unless you're in the middle of drawing on this page.
    private func reloadFromDisk() {
        guard let renderer, pageIndex >= 0 else { return }
        loadDirectorMarkings()
        if saveWorkItem == nil {
            pageDrawing = store.loadDrawing(scoreID: renderer.scoreID, page: pageIndex)
            marks = store.loadMarks(scoreID: renderer.scoreID, page: pageIndex)
        }
        updateMarkedArea()
        applyDrawing()
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isApplyingDrawing, displayScale > 0 else { return }
        let inverse = 1 / displayScale
        let drawing = canvasView.drawing.transformed(using: CGAffineTransform(scaleX: inverse, y: inverse))
        if activeLayer == AnnotationLayer.mainID {
            pageDrawing = drawing
            mainChanged = true
        } else {
            marks.layerDrawings[activeLayer] = drawing.strokes.isEmpty ? nil : drawing.dataRepresentation()
            marksChanged = true
        }
        scheduleSave()
    }

    // MARK: Stamps and text

    private func placeMark(at point: CGPoint) {
        guard let controller = annotationController else { return }
        switch controller.tool {
        case .stamp:
            addMark(PageMark(kind: .stamp, text: controller.stamp, x: point.x, y: point.y,
                             size: controller.size.stampSize, color: controller.markColor.rawValue, layer: activeLayer))
        case .link:
            askForPage(title: "Jump Link", initial: nil) { [weak self] target in
                guard let self else { return }
                self.addMark(PageMark(kind: .link, text: PageMark.linkTitle(target: target), x: point.x, y: point.y,
                                      size: 12, color: InkColor.blue.rawValue, layer: self.activeLayer, target: target))
            }
        case .text:
            askForText(title: "Add Text", initial: "") { [weak self] text in
                self?.addMark(PageMark(kind: .text, text: text, x: point.x, y: point.y,
                                       size: controller.size.textSize, color: controller.markColor.rawValue,
                                       layer: self?.activeLayer ?? AnnotationLayer.mainID))
            }
        default:
            break
        }
    }

    private func addMark(_ mark: PageMark) {
        var updated = marks
        updated.items.append(mark)
        commitMarks(updated, action: mark.kind == .text ? "Add Text" : mark.kind == .link ? "Add Link" : "Add Stamp")
    }

    private func tappedMark(_ id: UUID) {
        guard let mark = marks.items.first(where: { $0.id == id }) else { return }
        if marksView.mode == .none {
            if mark.kind == .link, let target = mark.target { annotationController?.onJump?(target, pageIndex) }
            return
        }
        if marksView.mode == .erase {
            deleteMark(id)
            return
        }
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        if mark.kind == .text {
            sheet.addAction(UIAlertAction(title: "Edit Text", style: .default) { [weak self] _ in
                self?.askForText(title: "Edit Text", initial: mark.text) { text in
                    guard let self else { return }
                    var updated = self.marks
                    if let index = updated.items.firstIndex(where: { $0.id == id }) { updated.items[index].text = text }
                    self.commitMarks(updated, action: "Edit Text")
                }
            })
        }
        if mark.kind == .link {
            sheet.addAction(UIAlertAction(title: "Change Page", style: .default) { [weak self] _ in
                self?.askForPage(title: "Jump Link", initial: mark.target) { target in
                    guard let self else { return }
                    var updated = self.marks
                    if let index = updated.items.firstIndex(where: { $0.id == id }) {
                        updated.items[index].target = target
                        updated.items[index].text = PageMark.linkTitle(target: target)
                    }
                    self.commitMarks(updated, action: "Change Link")
                }
            })
        }
        sheet.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in self?.deleteMark(id) })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = marksView
            let scale = max(displayScale, 0.01)
            popover.sourceRect = CGRect(x: mark.x * scale - 10, y: mark.y * scale - 10, width: 20, height: 20)
        }
        present(sheet)
    }

    private func deleteMark(_ id: UUID) {
        var updated = marks
        updated.items.removeAll { $0.id == id }
        commitMarks(updated, action: "Delete")
    }

    private func moveMark(_ id: UUID, to point: CGPoint) {
        var updated = marks
        guard let index = updated.items.firstIndex(where: { $0.id == id }) else { return }
        updated.items[index].x = point.x
        updated.items[index].y = point.y
        commitMarks(updated, action: "Move")
    }

    /// Saves a change to stamps or text straight away, with undo.
    private func commitMarks(_ updated: PageMarks, action: String) {
        guard let renderer, pageIndex >= 0 else { return }
        flushSave()
        let previous = marks
        let scoreID = renderer.scoreID
        let page = pageIndex
        marks = updated
        store.saveMarks(updated, scoreID: scoreID, page: page)
        applyDrawing()
        annotationController?.activeCanvas = canvasView
        undoManager?.registerUndo(withTarget: self) { view in
            if view.pageIndex == page && view.renderer?.scoreID == scoreID {
                view.commitMarks(previous, action: action)
            } else {
                AnnotationStore().saveMarks(previous, scoreID: scoreID, page: page)
            }
        }
        undoManager?.setActionName(action)
    }

    private func askForText(title: String, initial: String, completion: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = initial
            field.placeholder = "Text"
            field.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Done", style: .default) { [weak alert] _ in
            let text = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !text.isEmpty { completion(text) }
        })
        present(alert)
    }

    /// Asks which page a jump link goes to (numbers as printed in the reader, from 1).
    private func askForPage(title: String, initial: Int?, completion: @escaping (Int) -> Void) {
        guard let renderer else { return }
        let count = renderer.pageCount
        let alert = UIAlertController(
            title: title,
            message: "Tapping the link while reading jumps to this page, with a button to come back. Use it for repeats, D.S. and codas.",
            preferredStyle: .alert)
        alert.addTextField { field in
            field.keyboardType = .numberPad
            field.placeholder = "Page (1–\(count))"
            if let initial { field.text = "\(initial + 1)" }
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Done", style: .default) { [weak alert] _ in
            guard let text = alert?.textFields?.first?.text, let number = Int(text.trimmingCharacters(in: .whitespaces)),
                  number >= 1, number <= count else { return }
            completion(number - 1)
        })
        present(alert)
    }

    private func present(_ controller: UIViewController) {
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        top?.present(controller, animated: true)
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        annotationController?.activeCanvas = canvasView
        annotationController?.onDrawingBegan?()
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    func flushSave() {
        guard let item = saveWorkItem else { return }
        item.cancel()
        saveWorkItem = nil
        saveNow()
    }

    private func saveNow() {
        saveWorkItem = nil
        guard let renderer, pageIndex >= 0 else { return }
        if mainChanged {
            store.save(pageDrawing, scoreID: renderer.scoreID, page: pageIndex)
            mainChanged = false
        }
        if marksChanged {
            store.saveMarks(marks, scoreID: renderer.scoreID, page: pageIndex)
            marksChanged = false
        }
    }
}

/// The drawing canvas without PencilKit's "Select All / Insert Space" menu,
/// which a stray finger tap or long press brings up. The menu is kept while
/// the lasso is in use, for copying or deleting a selection.
final class QuietCanvasView: PKCanvasView {
    var allowsEditMenu = false {
        didSet { if allowsEditMenu != oldValue { updateMenuGestures() } }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        allowsEditMenu && super.canPerformAction(action, withSender: sender)
    }

    override func addGestureRecognizer(_ gestureRecognizer: UIGestureRecognizer) {
        super.addGestureRecognizer(gestureRecognizer)
        updateMenuGestures()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateMenuGestures()
    }

    /// PencilKit's taps and long presses only bring up that menu; drawing,
    /// scrolling and zooming use other gestures, which are left alone.
    private func updateMenuGestures() {
        for recognizer in gestureRecognizers ?? []
        where recognizer is UITapGestureRecognizer || recognizer is UILongPressGestureRecognizer {
            recognizer.isEnabled = allowsEditMenu
        }
        for interaction in interactions {
            if let menu = interaction as? UIEditMenuInteraction, !allowsEditMenu {
                menu.dismissMenu()
            }
        }
    }
}

/// Night-mode page images (white on black), made off the main thread.
enum PageInverter {
    static let queue = DispatchQueue(label: "PageInverter", qos: .userInitiated)

    static func cached(_ image: UIImage) -> UIImage? {
        invertedImages.object(forKey: image)
    }

    static let ciContext = CIContext()
    static let invertedImages: NSCache<UIImage, UIImage> = {
        let cache = NSCache<UIImage, UIImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()
    
    /// White music on black, for night mode.
    static func inverted(_ image: UIImage) -> UIImage {
        if let cached = invertedImages.object(forKey: image) { return cached }
        guard let cgImage = image.cgImage else { return image }
        let filter = CIFilter.colorInvert()
        filter.inputImage = CIImage(cgImage: cgImage)
        guard let output = filter.outputImage,
              let result = ciContext.createCGImage(output, from: output.extent) else { return image }
        let inverted = UIImage(cgImage: result, scale: image.scale, orientation: image.imageOrientation)
        invertedImages.setObject(inverted, forKey: image, cost: cgImage.width * cgImage.height * 4)
        return inverted
    }
}
