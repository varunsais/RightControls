import AppKit

// MARK: - Non-Activating Floating Panel Base

class FloatingOverlayPanel: NSPanel {
    init(contentRect: NSRect, hasShadow: Bool) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = true
        self.hidesOnDeactivate = false
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = hasShadow
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Left Traffic Lights Cover Patch

@MainActor
final class LeftDotsCoverPanel {
    private let panel: FloatingOverlayPanel
    private let coverView: NSView

    init() {
        panel = FloatingOverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 70, height: 26), hasShadow: false)
        panel.ignoresMouseEvents = false // Intentionally blocks accidental clicks on hidden left dots

        coverView = NSView(frame: NSRect(x: 0, y: 0, width: 70, height: 26))
        coverView.wantsLayer = true
        coverView.layer?.cornerRadius = 5
        coverView.layer?.masksToBounds = true
        panel.contentView = coverView
    }

    func update(frame: NSRect, color: NSColor) {
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
            coverView.frame = NSRect(origin: .zero, size: frame.size)
        }
        coverView.layer?.backgroundColor = color.cgColor
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }
}

// MARK: - Right-Side Window Control Button

enum ControlActionKind {
    case minimize
    case maximize
    case close
}

@MainActor
final class WindowControlButton: NSView {
    let kind: ControlActionKind
    var style: ButtonStyle = .dots { didSet { needsDisplay = true } }
    var isDarkBackground: Bool = true { didSet { needsDisplay = true } }
    var isGroupHovered: Bool = false { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?

    private var isHovered = false
    private var isPressed = false
    private var trackingArea: NSTrackingArea?

    init(kind: ControlActionKind, frame: NSRect) {
        self.kind = kind
        super.init(frame: frame)
        self.wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let shouldFire = isPressed && bounds.contains(local)
        isPressed = false
        needsDisplay = true
        if shouldFire {
            onClick?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        switch style {
        case .windows:
            drawWindowsStyle()
        case .dots:
            drawDotStyle()
        }
    }

    private func drawWindowsStyle() {
        let pillRect = bounds.insetBy(dx: 1, dy: 1)
        let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5)

        if isHovered || isPressed {
            let hoverColor: NSColor
            if kind == .close {
                hoverColor = isPressed
                    ? NSColor(srgbRed: 0.78, green: 0.08, blue: 0.14, alpha: 0.96)
                    : NSColor(srgbRed: 0.91, green: 0.07, blue: 0.14, alpha: 0.95)
            } else {
                hoverColor = isDarkBackground
                    ? NSColor(white: 1.0, alpha: isPressed ? 0.22 : 0.14)
                    : NSColor(white: 0.0, alpha: isPressed ? 0.16 : 0.09)
            }
            hoverColor.setFill()
            pillPath.fill()
        }

        let iconColor: NSColor
        if kind == .close && (isHovered || isPressed) {
            iconColor = .white
        } else {
            iconColor = isDarkBackground
                ? NSColor(white: 0.94, alpha: 0.95)
                : NSColor(white: 0.14, alpha: 0.92)
        }
        iconColor.setStroke()

        let cx = bounds.midX
        let cy = bounds.midY
        let path = NSBezierPath()
        path.lineWidth = 1.35
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        switch kind {
        case .minimize:
            path.move(to: NSPoint(x: cx - 5, y: cy))
            path.line(to: NSPoint(x: cx + 5, y: cy))
        case .maximize:
            let box = NSRect(x: cx - 4.5, y: cy - 4.5, width: 9, height: 9)
            path.appendRoundedRect(box, xRadius: 1.2, yRadius: 1.2)
        case .close:
            path.move(to: NSPoint(x: cx - 4.5, y: cy - 4.5))
            path.line(to: NSPoint(x: cx + 4.5, y: cy + 4.5))
            path.move(to: NSPoint(x: cx + 4.5, y: cy - 4.5))
            path.line(to: NSPoint(x: cx - 4.5, y: cy + 4.5))
        }

        path.stroke()
    }

    private func drawDotStyle() {
        let dotSize: CGFloat = 12.0
        let dotRect = NSRect(
            x: bounds.midX - dotSize / 2,
            y: bounds.midY - dotSize / 2,
            width: dotSize,
            height: dotSize
        )

        let fillColor: NSColor
        let strokeColor: NSColor
        let glyphColor: NSColor

        switch kind {
        case .minimize:
            fillColor = NSColor(srgbRed: 0.996, green: 0.737, blue: 0.180, alpha: 1.0)   // #FEBC2E
            strokeColor = NSColor(srgbRed: 0.847, green: 0.620, blue: 0.141, alpha: 0.85) // #D89E24
            glyphColor = NSColor(srgbRed: 0.600, green: 0.341, blue: 0.000, alpha: 0.85)  // #995700
        case .maximize:
            fillColor = NSColor(srgbRed: 0.157, green: 0.784, blue: 0.251, alpha: 1.0)   // #28C840
            strokeColor = NSColor(srgbRed: 0.102, green: 0.671, blue: 0.161, alpha: 0.85) // #1AAB29
            glyphColor = NSColor(srgbRed: 0.000, green: 0.396, blue: 0.000, alpha: 0.85)  // #006500
        case .close:
            fillColor = NSColor(srgbRed: 1.000, green: 0.373, blue: 0.341, alpha: 1.0)   // #FF5F57
            strokeColor = NSColor(srgbRed: 0.878, green: 0.267, blue: 0.243, alpha: 0.85) // #E0443E
            glyphColor = NSColor(srgbRed: 0.302, green: 0.000, blue: 0.000, alpha: 0.82)  // #4D0000
        }

        let circle = NSBezierPath(ovalIn: dotRect)
        let activeFill = isPressed
            ? (fillColor.blended(withFraction: 0.22, of: .black) ?? fillColor)
            : fillColor
        activeFill.setFill()
        circle.fill()

        strokeColor.setStroke()
        circle.lineWidth = 0.6
        circle.stroke()

        // Like native macOS traffic lights, hovering anywhere on the group shows all 3 symbols
        if isGroupHovered || isHovered || isPressed {
            glyphColor.setStroke()
            let cx = bounds.midX
            let cy = bounds.midY
            let glyph = NSBezierPath()
            glyph.lineWidth = 1.25
            glyph.lineCapStyle = .round
            switch kind {
            case .minimize:
                glyph.move(to: NSPoint(x: cx - 3.2, y: cy))
                glyph.line(to: NSPoint(x: cx + 3.2, y: cy))
            case .maximize:
                glyph.move(to: NSPoint(x: cx - 3.0, y: cy))
                glyph.line(to: NSPoint(x: cx + 3.0, y: cy))
                glyph.move(to: NSPoint(x: cx, y: cy - 3.0))
                glyph.line(to: NSPoint(x: cx, y: cy + 3.0))
            case .close:
                glyph.move(to: NSPoint(x: cx - 2.6, y: cy - 2.6))
                glyph.line(to: NSPoint(x: cx + 2.6, y: cy + 2.6))
                glyph.move(to: NSPoint(x: cx + 2.6, y: cy - 2.6))
                glyph.line(to: NSPoint(x: cx - 2.6, y: cy + 2.6))
            }
            glyph.stroke()
        }
    }
}

// MARK: - Group-Hover Container View

@MainActor
private final class ControlsContainerView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}

