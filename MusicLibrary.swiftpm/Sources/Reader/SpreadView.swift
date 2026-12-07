import SwiftUI
import UIKit

enum ReaderGesture {
    case previous, next, toggleControls
}

/// What the reader shows: which pages, how they look, and how input behaves.
struct SpreadState: Equatable {
    var pages: [Int]
    /// The next page, half shown (half-page turns).
    var peekPage: Int?
    var annotating: Bool
    /// Apple Pencil draws straight away, without the pencil button.
    var pencilWrites: Bool
    var trimMargins: Bool
    var appearance: PageAppearance
    var animateTurns: Bool
    var turnedForward: Bool
    /// Two pages one above the other rather than side by side.
    var stacked = false
}

/// Shows one page, or two side by side, with pinch-to-zoom, and reports page
/// turn taps, swipes and keys. Pre-renders the pages around the current ones.
struct SpreadView: UIViewRepresentable {
    let renderer: PageRenderer
    let state: SpreadState
    let controller: AnnotationController
    /// Passed so SwiftUI updates the view when the tool changes.
    let toolKey: String
    let pageDescription: String
    let onGesture: (ReaderGesture) -> Void

    func makeUIView(context: Context) -> ZoomableSpreadView {
        ZoomableSpreadView()
    }

    func updateUIView(_ view: ZoomableSpreadView, context: Context) {
        view.onGesture = onGesture
        view.accessibilityValue = pageDescription
        view.configure(renderer: renderer, state: state, controller: controller)
    }

    static func dismantleUIView(_ view: ZoomableSpreadView, coordinator: ()) {
        view.flushAll()
    }
}

/// A zoomable host for the pages. Taps on the left or right third turn the page,
/// the middle shows or hides the controls; swipes turn pages when not zoomed.
/// When zoomed, one finger pans (two while annotating, so the pen can draw).
/// Keyboards and Bluetooth page-turner pedals (arrow, space and page keys) turn
/// pages too.
final class ZoomableSpreadView: UIView, UIScrollViewDelegate, UIPencilInteractionDelegate {
    var onGesture: ((ReaderGesture) -> Void)?

