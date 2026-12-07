import UIKit

/// Shows stamps and text over a page, and lets you place, move and delete them
/// while annotating. Coordinates given to callbacks are in page points.
final class MarksOverlayView: UIView {
    enum Mode: Equatable {
        /// Marks are only shown (jump links can be tapped).
        case none
        /// Tap to place a mark; tap or drag one to change it.
        case place
        /// Tap a mark to delete it; drawing still reaches the canvas underneath.
        case erase
    }

    var mode: Mode = .none {
        didSet { if mode != oldValue { updateGestures() } }
    }
    var onTapEmpty: ((CGPoint) -> Void)?
    var onTapItem: ((UUID) -> Void)?
    var onMoveItem: ((UUID, CGPoint) -> Void)?

    private var labels: [UUID: UILabel] = [:]
    private var linkIDs: Set<UUID> = []
    private var fixedLabels: [UILabel] = []
    private var scale: CGFloat = 1
    private var dragging: (id: UUID, offset: CGPoint)?

    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        addGestureRecognizer(tap)
        addGestureRecognizer(pan)
        pan.maximumNumberOfTouches = 1
        updateGestures()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// `items` are yours (editable); `fixed` are the group director's.
    func show(items: [PageMark], fixed: [PageMark], scale: CGFloat, night: Bool) {
        self.scale = scale
        linkIDs = Set(items.filter { $0.kind == .link }.map(\.id))
        var unused = labels
        for item in items {
            let label = unused.removeValue(forKey: item.id) ?? makeLabel()
            labels[item.id] = label
            style(label, for: item, night: night)
        }
        for (id, label) in unused {
            label.removeFromSuperview()
            labels.removeValue(forKey: id)
        }
        fixedLabels.forEach { $0.removeFromSuperview() }
        fixedLabels = fixed.map { item in
            let label = makeLabel()
            style(label, for: item, night: night)
            return label
        }
    }

    private func makeLabel() -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        addSubview(label)
        return label
    }

    private func style(_ label: UILabel, for item: PageMark, night: Bool) {
        let size = max(item.size * scale, 4)
        if item.kind == .link {
            styleLink(label, for: item, size: size)
            return
        }
        label.backgroundColor = .clear
        label.layer.cornerRadius = 0
        label.clipsToBounds = false
        if item.kind == .stamp && MusicStamps.isDynamic(item.text) {
            label.font = UIFont(name: "TimesNewRomanPS-BoldItalicMT", size: size)
                ?? .italicSystemFont(ofSize: size)
        } else if item.kind == .stamp {
            label.font = .systemFont(ofSize: size, weight: .semibold)
        } else {
            label.font = .systemFont(ofSize: size, weight: .medium)
        }
        var color = (InkColor(rawValue: item.color) ?? .black).uiColor
        if night && item.color == InkColor.black.rawValue { color = .white }
        label.textColor = color
        label.text = item.text
        label.accessibilityLabel = item.kind == .stamp ? MusicStamps.accessibilityName(item.text) : item.text
        let maxWidth = max(bounds.width * 0.8, 40)
        let fitted = label.sizeThatFits(CGSize(width: maxWidth, height: .greatestFiniteMagnitude))
        label.bounds = CGRect(origin: .zero, size: CGSize(width: fitted.width + 4, height: fitted.height + 2))
        label.center = CGPoint(x: item.x * scale, y: item.y * scale)
    }

    /// A small blue tag, so links look tappable.
    private func styleLink(_ label: UILabel, for item: PageMark, size: CGFloat) {
        label.font = .systemFont(ofSize: max(size, 11), weight: .semibold)
        label.textColor = .white
        label.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.85)
        label.text = PageMark.linkTitle(target: item.target ?? 0)
        label.accessibilityLabel = "Jump to page \((item.target ?? 0) + 1)"
        label.accessibilityTraits = .button
        let fitted = label.sizeThatFits(CGSize(width: 200, height: 100))
        label.bounds = CGRect(origin: .zero, size: CGSize(width: fitted.width + 14, height: fitted.height + 6))
        label.layer.cornerRadius = label.bounds.height / 2
        label.clipsToBounds = true
        label.center = CGPoint(x: item.x * scale, y: item.y * scale)
    }

    /// Whether a point is on a jump link (taps there jump instead of turning the page).
    func isLink(at point: CGPoint) -> Bool {
        guard let id = item(at: point) else { return false }
        return linkIDs.contains(id)
    }

    // MARK: Touches

    private func updateGestures() {
        pan.isEnabled = mode == .place
    }

    private func item(at point: CGPoint) -> UUID? {
        labels.first { $0.value.frame.insetBy(dx: -8, dy: -8).contains(point) }?.key
    }

    /// In erase mode only the marks themselves catch touches, so the eraser can
    /// still rub out pen strokes everywhere else.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        switch mode {
        case .none: return isLink(at: point) ? self : nil
        case .place: return bounds.contains(point) ? self : nil
        case .erase: return item(at: point) != nil ? self : nil
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        if let id = item(at: point) {
            if mode == .none && !linkIDs.contains(id) { return }
            onTapItem?(id)
        } else if mode == .place {
            onTapEmpty?(CGPoint(x: point.x / scale, y: point.y / scale))
        }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            guard let id = item(at: point), let label = labels[id] else { return }
            dragging = (id, CGPoint(x: label.center.x - point.x, y: label.center.y - point.y))
        case .changed:
            guard let dragging, let label = labels[dragging.id] else { return }
            label.center = CGPoint(x: point.x + dragging.offset.x, y: point.y + dragging.offset.y)
        case .ended:
            guard let dragging, let label = labels[dragging.id] else { return }
            self.dragging = nil
            onMoveItem?(dragging.id, CGPoint(x: label.center.x / scale, y: label.center.y / scale))
        default:
            dragging = nil
        }
    }
}
