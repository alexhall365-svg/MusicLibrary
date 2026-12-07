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
    private let canvasView = PKCanvasView()
    /// The group director's markings (members only): shown under your own
    /// annotations, and never editable here.
    private let directorView = PKCanvasView()
    private var directorDrawing = PKDrawing()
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
        addSubview(directorView)
        addSubview(canvasView)

        // Annotations that arrive from iCloud while the page is open.
        remoteObserver = NotificationCenter.default.addObserver(
            forName: AnnotationStore.remoteDidChange, object: nil, queue: .main
        ) { [weak self] note in
            let scoreID = note.object as? UUID
            let page = note.userInfo?["page"] as? Int
            MainActor.assumeIsolated {
                guard let self, let renderer = self.renderer, scoreID == renderer.scoreID,
                      page == self.pageIndex else { return }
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
        pageDrawing = store.loadDrawing(scoreID: renderer.scoreID, page: pageIndex)
        directorDrawing = AnnotationStore.showsDirectorMarkings
            ? store.loadDirectorDrawing(scoreID: renderer.scoreID, page: pageIndex) : PKDrawing()
        displayScale = 0
        canvasView.undoManager?.removeAllActions()
        accessibilityLabel = "Page \(pageIndex + 1) of \(renderer.pageCount)"
        setNeedsLayout()
    }

    /// `annotating`: the pencil button is on. `pencilWrites`: Apple Pencil draws
    /// straight away even when it isn't (fingers still turn pages).
    func setAnnotating(_ annotating: Bool, pencilWrites: Bool = false, tool: PKTool, fingerDrawing: Bool) {
        canvasView.isUserInteractionEnabled = (annotating || pencilWrites) && band == .full
        canvasView.tool = tool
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
            pageSize: pageSize, visible: trims ? renderer.printedArea(pageIndex) : nil,
            in: bounds.size, alignment: alignment)
        imageView.frame = rect
        directorView.frame = rect
        canvasView.frame = rect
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
        showPageImage()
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
        imageView.image = appearance == .night ? Self.inverted(pageImage) : pageImage
    }

    private static let ciContext = CIContext()
    private static let invertedImages: NSCache<UIImage, UIImage> = {
        let cache = NSCache<UIImage, UIImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    /// White music on black, for night mode.
    private static func inverted(_ image: UIImage) -> UIImage {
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

    private func applyDrawing() {
        guard displayScale > 0 else { return }
        isApplyingDrawing = true
        let scale = CGAffineTransform(scaleX: displayScale, y: displayScale)
        canvasView.drawing = pageDrawing.transformed(using: scale)
        directorView.drawing = directorDrawing.transformed(using: scale)
        isApplyingDrawing = false
    }

    /// Picks up annotations synced from another device or the group director,
    /// unless you're in the middle of drawing on this page.
    private func reloadFromDisk() {
        guard let renderer, pageIndex >= 0 else { return }
        directorDrawing = AnnotationStore.showsDirectorMarkings
            ? store.loadDirectorDrawing(scoreID: renderer.scoreID, page: pageIndex) : PKDrawing()
        if saveWorkItem == nil {
            pageDrawing = store.loadDrawing(scoreID: renderer.scoreID, page: pageIndex)
        }
        applyDrawing()
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isApplyingDrawing, displayScale > 0 else { return }
        let inverse = 1 / displayScale
        pageDrawing = canvasView.drawing.transformed(using: CGAffineTransform(scaleX: inverse, y: inverse))
        scheduleSave()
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
        store.save(pageDrawing, scoreID: renderer.scoreID, page: pageIndex)
    }
}
