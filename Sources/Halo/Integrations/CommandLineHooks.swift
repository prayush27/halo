import AppKit
import HaloCore

/// Debug / CI flags handled after launch:
///   --self-test            show the prompter, run the invisibility self-test, print the verdict, exit
///                          (exit 0 hidden, 1 visible, 2 inconclusive, 3 permission needed, 4 failed)
///   --integration-checks   run the pure-parsing checks for importers / slide sync / hotkeys, exit non-zero on failure
///   --import <path>        print what Halo would import from a file, exit
@MainActor
enum CommandLineHooks {
    private(set) static var isHeadless = false

    static func handle(_ args: [String]) {
        if args.contains("--self-test") {
            isHeadless = true
            Task {
                try? await Task.sleep(for: .seconds(1))
                // Show the real prompter window (no mic session) so the test runs where it actually sits.
                OverlayController.shared.show()
                try? await Task.sleep(for: .milliseconds(500))
                let r = await InvisibilityCheck.run()
                OverlayController.shared.hide()
                print(r.report)
                print("")
                for g in r.guidance { print("- " + g) }
                print("")
                print(r.matrixRow)
                if let i = args.firstIndex(of: "--out"), i + 1 < args.count,
                   let data = try? JSONEncoder.halo.encode(r) {
                    try? data.write(to: URL(fileURLWithPath: args[i + 1]))
                }
                let code: Int32 = switch r.verdict {
                case .hidden: 0
                case .visible: 1
                case .inconclusive: 2
                case .permissionNeeded: 3
                case .failed: 4
                }
                fflush(stdout)
                exit(code)
            }
        } else if args.contains("--integration-checks") {
            isHeadless = true
            Task {
                let failures = await IntegrationChecks.run()
                fflush(stdout)
                exit(failures == 0 ? 0 : 1)
            }
        } else if let i = args.firstIndex(of: "--import"), i + 1 < args.count {
            isHeadless = true
            Task {
                do {
                    let r = try await ScriptImporter.importFile(URL(fileURLWithPath: args[i + 1]))
                    print("# \(r.title)\n\(r.body)")
                    fflush(stdout); exit(0)
                } catch {
                    print("Import failed: \(error.localizedDescription)")
                    fflush(stdout); exit(1)
                }
            }
        }
    }
}