    private let scrollView = UIScrollView()
    private let container = SpreadContainerView()
    private var renderer: PageRenderer?
    private var state: SpreadState?
    private weak var controller: AnnotationController?
    private var lastSize: CGSize = .zero

    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
    private lazy var swipeLeft: UISwipeGestureRecognizer = {
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipe(_:)))
        swipe.direction = .left
        return swipe
    }()
    private lazy var swipeRight: UISwipeGestureRecognizer = {
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipe(_:)))
        swipe.direction = .right
        return swipe
    }()
    private lazy var pencilInteraction: UIPencilInteraction = {
        let interaction = UIPencilInteraction()
        interaction.delegate = self
        return interaction
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        scrollView.delegate = self
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.isScrollEnabled = false
        scrollView.backgroundColor = .clear
        addSubview(scrollView)
        scrollView.addSubview(container)
        addGestureRecognizer(tap)
        addGestureRecognizer(swipeLeft)
        addGestureRecognizer(swipeRight)
        addInteraction(pencilInteraction)

        isAccessibilityElement = true
        accessibilityLabel = "Score"
        accessibilityHint = "Swipe up or down with one finger for page actions."
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Next page") { [weak self] _ in self?.onGesture?(.next); return true },
            UIAccessibilityCustomAction(name: "Previous page") { [weak self] _ in self?.onGesture?(.previous); return true },
            UIAccessibilityCustomAction(name: "Show or hide controls") { [weak self] _ in self?.onGesture?(.toggleControls); return true },
        ]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(renderer: PageRenderer, state: SpreadState, controller: AnnotationController) {
        let old = self.state
        let pagesChanged = renderer !== self.renderer || state.pages != old?.pages || state.peekPage != old?.peekPage
        if pagesChanged {
            resetZoom()
            // Animate only a turn to the next or previous page(s) of the same
            // score: jumps (bookmarks, links, page picker, another score) cut.
            if let old, state.animateTurns, !state.annotating, renderer === self.renderer,
               Self.isAdjacent(old.pages + [old.peekPage].compactMap { $0 },
                               state.pages + [state.peekPage].compactMap { $0 }) {
                if old.peekPage != nil || state.peekPage != nil {
                    crossFade()
                } else {
                    animateTurn(forward: state.turnedForward)
                }
            }
        }
        self.renderer = renderer
        self.state = state
        self.controller = controller
        container.configure(renderer: renderer, state: state, controller: controller)
        tap.isEnabled = !state.annotating
        scrollView.panGestureRecognizer.minimumNumberOfTouches = state.annotating ? 2 : 1
        // While the Pencil can write, only fingers (and a trackpad) turn pages.
        let fingers = [UITouch.TouchType.direct, .indirectPointer].map { NSNumber(value: $0.rawValue) }
        let everything = [UITouch.TouchType.direct, .indirectPointer, .pencil].map { NSNumber(value: $0.rawValue) }
        let allowed = state.pencilWrites ? fingers : everything
        for gesture in [tap, swipeLeft, swipeRight] { gesture.allowedTouchTypes = allowed }
        updateGestures()
    }

    func flushAll() {
        container.flushAll()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        if bounds.size != lastSize {
            lastSize = bounds.size
            resetZoom()
            container.frame = CGRect(origin: .zero, size: bounds.size)
            scrollView.contentSize = bounds.size
        }
    }

    // MARK: Page-turn animation

    /// A quick page turn: the old page swings away from its spine, revealing the new one.
    /// Whether two sets of shown pages touch or overlap, i.e. one turn apart.
    static func isAdjacent(_ a: [Int], _ b: [Int]) -> Bool {
        guard let aMin = a.min(), let aMax = a.max(),
              let bMin = b.min(), let bMax = b.max() else { return false }
        return bMin <= aMax + 1 && bMax >= aMin - 1
    }

    private func animateTurn(forward: Bool) {
        guard window != nil, bounds.width > 0,
              let snapshot = container.snapshotView(afterScreenUpdates: false) else { return }
        // The old page lifts slightly at its outer edge and slides off towards
        // the spine side, over the new page: a light, quick flick rather than a
        // full swing about the spine.
        let frame = bounds
        addSubview(snapshot)
        snapshot.layer.anchorPoint = CGPoint(x: forward ? 0 : 1, y: 0.5)
        snapshot.bounds = CGRect(origin: .zero, size: frame.size)
        snapshot.layer.position = CGPoint(x: forward ? frame.minX : frame.maxX, y: frame.midY)
        snapshot.layer.shadowColor = UIColor.black.cgColor
        snapshot.layer.shadowOpacity = 0.18
        snapshot.layer.shadowRadius = 8
        snapshot.layer.shadowOffset = .zero
        snapshot.layer.shadowPath = UIBezierPath(rect: snapshot.bounds).cgPath

        var transform = CATransform3DIdentity
        transform.m34 = -1 / 2000
        transform = CATransform3DTranslate(transform, forward ? -frame.width : frame.width, 0, 0)
        transform = CATransform3DRotate(transform, forward ? -0.35 : 0.35, 0, 1, 0)
        UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            snapshot.layer.transform = transform
        } completion: { _ in
            snapshot.removeFromSuperview()
        }
    }

    /// Half-page turns change half the screen, so they fade instead.
    private func crossFade() {
        guard window != nil, let snapshot = container.snapshotView(afterScreenUpdates: false) else { return }
        snapshot.frame = bounds
        addSubview(snapshot)
        UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            snapshot.alpha = 0
        } completion: { _ in
            snapshot.removeFromSuperview()
        }
    }

    // MARK: Zoom

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        container
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        updateGestures()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        container.setZoomScale(scale)
        updateGestures()
    }

    private func resetZoom() {
        if scrollView.zoomScale != 1 {
            scrollView.setZoomScale(1, animated: false)
        }
        container.setZoomScale(1)
        updateGestures()
    }

    private var isZoomed: Bool { scrollView.zoomScale > 1.01 }

    private func updateGestures() {
        let annotating = state?.annotating ?? false
        scrollView.isScrollEnabled = isZoomed
        swipeLeft.isEnabled = !isZoomed && !annotating
        swipeRight.isEnabled = !isZoomed && !annotating
    }

    // MARK: Page turns

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard bounds.width > 0 else { return }
        // A tap on a jump link is handled by the link.
        if let hit = hitTest(gesture.location(in: self), with: nil), hit is MarksOverlayView { return }
        claimKeyboard()
        let x = gesture.location(in: self).x / bounds.width
        if x < 0.3 {
            onGesture?(.previous)
        } else if x > 0.7 {
            onGesture?(.next)
        } else {
            onGesture?(.toggleControls)
        }
    }

    @objc private func handleSwipe(_ gesture: UISwipeGestureRecognizer) {
        claimKeyboard()
        onGesture?(gesture.direction == .left ? .next : .previous)
    }

    // MARK: Keyboard and pedals

    override var canBecomeFirstResponder: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            DispatchQueue.main.async { [weak self] in self?.claimKeyboard() }
        }
    }

    private func claimKeyboard() {
        if window != nil && !isFirstResponder { becomeFirstResponder() }
    }

    override var keyCommands: [UIKeyCommand]? {
        let next = #selector(nextFromKeyboard)
        let previous = #selector(previousFromKeyboard)
        let commands = [
            UIKeyCommand(title: "Next Page", action: next, input: UIKeyCommand.inputRightArrow),
            UIKeyCommand(title: "Previous Page", action: previous, input: UIKeyCommand.inputLeftArrow),
            UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: next),
            UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: previous),
            UIKeyCommand(input: UIKeyCommand.inputPageDown, modifierFlags: [], action: next),
            UIKeyCommand(input: UIKeyCommand.inputPageUp, modifierFlags: [], action: previous),
            UIKeyCommand(input: " ", modifierFlags: [], action: next),
            UIKeyCommand(input: " ", modifierFlags: .shift, action: previous),
        ]
        commands.forEach { $0.wantsPriorityOverSystemBehavior = true }
        return commands
    }

    @objc private func nextFromKeyboard() { onGesture?(.next) }
    @objc private func previousFromKeyboard() { onGesture?(.previous) }

    // MARK: Apple Pencil double-tap and squeeze

    private var pencilCanDraw: Bool { (state?.annotating ?? false) || (state?.pencilWrites ?? false) }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        guard pencilCanDraw else { return }
        controller?.pencilShortcut(UIPencilInteraction.preferredTapAction)
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard pencilCanDraw, squeeze.phase == .ended else { return }
        controller?.pencilShortcut(UIPencilInteraction.preferredSqueezeAction)
    }
}

