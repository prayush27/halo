import AppKit
import Foundation

/// Errors from talking to another app over Apple Events, phrased for the user.
enum AutomationError: LocalizedError {
    case notRunning(String)
    case notInstalled(String)
    case permissionDenied(String)
    case script(String, code: Int)

    var errorDescription: String? {
        switch self {
        case .notRunning(let app): return "\(app) isn't running."
        case .notInstalled(let app): return "\(app) isn't installed on this Mac."
        case .permissionDenied(let app):
            return "Halo isn't allowed to read \(app). Turn it on in System Settings → Privacy & Security → Automation → Halo → \(app)."
        case .script(let msg, _): return msg
        }
    }
}

/// A presentation app Halo can read notes from.
enum SlideApp: String, CaseIterable, Sendable {
    case keynote, powerpoint

    var bundleID: String {
        switch self {
        case .keynote: return "com.apple.iWork.Keynote"
        case .powerpoint: return "com.microsoft.Powerpoint"
        }
    }

    var name: String { self == .keynote ? "Keynote" : "PowerPoint" }

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil }
}

/// Runs AppleScript serially on a private queue so polling never blocks the UI.
/// Compiled scripts are cached by source, so the 4 Hz slide poll only pays for execution.
final class AppleScriptRunner: @unchecked Sendable {
    static let shared = AppleScriptRunner()

    private let queue = DispatchQueue(label: "app.halo.applescript", qos: .userInitiated)
    private var cache: [String: NSAppleScript] = [:]
    /// Apps we've already asked for Automation permission this launch.
    private var permissionChecked: Set<String> = []

    /// Run `source` against `app`. Never launches the app: throws `.notRunning` if it's closed (unless `launch`).
    func run(_ source: String, app: SlideApp, cache useCache: Bool = true, launch: Bool = false) async throws -> NSAppleEventDescriptor {
        if !launch, !app.isRunning { throw AutomationError.notRunning(app.name) }
        if launch, !app.isInstalled { throw AutomationError.notInstalled(app.name) }
        return try await withCheckedThrowingContinuation { cont in
            queue.async {
                do { cont.resume(returning: try self.runSync(source, app: app, useCache: useCache)) }
                catch { cont.resume(throwing: error) }
            }
        }
    }

    private func runSync(_ source: String, app: SlideApp, useCache: Bool) throws -> NSAppleEventDescriptor {
        try ensurePermission(app)
        let script: NSAppleScript
        if useCache, let s = cache[source] {
            script = s
        } else {
            guard let s = NSAppleScript(source: source) else { throw AutomationError.script("Couldn't build script.", code: 0) }
            var err: NSDictionary?
            if !s.compileAndReturnError(&err) { throw Self.error(err, app: app) }
            if useCache { cache[source] = s }
            script = s
        }
        var err: NSDictionary?
        let out = script.executeAndReturnError(&err)
        if let err { throw Self.error(err, app: app) }
        return out
    }

    /// Ask once for Automation consent (shows the system prompt the first time). Must run off the main thread.
    private func ensurePermission(_ app: SlideApp) throws {
        guard !permissionChecked.contains(app.bundleID), app.isRunning else { return }
        let target = NSAppleEventDescriptor(bundleIdentifier: app.bundleID)
        guard let desc = target.aeDesc else { return }
        let status = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, true)
        switch status {
        case noErr: permissionChecked.insert(app.bundleID)
        case OSStatus(errAEEventNotPermitted): throw AutomationError.permissionDenied(app.name)
        case OSStatus(procNotFound): throw AutomationError.notRunning(app.name)
        default: break // -1744 etc.: let the real event decide.
        }
    }

    private static func error(_ dict: NSDictionary?, app: SlideApp) -> AutomationError {
        let code = (dict?[NSAppleScript.errorNumber] as? Int) ?? 0
        let msg = (dict?[NSAppleScript.errorMessage] as? String) ?? "AppleScript error \(code)"
        switch code {
        case -1743: return .permissionDenied(app.name)
        case -600, -609: return .notRunning(app.name)
        default: return .script(msg, code: code)
        }
    }
}

extension NSAppleEventDescriptor {
    /// Items of an AppleScript list as strings ("" for missing values).
    var stringItems: [String] {
        guard numberOfItems > 0 else { return stringValue.map { [$0] } ?? [] }
        return (1...numberOfItems).map { atIndex($0)?.stringValue ?? "" }
    }
}
