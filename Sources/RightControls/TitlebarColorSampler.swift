import AppKit
import CoreGraphics
import ScreenCaptureKit

@MainActor
final class TitlebarColorSampler {
    private struct CacheEntry {
        let color: NSColor
        let timestamp: Date
    }

    private var cache: [String: CacheEntry] = [:]
    private var inFlightKeys: Set<String> = []

    static func hasScreenRecordingPermission() -> Bool {
        return CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    static func requestScreenRecordingPermission() -> Bool {
        return CGRequestScreenCaptureAccess()
    }

    func clearCache() {
        cache.removeAll()
    }

    func fallbackColor() -> NSColor {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.145, green: 0.15, blue: 0.16, alpha: 1.0)
            : NSColor(srgbRed: 0.91, green: 0.915, blue: 0.925, alpha: 1.0)
    }

    func cachedColor(for window: TrackedWindow) -> NSColor? {
        let key = cacheKey(for: window)
        return cache[key]?.color
    }

    func sampleColorIfNeeded(for window: TrackedWindow, completion: @escaping @MainActor (NSColor) -> Void) {
        let key = cacheKey(for: window)

        if let existing = cache[key], Date().timeIntervalSince(existing.timestamp) < 2.0 {
            completion(existing.color)
            return
        }

        guard AppSettings.shared.autoColorMatch, Self.hasScreenRecordingPermission() else {
            completion(fallbackColor())
            return
        }

        guard !inFlightKeys.contains(key) else {
            return
        }
        inFlightKeys.insert(key)

        let targetWindowID = window.windowID
        let targetPID = window.pid
        let windowFrameAX = window.axFrame
        let trafficRectAX = window.trafficLightsAXRect

        Task {
            let sampled = await Self.captureTitlebarColor(
                windowID: targetWindowID,
                pid: targetPID,
                windowFrameAX: windowFrameAX,
                trafficRectAX: trafficRectAX
            )

            await MainActor.run {
                self.inFlightKeys.remove(key)
                if let sampled {
                    self.cache[key] = CacheEntry(color: sampled, timestamp: Date())
                    completion(sampled)
                } else {
                    completion(self.cache[key]?.color ?? self.fallbackColor())
                }
            }
        }
    }

    private func cacheKey(for window: TrackedWindow) -> String {
        if let wid = window.windowID {
            return "wid-\(wid)"
        }
        return "pid-\(window.pid)-\(Int(window.axFrame.width))"
    }

    private static func captureTitlebarColor(
        windowID: CGWindowID?,
        pid: pid_t,
        windowFrameAX: CGRect,
        trafficRectAX: CGRect?
    ) async -> NSColor? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let scWindow = matchWindow(in: content.windows, windowID: windowID, pid: pid, axFrame: windowFrameAX) else {
                return nil
            }

