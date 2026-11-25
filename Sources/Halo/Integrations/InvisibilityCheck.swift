import AppKit
import ScreenCaptureKit

/// Result of the "Am I hidden?" self-test.
struct InvisibilityResult: Sendable, Codable {
    enum Verdict: String, Sendable, Codable {
        /// Test pattern absent from the capture, and a visible control pattern WAS found (so the method works).
        case hidden
        /// Test pattern appeared in the capture.
        case visible
        /// Control pattern wasn't found either — the capture didn't see that area, so we can't conclude anything.
        case inconclusive
        /// Screen Recording permission missing.
        case permissionNeeded
        case failed
    }

    var verdict: Verdict
    /// Fraction of sampled pixels matching the pattern with the prompter's sharing setting (0…1).
    var testMatch: Double
    /// Same, for a control window that is deliberately shareable (should be ~1).
    var controlMatch: Double
    /// Whether ScreenCaptureKit lists the hidden window in its window list (metadata, not pixels).
    var listedInWindowList: Bool
    /// The prompter's `sharingType` setting at test time.
    var hideSettingOn: Bool
    var macOS: String
    var display: String
    var date: Date
    var message: String

    var headline: String {
        switch verdict {
        case .hidden: return "Hidden ✅"
        case .visible: return "Visible ⚠️"
        case .inconclusive: return "Inconclusive ❔"
        case .permissionNeeded: return "Needs Screen Recording permission"
        case .failed: return "Test failed"
        }
    }

    var guidance: [String] {
        var g: [String] = []
        switch verdict {
        case .hidden:
            g.append("ScreenCaptureKit captures of this display do not include the prompter. Zoom, Google Meet (Chrome/Safari), Teams, QuickTime and OBS's macOS Screen Capture source use this path on current macOS.")
            g.append("Still test before you present: some apps use older capture paths, and macOS updates can change this behavior.")
        case .visible:
            if !hideSettingOn { g.append("“Hide from screen share” is off in Halo Settings — turn it on and run the test again.") }
            else { g.append("macOS captured the prompter even though Halo asked to be excluded. Don't share your entire screen with this macOS version.") }
        case .inconclusive:
            g.append("The control pattern wasn't captured either, so this capture didn't see the prompter's area at all. Make sure the prompter's display is awake and not mirrored, then retry.")
        case .permissionNeeded:
            g.append("Open System Settings → Privacy & Security → Screen & System Audio Recording, turn on Halo, then quit and reopen Halo.")
            g.append("Halo takes one test capture of the prompter's area. Nothing is saved or sent.")
        case .failed:
            break
        }
        g.append("Safest: share a single window (e.g. your slides or browser) instead of the whole screen — a separate overlay is never part of another app's window share.")
        g.append("In Zoom: Settings → Share Screen → Advanced → Screen capture mode → choose “Advanced capture with window filtering” (never “…without window filtering”).")
        return g
    }

    /// One row for docs/compatibility.md.
    var matrixRow: String {
        let d = ISO8601DateFormatter().string(from: date).prefix(10)
        return "| \(d) | macOS \(macOS) | Halo self-test (ScreenCaptureKit display screenshot) | \(headline) | test \(Int(testMatch * 100))% / control \(Int(controlMatch * 100))%, listed in SCK window list: \(listedInWindowList ? "yes" : "no") |"
    }

    var report: String {
        """
        Halo invisibility self-test — \(headline)
        \(message)
        macOS \(macOS) · display “\(display)” · hide-from-share setting \(hideSettingOn ? "on" : "off")
        Test-pattern pixels captured: \(String(format: "%.1f", testMatch * 100))%  ·  control: \(String(format: "%.1f", controlMatch * 100))%
        Hidden window still listed in ScreenCaptureKit's window list: \(listedInWindowList ? "yes (metadata only)" : "no")
        """
    }
}

/// "Am I hidden?" — shows a test pattern exactly where the prompter sits, using the prompter's own window settings,
/// takes a ScreenCaptureKit screenshot of that area, and checks whether the pattern made it into the capture.
/// A deliberately shareable control pattern is captured first, so a "hidden" verdict means "the capture worked
/// and our pixels weren't in it", not "the capture was blank".
@MainActor
enum InvisibilityCheck {
    private static var running = false

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    static func run() async -> InvisibilityResult {
        let overlay = OverlayController.shared
        let screen = overlay.targetScreen()
        let hideOn = AppModel.shared.settings.hideFromScreenShare
        let prompterSharing = overlay.window.sharingType
        var result = InvisibilityResult(verdict: .failed, testMatch: 0, controlMatch: 0, listedInWindowList: false,
                                        hideSettingOn: hideOn, macOS: macOSVersion, display: screen.localizedName,
                                        date: Date(), message: "")
        guard !running else { result.message = "A test is already running."; return result }
        running = true
        defer { running = false }

        if !hasPermission {
            // Shows the system prompt the first time; afterwards the user must flip the switch in System Settings.
            _ = CGRequestScreenCaptureAccess()
            if !hasPermission {
                result.verdict = .permissionNeeded
                result.message = "Halo needs Screen Recording permission to take a test capture."
                return result
            }
        }

        // Where the prompter is (or would be).
        if !overlay.isVisible { overlay.layout() }
        let frame = overlay.window.frame
        let level = overlay.window.level

        do {
            let control = try await measure(frame: frame, screen: screen, level: level, sharing: .readOnly)
            let test = try await measure(frame: frame, screen: screen, level: level, sharing: prompterSharing)
            result.controlMatch = control.match
            result.testMatch = test.match
            result.listedInWindowList = test.listed
            if control.match < 0.5 {
                result.verdict = .inconclusive
                result.message = "The capture didn't show a visible control pattern either."
            } else if test.match < 0.02 {
                result.verdict = .hidden
                result.message = "A screenshot of this display taken the way screen-sharing apps do it did not contain the prompter."
            } else {
                result.verdict = .visible
                result.message = "The prompter showed up in a screenshot of this display."
            }
        } catch {
            if !hasPermission || (error as NSError).domain == SCStreamErrorDomain && (error as NSError).code == SCStreamError.userDeclined.rawValue {
                result.verdict = .permissionNeeded
                result.message = "Screen Recording permission was declined."
            } else {
                result.verdict = .failed
                result.message = "Capture failed: \(error.localizedDescription)"
            }
        }
        return result
    }

