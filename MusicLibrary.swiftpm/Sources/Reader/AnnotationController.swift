import SwiftUI
import PencilKit
import Observation

enum AnnotationTool: String, CaseIterable, Identifiable {
    case pen, highlighter, eraser, text, stamp, lasso, link

    var id: String { rawValue }

    /// Shown as buttons in the toolbar; the lasso is in the More menu.
    static let toolbarTools: [AnnotationTool] = [.pen, .highlighter, .eraser, .text, .stamp]

    var label: String {
        switch self {
        case .pen: return "Pen"
        case .highlighter: return "Highlighter"
        case .eraser: return "Eraser"
        case .text: return "Text"
        case .stamp: return "Stamps"
        case .lasso: return "Select"
        case .link: return "Jump Link"
        }
    }

    var systemImage: String {
        switch self {
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .eraser: return "eraser"
        case .text: return "textformat"
        case .stamp: return "music.note"
        case .lasso: return "lasso"
        case .link: return "arrow.turn.down.right"
        }
    }

    /// Text, stamps and links are placed by tapping, not drawn.
    var placesMarks: Bool { self == .text || self == .stamp || self == .link }
}

/// The kind of pen.
enum PenStyle: String, CaseIterable, Identifiable {
    case pen, pencil, fountain, monoline

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pen: return "Pen"
        case .pencil: return "Pencil"
        case .fountain: return "Fountain Pen"
        case .monoline: return "Fine Line"
        }
    }

    var inkType: PKInkingTool.InkType {
        switch self {
        case .pen: return .pen
        case .pencil: return .pencil
        case .fountain: return .fountainPen
        case .monoline: return .monoline
        }
    }
}

/// Thickness of pens and highlighters, and the size of text and stamps.
enum MarkSize: Int, CaseIterable, Identifiable {
    case small, medium, large

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .small: return "Thin"
        case .medium: return "Medium"
        case .large: return "Thick"
        }
    }

    var systemImage: String {
        switch self {
        case .small: return "line.diagonal"
        case .medium: return "scribble"
        case .large: return "scribble.variable"
        }
    }

    var next: MarkSize { MarkSize(rawValue: (rawValue + 1) % 3) ?? .medium }

    func penWidth(_ style: PenStyle) -> CGFloat {
        let widths: [CGFloat] = style == .pencil ? [1.6, 3, 5] : [1.5, 2.5, 4.5]
        return widths[rawValue]
    }

    var highlighterWidth: CGFloat { [10, 18, 28][rawValue] }
    /// Font size in page points.
    var textSize: Double { [10, 14, 20][rawValue] }
    var stampSize: Double { [14, 20, 28][rawValue] }
}

enum InkColor: String, CaseIterable, Identifiable {
    case black, red, blue, green, yellow, pink, mint

    var id: String { rawValue }

    static let penColors: [InkColor] = [.black, .red, .blue, .green]
    static let highlighterColors: [InkColor] = [.yellow, .pink, .mint]

    var uiColor: UIColor {
        switch self {
        case .black: return .black
        case .red: return UIColor(red: 0.80, green: 0.10, blue: 0.10, alpha: 1)
        case .blue: return UIColor(red: 0.10, green: 0.30, blue: 0.85, alpha: 1)
        case .green: return UIColor(red: 0.10, green: 0.55, blue: 0.25, alpha: 1)
        case .yellow: return UIColor(red: 1.00, green: 0.85, blue: 0.10, alpha: 1)
        case .pink: return UIColor(red: 1.00, green: 0.45, blue: 0.70, alpha: 1)
        case .mint: return UIColor(red: 0.40, green: 0.90, blue: 0.60, alpha: 1)
        }
    }

    var color: Color { Color(uiColor: uiColor) }

    var label: String { rawValue.capitalized }
}

