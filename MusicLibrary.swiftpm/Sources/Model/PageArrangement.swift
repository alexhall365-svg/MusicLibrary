import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One page in an edited score: which original page it is, turned how far,
/// cropped to what.
struct PageEdit: Equatable, Identifiable {
    /// The page's index in the PDF before editing.
    let source: Int
    /// Extra clockwise rotation: 0, 90, 180 or 270.
    var rotation = 0
    /// The part to keep, as fractions of the page as it looks after rotating
    /// (top-left origin), or nil to keep the whole page.
    var crop: CGRect?

    var id: Int { source }

    mutating func rotateClockwise() {
        rotation = (rotation + 90) % 360
        crop = nil
    }

    var isUnchanged: Bool { rotation == 0 && crop == nil }
}

/// How page positions change when pages are reordered, deleted, rotated or cropped.
/// Kept free of UIKit so it can be tested.
enum PageArrangement {
    /// A point mapping: x' = a·x + c·y + tx, y' = b·x + d·y + ty.
    struct PointMap: Equatable {
        var a: Double = 1, b: Double = 0, c: Double = 0, d: Double = 1, tx: Double = 0, ty: Double = 0

        func apply(x: Double, y: Double) -> (x: Double, y: Double) {
            (a * x + c * y + tx, b * x + d * y + ty)
        }

        var isIdentity: Bool { self == PointMap() }
    }

    /// Whether the edits change anything at all.
    static func changesAnything(_ edits: [PageEdit], originalCount: Int) -> Bool {
        edits.map(\.source) != Array(0..<originalCount) || edits.contains { !$0.isUnchanged }
    }

    /// Where each original page ends up (missing: deleted).
    static func newIndices(_ edits: [PageEdit]) -> [Int: Int] {
        Dictionary(edits.enumerated().map { ($1.source, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The new index for an original page; a deleted page maps to the next page
    /// that's kept (or the last one), so bookmarks and setlists still land nearby.
    static func newIndex(of old: Int, in edits: [PageEdit], originalCount: Int) -> Int {
        let map = newIndices(edits)
        if let index = map[old] { return index }
        for later in (old + 1)..<max(old + 1, originalCount) {
            if let index = map[later] { return index }
        }
        for earlier in stride(from: old - 1, through: 0, by: -1) {
            if let index = map[earlier] { return index }
        }
        return 0
    }

    /// The size of a page after rotating it.
    static func rotatedSize(width: Double, height: Double, rotation: Int) -> (width: Double, height: Double) {
        rotation % 180 == 0 ? (width, height) : (height, width)
    }

    /// Moves markings (in page points, top-left origin) to where they belong on
    /// the edited page: turned with it, then shifted by the crop.
    static func markingsMap(width: Double, height: Double, edit: PageEdit) -> PointMap {
        var map: PointMap
        switch edit.rotation {
        case 90: map = PointMap(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        case 180: map = PointMap(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        case 270: map = PointMap(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        default: map = PointMap()
        }
        if let crop = edit.crop {
            let size = rotatedSize(width: width, height: height, rotation: edit.rotation)
            map.tx -= Double(crop.minX) * size.width
            map.ty -= Double(crop.minY) * size.height
        }
        return map
    }

    /// The crop box in PDF coordinates (bottom-left origin, unrotated) for a crop
    /// given as fractions of the page as displayed with `totalRotation`.
    static func pdfCropBox(box: CGRect, totalRotation: Int, crop: CGRect) -> CGRect {
        let rotated = rotatedSize(width: Double(box.width), height: Double(box.height), rotation: totalRotation)
        func pdfPoint(_ dx: Double, _ dy: Double) -> (Double, Double) {
            let bx = Double(box.minX), by = Double(box.minY), bw = Double(box.width), bh = Double(box.height)
            switch (totalRotation % 360 + 360) % 360 {
            case 90: return (bx + dy, by + dx)
            case 180: return (bx + bw - dx, by + dy)
            case 270: return (bx + bw - dy, by + bh - dx)
            default: return (bx + dx, by + bh - dy)
            }
        }
        let first = pdfPoint(Double(crop.minX) * rotated.width, Double(crop.minY) * rotated.height)
        let second = pdfPoint(Double(crop.maxX) * rotated.width, Double(crop.maxY) * rotated.height)
        return CGRect(x: min(first.0, second.0), y: min(first.1, second.1),
                      width: abs(second.0 - first.0), height: abs(second.1 - first.1))
    }
}