            let filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let config = SCStreamConfiguration()
            let capWidth = max(1, Int(scWindow.frame.width.rounded()))
            let capHeight = max(1, Int(scWindow.frame.height.rounded()))
            config.width = capWidth
            config.height = capHeight
            config.showsCursor = false
            config.capturesAudio = false
            config.shouldBeOpaque = true
            config.ignoreShadowsSingleWindow = true

            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            return extractMedianTitlebarColor(
                from: image,
                windowFrameAX: windowFrameAX,
                trafficRectAX: trafficRectAX
            )
        } catch {
            return nil
        }
    }

    private static func matchWindow(
        in windows: [SCWindow],
        windowID: CGWindowID?,
        pid: pid_t,
        axFrame: CGRect
    ) -> SCWindow? {
        if let windowID, let exact = windows.first(where: { $0.windowID == windowID }) {
            return exact
        }
        return windows
            .filter { $0.owningApplication?.processID == pid && $0.isOnScreen }
            .min(by: { a, b in
                let da = abs(a.frame.origin.x - axFrame.origin.x) + abs(a.frame.origin.y - axFrame.origin.y) + abs(a.frame.width - axFrame.width)
                let db = abs(b.frame.origin.x - axFrame.origin.x) + abs(b.frame.origin.y - axFrame.origin.y) + abs(b.frame.width - axFrame.width)
                return da < db
            })
    }

    private static func extractMedianTitlebarColor(
        from image: CGImage,
        windowFrameAX: CGRect,
        trafficRectAX: CGRect?
    ) -> NSColor? {
        let imgW = image.width
        let imgH = image.height
        guard imgW > 20, imgH > 20 else { return nil }

        // Scale from logical window points to captured image pixels
        let scaleX = CGFloat(imgW) / max(1, windowFrameAX.width)
        let scaleY = CGFloat(imgH) / max(1, windowFrameAX.height)

        let relTL: CGRect
        if let tl = trafficRectAX {
            relTL = CGRect(
                x: tl.origin.x - windowFrameAX.origin.x,
                y: tl.origin.y - windowFrameAX.origin.y,
                width: tl.width,
                height: tl.height
            )
        } else {
            relTL = CGRect(x: 8, y: 6, width: 64, height: 22)
        }

        // Sample points hugging the perimeter of the traffic light area (avoiding the colored dots themselves)
        let samplePointsPt: [CGPoint] = [
            CGPoint(x: relTL.minX + 6, y: max(2, relTL.minY - 2)),
            CGPoint(x: relTL.midX, y: max(2, relTL.minY - 2)),
            CGPoint(x: relTL.maxX - 4, y: max(2, relTL.minY - 2)),
            CGPoint(x: max(3, relTL.minX - 2), y: relTL.midY),
            CGPoint(x: relTL.minX + 8, y: min(windowFrameAX.height - 2, relTL.maxY + 2)),
            CGPoint(x: relTL.midX, y: min(windowFrameAX.height - 2, relTL.maxY + 2)),
            CGPoint(x: min(windowFrameAX.width - 2, relTL.maxX + 3), y: relTL.midY)
        ]

        // Render just the top-left 140x70pt strip into a known 8-bit RGBA buffer
        let cropW = min(imgW, max(24, Int((relTL.maxX + 20) * scaleX)))
        let cropH = min(imgH, max(24, Int((relTL.maxY + 20) * scaleY)))
        let bytesPerRow = cropW * 4
        var buffer = [UInt8](repeating: 0, count: cropH * bytesPerRow)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &buffer,
                width: cropW,
                height: cropH,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        // Crop top-left region (CGImage cropping uses top-left origin)
        guard let cropped = image.cropping(to: CGRect(x: 0, y: 0, width: cropW, height: cropH)) else {
            return nil
        }
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: cropW, height: cropH))

        var reds: [CGFloat] = []
        var greens: [CGFloat] = []
        var blues: [CGFloat] = []

        for pt in samplePointsPt {
            let px = min(cropW - 1, max(0, Int((pt.x * scaleX).rounded())))
            // CGContext origin is bottom-left, so invert y when reading from ctx buffer?
            // Wait: CGContext.draw draws top of image at y = cropH - 1 (row 0 in memory is top of image on macOS CGBitmapContext!).
            let py = min(cropH - 1, max(0, Int((pt.y * scaleY).rounded())))
            let offset = py * bytesPerRow + px * 4
            let a = buffer[offset + 3]
            if a < 10 { continue }

            let alphaF = CGFloat(a) / 255.0
            let r = min(1.0, (CGFloat(buffer[offset]) / 255.0) / alphaF)
            let g = min(1.0, (CGFloat(buffer[offset + 1]) / 255.0) / alphaF)
            let b = min(1.0, (CGFloat(buffer[offset + 2]) / 255.0) / alphaF)

            reds.append(r)
            greens.append(g)
            blues.append(b)
        }

        guard !reds.isEmpty else { return nil }
        reds.sort()
        greens.sort()
        blues.sort()

        let mid = reds.count / 2
        return NSColor(srgbRed: reds[mid], green: greens[mid], blue: blues[mid], alpha: 1.0)
    }
}