final class SpreadContainerView: UIView {
    private var pageViews: [ScorePageView] = []
    /// The next page's top half, during a half-page turn.
    private var peekView: ScorePageView?
    private let divider = UIView()
    private var renderer: PageRenderer?
    private var pages: [Int] = []
    private var trimMargins = false
    private var stacked = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        divider.backgroundColor = UIColor.systemGray
        divider.layer.shadowColor = UIColor.black.cgColor
        divider.layer.shadowOpacity = 0.35
        divider.layer.shadowRadius = 3
        divider.layer.shadowOffset = .zero
        divider.isHidden = true
        addSubview(divider)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(renderer: PageRenderer, state: SpreadState, controller: AnnotationController) {
        let pages = state.pages
        while pageViews.count < pages.count {
            let view = ScorePageView()
            insertSubview(view, belowSubview: divider)
            pageViews.append(view)
        }
        while pageViews.count > pages.count {
            let view = pageViews.removeLast()
            view.flushSave()
            view.removeFromSuperview()
        }
        let peeking = state.peekPage != nil && pages.count == 1
        for (index, (view, page)) in zip(pageViews, pages).enumerated() {
            view.annotationController = controller
            if pages.count == 2 && state.stacked {
                view.alignment = index == 0 ? .bottom : .top
            } else if pages.count == 2 {
                view.alignment = index == 0 ? .trailing : .leading
            } else {
                view.alignment = .center
            }
            view.trimMargins = state.trimMargins
            view.appearance = state.appearance
            view.band = peeking ? .bottom : .full
            view.configure(renderer: renderer, pageIndex: page)
            view.setLayers(active: controller.activeLayer, hidden: controller.hiddenLayers)
            view.setAnnotating(state.annotating, pencilWrites: state.pencilWrites,
                               tool: controller.pkTool, fingerDrawing: controller.fingerDrawing,
                               marksMode: Self.marksMode(state: state, tool: controller.tool),
                               ruler: controller.rulerActive)
        }
        configurePeek(state: state, peeking: peeking, renderer: renderer, controller: controller)

        let changed = renderer !== self.renderer || pages != self.pages || state.trimMargins != trimMargins
            || state.stacked != stacked
        renderer.setVisiblePages(pages + (state.peekPage.map { [$0] } ?? []))
        self.renderer = renderer
        self.pages = pages
        self.trimMargins = state.trimMargins
        self.stacked = state.stacked
        setNeedsLayout()
        if changed { prefetchNeighbours() }
    }

