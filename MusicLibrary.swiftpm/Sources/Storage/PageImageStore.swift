import UIKit
import PDFKit

/// Rendered pages saved as JPEGs in the Caches folder, so a score opens and turns
/// pages instantly after the first time, however heavy the original PDF is.
///
/// The PDFs themselves are never changed. Everything here can be rebuilt, lives
/// where iOS may clear it when storage runs low, and is kept under a size budget
/// (oldest pages go first).
final class PageImageStore: @unchecked Sendable {
    static let shared = PageImageStore(directory: LibraryPaths.shared.cachesRoot.appendingPathComponent("Pages", isDirectory: true))

    /// The most the saved pages may take up on disk.
    static let budgetBytes: Int64 = 400 * 1024 * 1024
    /// A saved image is used for a request up to this much smaller than it.
    static let reuseRatio = 1.5

    let directory: URL
    private let fileManager = FileManager.default
    private let lock = NSLock()
    /// Widths saved for each score and page, read from disk once per score.
    private var index: [UUID: [Int: Set<Int>]] = [:]
    private var bytesSinceTidy: Int64 = 0
    private let writeQueue = DispatchQueue(label: "PageImageStore.write", qos: .utility)

    init(directory: URL) {
        self.directory = directory
    }

    // MARK: - Reading

    /// A saved page at least `pixelWidth` wide (but not wastefully larger), decoded
    /// and ready to draw. Call off the main thread.
    func image(scoreID: UUID, page: Int, pixelWidth: Int) -> UIImage? {
        guard let width = bestWidth(scoreID: scoreID, page: page, atLeast: pixelWidth) else { return nil }
        let url = fileURL(scoreID: scoreID, page: page, width: width)
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else {
            forget(scoreID: scoreID, page: page, width: width)
            return nil
        }
        // Mark as recently used, so tidying removes older pages first.
        try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return image.preparingForDisplay() ?? image
    }

    func bestWidth(scoreID: UUID, page: Int, atLeast pixelWidth: Int) -> Int? {
        let widths = savedWidths(scoreID: scoreID)[page] ?? []
        return widths.filter { $0 >= pixelWidth && Double($0) <= Double(pixelWidth) * Self.reuseRatio }.min()
    }

    // MARK: - Saving

    /// Saves a rendered page in the background.
    func save(_ image: UIImage, scoreID: UUID, page: Int, pixelWidth: Int) {
        writeQueue.async { [self] in
            guard let data = image.jpegData(compressionQuality: 0.82) else { return }
            let folder = directory.appendingPathComponent(scoreID.uuidString, isDirectory: true)
            try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            do {
                try data.write(to: fileURL(scoreID: scoreID, page: page, width: pixelWidth), options: .atomic)
            } catch {
                return
            }
            lock.lock()
            index[scoreID, default: [:]][page, default: []].insert(pixelWidth)
            bytesSinceTidy += Int64(data.count)
            let shouldTidy = bytesSinceTidy > 40 * 1024 * 1024
            if shouldTidy { bytesSinceTidy = 0 }
            lock.unlock()
            if shouldTidy { tidy() }
        }
    }

    // MARK: - Removing

    /// Removes a score's saved pages (when the score is deleted).
    func remove(scoreID: UUID) {
        lock.lock()
        index[scoreID] = nil
        lock.unlock()
        writeQueue.async { [self] in
            try? fileManager.removeItem(at: directory.appendingPathComponent(scoreID.uuidString, isDirectory: true))
        }
    }

    /// Keeps the saved pages under the budget, removing the least recently used.
    func tidy(budget: Int64 = PageImageStore.budgetBytes) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fileManager.enumerator(at: directory, includingPropertiesForKeys: keys) else { return }
        var files: [(url: URL, size: Int64, date: Date)] = []
        var total: Int64 = 0
        for case let url as URL in enumerator where url.pathExtension == "jpg" {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let size = Int64(values?.fileSize ?? 0)
            files.append((url, size, values?.contentModificationDate ?? .distantPast))
            total += size
        }
        guard total > budget else { return }
        // Down to 80% of the budget, so tidying doesn't run again straight away.
        for file in files.sorted(by: { $0.date < $1.date }) where total > budget * 8 / 10 {
            try? fileManager.removeItem(at: file.url)
            total -= file.size
        }
        lock.lock()
        index.removeAll()
        lock.unlock()
    }

    // MARK: - Files

    private func fileURL(scoreID: UUID, page: Int, width: Int) -> URL {
        directory.appendingPathComponent(scoreID.uuidString, isDirectory: true)
            .appendingPathComponent("\(page)-\(width).jpg")
    }

    private func savedWidths(scoreID: UUID) -> [Int: Set<Int>] {
        lock.lock()
        if let known = index[scoreID] {
            lock.unlock()
            return known
        }
        lock.unlock()
        var found: [Int: Set<Int>] = [:]
        let folder = directory.appendingPathComponent(scoreID.uuidString, isDirectory: true)
        for name in (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let parts = (name as NSString).deletingPathExtension.split(separator: "-")
            if parts.count == 2, let page = Int(parts[0]), let width = Int(parts[1]) {
                found[page, default: []].insert(width)
            }
        }
        lock.lock()
        index[scoreID] = found
        lock.unlock()
        return found
    }

    private func forget(scoreID: UUID, page: Int, width: Int) {
        lock.lock()
        index[scoreID]?[page]?.remove(width)
        lock.unlock()
    }
}

/// Renders the first pages of newly imported scores in the background, so they
/// open instantly. One page at a time at low priority, and not in Low Power Mode.
enum PagePrerenderer {
    private static let queue = DispatchQueue(label: "PagePrerenderer", qos: .background)
    static let pagesAhead = 2

    @MainActor
    static func prerender(_ scores: [(id: UUID, url: URL)]) {
        guard !scores.isEmpty, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let screen = UIScreen.main.bounds.size
        let slot = CGSize(width: min(screen.width, screen.height), height: max(screen.width, screen.height))
        let scale = UIScreen.main.scale
        queue.async {
            for (id, url) in scores {
                autoreleasepool {
                    guard let document = PDFDocument(url: url) else { return }
                    for index in 0..<min(pagesAhead, document.pageCount) {
                        guard let page = document.page(at: index) else { continue }
                        let size = PageRenderer.displaySize(of: page)
                        let fit = min(slot.width / max(size.width, 1), slot.height / max(size.height, 1))
                        let width = PageRenderer.bucket(size.width * fit * scale)
                        if PageImageStore.shared.bestWidth(scoreID: id, page: index, atLeast: width) != nil { continue }
                        if let image = PageRenderer.render(page, pixelWidth: width) {
                            PageImageStore.shared.save(image, scoreID: id, page: index, pixelWidth: width)
                        }
                    }
                }
            }
        }
    }
}
