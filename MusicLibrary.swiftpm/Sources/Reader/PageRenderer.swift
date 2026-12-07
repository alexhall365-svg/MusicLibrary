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

    // MARK: - Margins

    private let marginQueue = DispatchQueue(label: "PageRenderer.margins", qos: .userInitiated)
    private var marginDocument: PDFDocument?
    /// The printed part of each measured page, as a fraction of the page
    /// (`CGRect.null` when there's nothing to trim). Guarded by `lock`.
    private var printedFractions: [Int: CGRect] = [:]
    private var marginsLoaded = false

    /// The printed part of the page in page points, or nil when it hasn't been
    /// measured yet or the page has no margins worth trimming.
    func printedArea(_ page: Int) -> CGRect? {
        lock.lock()
        let fraction = printedFractions[page]
        lock.unlock()
        guard let fraction, !fraction.isNull else { return nil }
        let size = pageSize(page)
        return CGRect(
            x: fraction.minX * size.width, y: fraction.minY * size.height,
            width: fraction.width * size.width, height: fraction.height * size.height)
    }

    func hasMeasuredMargins(_ page: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return printedFractions[page] != nil
    }

    /// Finds the margins of these pages in the background (from a tiny picture of
    /// each), remembering them on disk. `completion` runs on the main thread if any
    /// page was newly measured.
    func measureMargins(_ pages: [Int], completion: @escaping () -> Void) {
        marginQueue.async { [weak self] in
            guard let self else { return }
            self.loadMarginsIfNeeded()
            var measured = false
            for page in pages where page >= 0 && page < self.pageCount && !self.hasMeasuredMargins(page) {
                if self.marginDocument == nil { self.marginDocument = PDFDocument(url: self.url) }
                guard let pdfPage = self.marginDocument?.page(at: page) else { continue }
                let fraction = autoreleasepool { Self.printedFraction(of: pdfPage) } ?? .null
                self.lock.lock()
                self.printedFractions[page] = fraction
                self.lock.unlock()
                measured = true
            }
            guard measured else { return }
            self.saveMargins()
            DispatchQueue.main.async(execute: completion)
        }
    }

    private var marginsFile: URL { Self.marginsFile(scoreID) }

    private static func marginsFile(_ scoreID: UUID) -> URL {
        LibraryPaths.shared.pageMarginsDirectory.appendingPathComponent("\(scoreID.uuidString)-v1.json")
    }

    /// After the PDF changes, its margins are found again.
    static func forgetMargins(scoreID: UUID) {
        try? FileManager.default.removeItem(at: marginsFile(scoreID))
    }

    private func loadMarginsIfNeeded() {
        guard !marginsLoaded else { return }
        marginsLoaded = true
        guard let data = try? Data(contentsOf: marginsFile),
              let saved = try? JSONDecoder().decode([String: [Double]].self, from: data) else { return }
        lock.lock()
        for (key, values) in saved {
            guard let page = Int(key) else { continue }
            printedFractions[page] = values.count == 4
                ? CGRect(x: values[0], y: values[1], width: values[2], height: values[3]) : .null
        }
        lock.unlock()
    }

    private func saveMargins() {
        lock.lock()
        var saved: [String: [Double]] = [:]
        for (page, rect) in printedFractions {
            saved[String(page)] = rect.isNull
                ? [] : [Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height)]
        }
        lock.unlock()
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(
            at: LibraryPaths.shared.pageMarginsDirectory, withIntermediateDirectories: true)
        try? data.write(to: marginsFile, options: .atomic)
    }

    /// Draws the page small in greyscale and finds where the printing is.
    static func printedFraction(of page: PDFPage) -> CGRect? {
        let size = displaySize(of: page)
        guard size.width > 0, size.height > 0 else { return nil }
        let width = PageTrim.sampleWidth
        let height = max(10, Int((CGFloat(width) * size.height / size.width).rounded()))
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .low
            let scale = CGFloat(width) / size.width
            context.scaleBy(x: scale, y: scale)
            page.draw(with: .cropBox, to: context)
            return true
        }
        guard drawn else { return nil }
        // Row 0 of the bitmap is the top of the page.
        return PageTrim.contentBounds(pixels: pixels, width: width, height: height)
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
