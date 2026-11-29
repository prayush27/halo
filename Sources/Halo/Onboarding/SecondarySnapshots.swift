import AppKit
import SwiftUI

/// `--snapshot-secondary=DIR`: renders onboarding scenes, Settings sections, rehearsal reports and the
/// invisibility result to PNGs (real windows, drawn with `cacheDisplay`, light and dark), then quits.
@MainActor
enum SecondarySnapshots {
    private struct Job {
        var name: String
        var make: () -> NSWindow
        /// Runs after the capture (to undo a setting a job changed for its render).
        var after: () -> Void = {}
    }

    static func runIfRequested() {
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--snapshot-secondary=") }) else { return }
        let dir = URL(fileURLWithPath: String(arg.dropFirst("--snapshot-secondary=".count)), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let only = CommandLine.arguments.first { $0.hasPrefix("--snapshot-only=") }.map { String($0.dropFirst(16)) }
        run(jobs().filter { only == nil || $0.name.contains(only!) }, index: 0, dir: dir)
    }

    private static func run(_ jobs: [Job], index: Int, dir: URL) {
        guard index < jobs.count else {
            print("secondary snapshots written to \(dir.path)")
            NSApp.terminate(nil)
            return
        }
        let job = jobs[index]
        let w = job.make()
        w.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            if let view = w.contentView?.superview ?? w.contentView,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(job.name).png"))
            }
            w.orderOut(nil)
            job.after()
            run(jobs, index: index + 1, dir: dir)
        }
    }

    private static func appearance(_ dark: Bool) -> NSAppearance { NSAppearance(named: dark ? .darkAqua : .aqua)! }

    private static func jobs() -> [Job] {
        var j: [Job] = []
        // Onboarding, light and dark.
        func step(_ name: String, dark: Bool, _ set: @escaping (OnboardingModel) -> Void) {
            j.append(Job(name: "onboarding-\(name)-\(dark ? "dark" : "light")") {
                let m = OnboardingModel(live: false)
                m.dropped = true
                set(m)
                let w = OnboardingWindow.makeWindow(rootView: OnboardingView(model: m))
                w.appearance = appearance(dark)
                return w
            })
        }
        for dark in [false, true] {
            step("1-intro", dark: dark) { $0.position = 3 }
            step("2-mic-ask", dark: dark) { $0.step = .microphone }
            step("2-mic-live", dark: dark) { $0.step = .microphone; $0.ear = .metering; $0.level = 0.62 }
            step("2-mic-ok", dark: dark) { $0.step = .microphone; $0.ear = .metering; $0.level = 0.74; $0.levelOK = true }
            step("2-mic-denied", dark: dark) { $0.step = .microphone; $0.ear = .denied }
            step("3-try", dark: dark) { $0.step = .tryIt; $0.ear = .following; $0.level = 0.5; $0.position = 9; $0.elapsed = 4 }
            step("3-steady", dark: dark) {
                $0.step = .tryIt; $0.position = 3; $0.elapsed = 2
                $0.ear = .steady(reason: "Without the microphone, Halo scrolls at a steady pace. Press Space to move it along.")
            }
            step("3-done", dark: dark) { $0.step = .tryIt; $0.ear = .following; $0.position = $0.words.count; $0.elapsed = 9 }
            step("4-ask", dark: dark) { $0.step = .hidden; $0.expanded = false; $0.position = $0.words.count }
            step("4-hidden", dark: dark) {
                $0.step = .hidden; $0.expanded = false; $0.position = $0.words.count; $0.check = .done(.hidden, hideOn: true)
            }
            step("4-visible", dark: dark) {
                $0.step = .hidden; $0.expanded = false; $0.position = $0.words.count; $0.check = .done(.visible, hideOn: false)
            }
        }

        for dark in [false, true] {
            let tag = dark ? "dark" : "light"
            // Settings: the main page (as the user has it, then with steady scroll for the speed dial) and More.
            func settings(_ name: String, page: SettingsPage, follow: FollowMode? = nil) {
                var saved: FollowMode?
                j.append(Job(name: "settings-\(name)-\(tag)", make: {
                    if let follow {
                        saved = AppModel.shared.settings.followMode
                        AppModel.shared.settings.followMode = follow
                    }
                    // Same window AppDelegate builds; SettingsView reshapes it itself.
                    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                                     styleMask: [.titled, .closable], backing: .buffered, defer: false)
                    w.appearance = appearance(dark)
                    w.isReleasedWhenClosed = false
                    w.contentView = NSHostingView(rootView: SettingsView(page: page, previewPlaying: false)
                        .environmentObject(AppModel.shared))
                    return w
                }, after: {
                    if let saved { AppModel.shared.settings.followMode = saved }
                }))
            }
            settings("main", page: .main, follow: .voice)
            settings("steady", page: .main, follow: .autoScroll)
            settings("more", page: .more)
            for (name, r) in [("report-script", RehearsalReport.sample), ("report-points", RehearsalReport.sampleClean),
                              ("report-short", RehearsalReport.sampleShort)] {
                j.append(Job(name: "\(name)-\(tag)") {
                    let w = RehearsalReportWindow.makeWindow()
                    w.appearance = appearance(dark)
                    w.haloSetContent(RehearsalReportView(report: r) {}, size: RehearsalReportWindow.size)
                    return w
                })
            }
            j.append(Job(name: "report-empty-\(tag)") {
                let w = RehearsalReportWindow.makeWindow()
                w.appearance = appearance(dark)
                w.haloSetContent(NoTapeView {}, size: RehearsalReportWindow.size)
                return w
            })
            let verdicts: [(String, InvisibilityResult.Verdict, Bool, Double, Double)] = [
                ("hidden", .hidden, true, 0, 0.98), ("visible", .visible, false, 0.96, 0.97),
                ("visible-on", .visible, true, 0.91, 0.97), ("inconclusive", .inconclusive, true, 0, 0),
                ("permission", .permissionNeeded, true, 0, 0),
            ]
            for (name, v, hideOn, test, control) in verdicts {
                let r = InvisibilityResult(verdict: v, testMatch: test, controlMatch: control, listedInWindowList: true,
                                           hideSettingOn: hideOn, macOS: "26.1.0", display: "Built-in Retina Display",
                                           date: Date(timeIntervalSince1970: 1_795_615_320), message: "")
                j.append(Job(name: "invisibility-\(name)-\(tag)", make: {
                    let w = InvisibilityResultWindow.makeWindow()
                    w.appearance = appearance(dark)
                    w.haloSetContent(InvisibilityResultView(result: r) {}
                        .environmentObject(AppModel.shared), size: InvisibilityResultWindow.size)
                    return w
                }))
            }
            // The same verdict as Home's popover, on the popover's raised surface.
            for (name, r, checking) in [("checking", nil, true), ("hidden", Optional(InvisibilityResult(
                verdict: .hidden, testMatch: 0, controlMatch: 0.98, listedInWindowList: true, hideSettingOn: true,
                macOS: "26.1.0", display: "Built-in Retina Display", date: Date(timeIntervalSince1970: 1_795_615_320),
                message: "")), false)] as [(String, InvisibilityResult?, Bool)] {
                j.append(Job(name: "invisibility-popover-\(name)-\(tag)", make: {
                    let size = CGSize(width: 380, height: 190)
                    let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                                     backing: .buffered, defer: false)
                    w.appearance = appearance(dark)
                    w.isReleasedWhenClosed = false
                    w.haloSetContent(HiddenVerdict(result: r, checking: checking, rerun: {})
                        .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 22)
                        .frame(width: size.width, height: size.height, alignment: .topLeading)
                        .background(HaloColor.raised)
                        .environmentObject(AppModel.shared), size: size)
                    return w
                }))
            }
        }
        return j
    }
}
