import UIKit
import PDFKit

/// First-page thumbnails, cached in memory and on disk.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    /// About a hundred thumbnails at most, so a large library doesn't fill memory.
    private let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    private static func cost(_ image: UIImage) -> Int {
        Int(image.size.width * image.scale * image.size.height * image.scale * 4)
    }
    /// At most two thumbnails are made at once: scrolling a large library
    /// otherwise starts dozens of PDF renders together.
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "ThumbnailCache"
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .utility
        return queue
    }()
    private let paths = LibraryPaths.shared

    func cachedImage(for scoreID: UUID) -> UIImage? {
        memory.object(forKey: scoreID.uuidString as NSString)
    }

    func thumbnail(for scoreID: UUID, pdfURL: URL) async -> UIImage? {
        if let image = cachedImage(for: scoreID) { return image }
        // If the score scrolls away or the page is left before its turn comes,
        // the thumbnail isn't made (it's made next time it's shown).
        let request = Request()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.addOperation {
                    guard !request.isCancelled else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let image = autoreleasepool { self.loadOrRender(scoreID: scoreID, pdfURL: pdfURL) }
                    if let image {
                        self.memory.setObject(image, forKey: scoreID.uuidString as NSString, cost: Self.cost(image))
                    }
                    continuation.resume(returning: image)
                }
            }
        } onCancel: {
            request.cancel()
        }
    }

    private final class Request: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    }

    func remove(_ scoreID: UUID) {
        memory.removeObject(forKey: scoreID.uuidString as NSString)
        try? FileManager.default.removeItem(at: paths.thumbnailURL(for: scoreID))
        // Saved page images go whenever the thumbnail does (the score was deleted or replaced).
        PageImageStore.shared.remove(scoreID: scoreID)
    }

    private func loadOrRender(scoreID: UUID, pdfURL: URL) -> UIImage? {
        let url = paths.thumbnailURL(for: scoreID)
        if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
            return image
        }
        guard let document = PDFDocument(url: pdfURL), let page = document.page(at: 0) else {
            return nil
        }
        let bounds = page.bounds(for: .cropBox)
        let width: CGFloat = 400
        let height = width * bounds.height / max(bounds.width, 1)
        let image = page.thumbnail(of: CGSize(width: width, height: height), for: .cropBox)
        if let data = image.jpegData(compressionQuality: 0.8) {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        return image
    }
}
