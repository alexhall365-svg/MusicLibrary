import CoreGraphics
import Foundation

/// Page size and file-size rules for exported PDFs. Every page of an exported
/// PDF is the same size: A4 or US Letter, whichever most of the pages are
/// closest to, upright or sideways as most of them are. Kept free of PDFKit so
/// it can be tested.
enum ExportPageLayout {
    static let a4 = CGSize(width: 595.28, height: 841.89)
    static let letter = CGSize(width: 612, height: 792)

    /// Scanned pages heavier than this (bytes, on average) are redrawn as images
    /// at `rasterDPI`, which keeps a long setlist to a sensible size.
    static let heavyPageBytes = 700_000
    /// Plenty to read and print sheet music.
    static let rasterDPI: CGFloat = 200
    static let jpegQuality: CGFloat = 0.7

    /// The one page size for a PDF made of pages of these sizes.
    static func targetSize(for sizes: [CGSize]) -> CGSize {
        let pages = sizes.filter { $0.width > 0 && $0.height > 0 }
        guard !pages.isEmpty else { return a4 }
        let landscape = pages.filter { $0.width > $0.height }.count
        // Long side over short side: A4 is 1.414, Letter 1.294.
        let nearLetter = pages.filter { page in
            let ratio = max(page.width, page.height) / min(page.width, page.height)
            return abs(ratio - aspect(letter)) < abs(ratio - aspect(a4))
        }.count
        let paper = nearLetter * 2 > pages.count ? letter : a4
        return landscape * 2 > pages.count ? CGSize(width: paper.height, height: paper.width) : paper
    }

    /// Where a page of `size` goes on a page of `target`: as large as fits,
    /// keeping its shape, in the middle.
    static func fit(_ size: CGSize, in target: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return CGRect(origin: .zero, size: target) }
        let scale = min(target.width / size.width, target.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: (target.width - fitted.width) / 2, y: (target.height - fitted.height) / 2,
                      width: fitted.width, height: fitted.height)
    }

    /// Whether pages of these sizes are already all `target` (to within a point
    /// or two), so the original file can be shared as it is.
    static func allMatch(_ sizes: [CGSize], _ target: CGSize, tolerance: CGFloat = 2) -> Bool {
        sizes.allSatisfy { abs($0.width - target.width) <= tolerance && abs($0.height - target.height) <= tolerance }
    }

    /// Whether a file of this many bytes and pages is heavy enough to redraw.
    static func isHeavy(fileBytes: Int, pageCount: Int) -> Bool {
        pageCount > 0 && fileBytes / pageCount > heavyPageBytes
    }

    /// The part of a page to turn into an image for its markings: just around
    /// the ink, with a little room for anti-aliasing, and never off the page.
    static func markingsRect(inkBounds: CGRect, page: CGRect) -> CGRect? {
        guard !inkBounds.isNull, !inkBounds.isEmpty else { return nil }
        let rect = inkBounds.insetBy(dx: -4, dy: -4).intersection(page).integral
        return rect.isNull || rect.isEmpty ? nil : rect
    }

    private static func aspect(_ size: CGSize) -> CGFloat { size.height / size.width }
}
