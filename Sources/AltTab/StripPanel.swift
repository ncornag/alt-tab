import AppKit

struct Tile {
    let icon: NSImage
    let title: String
    let badge: String?  // the app's Dock badge, e.g. unread count
}

/// The horizontal strip of window icons, with the selected window's title underneath.
final class StripPanel: NSPanel {
    var onHover: (Int) -> Void = { _ in }
    var onClick: (Int) -> Void = { _ in }
    private let stack = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var titleCenter: NSLayoutConstraint?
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
        blur.layer?.cornerRadius = 36
        blur.layer?.masksToBounds = true
        blur.layer?.borderWidth = 1
        blur.layer?.borderColor = NSColor(white: 1, alpha: 0.12).cgColor

        stack.orientation = .horizontal
        stack.spacing = 0  // icon images carry their own transparent margin
        stack.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = NSColor(white: 0.95, alpha: 1)
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        // below fittingSizeCompression (50): the title never widens the strip, it truncates instead
        titleLabel.setContentCompressionResistancePriority(.init(48), for: .horizontal)

        blur.addSubview(stack)
        blur.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: blur.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: blur.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: blur.topAnchor, constant: 22),
            titleLabel.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 6),
            titleLabel.bottomAnchor.constraint(equalTo: blur.bottomAnchor, constant: -10),
            // the title may span over neighbouring icons, but stays inside the strip
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: blur.leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: blur.trailingAnchor, constant: -14),
            titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 160),
        ])
        contentView = blur
    }

    func render(_ tiles: [Tile], selected: Int) {
        var views = stack.arrangedSubviews.compactMap { $0 as? TileView }
        if views.count != tiles.count {
            let available = (NSScreen.main?.frame.width ?? 1440) * 0.9
            let scale = min(1, available / (CGFloat(tiles.count) * 84 + 48))
            views = tiles.indices.map { TileView(index: $0, scale: scale, panel: self) }
            stack.setViews(views, in: .leading)
        }
        for (i, view) in views.enumerated() {
            view.configure(tiles[i], selected: i == selected)
        }
        if views.indices.contains(selected) {
            titleLabel.stringValue = tiles[selected].title
            titleCenter?.isActive = false
            titleCenter = titleLabel.centerXAnchor.constraint(equalTo: views[selected].centerXAnchor)
            titleCenter?.priority = .init(45)  // yields to the strip edges and never resizes it
            titleCenter?.isActive = true
        }
        if let content = contentView { setContentSize(content.fittingSize) }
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
        if let screen = NSScreen.main?.visibleFrame {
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
    /// Selection ring hugging the icon's visible body (the image has a ~10% transparent margin).
    private let ring = CALayer()
    private let badge = NSView()
    private let badgeText = NSTextField(labelWithString: "")

    init(index: Int, scale: CGFloat, panel: StripPanel) {
        self.index = index
        self.panel = panel
        super.init(frame: .zero)
        wantsLayer = true
        image.imageScaling = .scaleProportionallyUpOrDown  // app icons report a 32 pt size
        image.translatesAutoresizingMaskIntoConstraints = false
        addSubview(image)
        let side = 84 * scale
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side),
            image.widthAnchor.constraint(equalToConstant: side),
            image.heightAnchor.constraint(equalToConstant: side),
            image.centerXAnchor.constraint(equalTo: centerXAnchor),
            image.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        ring.frame = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: 1 * scale, dy: 1 * scale)
        ring.borderWidth = 3.5 * scale
        ring.cornerRadius = 20 * scale
        ring.borderColor = NSColor.controlAccentColor.cgColor
        ring.isHidden = true
        layer?.addSublayer(ring)

        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor(red: 0.89, green: 0.27, blue: 0.23, alpha: 1).cgColor
        badge.layer?.cornerRadius = 14 * scale
        badge.translatesAutoresizingMaskIntoConstraints = false
        badgeText.font = .systemFont(ofSize: 16 * scale, weight: .medium)
        badgeText.textColor = .white
        badgeText.alignment = .center
        badgeText.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(badgeText)
        addSubview(badge)
        NSLayoutConstraint.activate([
            badge.heightAnchor.constraint(equalToConstant: 28 * scale),
            badge.widthAnchor.constraint(greaterThanOrEqualTo: badge.heightAnchor),
            badge.widthAnchor.constraint(greaterThanOrEqualTo: badgeText.widthAnchor, constant: 12 * scale),
            // top-right corner of the icon's visible body, like the Dock
            badge.centerXAnchor.constraint(equalTo: trailingAnchor, constant: -18 * scale),
            badge.centerYAnchor.constraint(equalTo: topAnchor, constant: 17 * scale),
            badgeText.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            badgeText.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ tile: Tile, selected: Bool) {
        image.image = tile.icon
        badge.isHidden = tile.badge == nil
        badgeText.stringValue = tile.badge ?? ""
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.isHidden = !selected
        CATransaction.commit()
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
