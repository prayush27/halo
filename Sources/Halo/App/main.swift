import AppKit

MainActor.assumeIsolated {
    TranscribeCLI.runIfRequested(CommandLine.arguments) // [Speech] hidden `--transcribe <file>` verification mode; no-op otherwise
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