    /// Runs the test and shows the result in an alert.
    static func runAndPresent() {
        Task { @MainActor in
            let r = await run()
            let alert = NSAlert()
            alert.alertStyle = r.verdict == .hidden ? .informational : .warning
            alert.messageText = r.headline
            alert.informativeText = r.message + "\n\n" + r.guidance.map { "• " + $0 }.joined(separator: "\n\n")
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Copy Report")
            if r.verdict == .permissionNeeded { alert.addButton(withTitle: "Open System Settings") }
            NSApp.activate()
            switch alert.runModal() {
            case .alertSecondButtonReturn:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(r.report + "\n\n" + r.matrixRow, forType: .string)
            case .alertThirdButtonReturn:
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            default: break
            }
        }
    }

    // MARK: Capture

    private struct Measurement { var match: Double; var listed: Bool }

    private static func measure(frame: CGRect, screen: NSScreen, level: NSWindow.Level,
                                sharing: NSWindow.SharingType) async throws -> Measurement {
        let panel = TestPatternPanel(frame: frame, level: NSWindow.Level(rawValue: level.rawValue + 1), sharing: sharing)
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(450)) // let the window server composite it

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let displayID = screen.displayID, let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw NSError(domain: "Halo", code: 1, userInfo: [NSLocalizedDescriptionKey: "Couldn't find the prompter's display."])
        }
        let listed = content.windows.contains { $0.windowID == CGWindowID(panel.windowNumber) }

        // Display-local rect, top-left origin, in points.
        let local = CGRect(x: frame.minX - screen.frame.minX, y: screen.frame.maxY - frame.maxY,
                           width: frame.width, height: frame.height)
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.sourceRect = local
        config.width = max(1, Int(local.width * screen.backingScaleFactor))
        config.height = max(1, Int(local.height * screen.backingScaleFactor))
        config.showsCursor = false
        config.colorSpaceName = CGColorSpace.sRGB
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        if ProcessInfo.processInfo.environment["HALO_SELFTEST_DUMP"] != nil {
            dump(image, name: sharing == .none ? "halo-selftest-hidden.png" : "halo-selftest-control.png")
        }
        return Measurement(match: PatternDetector.match(image), listed: listed)
    }

    private static func dump(_ image: CGImage, name: String) {
        let rep = NSBitmapImageRep(cgImage: image)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("Halo self-test: wrote \(url.path)")
    }

    static var macOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
}

/// Magenta / green checkerboard — colors that essentially never appear together in real UI.
enum PatternDetector {
    static let a = (r: 255, g: 0, b: 255)
    static let b = (r: 0, g: 255, b: 0)
    static let cell: CGFloat = 12

    /// Fraction of pixels (sampled on a grid) that match either pattern color.
    static func match(_ image: CGImage) -> Double {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return 0 }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var hits = 0, total = 0
        let step = max(1, min(w, h) / 60)
        for y in stride(from: 0, to: h, by: step) {
            for x in stride(from: 0, to: w, by: step) {
                let i = (y * w + x) * 4
                let r = Int(px[i]), g = Int(px[i + 1]), bl = Int(px[i + 2])
                total += 1
                if near(r, g, bl, a) || near(r, g, bl, b) { hits += 1 }
            }
        }
        return total == 0 ? 0 : Double(hits) / Double(total)
    }

    private static func near(_ r: Int, _ g: Int, _ b: Int, _ c: (r: Int, g: Int, b: Int)) -> Bool {
        abs(r - c.r) < 60 && abs(g - c.g) < 60 && abs(b - c.b) < 60
    }
}

/// Borderless panel matching the prompter's window behavior, filled with the test pattern.
private final class TestPatternPanel: NSPanel {
    init(frame: CGRect, level: NSWindow.Level, sharing: NSWindow.SharingType) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = true
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        sharingType = sharing
        contentView = PatternView(frame: CGRect(origin: .zero, size: frame.size))
        setFrame(frame, display: true)
    }
}

private final class PatternView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let ca = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
        let cb = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        let c = PatternDetector.cell
        var y: CGFloat = 0, row = 0
        while y < bounds.height {
            var x: CGFloat = 0, col = 0
            while x < bounds.width {
                ((row + col) % 2 == 0 ? ca : cb).setFill()
                NSRect(x: x, y: y, width: c, height: c).fill()
                x += c; col += 1
            }
            y += c; row += 1
        }
    }
}
