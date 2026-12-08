import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// How the reader colours pages.
enum PageAppearance: String, CaseIterable, Identifiable {
    case normal, warm, dim, night

    var id: String { rawValue }

    var label: String {
        switch self {
        case .normal: return "Normal"
        case .warm: return "Warm"
        case .dim: return "Dim"
        case .night: return "Night"
        }
    }

    var systemImage: String {
        switch self {
        case .normal: return "sun.max"
        case .warm: return "cup.and.saucer"
        case .dim: return "sun.min"
        case .night: return "moon"
        }
    }
}

/// Reader preferences, kept on the device.
enum ReaderSettings {
    static let animateTurnsKey = "reader.animatePageTurns"
    static let trimMarginsKey = "reader.trimMargins"
    static let pencilWritesKey = "reader.pencilAlwaysWrites"
    static let halfTurnsKey = "reader.halfPageTurns"
    static let appearanceKey = "reader.pageAppearance"
    /// Wide (landscape) pages, e.g. piano duets, two to a screen one above the other
    /// when the device is upright.
    static let stackWidePagesKey = "reader.stackWidePages"
    /// Switched on in the reader; they stay on for every score until switched off.
    static let headGesturesKey = "reader.headGestures"
    static let performanceModeKey = "reader.performanceMode"
    static let faceGestureNextKey = "reader.faceGestureNext"
    static let faceGesturePreviousKey = "reader.faceGesturePrevious"
    /// "none" for no previous-page gesture.
    static let noGesture = "none"
    /// From the first version with a choice: one gesture, both ways.
    private static let legacyFaceGestureKey = "reader.faceGesture"
    static let faceGestureSensitivityKey = "reader.faceGestureSensitivity"
    static let faceGestureReversedKey = "reader.headGesturesReversed"

    static var animateTurns: Bool { flag(animateTurnsKey, default: true) }
    static var trimMargins: Bool { flag(trimMarginsKey, default: true) }
    static var pencilWrites: Bool { flag(pencilWritesKey, default: true) }
    static var halfTurns: Bool { flag(halfTurnsKey, default: false) }
    static var stackWidePages: Bool { flag(stackWidePagesKey, default: true) }
    static var headGestures: Bool { flag(headGesturesKey, default: false) }
    static var performanceMode: Bool { flag(performanceModeKey, default: false) }
    static var faceGestureNext: FaceGesture {
        if let saved = UserDefaults.standard.string(forKey: faceGestureNextKey), let gesture = FaceGesture(rawValue: saved) {
            return gesture
        }
        return legacyPair.next
    }
    /// Nil for no previous-page gesture.
    static var faceGesturePrevious: FaceGesture? {
        if let saved = UserDefaults.standard.string(forKey: faceGesturePreviousKey) {
            return FaceGesture(rawValue: saved)
        }
        return legacyPair.previous
    }
    private static var legacyPair: (next: FaceGesture, previous: FaceGesture) {
        switch UserDefaults.standard.string(forKey: legacyFaceGestureKey) {
        case "mouth": (.mouthRight, .mouthLeft)
        case "wink": (.winkRight, .winkLeft)
        default: (.turnHeadRight, .turnHeadLeft)
        }
    }
    /// 0 (a big, deliberate movement) to 1 (the smallest movement counts).
    static var faceGestureSensitivity: Double {
        UserDefaults.standard.object(forKey: faceGestureSensitivityKey) as? Double ?? 0.5
    }
    static var faceGestureReversed: Bool { flag(faceGestureReversedKey, default: false) }
    static var appearance: PageAppearance {
        PageAppearance(rawValue: UserDefaults.standard.string(forKey: appearanceKey) ?? "") ?? .normal
    }

    private static func flag(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }
}

/// Where a page goes on screen. Kept free of UIKit so it can be tested.
enum PageFit {
    /// Where the page sits in its space: two pages side by side meet in the middle
    /// (`trailing`, `leading`); two stacked pages meet in the middle (`bottom`, `top`).
    enum Alignment { case center, leading, trailing, top, bottom }

    /// Pages are never enlarged more than this beyond fitting the whole page, so a
    /// title page with a small block of text isn't blown up.
    static let maxTrimEnlargement: CGFloat = 1.35

