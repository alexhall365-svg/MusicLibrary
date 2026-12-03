import UIKit
import PDFKit

/// A compact PDF of the top of every page of a score, labelled with page numbers,
/// for an AI assistant to read an anthology's contents from. Titles and composers
/// sit at the top of a page, so four page tops fit on each sheet.
enum PageTopsSheet {
    /// How much of each page is shown, from the top.
    static let topFraction: CGFloat = 0.28
    static let stripsPerSheet = 4
    static let maximumPages = 200

    /// Writes the sheet to `url`. Runs page by page so memory stays low on any device.
    static func write(from source: URL, to url: URL) throws {
        guard let document = PDFDocument(url: source) else { throw CocoaError(.fileReadCorruptFile) }
        let pageCount = min(document.pageCount, maximumPages)
        let sheet = CGRect(x: 0, y: 0, width: 595, height: 842)  // A4 in points
        let margin: CGFloat = 18
        let labelHeight: CGFloat = 14
        let slotHeight = (sheet.height - margin * 2) / CGFloat(stripsPerSheet)
        let renderer = UIGraphicsPDFRenderer(bounds: sheet)
        try renderer.writePDF(to: url) { context in
            for index in 0..<pageCount {
                let slot = index % stripsPerSheet
                if slot == 0 { context.beginPage() }
                autoreleasepool {
                    guard let page = document.page(at: index) else { return }
                    let top = margin + CGFloat(slot) * slotHeight
                    let label = "Page \(index + 1)" as NSString
                    label.draw(
                        at: CGPoint(x: margin, y: top),
                        withAttributes: [.font: UIFont.boldSystemFont(ofSize: 10), .foregroundColor: UIColor.black])
                    let image = strip(of: page, width: 1000)
                    let available = CGSize(width: sheet.width - margin * 2, height: slotHeight - labelHeight - 6)
                    if let image {
                        let scale = min(available.width / image.size.width, available.height / image.size.height)
                        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                        image.draw(in: CGRect(origin: CGPoint(x: margin, y: top + labelHeight), size: size))
                        UIColor.lightGray.setStroke()
                        UIBezierPath(rect: CGRect(origin: CGPoint(x: margin, y: top + labelHeight), size: size)).stroke()
                    }
                }
            }
        }
    }

    /// The top of a page as a small greyscale-friendly JPEG-quality image.
    private static func strip(of page: PDFPage, width: CGFloat) -> UIImage? {
        let size = PageRenderer.displaySize(of: page)
        guard size.width > 0, size.height > 0 else { return nil }
        let full = page.thumbnail(of: CGSize(width: width, height: width * size.height / size.width), for: .cropBox)
        guard let cgImage = full.cgImage else { return nil }
        let crop = CGRect(x: 0, y: 0, width: CGFloat(cgImage.width), height: CGFloat(cgImage.height) * topFraction)
        guard let cropped = cgImage.cropping(to: crop) else { return nil }
        // Re-encode as JPEG so the sheet stays small.
        guard let data = UIImage(cgImage: cropped).jpegData(compressionQuality: 0.55) else { return nil }
        return UIImage(data: data)
    }
}
