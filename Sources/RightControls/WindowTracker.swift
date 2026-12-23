import AppKit
import ApplicationServices
import Darwin

struct TrackedWindow {
    let pid: pid_t
    let bundleID: String
    let windowID: CGWindowID?
    let appElement: AXUIElement
    let windowElement: AXUIElement
    let axFrame: CGRect
    let cocoaFrame: NSRect
    let trafficLightsAXRect: CGRect?
    let trafficLightsCocoaRect: NSRect?
    let isFullScreen: Bool
    let canClose: Bool
    let canMinimize: Bool
    let canZoom: Bool
}

@MainActor
final class WindowTracker {
    var onWindowUpdated: ((TrackedWindow?) -> Void)?

    private(set) var currentWindow: TrackedWindow?

    private var observedPID: pid_t = 0
    private var axObserver: AXObserver?
    private var pollTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []

    /// Stores pre-maximized AX frames keyed by a stable window key so clicking Maximize again restores it.
    private var savedRestoreFrames: [String: CGRect] = [:]

    private typealias AXUIElementGetWindowFunc = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private static let axGetWindowSymbol: AXUIElementGetWindowFunc? = {
        guard let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY),
              let sym = dlsym(handle, "_AXUIElementGetWindow") else {
            return nil
        }
        return unsafeBitCast(sym, to: AXUIElementGetWindowFunc.self)
    }()

    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        let options: CFDictionary = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func start() {
        stop()

        let wsCenter = NSWorkspace.shared.notificationCenter
        let notifications: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification
        ]

        for name in notifications {
            let token = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.attachToFrontmostApp()
                    self?.refresh()
                }
            }
            workspaceObservers.append(token)
        }

        attachToFrontmostApp()
        refresh()

        // Gentle poll keeps overlays glued during smooth window drags (Brave/Vivaldi throttle AX notifications).
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
        if let pollTimer {
            RunLoop.main.add(pollTimer, forMode: .common)
        }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil

        let wsCenter = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            wsCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()

        detachObserver()
        currentWindow = nil
        onWindowUpdated?(nil)
    }

    func refresh() {
        let settings = AppSettings.shared
        guard settings.isEnabled else {
            publish(nil)
            return
        }

        guard Self.isAccessibilityTrusted(prompt: false) else {
            publish(nil)
            return
        }

        guard let frontApp = NSWorkspace.shared.frontmostApplication else {
            publish(nil)
            return
        }

        // Ignore our own process
        if frontApp.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return
        }

        let bundleID = frontApp.bundleIdentifier ?? ""
        if settings.browsersOnly && !AppSettings.browserBundleIDs.contains(bundleID) {
            publish(nil)
            return
        }

        if frontApp.processIdentifier != observedPID {
            attachToFrontmostApp()
        }

        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
        guard let windowElement = focusedStandardWindow(for: appElement) else {
            publish(nil)
            return
        }

        guard let axFrame = readFrame(of: windowElement),
              axFrame.width >= 200,
              axFrame.height >= 100 else {
            publish(nil)
            return
        }

        let closeBtn = readElement(windowElement, attribute: kAXCloseButtonAttribute)
        let minBtn = readElement(windowElement, attribute: kAXMinimizeButtonAttribute)
        let fullBtn = readElement(windowElement, attribute: "AXFullScreenButton")
        let zoomBtn = readElement(windowElement, attribute: kAXZoomButtonAttribute)

        // Require at least a close or minimize button so we don't attach to popovers, Spotlight, or desktop.
        let hasControls = (closeBtn != nil || minBtn != nil)
        guard hasControls else {
            publish(nil)
            return
        }

        if readBool(windowElement, attribute: kAXMinimizedAttribute) == true {
            publish(nil)
            return
        }

        let isFullScreen = readBool(windowElement, attribute: "AXFullScreen") ?? false
        let cocoaFrame = Self.axToCocoa(axFrame)

        // Compute exact bounding box of the 3 left traffic light dots via AX when exposed.
        let trafficAX = computeTrafficLightRect(
            windowFrameAX: axFrame,
            buttons: [closeBtn, minBtn, fullBtn ?? zoomBtn]
        )
        let trafficCocoa = trafficAX.map { Self.axToCocoa($0) }

        let windowID = resolveWindowID(for: windowElement, pid: frontApp.processIdentifier, axFrame: axFrame)

        let tracked = TrackedWindow(
            pid: frontApp.processIdentifier,
            bundleID: bundleID,
            windowID: windowID,
            appElement: appElement,
            windowElement: windowElement,
            axFrame: axFrame,
            cocoaFrame: cocoaFrame,
            trafficLightsAXRect: trafficAX,
            trafficLightsCocoaRect: trafficCocoa,
            isFullScreen: isFullScreen,
            canClose: closeBtn != nil,
            canMinimize: minBtn != nil,
            canZoom: (fullBtn != nil || zoomBtn != nil)
        )

        publish(tracked)
    }

    // MARK: - Window Actions

    func performClose() {
        guard let window = currentWindow else { return }
        if let closeBtn = readElement(window.windowElement, attribute: kAXCloseButtonAttribute) {
            AXUIElementPerformAction(closeBtn, kAXPressAction as CFString)
        }
        scheduleRefresh(delayMs: 80)
    }

    func performMinimize() {
        guard let window = currentWindow else { return }
        if let minBtn = readElement(window.windowElement, attribute: kAXMinimizeButtonAttribute) {
            AXUIElementPerformAction(minBtn, kAXPressAction as CFString)
        } else {
            AXUIElementSetAttributeValue(window.windowElement, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        }
        scheduleRefresh(delayMs: 80)
    }

    func performMaximize() {
        guard let window = currentWindow else { return }

        if AppSettings.shared.maximizeMode == .nativeFullScreen {
            if let fullBtn = readElement(window.windowElement, attribute: "AXFullScreenButton") {
                AXUIElementPerformAction(fullBtn, kAXPressAction as CFString)
            } else {
                let target = !window.isFullScreen
                AXUIElementSetAttributeValue(window.windowElement, "AXFullScreen" as CFString, target ? kCFBooleanTrue : kCFBooleanFalse)
            }
            scheduleRefresh(delayMs: 150)
            return
        }

        // Windows-style Fill / Restore toggle
        if window.isFullScreen {
            AXUIElementSetAttributeValue(window.windowElement, "AXFullScreen" as CFString, kCFBooleanFalse)
            scheduleRefresh(delayMs: 150)
            return
        }

        guard let screen = screenContaining(cocoaRect: window.cocoaFrame) ?? NSScreen.main else { return }
        let targetAX = Self.cocoaToAX(screen.visibleFrame)
        let key = restoreKey(for: window)

        let isAlreadyMaximized =
            abs(window.axFrame.origin.x - targetAX.origin.x) <= 8 &&
            abs(window.axFrame.origin.y - targetAX.origin.y) <= 8 &&
            abs(window.axFrame.width - targetAX.width) <= 16 &&
            abs(window.axFrame.height - targetAX.height) <= 16

        if isAlreadyMaximized, let saved = savedRestoreFrames[key] {
            setFrame(saved, on: window)
            savedRestoreFrames.removeValue(forKey: key)
        } else {
            savedRestoreFrames[key] = window.axFrame
            setFrame(targetAX, on: window)
        }

        scheduleRefresh(delayMs: 80)
    }

    private func scheduleRefresh(delayMs: UInt64) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            self?.refresh()
        }
    }

    // MARK: - AXObserver

    private func attachToFrontmostApp() {
        guard Self.isAccessibilityTrusted(prompt: false),
              let frontApp = NSWorkspace.shared.frontmostApplication else {
            detachObserver()
            return
        }

        let pid = frontApp.processIdentifier
        if pid == ProcessInfo.processInfo.processIdentifier || pid == observedPID {
            return
        }

        detachObserver()

        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let tracker = Unmanaged<WindowTracker>.fromOpaque(refcon).takeUnretainedValue()
            Task { @MainActor in
                tracker.refresh()
            }
        }

        let err = AXObserverCreate(pid, callback, &observer)
        guard err == .success, let observer else { return }

        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let events: [String] = [
            kAXFocusedWindowChangedNotification,
            kAXWindowMovedNotification,
            kAXWindowResizedNotification,
            kAXWindowMiniaturizedNotification,
            kAXWindowDeminiaturizedNotification,
            kAXUIElementDestroyedNotification
        ]

        for event in events {
            AXObserverAddNotification(observer, appElement, event as CFString, refcon)
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        self.axObserver = observer
        self.observedPID = pid
    }

    private func detachObserver() {
        if let observer = axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        axObserver = nil
        observedPID = 0
    }

    // MARK: - AX Helpers

    private func publish(_ window: TrackedWindow?) {
        currentWindow = window
        onWindowUpdated?(window)
    }

    private func focusedStandardWindow(for appElement: AXUIElement) -> AXUIElement? {
        if let focused = readElement(appElement, attribute: kAXFocusedWindowAttribute),
           isStandardWindow(focused) {
            return focused
        }
        if let main = readElement(appElement, attribute: kAXMainWindowAttribute),
           isStandardWindow(main) {
            return main
        }
        return nil
    }

    private func isStandardWindow(_ element: AXUIElement) -> Bool {
        if let subrole = readString(element, attribute: kAXSubroleAttribute) {
            if subrole == kAXStandardWindowSubrole {
                return true
            }
            if subrole == "AXDialog" || subrole == "AXSystemDialog" || subrole == "AXFloatingWindow" || subrole == "AXSystemFloatingWindow" {
                return false
            }
        }
        if let role = readString(element, attribute: kAXRoleAttribute) {
            return role == kAXWindowRole
        }
        return false
    }

    private func computeTrafficLightRect(windowFrameAX: CGRect, buttons: [AXUIElement?]) -> CGRect? {
        var unionRect: CGRect?
        for btn in buttons {
            guard let btn, let rect = readFrame(of: btn), rect.width > 0, rect.height > 0 else {
                continue
            }
            // Only accept buttons genuinely located in the top-left corner of this window
            let relX = rect.origin.x - windowFrameAX.origin.x
            let relY = rect.origin.y - windowFrameAX.origin.y
            if relX >= -4 && relX < 120 && relY >= -4 && relY < 64 {
                unionRect = unionRect?.union(rect) ?? rect
            }
        }

        if let unionRect {
            // Pad slightly so the colored dots & hover halos are completely covered
            let padded = unionRect.insetBy(dx: -5, dy: -4)
            let clipped = padded.intersection(windowFrameAX)
            if !clipped.isNull && clipped.width > 10 && clipped.height > 10 {
                return clipped
            }
        }

        // Fallback for apps that don't expose individual button frames
        return CGRect(
            x: windowFrameAX.origin.x + 8,
            y: windowFrameAX.origin.y + 6,
            width: 64,
            height: 22
        )
    }

    private func setFrame(_ axRect: CGRect, on window: TrackedWindow) {
        // Chromium/Electron (Brave, Vivaldi, Chrome, VS Code) animate/reject AX resizes when AXEnhancedUserInterface is true.
        let enhancedAttr = "AXEnhancedUserInterface" as CFString
        let wasEnhanced = readBool(window.appElement, attribute: "AXEnhancedUserInterface") ?? false
        if wasEnhanced {
            AXUIElementSetAttributeValue(window.appElement, enhancedAttr, kCFBooleanFalse)
        }

        var origin = axRect.origin
        var size = axRect.size
        if let posValue = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window.windowElement, kAXPositionAttribute as CFString, posValue)
        }
        if let sizeValue = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window.windowElement, kAXSizeAttribute as CFString, sizeValue)
        }
        // Apply position a second time after size in case the app clamped origin before resizing.
        if let posValue = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window.windowElement, kAXPositionAttribute as CFString, posValue)
        }

        if wasEnhanced {
            AXUIElementSetAttributeValue(window.appElement, enhancedAttr, kCFBooleanTrue)
        }
    }

    private func restoreKey(for window: TrackedWindow) -> String {
        if let id = window.windowID {
            return "wid-\(id)"
        }
        return "pid-\(window.pid)"
    }

    private func resolveWindowID(for element: AXUIElement, pid: pid_t, axFrame: CGRect) -> CGWindowID? {
        if let fn = Self.axGetWindowSymbol {
            var wid: CGWindowID = 0
            if fn(element, &wid) == .success, wid != 0 {
                return wid
            }
        }

        // Public-API fallback: match by PID and closest window bounds via CGWindowListCopyWindowInfo
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        var bestID: CGWindowID?
        var bestDistance = CGFloat.greatestFiniteMagnitude

        for entry in list {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let wid = entry[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }

            let dist = abs(bounds.origin.x - axFrame.origin.x)
                + abs(bounds.origin.y - axFrame.origin.y)
                + abs(bounds.width - axFrame.width)
                + abs(bounds.height - axFrame.height)
            if dist < bestDistance && dist < 30 {
                bestDistance = dist
                bestID = wid
            }
        }

        return bestID
    }

    private func readElement(_ element: AXUIElement, attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard err == .success, let value else { return nil }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func readString(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard err == .success else { return nil }
        return value as? String
    }

    private func readBool(_ element: AXUIElement, attribute: String) -> Bool? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard err == .success else { return nil }
        return value as? Bool
    }

    private func readFrame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?

        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }

    private func screenContaining(cocoaRect: NSRect) -> NSScreen? {
        let center = NSPoint(x: cocoaRect.midX, y: cocoaRect.midY)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return screen
        }
        return NSScreen.screens.max(by: { a, b in
            let ia = a.frame.intersection(cocoaRect)
            let ib = b.frame.intersection(cocoaRect)
            return (ia.width * ia.height) < (ib.width * ib.height)
        })
    }

    // MARK: - Coordinate Conversion

    static func axToCocoa(_ rect: CGRect) -> NSRect {
        guard let primaryHeight = NSScreen.screens.first?.frame.height else {
            return rect
        }
        return NSRect(
            x: rect.origin.x,
            y: primaryHeight - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    static func cocoaToAX(_ rect: NSRect) -> CGRect {
        guard let primaryHeight = NSScreen.screens.first?.frame.height else {
            return rect
        }
        return CGRect(
            x: rect.origin.x,
            y: primaryHeight - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }
}