    /// Whether to trim the margins: everywhere except a portrait page shown on its
    /// own in a landscape space (a single A4 page on a landscape iPad), where the
    /// whole page is shown so nothing needs scrolling.
    static func shouldTrim(pageSize: CGSize, in space: CGSize) -> Bool {
        !(space.width > space.height && pageSize.height > pageSize.width)
    }

    /// The frame of the whole page in the view's coordinates. With `visible` (the
    /// part of the page to show, in page points; nil for the whole page) the page
    /// is enlarged so that part fills the space, and the rest falls outside it.
    static func pageFrame(
        pageSize: CGSize, visible: CGRect?, in space: CGSize, alignment: Alignment = .center
    ) -> CGRect {
        let page = CGSize(width: max(pageSize.width, 1), height: max(pageSize.height, 1))
        let fullScale = min(space.width / page.width, space.height / page.height)
        let region = visible.map { $0.intersection(CGRect(origin: .zero, size: page)) }
            .flatMap { $0.isNull || $0.width < 1 || $0.height < 1 ? nil : $0 }
            ?? CGRect(origin: .zero, size: page)
        let scale = min(
            min(space.width / region.width, space.height / region.height),
            fullScale * maxTrimEnlargement)

        let regionSize = CGSize(width: region.width * scale, height: region.height * scale)
        let x: CGFloat
        switch alignment {
        case .center, .top, .bottom: x = (space.width - regionSize.width) / 2
        case .leading: x = 0
        case .trailing: x = space.width - regionSize.width
        }
        let y: CGFloat
        switch alignment {
        case .top: y = 0
        case .bottom: y = space.height - regionSize.height
        case .center, .leading, .trailing: y = (space.height - regionSize.height) / 2
        }
        return CGRect(
            x: x - region.minX * scale, y: y - region.minY * scale,
            width: page.width * scale, height: page.height * scale)
    }
}

/// Finds the printed part of a page from a small greyscale picture of it.
enum PageTrim {
    /// Width of the picture used to find the margins.
    static let sampleWidth = 200

    /// The printed area as a fraction of the page (0...1, top-left origin), with a
    /// little space kept round it, or nil when the page looks blank or has no margins
    /// worth trimming. `pixels` are greyscale values (0 black … 255 white), row by row.
    static func contentBounds(pixels: [UInt8], width: Int, height: Int) -> CGRect? {
        guard width > 10, height > 10, pixels.count >= width * height else { return nil }
        let darkLimit: UInt8 = 190
        var rowCounts = [Int](repeating: 0, count: height)
        var columnCounts = [Int](repeating: 0, count: width)
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where pixels[row + x] < darkLimit {
                rowCounts[y] += 1
                columnCounts[x] += 1
            }
        }
        // A row counts as printed with a few dark pixels; nearly solid rows and
        // columns at the edge are scanner shadows, not music.
        func printed(_ counts: [Int], length: Int) -> (Int, Int)? {
            let minimum = max(2, length / 150)
            let shadow = length * 9 / 10
            let edge = max(1, counts.count / 100)
            let usable = counts.indices.filter { index in
                let count = counts[index]
                let nearEdge = index < edge * 3 || index >= counts.count - edge * 3
                return count >= minimum && !(nearEdge && count >= shadow)
                    && index >= edge && index < counts.count - edge
            }
            guard let first = usable.first, let last = usable.last, last > first else { return nil }
            return (first, last)
        }
        guard let rows = printed(rowCounts, length: width), let columns = printed(columnCounts, length: height) else {
            return nil
        }
        let padding = 0.02
        var minX = Double(columns.0) / Double(width) - padding
        var maxX = Double(columns.1 + 1) / Double(width) + padding
        var minY = Double(rows.0) / Double(height) - padding
        var maxY = Double(rows.1 + 1) / Double(height) + padding
        minX = max(0, minX); minY = max(0, minY); maxX = min(1, maxX); maxY = min(1, maxY)
        let area = (maxX - minX) * (maxY - minY)
        // Too little printed to judge, or margins too small to bother.
        guard area > 0.05, area < 0.97 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