    private static func marksMode(state: SpreadState, tool: AnnotationTool) -> MarksOverlayView.Mode {
        guard state.annotating else { return .none }
        if tool.placesMarks { return .place }
        return tool == .eraser ? .erase : .none
    }

    private func configurePeek(state: SpreadState, peeking: Bool, renderer: PageRenderer, controller: AnnotationController) {
        guard peeking, let page = state.peekPage else {
            peekView?.flushSave()
            peekView?.removeFromSuperview()
            peekView = nil
            divider.isHidden = true
            return
        }
        let view = peekView ?? {
            let view = ScorePageView()
            insertSubview(view, belowSubview: divider)
            peekView = view
            return view
        }()
        view.annotationController = controller
        view.alignment = .center
        view.trimMargins = state.trimMargins
        view.appearance = state.appearance
        view.band = .top
        view.configure(renderer: renderer, pageIndex: page)
        view.setLayers(active: controller.activeLayer, hidden: controller.hiddenLayers)
        view.setAnnotating(false, tool: controller.pkTool, fingerDrawing: false)
        divider.isHidden = false
    }

    func flushAll() {
        pageViews.forEach { $0.flushSave() }
        peekView?.flushSave()
    }

    /// Lets the pages render sharper images while zoomed in.
    func setZoomScale(_ scale: CGFloat) {
        pageViews.forEach { $0.zoomScale = scale }
        peekView?.zoomScale = scale
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let count = CGFloat(max(pageViews.count, 1))
        for (index, view) in pageViews.enumerated() {
            let i = CGFloat(index)
            view.frame = stacked
                ? CGRect(x: 0, y: i * bounds.height / count, width: bounds.width, height: bounds.height / count)
                : CGRect(x: i * bounds.width / count, y: 0, width: bounds.width / count, height: bounds.height)
        }
        peekView?.frame = bounds
        divider.frame = CGRect(x: 0, y: (bounds.height / 2).rounded() - 1, width: bounds.width, height: 2)
        prefetchNeighbours()
    }

    private var lastPrefetchKey: String?

    /// Renders the next three spreads and the previous one in the background
    /// (from the saved pages on disk when they're there), after finding their margins.
    private func prefetchNeighbours() {
        guard let renderer, let first = pages.first, bounds.width > 0, bounds.height > 0 else { return }
        let perSpread = max(pages.count, 1)
        let key = "\(ObjectIdentifier(renderer).hashValue)-\(first)-\(perSpread)-\(bounds.size)-\(trimMargins)-\(stacked)"
        guard key != lastPrefetchKey else { return }
        lastPrefetchKey = key

        let slot = stacked
            ? CGSize(width: bounds.width, height: bounds.height / CGFloat(perSpread))
            : CGSize(width: bounds.width / CGFloat(perSpread), height: bounds.height)
        let scale = traitCollection.displayScale
        let ahead = Array((first + perSpread)..<(first + perSpread * (PageRenderer.spreadsAhead + 1)))
        let behind = Array(max(0, first - perSpread)..<first)
        let neighbours = (ahead + behind).filter { $0 < renderer.pageCount }
        let trim = trimMargins
        let render = { [weak renderer] in
            guard let renderer else { return }
            for page in neighbours {
                let size = renderer.pageSize(page)
                let trims = trim && PageFit.shouldTrim(pageSize: size, in: slot)
                let frame = PageFit.pageFrame(pageSize: size, visible: trims ? renderer.printedArea(page) : nil, in: slot)
                renderer.prefetch(page: page, pixelWidth: PageRenderer.bucket(min(frame.width * scale, 3072)))
            }
        }
        if trim {
            // Margins first (quick), so the pages are rendered at the size they'll show.
            renderer.measureMargins(pages + neighbours, completion: render)
            // Already measured: measureMargins doesn't call back, so render now.
            if neighbours.allSatisfy(renderer.hasMeasuredMargins) { render() }
        } else {
            render()
        }
    }
}
