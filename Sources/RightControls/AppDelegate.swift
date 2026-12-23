import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()

    private let tracker = WindowTracker()
    private let colorSampler = TitlebarColorSampler()
    private let leftCover = LeftDotsCoverPanel()
    private let rightControls = RightControlsPanel()

    private var themeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupCallbacks()

        // Prompt once for Accessibility if not yet granted
        _ = WindowTracker.isAccessibilityTrusted(prompt: true)

        themeObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.colorSampler.clearCache()
                self?.tracker.refresh()
            }
        }

        tracker.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let themeObserver {
            DistributedNotificationCenter.default().removeObserver(themeObserver)
        }
        tracker.stop()
        leftCover.hide()
        rightControls.hide()
    }

    // MARK: - Setup

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            if let img = NSImage(systemSymbolName: "macwindow", accessibilityDescription: "RightControls") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "RC"
            }
            button.toolTip = "RightControls"
        }

        menu.delegate = self
        statusItem.menu = menu
    }

    private func setupCallbacks() {
        rightControls.onMinimize = { [weak self] in
            self?.tracker.performMinimize()
        }
        rightControls.onMaximize = { [weak self] in
            self?.tracker.performMaximize()
        }
        rightControls.onClose = { [weak self] in
            self?.tracker.performClose()
        }

        AppSettings.shared.onChange = { [weak self] in
            self?.colorSampler.clearCache()
            self?.tracker.refresh()
        }

        tracker.onWindowUpdated = { [weak self] window in
            self?.render(window: window)
        }
    }

    private func render(window: TrackedWindow?) {
        let settings = AppSettings.shared
        guard settings.isEnabled, let window else {
            leftCover.hide()
            rightControls.hide()
            return
        }

        let initialColor = colorSampler.cachedColor(for: window) ?? colorSampler.fallbackColor()
        applyOverlays(for: window, color: initialColor)

        colorSampler.sampleColorIfNeeded(for: window) { [weak self] sampledColor in
            guard let self,
                  let current = self.tracker.currentWindow,
                  current.pid == window.pid,
                  current.windowID == window.windowID else {
                return
            }
            self.applyOverlays(for: current, color: sampledColor)
        }
    }

    private func applyOverlays(for window: TrackedWindow, color: NSColor) {
        let settings = AppSettings.shared

        // Hide the left-dot cover in native macOS fullscreen since macOS auto-hides traffic lights there
        if settings.hideLeftDots && !window.isFullScreen, let tlCocoa = window.trafficLightsCocoaRect {
            leftCover.update(frame: tlCocoa, color: color)
        } else {
            leftCover.hide()
        }

        rightControls.update(window: window, titlebarColor: color)
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let settings = AppSettings.shared

        let axTrusted = WindowTracker.isAccessibilityTrusted(prompt: false)
        let screenGranted = TitlebarColorSampler.hasScreenRecordingPermission()

        // Status header
        let statusTitle: String
        if !axTrusted {
            statusTitle = "Status: Accessibility Permission Needed"
        } else if !settings.isEnabled {
            statusTitle = "Status: Paused"
        } else {
            statusTitle = "Status: Active"
        }
        let header = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        if !axTrusted {
            let axItem = NSMenuItem(title: "Grant Accessibility Permission…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
            axItem.target = self
            menu.addItem(axItem)
        }

        if !screenGranted {
            let srItem = NSMenuItem(title: "Enable Auto Color Match (Screen Recording)…", action: #selector(requestScreenRecording), keyEquivalent: "")
            srItem.target = self
            menu.addItem(srItem)
        }

        menu.addItem(.separator())

        menu.addItem(makeToggle("Enabled", isOn: settings.isEnabled, action: #selector(toggleEnabled)))
        menu.addItem(makeToggle("Hide Left Dots", isOn: settings.hideLeftDots, action: #selector(toggleHideLeftDots)))
        menu.addItem(makeToggle("Auto-Match Titlebar Color", isOn: settings.autoColorMatch, action: #selector(toggleAutoColor)))
        menu.addItem(makeToggle("Browsers Only (Brave, Vivaldi…)", isOn: settings.browsersOnly, action: #selector(toggleBrowsersOnly)))
        menu.addItem(makeToggle("Dock Above Titlebar", isOn: settings.dockAboveTitlebar, action: #selector(toggleDockAbove)))

        menu.addItem(.separator())

        // Button Style submenu
        let styleItem = NSMenuItem(title: "Button Style", action: nil, keyEquivalent: "")
        let styleMenu = NSMenu()
        for style in ButtonStyle.allCases {
            let item = NSMenuItem(title: style.title, action: #selector(selectButtonStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = (settings.buttonStyle == style) ? .on : .off
            styleMenu.addItem(item)
        }
        styleItem.submenu = styleMenu
        menu.addItem(styleItem)

        // Maximize Mode submenu
        let maxItem = NSMenuItem(title: "Maximize Button", action: nil, keyEquivalent: "")
        let maxMenu = NSMenu()
        for mode in MaximizeMode.allCases {
            let item = NSMenuItem(title: mode.title, action: #selector(selectMaximizeMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (settings.maximizeMode == mode) ? .on : .off
            maxMenu.addItem(item)
        }
        maxItem.submenu = maxMenu
        menu.addItem(maxItem)

        // Right Offset submenu (helpful if Brave/Vivaldi icons sit at far top-right)
        let offsetItem = NSMenuItem(title: "Right Position", action: nil, keyEquivalent: "")
        let offsetMenu = NSMenu()
        for preset in RightOffsetPreset.allCases {
            let item = NSMenuItem(title: preset.title, action: #selector(selectRightOffset(_:)), keyEquivalent: "")
            item.target = self
            item.tag = preset.rawValue
            item.state = (settings.rightOffset == preset) ? .on : .off
            offsetMenu.addItem(item)
        }
        offsetItem.submenu = offsetMenu
        menu.addItem(offsetItem)

        menu.addItem(.separator())

        let isLoginEnabled = (SMAppService.mainApp.status == .enabled)
        menu.addItem(makeToggle("Open at Login", isOn: isLoginEnabled, action: #selector(toggleOpenAtLogin)))

        let refreshItem = NSMenuItem(title: "Refresh Titlebar Color", action: #selector(refreshColor), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let quitItem = NSMenuItem(title: "Quit RightControls", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func makeToggle(_ title: String, isOn: Bool, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = isOn ? .on : .off
        return item
    }

    // MARK: - Menu Actions

    @objc private func toggleEnabled() {
        AppSettings.shared.isEnabled.toggle()
    }

    @objc private func toggleHideLeftDots() {
        AppSettings.shared.hideLeftDots.toggle()
    }

    @objc private func toggleAutoColor() {
        AppSettings.shared.autoColorMatch.toggle()
    }

    @objc private func toggleBrowsersOnly() {
        AppSettings.shared.browsersOnly.toggle()
    }

    @objc private func toggleDockAbove() {
        AppSettings.shared.dockAboveTitlebar.toggle()
    }

    @objc private func toggleOpenAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @objc private func selectButtonStyle(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let style = ButtonStyle(rawValue: raw) {
            AppSettings.shared.buttonStyle = style
        }
    }

    @objc private func selectMaximizeMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = MaximizeMode(rawValue: raw) {
            AppSettings.shared.maximizeMode = mode
        }
    }

    @objc private func selectRightOffset(_ sender: NSMenuItem) {
        if let preset = RightOffsetPreset(rawValue: sender.tag) {
            AppSettings.shared.rightOffset = preset
        }
    }

    @objc private func refreshColor() {
        colorSampler.clearCache()
        tracker.refresh()
    }

    @objc private func openAccessibilitySettings() {
        _ = WindowTracker.isAccessibilityTrusted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func requestScreenRecording() {
        TitlebarColorSampler.requestScreenRecordingPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