// MARK: - Right-Side Controls Panel (Minimize, Maximize, Close)

@MainActor
final class RightControlsPanel {
    private let panel: FloatingOverlayPanel
    private let container: ControlsContainerView
    private let minButton: WindowControlButton
    private let maxButton: WindowControlButton
    private let closeButton: WindowControlButton

    private static let dotsPanelSize = NSSize(width: 68, height: 24)
    private static let windowsPanelSize = NSSize(width: 98, height: 26)

    var onMinimize: (() -> Void)? {
        didSet { minButton.onClick = onMinimize }
    }
    var onMaximize: (() -> Void)? {
        didSet { maxButton.onClick = onMaximize }
    }
    var onClose: (() -> Void)? {
        didSet { closeButton.onClick = onClose }
    }

    init() {
        let rect = NSRect(origin: .zero, size: Self.dotsPanelSize)
        panel = FloatingOverlayPanel(contentRect: rect, hasShadow: false)

        container = ControlsContainerView(frame: rect)
        container.wantsLayer = true
        container.layer?.cornerRadius = 6
        container.layer?.masksToBounds = true

        minButton = WindowControlButton(kind: .minimize, frame: .zero)
        maxButton = WindowControlButton(kind: .maximize, frame: .zero)
        closeButton = WindowControlButton(kind: .close, frame: .zero)

        container.addSubview(minButton)
        container.addSubview(maxButton)
        container.addSubview(closeButton)

        container.onHoverChanged = { [weak self] hovering in
            guard let self else { return }
            self.minButton.isGroupHovered = hovering
            self.maxButton.isGroupHovered = hovering
            self.closeButton.isGroupHovered = hovering
        }

        panel.contentView = container
        layoutButtons(for: .dots)
    }

