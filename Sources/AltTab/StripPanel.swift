import AppKit

struct Tile {
    let icon: NSImage
    let title: String
}

/// The horizontal strip of window tiles (mockup option A).
final class StripPanel: NSPanel {
    var onHover: (Int) -> Void = { _ in }
    var onClick: (Int) -> Void = { _ in }
    private let stack = NSStackView()
    /// Mouse position when the strip appeared; hover is ignored until the mouse leaves it,
    /// so a resting cursor under the strip can't steal the keyboard selection.
    private var restingMouse: NSPoint?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]

        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.state = .active
        blur.blendingMode = .behindWindow
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 18
        blur.layer?.masksToBounds = true

        stack.orientation = .horizontal
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        blur.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
            stack.topAnchor.constraint(equalTo: blur.topAnchor),
            stack.bottomAnchor.constraint(equalTo: blur.bottomAnchor),
        ])
        contentView = blur
    }

    func render(_ tiles: [Tile], selected: Int) {
        var views = stack.arrangedSubviews.compactMap { $0 as? TileView }
        if views.count != tiles.count {
            let available = (NSScreen.main?.frame.width ?? 1440) * 0.9
            let scale = min(1, available / (CGFloat(tiles.count) * 102 + 28))
            views = tiles.indices.map { TileView(index: $0, scale: scale, panel: self) }
            stack.setViews(views, in: .leading)
        }
        for (i, view) in views.enumerated() {
            view.configure(tiles[i], selected: i == selected)
        }
        setContentSize(stack.fittingSize)
        if isVisible { centerOnMainScreen() }
    }

    func present() {
        centerOnMainScreen()
        alphaValue = 1
        restingMouse = NSEvent.mouseLocation
        orderFrontRegardless()
    }

    /// Draws once while invisible so the first real show doesn't pay the cold first-draw cost.
    func warmUp(_ tiles: [Tile]) {
        render(tiles, selected: 0)
        alphaValue = 0
        orderFrontRegardless()
    }

    private func centerOnMainScreen() {
        if let screen = NSScreen.main?.frame {
            setFrameOrigin(NSPoint(x: screen.midX - frame.width / 2, y: screen.midY - frame.height / 2))
        }
    }

    func dismiss() {
        orderOut(nil)
    }

    fileprivate func hovered(_ index: Int) {
        if let rest = restingMouse {
            let now = NSEvent.mouseLocation
            guard hypot(now.x - rest.x, now.y - rest.y) > 3 else { return }
            restingMouse = nil
        }
        onHover(index)
    }
}

private final class TileView: NSView {
    private let index: Int
    private weak var panel: StripPanel?
    private let image = NSImageView()
    private let label = NSTextField(labelWithString: "")

    init(index: Int, scale: CGFloat, panel: StripPanel) {
        self.index = index
        self.panel = panel
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12

        image.imageScaling = .scaleProportionallyUpOrDown  // app icons report a 32 pt size
        label.font = .systemFont(ofSize: 12)
        label.textColor = NSColor(white: 0.93, alpha: 1)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.truncatesLastVisibleLine = true

        let column = NSStackView(views: [image, label])
        column.orientation = .vertical
        column.spacing = 6
        column.edgeInsets = NSEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        let iconSide = 64 * scale
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 96 * scale),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            image.widthAnchor.constraint(equalToConstant: iconSide),
            image.heightAnchor.constraint(equalToConstant: iconSide),
            label.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -8),
        ])
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ tile: Tile, selected: Bool) {
        image.image = tile.icon
        label.stringValue = tile.title
        layer?.backgroundColor = selected ? NSColor(white: 1, alpha: 0.18).cgColor : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { panel?.hovered(index) }
    override func mouseMoved(with event: NSEvent) { panel?.hovered(index) }
    override func mouseDown(with event: NSEvent) { panel?.onClick(index) }
}
