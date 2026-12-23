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
    var style: ButtonStyle = .coloredWindows { didSet { needsDisplay = true } }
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
        case .coloredWindows:
            drawColoredWindowsStyle()
        case .windows:
            drawMonochromeWindowsStyle()
        case .dots:
            drawDotStyle()
        }
    }

    private func macColors() -> (fill: NSColor, stroke: NSColor, darkGlyph: NSColor) {
        switch kind {
        case .minimize:
            return (
                NSColor(srgbRed: 0.996, green: 0.737, blue: 0.180, alpha: 1.0), // #FEBC2E Yellow
                NSColor(srgbRed: 0.847, green: 0.620, blue: 0.141, alpha: 0.9),
                NSColor(srgbRed: 0.380, green: 0.220, blue: 0.000, alpha: 0.95)
            )
        case .maximize:
            return (
                NSColor(srgbRed: 0.157, green: 0.784, blue: 0.251, alpha: 1.0), // #28C840 Green
                NSColor(srgbRed: 0.102, green: 0.671, blue: 0.161, alpha: 0.9),
                NSColor(srgbRed: 0.000, green: 0.280, blue: 0.040, alpha: 0.95)
            )
        case .close:
            return (
                NSColor(srgbRed: 1.000, green: 0.373, blue: 0.341, alpha: 1.0), // #FF5F57 Red
                NSColor(srgbRed: 0.878, green: 0.267, blue: 0.243, alpha: 0.9),
                NSColor.white
            )
        }
    }

    private func drawColoredWindowsStyle() {
        let colors = macColors()
        let pillRect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5)

        let bgColor: NSColor
        let iconColor: NSColor

        if isPressed {
            bgColor = colors.fill.blended(withFraction: 0.22, of: .black) ?? colors.fill
            iconColor = colors.darkGlyph
        } else if isHovered {
            bgColor = colors.fill
            iconColor = colors.darkGlyph
        } else {
            // Subtle Mac-colored button fill at rest with crisp Mac-colored icon
            bgColor = colors.fill.withAlphaComponent(isDarkBackground ? 0.18 : 0.22)
            iconColor = isDarkBackground
                ? colors.fill
                : (colors.fill.blended(withFraction: 0.22, of: .black) ?? colors.fill)
        }

        bgColor.setFill()
        pillPath.fill()

        if !isHovered && !isPressed {
            colors.fill.withAlphaComponent(isDarkBackground ? 0.45 : 0.55).setStroke()
            pillPath.lineWidth = 0.75
            pillPath.stroke()
        }

        drawWindowsGlyph(color: iconColor)
    }

    private func drawMonochromeWindowsStyle() {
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

        drawWindowsGlyph(color: iconColor)
    }

    private func drawWindowsGlyph(color: NSColor) {
        color.setStroke()
        let cx = bounds.midX
        let cy = bounds.midY
        let path = NSBezierPath()
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        switch kind {
        case .minimize:
            path.move(to: NSPoint(x: cx - 4.8, y: cy))
            path.line(to: NSPoint(x: cx + 4.8, y: cy))
        case .maximize:
            let box = NSRect(x: cx - 4.2, y: cy - 4.2, width: 8.4, height: 8.4)
            path.appendRoundedRect(box, xRadius: 1.2, yRadius: 1.2)
        case .close:
            path.move(to: NSPoint(x: cx - 4.2, y: cy - 4.2))
            path.line(to: NSPoint(x: cx + 4.2, y: cy + 4.2))
            path.move(to: NSPoint(x: cx + 4.2, y: cy - 4.2))
            path.line(to: NSPoint(x: cx - 4.2, y: cy + 4.2))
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

        let colors = macColors()
        let circle = NSBezierPath(ovalIn: dotRect)
        let activeFill = isPressed
            ? (colors.fill.blended(withFraction: 0.22, of: .black) ?? colors.fill)
            : colors.fill
        activeFill.setFill()
        circle.fill()

        colors.stroke.setStroke()
        circle.lineWidth = 0.6
        circle.stroke()

        if isGroupHovered || isHovered || isPressed {
            let dotGlyphColor: NSColor = (kind == .close)
                ? NSColor(srgbRed: 0.302, green: 0.000, blue: 0.000, alpha: 0.85)
                : colors.darkGlyph
            dotGlyphColor.setStroke()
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
        let rect = NSRect(origin: .zero, size: Self.windowsPanelSize)
        panel = FloatingOverlayPanel(contentRect: rect, hasShadow: true)

        container = ControlsContainerView(frame: rect)
        container.wantsLayer = true
        container.layer?.cornerRadius = 7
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
        layoutButtons(for: .coloredWindows)
    }

    private func layoutButtons(for style: ButtonStyle) {
        switch style {
        case .dots:
            let btnW: CGFloat = 20
            let btnH: CGFloat = 24
            minButton.frame = NSRect(x: 4, y: 0, width: btnW, height: btnH)
            maxButton.frame = NSRect(x: 24, y: 0, width: btnW, height: btnH)
            closeButton.frame = NSRect(x: 44, y: 0, width: btnW, height: btnH)
        case .coloredWindows, .windows:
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

        let showBox = (settings.buttonStyle != .dots) || settings.dockAboveTitlebar
        panel.hasShadow = showBox
        container.layer?.cornerRadius = showBox ? 7 : 5
        container.layer?.backgroundColor = titlebarColor.withAlphaComponent(showBox ? 0.96 : 1.0).cgColor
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