    private func layoutButtons(for style: ButtonStyle) {
        switch style {
        case .dots:
            // Native macOS spacing: 12pt dots spaced 8pt apart (20pt center-to-center)
            let btnW: CGFloat = 20
            let btnH: CGFloat = 24
            minButton.frame = NSRect(x: 4, y: 0, width: btnW, height: btnH)
            maxButton.frame = NSRect(x: 24, y: 0, width: btnW, height: btnH)
            closeButton.frame = NSRect(x: 44, y: 0, width: btnW, height: btnH)
        case .windows:
            let btnW: CGFloat = 30
            let btnH: CGFloat = 22
            minButton.frame = NSRect(x: 4, y: 2, width: btnW, height: btnH)
            maxButton.frame = NSRect(x: 34, y: 2, width: btnW, height: btnH)
            closeButton.frame = NSRect(x: 64, y: 2, width: btnW, height: btnH)
        }
    }

    func update(window: TrackedWindow, titlebarColor: NSColor) {
        let settings = AppSettings.shared
        let isDark = Self.isColorDark(titlebarColor)
        let panelSize = (settings.buttonStyle == .dots) ? Self.dotsPanelSize : Self.windowsPanelSize

        // In macOS dots mode inside the titlebar, blend seamlessly with no visible box or shadow
        let showBox = (settings.buttonStyle == .windows) || settings.dockAboveTitlebar
        panel.hasShadow = showBox
        container.layer?.cornerRadius = showBox ? 7 : 5
        container.layer?.backgroundColor = titlebarColor.withAlphaComponent(showBox ? 0.95 : 1.0).cgColor
        container.layer?.borderWidth = showBox ? 0.75 : 0.0
        container.layer?.borderColor = (isDark
            ? NSColor(white: 1.0, alpha: 0.14)
            : NSColor(white: 0.0, alpha: 0.14)
        ).cgColor

        for btn in [minButton, maxButton, closeButton] {
            btn.style = settings.buttonStyle
            btn.isDarkBackground = isDark
        }
        layoutButtons(for: settings.buttonStyle)

        let winFrame = window.cocoaFrame
        let x = winFrame.maxX - panelSize.width - CGFloat(settings.rightOffset.rawValue)

        let y: CGFloat
        if settings.dockAboveTitlebar {
            y = winFrame.maxY + 4
        } else if let tlCocoa = window.trafficLightsCocoaRect {
            // Vertically align right-side controls with the window's own titlebar traffic lights
            y = tlCocoa.midY - (panelSize.height / 2)
        } else {
            y = winFrame.maxY - panelSize.height - 6
        }

        let targetFrame = NSRect(origin: NSPoint(x: x.rounded(), y: y.rounded()), size: panelSize)
        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: true)
            container.frame = NSRect(origin: .zero, size: panelSize)
        }

        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }

    private static func isColorDark(_ color: NSColor) -> Bool {
        guard let rgb = color.usingColorSpace(.sRGB) else { return true }
        let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        return luminance < 0.52
    }
}