/// The current annotation tool, shared by the toolbar and the page views.
@Observable
final class AnnotationController {
    var tool: AnnotationTool = .pen {
        didSet { if tool != oldValue { previousTool = oldValue } }
    }
    /// The tool before the current one, for the Pencil's "switch to previous tool".
    @ObservationIgnored private var previousTool: AnnotationTool = .eraser
    /// Called when the Pencil (or a finger, while annotating) starts a mark.
    @ObservationIgnored var onDrawingBegan: (() -> Void)?
    /// Called when a jump link is tapped while reading: (to page, from page).
    @ObservationIgnored var onJump: ((Int, Int) -> Void)?
    var penColor: InkColor = .black
    var highlighterColor: InkColor = .yellow
    /// When off, the system setting decides (usually Apple Pencil only on iPad).
    var fingerDrawing = false
    var penStyle: PenStyle = .pen
    var size: MarkSize = .medium
    /// The on-screen ruler, for straight lines.
    var rulerActive = false
    /// The stamp placed by the stamp tool.
    var stamp = "mf"
    /// The layer new markings go on.
    var activeLayer = AnnotationLayer.mainID
    /// The open score's layers (and other extras).
    private(set) var extras = ScoreExtras()
    @ObservationIgnored private var extrasScoreID: UUID?
    @ObservationIgnored private var extrasObserver: NSObjectProtocol?

    /// Layers that are hidden on this score.
    var hiddenLayers: Set<String> { extras.hiddenLayerIDs }
    var layers: [AnnotationLayer] { extras.allLayers }

    /// Loads the layers of the score being read, and follows changes from iCloud.
    func loadExtras(for scoreID: UUID) {
        if extrasScoreID != scoreID {
            extrasScoreID = scoreID
            activeLayer = AnnotationLayer.mainID
        }
        extras = AnnotationStore().loadExtras(scoreID: scoreID)
        if !extras.allLayers.contains(where: { $0.id == activeLayer }) { activeLayer = AnnotationLayer.mainID }
        if extrasObserver == nil {
            extrasObserver = NotificationCenter.default.addObserver(
                forName: AnnotationStore.remoteDidChange, object: nil, queue: .main
            ) { [weak self] note in
                guard let self, let id = self.extrasScoreID, note.object as? UUID == id,
                      note.userInfo?["page"] as? Int == AnnotationStore.allPages else { return }
                self.loadExtras(for: id)
            }
        }
    }

    deinit {
        if let extrasObserver { NotificationCenter.default.removeObserver(extrasObserver) }
    }

    /// Changes the layers and saves them.
    func updateLayers(_ change: (inout ScoreExtras) -> Void) {
        guard let scoreID = extrasScoreID else { return }
        change(&extras)
        AnnotationStore().saveExtras(extras, scoreID: scoreID)
        if !extras.allLayers.contains(where: { $0.id == activeLayer }) { activeLayer = AnnotationLayer.mainID }
    }

    /// Draw on this layer (showing it if it was hidden).
    func selectLayer(_ id: String) {
        if hiddenLayers.contains(id) { updateLayers { $0.setHidden(id, false) } }
        activeLayer = id
    }

    /// The canvas used most recently, for undo and redo.
    @ObservationIgnored weak var activeCanvas: PKCanvasView?

    var pkTool: PKTool {
        switch tool {
        case .pen, .text, .stamp, .link:
            return PKInkingTool(penStyle.inkType, color: penColor.uiColor, width: size.penWidth(penStyle))
        case .highlighter:
            return PKInkingTool(.marker, color: highlighterColor.uiColor, width: size.highlighterWidth)
        case .eraser:
            return PKEraserTool(.vector)
        case .lasso:
            return PKLassoTool()
        }
    }

    /// The pen colour, for text and stamps.
    var markColor: InkColor { penColor }

    /// Changes whenever anything affecting the page views changes.
    var configurationKey: String {
        [tool.rawValue, penColor.rawValue, highlighterColor.rawValue, "\(fingerDrawing)", penStyle.rawValue,
         "\(size.rawValue)", "\(rulerActive)", stamp, activeLayer, hiddenLayers.sorted().joined(separator: ",")]
            .joined(separator: "-")
    }

    /// Double-tap or squeeze on Apple Pencil: follows the choice in the system's
    /// Apple Pencil settings (switch to the eraser, or to the previous tool).
    func pencilShortcut(_ action: UIPencilPreferredAction) {
        switch action {
        case .ignore:
            return
        case .switchPrevious:
            tool = previousTool
        default:
            tool = tool == .eraser ? (previousTool == .eraser ? .pen : previousTool) : .eraser
        }
    }

    func undo() { activeCanvas?.undoManager?.undo() }
    func redo() { activeCanvas?.undoManager?.redo() }
}
