import UIKit
import PDFKit

/// Renders PDF pages to images, caching them in memory and on disk and rendering
/// upcoming pages ahead of time, so page turns are instant even in 100+ page or
/// very high-resolution scores.
///
/// Memory is kept in check for older devices: pages are rendered one at a time
/// (decoding a large scan takes a lot of memory), the in-memory cache is sized
/// to the device and emptied when iOS warns of low memory, and pages flicked past
/// are skipped rather than rendered.
final class PageRenderer: @unchecked Sendable {
    let scoreID: UUID
    let pageCount: Int
    private let pageSizes: [CGSize]
    private let url: URL

    // Separate documents per queue so PDFKit is never used from two threads at once.
    // The prefetch copy is only opened when it's first needed.
    private let onDemandDocument: PDFDocument?
    private var prefetchDocument: PDFDocument?
    private var prefetchDocumentOpened = false
    private let onDemandQueue = DispatchQueue(label: "PageRenderer.onDemand", qos: .userInteractive)
    private let prefetchQueue = DispatchQueue(label: "PageRenderer.prefetch", qos: .utility)
    private let cache = NSCache<NSString, UIImage>()
    private let disk = PageImageStore.shared

    /// The pages on screen; on-demand requests for other pages are dropped.
    private let lock = NSLock()
    private var wantedPages: Set<Int> = []
    private var memoryWarning: NSObjectProtocol?

    /// The in-memory cache: about a twentieth of the device's memory, between 48 and 200 MB.
    static var memoryBudget: Int {
        let share = Int(ProcessInfo.processInfo.physicalMemory / 20)
        return min(max(share, 48 * 1024 * 1024), 200 * 1024 * 1024)
    }

    init(scoreID: UUID, url: URL) {
        self.scoreID = scoreID
        self.url = url
        let document = PDFDocument(url: url)
        onDemandDocument = document
        pageCount = document?.pageCount ?? 0
        var sizes: [CGSize] = []
        for index in 0..<pageCount {
            sizes.append(document?.page(at: index).map(PageRenderer.displaySize(of:)) ?? CGSize(width: 595, height: 842))
        }
        pageSizes = sizes
        cache.totalCostLimit = Self.memoryBudget
        memoryWarning = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.cache.removeAllObjects()
        }
    }

    deinit {
        if let memoryWarning { NotificationCenter.default.removeObserver(memoryWarning) }
    }

    /// How many spreads to prepare ahead: fewer on devices with less memory.
    static var spreadsAhead: Int { memoryBudget >= 120 * 1024 * 1024 ? 3 : 2 }

    /// Page size in points, accounting for rotation.
    func pageSize(_ index: Int) -> CGSize {
        pageSizes.indices.contains(index) ? pageSizes[index] : CGSize(width: 595, height: 842)
    }

    /// Rounds widths up to steps of 256 px so nearby sizes share cached images.
    static func bucket(_ pixelWidth: CGFloat) -> Int {
        max(256, Int((pixelWidth / 256).rounded(.up)) * 256)
    }

    /// Tells the renderer which pages are showing, so pages flicked past aren't rendered.
    func setVisiblePages(_ pages: [Int]) {
        lock.lock()
        wantedPages = Set(pages)
        lock.unlock()
    }

    private func isWanted(_ page: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return wantedPages.isEmpty || wantedPages.contains(page)
    }

    func cachedImage(page: Int, pixelWidth: Int) -> UIImage? {
        cache.object(forKey: Self.key(page, pixelWidth))
    }

    /// Any smaller image of the page already in memory, to show while the sharp one loads.
    func previewImage(page: Int, below pixelWidth: Int) -> UIImage? {
        var width = pixelWidth - 256
        while width >= 256 {
            if let image = cachedImage(page: page, pixelWidth: width) { return image }
            width -= 256
        }
        return nil
    }

    /// The page at this width: from memory, then disk, then rendered. Completion is
    /// called on the main thread, with nil if the page was flicked past first.
    func image(page: Int, pixelWidth: Int, completion: @escaping (UIImage?) -> Void) {
        onDemandQueue.async { [weak self] in
            guard let self else { return }
            var image = self.cachedImage(page: page, pixelWidth: pixelWidth)
            if image == nil, self.isWanted(page) {
                image = self.fromDisk(page: page, pixelWidth: pixelWidth)
                    ?? self.renderAndCache(self.onDemandDocument, page: page, pixelWidth: pixelWidth)
            }
            DispatchQueue.main.async { completion(image) }
        }
    }

    func prefetch(page: Int, pixelWidth: Int) {
        guard page >= 0, page < pageCount else { return }
        prefetchQueue.async { [weak self] in
            guard let self, self.cachedImage(page: page, pixelWidth: pixelWidth) == nil else { return }
            if self.fromDisk(page: page, pixelWidth: pixelWidth) != nil { return }
            if !self.prefetchDocumentOpened {
                self.prefetchDocumentOpened = true
                self.prefetchDocument = PDFDocument(url: self.url)
            }
            _ = self.renderAndCache(self.prefetchDocument, page: page, pixelWidth: pixelWidth)
        }
    }

    // MARK: - Rendering

    private func fromDisk(page: Int, pixelWidth: Int) -> UIImage? {
        guard let image = disk.image(scoreID: scoreID, page: page, pixelWidth: pixelWidth) else { return nil }
        store(image, page: page, pixelWidth: pixelWidth)
        return image
    }

    private func renderAndCache(_ document: PDFDocument?, page index: Int, pixelWidth: Int) -> UIImage? {
        guard let page = document?.page(at: index) else { return nil }
        let image: UIImage? = autoreleasepool { Self.render(page, pixelWidth: pixelWidth) }
        guard let image else { return nil }
        store(image, page: index, pixelWidth: pixelWidth)
        disk.save(image, scoreID: scoreID, page: index, pixelWidth: pixelWidth)
        return image
    }

    private func store(_ image: UIImage, page: Int, pixelWidth: Int) {
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        cache.setObject(image, forKey: Self.key(page, pixelWidth), cost: cost)
    }

    /// Draws a page at the given width in pixels, on a white background.
    static func render(_ page: PDFPage, pixelWidth: Int) -> UIImage? {
        let size = displaySize(of: page)
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = CGFloat(pixelWidth) / size.width
        let pixelSize = CGSize(width: CGFloat(pixelWidth), height: (size.height * scale).rounded())

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: pixelSize, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: pixelSize))
            let cg = context.cgContext
            cg.interpolationQuality = .high
            cg.translateBy(x: 0, y: pixelSize.height)
            cg.scaleBy(x: scale, y: -scale)
            page.draw(with: .cropBox, to: cg)
        }
    }

    private static func key(_ page: Int, _ pixelWidth: Int) -> NSString {
        "\(page)-\(pixelWidth)" as NSString
    }

    static func displaySize(of page: PDFPage) -> CGSize {
        let bounds = page.bounds(for: .cropBox)
        return page.rotation % 180 == 0
            ? bounds.size
            : CGSize(width: bounds.height, height: bounds.width)
    }
}
